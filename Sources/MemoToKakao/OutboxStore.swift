import Foundation
import Combine

/// ⑬ 캡처 리듬: 오늘 캡처 수와 연속 사용일을 계산합니다.
enum CaptureRhythm {
    static func todayCount(notes: [Note], now: Date = Date(), calendar: Calendar = .current) -> Int {
        notes.lazy.filter {
            $0.isWeekly != true && calendar.isDate($0.createdAt, inSameDayAs: now)
        }.count
    }

    static func streak(notes: [Note], now: Date = Date(), calendar: Calendar = .current) -> Int {
        let days = Set(
            notes.lazy
                .filter { $0.isWeekly != true }
                .map { calendar.startOfDay(for: $0.createdAt) }
        )
        guard !days.isEmpty else { return 0 }

        // 오늘 아직 캡처하지 않았어도 어제까지의 연속 기록은 유지합니다.
        var cursor = calendar.startOfDay(for: now)
        if !days.contains(cursor) {
            guard let yesterday = calendar.date(byAdding: .day, value: -1, to: cursor) else { return 0 }
            cursor = yesterday
        }

        var count = 0
        while days.contains(cursor) {
            count += 1
            guard let previous = calendar.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = previous
        }
        return count
    }
}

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

    func report(_ message: String) {
        lastError = message
    }
    var sentCount: Int { notes.filter { $0.state == .sent }.count }

    func note(id: UUID) -> Note? { notes.first(where: { $0.id == id }) }

    @discardableResult
    func enqueue(body: String, frontApp: String? = nil, context: NoteContext? = nil) -> Note {
        var note = Note(body: body)
        note.tags = TagParser.tags(in: body)
        note.sourceApp = frontApp
        note.context = context
        notes.insert(note, at: 0)
        save()
        return note
    }

    /// ⑤ 셀프챗 미러 검색: 로컬에 보관된 모든 메모를 본문·태그·컨텍스트로 찾습니다.
    func search(_ query: String) -> [Note] {
        let trimmed = query.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return [] }
        let lowered = trimmed.lowercased()
        return notes.filter { note in
            if note.body.lowercased().contains(lowered) { return true }
            if note.tags.contains(where: { $0.lowercased().contains(lowered) }) { return true }
            if let context = note.context {
                if (context.appName ?? "").lowercased().contains(lowered) { return true }
                if (context.windowTitle ?? "").lowercased().contains(lowered) { return true }
            }
            return false
        }
    }

    var vaultCount: Int { notes.filter { $0.isVaultNote }.count }

    var todayCount: Int { CaptureRhythm.todayCount(notes: notes) }
    var captureStreak: Int { CaptureRhythm.streak(notes: notes) }

    /// ④ 200자 예산: 잘린 메모의 전문을 항상 아카이브해 노트 링크에서 복원할 수 있게 합니다.
    func archiveFullBody(_ text: String, for id: UUID) {
        archiveOverflow(text, for: id)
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
