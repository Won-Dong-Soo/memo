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
    private let activeURL: URL
    private let sentURL: URL
    private let archiveURL: URL
    private let encoder: JSONEncoder
    private let decoder: JSONDecoder
    private var persistedSentIDs: Set<UUID> = []

    init(directory: URL? = nil) {
        let base = directory ?? FileManager.default
            .urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("MemoToKakao", isDirectory: true)
        self.directory = base
        self.activeURL = base.appendingPathComponent("outbox.json")
        self.sentURL = base.appendingPathComponent("sent.json")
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

    /// 사용자가 봐야 하는 실패·수동·불확실 상태. 볼트 메모는 카톡과 무관하므로 제외합니다.
    var issueCount: Int {
        notes.filter { $0.needsAttention && !$0.isVaultNote }.count
    }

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
                if (context.url ?? "").lowercased().contains(lowered) { return true }
                if (context.filePath ?? "").lowercased().contains(lowered) { return true }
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

    /// 노트 뷰어·내보내기에 쓰는 전문. 아카이브가 있으면 아카이브를 우선합니다.
    func fullText(for id: UUID) -> String? {
        if let archived = archiveText(for: id) { return archived }
        return note(id: id)?.body
    }

    /// 볼트 본문은 명시적으로 요청했을 때만 복호화합니다.
    func vaultText(for id: UUID) -> String? {
        try? VaultStore.load(id: id)
    }

    /// 같은 본문이 방금 전송됐는지 확인해 중복 말풍선을 막습니다.
    func isRecentlySent(body: String, excluding id: UUID, within interval: TimeInterval = 10) -> Bool {
        let target = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !target.isEmpty else { return false }
        let now = Date()
        return notes.contains { note in
            note.id != id
                && note.state == .sent
                && now.timeIntervalSince(note.createdAt) <= interval
                && note.body.trimmingCharacters(in: .whitespacesAndNewlines) == target
        }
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

    /// 전송 결과가 불확실할 때(타임아웃 등) 사용자가 확인할 수 있게 남깁니다. 자동 재전송하지 않습니다.
    func markUncertain(id: UUID, reason: String) {
        update(id: id) {
            $0.state = .uncertain
            $0.lastError = reason
            $0.nextAttemptAt = nil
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

    func delete(id: UUID) {
        notes.removeAll { $0.id == id }
        try? FileManager.default.removeItem(at: archiveURL.appendingPathComponent("\(id.uuidString).txt"))
        VaultStore.delete(id: id)
        save()
    }

    func deleteAll() {
        let ids = notes.map(\.id)
        notes = []
        for id in ids {
            try? FileManager.default.removeItem(at: archiveURL.appendingPathComponent("\(id.uuidString).txt"))
            VaultStore.delete(id: id)
        }
        save()
    }

    /// 로컬 기록 전체를 Markdown으로 내보냅니다. 볼트 본문은 포함하지 않습니다.
    func exportMarkdown() -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "yyyy-MM-dd HH:mm"

        var lines = [
            "# MemoToKakao",
            "",
            L10n.t("내보낸 시각: \(formatter.string(from: Date()))", "Exported: \(formatter.string(from: Date()))"),
            L10n.t("메모 \(notes.count)개", "\(notes.count) notes"),
            ""
        ]
        for note in notes.sorted(by: { $0.createdAt < $1.createdAt }) {
            let meta = [
                formatter.string(from: note.createdAt),
                note.tags.map { "#\($0)" }.joined(separator: " "),
                note.sourceApp.map { "via \($0)" },
                note.isVaultNote ? L10n.t("볼트", "vault") : nil
            ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
            lines.append("## \(meta)")
            let body = note.isVaultNote
                ? L10n.t("🔒 볼트에 저장된 본문 (내보내기에 포함하지 않음)", "🔒 Vaulted body (not included in export)")
                : (fullText(for: note.id) ?? note.body)
            lines.append(body)
            lines.append("")
        }
        return lines.joined(separator: "\n")
    }

    private func save() {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            // 활성 큐와 지난 기록을 분리해, 기록이 쌓여도 매 캡처마다 전부 다시 쓰지 않습니다.
            let active = notes.filter { $0.state != .sent }
            let sent = notes.filter { $0.state == .sent }
            try write(active, to: activeURL)
            let sentIDs = Set(sent.map(\.id))
            if sentIDs != persistedSentIDs {
                try write(sent, to: sentURL)
                persistedSentIDs = sentIDs
            }
            lastError = nil
        } catch {
            lastError = "아웃박스 저장 실패: \(error.localizedDescription)"
        }
    }

    private func write(_ notes: [Note], to url: URL) throws {
        let data = try encoder.encode(notes)
        try data.write(to: url, options: .atomic)
    }

    private func load() {
        var loaded: [Note] = []
        var needsMigration = false
        var activeHadSentNotes = false

        if let data = try? Data(contentsOf: activeURL) {
            if let decoded = try? decoder.decode([Note].self, from: data) {
                loaded = decoded
                activeHadSentNotes = decoded.contains { $0.state == .sent }
            } else if !data.isEmpty {
                // 읽지 못한 파일은 옮겨 둡니다. 그대로 두면 다음 저장이 기록을 덮어써 복구할 수 없습니다.
                backupCorruptFile(activeURL)
                needsMigration = true
            }
        }

        if let data = try? Data(contentsOf: sentURL) {
            if let decoded = try? decoder.decode([Note].self, from: data) {
                let existing = Set(loaded.map(\.id))
                loaded.append(contentsOf: decoded.filter { !existing.contains($0.id) })
            } else if !data.isEmpty {
                backupCorruptFile(sentURL)
            }
        }

        notes = loaded.sorted { $0.createdAt > $1.createdAt }
        var recovered = false
        for index in notes.indices where notes[index].state == .sending {
            notes[index].state = .queued
            recovered = true
        }
        persistedSentIDs = Set(notes.filter { $0.state == .sent }.map(\.id))
        // 예전 단일 파일(outbox.json)에 섞여 있던 전송 완료 기록을 sent.json으로 옮깁니다.
        // 이때는 sent.json을 반드시 새로 써야 하므로 기록된 ID를 비워 강제합니다.
        if activeHadSentNotes {
            needsMigration = true
            persistedSentIDs = []
        }
        // 손상 백업 안내는 저장 성공이 지우지 않도록 잠시 보존합니다.
        let preservedMessage = lastError
        if recovered || needsMigration {
            save()
        }
        if let preservedMessage, lastError == nil {
            lastError = preservedMessage
        }
    }

    private func backupCorruptFile(_ url: URL) {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.dateFormat = "yyyyMMdd-HHmmss"
        let stamp = formatter.string(from: Date())
        let backup = url.deletingLastPathComponent()
            .appendingPathComponent("\(url.lastPathComponent).corrupt-\(stamp)")
        do {
            try FileManager.default.moveItem(at: url, to: backup)
            report(L10n.t(
                "아웃박스를 읽지 못해 \(backup.lastPathComponent)로 보관했습니다. 기록은 삭제되지 않았습니다.",
                "Could not read the outbox; preserved it as \(backup.lastPathComponent). Nothing was deleted."
            ))
        } catch {
            report(L10n.t(
                "아웃박스를 읽지 못했고 백업도 실패했습니다: \(error.localizedDescription)",
                "Could not read the outbox and the backup failed: \(error.localizedDescription)"
            ))
        }
    }
}
