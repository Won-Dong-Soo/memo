import Foundation
import Combine

@MainActor
final class OutboxStore: ObservableObject {
    @Published private(set) var notes: [Note] = []
    @Published private(set) var lastError: String?

    let directory: URL
    private let fileURL: URL
    private let archiveURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MemoToKakao", isDirectory: true)
        self.directory = base
        self.fileURL = base.appendingPathComponent("outbox.json")
        self.archiveURL = base.appendingPathComponent("Archive", isDirectory: true)

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        self.encoder = encoder

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        self.decoder = decoder

        try? FileManager.default.createDirectory(at: base, withIntermediateDirectories: true)
        try? FileManager.default.createDirectory(at: archiveURL, withIntermediateDirectories: true)
        load()
    }

    var pending: [Note] { notes.filter(\.isPending) }
    var sentCount: Int { notes.filter { $0.state == .sent }.count }

    func note(id: UUID) -> Note? { notes.first(where: { $0.id == id }) }

    @discardableResult
    func enqueue(body: String, frontApp: String? = nil) -> Note {
        var note = Note(body: body)
        note.tags = TagParser.tags(in: body)
        note.sourceApp = frontApp
        notes.insert(note, at: 0)
        save()
        return note
    }

    func update(id: UUID, mutate: (inout Note) -> Void) {
        guard let index = notes.firstIndex(where: { $0.id == id }) else { return }
        mutate(&notes[index])
        save()
    }

    func markSending(id: UUID) {
        update(id: id) {
            $0.state = .sending
            $0.attempts += 1
            $0.lastError = nil
        }
    }

    func markSent(id: UUID, externalID: String?, tier: String) {
        update(id: id) {
            $0.state = .sent
            $0.externalID = externalID
            $0.deliveredTier = tier
            $0.lastError = nil
            $0.nextAttemptAt = nil
        }
    }

    func markFailed(id: UUID, error: String, nextAttempt: Date) {
        update(id: id) {
            $0.state = .failed
            $0.lastError = error
            $0.nextAttemptAt = nextAttempt
        }
    }

    func markManual(id: UUID, reason: String) {
        update(id: id) {
            $0.state = .manual
            $0.lastError = reason
            $0.nextAttemptAt = nil
        }
    }

    func requeue(id: UUID) {
        update(id: id) {
            $0.state = .queued
            $0.lastError = nil
            $0.nextAttemptAt = nil
            $0.attempts = 0
        }
    }

    func archiveOverflow(_ text: String, for id: UUID) {
        let url = archiveURL.appendingPathComponent("\(id.uuidString).txt")
        try? text.write(to: url, atomically: true, encoding: .utf8)
    }

    func archiveText(for id: UUID) -> String? {
        try? String(contentsOf: archiveURL.appendingPathComponent("\(id.uuidString).txt"), encoding: .utf8)
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let data = try encoder.encode(notes)
            try data.write(to: fileURL, options: .atomic)
            lastError = nil
        } catch {
            lastError = "아웃박스 저장 실패: \(error.localizedDescription)"
        }
    }

    private func load() {
        guard let data = try? Data(contentsOf: fileURL) else { return }
        do {
            notes = try decoder.decode([Note].self, from: data)
            var recovered = false
            for index in notes.indices where notes[index].state == .sending {
                notes[index].state = .queued
                recovered = true
            }
            if recovered { save() }
        } catch {
            lastError = "아웃박스 로드 실패: \(error.localizedDescription)"
        }
    }
}
