import Foundation
import Combine

/// ⑫ 위클리 에코: 일요일 21시에 지난 7일 메모를 태그·개수·빈도 단어로 요약합니다.
@MainActor
final class WeeklyEcho {
    private let store: OutboxStore
    private let settings: AppSettings
    private var timer: Timer?
    private let lastRunKey = "weeklyEchoLastRun"

    var onCompose: ((String) -> Void)?

    init(store: OutboxStore, settings: AppSettings) {
        self.store = store
        self.settings = settings
    }

    func start() {
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 30, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.check() }
        }
        check()
    }

    func stop() {
        timer?.invalidate()
        timer = nil
    }

    func check(now: Date = Date()) {
        guard settings.weeklyEchoEnabled else { return }
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "ko_KR")
        let parts = calendar.dateComponents([.weekday, .hour, .minute], from: now)
        guard parts.weekday == 1, parts.hour == 21, (parts.minute ?? 0) < 2 else { return }

        let lastRun = UserDefaults.standard.object(forKey: lastRunKey) as? Date
        if let lastRun, calendar.isDate(lastRun, inSameDayAs: now) { return }
        guard let weekStart = calendar.dateInterval(of: .weekOfYear, for: now)?.start,
              lastRun == nil || lastRun! < weekStart else { return }
        guard let summary = Self.summary(notes: store.notes, now: now) else { return }

        UserDefaults.standard.set(now, forKey: lastRunKey)
        onCompose?(summary)
    }

    static func summary(notes: [Note], now: Date = Date()) -> String? {
        let weekAgo = now.addingTimeInterval(-7 * 24 * 60 * 60)
        let recent = notes.filter { $0.createdAt >= weekAgo && $0.isWeekly != true }
        guard !recent.isEmpty else { return nil }

        var tagCounts: [String: Int] = [:]
        for note in recent {
            for tag in note.tags {
                tagCounts[tag, default: 0] += 1
            }
        }
        let topTags = tagCounts
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(3)
            .map { "#\($0.key) \($0.value)" }

        let sent = recent.filter { $0.state == .sent }.count
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "M/d"
        let rangeStart = formatter.string(from: weekAgo)
        let rangeEnd = formatter.string(from: now)

        var lines = [
            L10n.t("🗓 주간 회고 · \(rangeStart)–\(rangeEnd)", "🗓 Weekly recap · \(rangeStart)–\(rangeEnd)"),
            L10n.t("메모 \(recent.count)개 · 전송 \(sent)개", "\(recent.count) notes · \(sent) sent")
        ]
        if !topTags.isEmpty {
            lines.append(topTags.joined(separator: " · "))
        }
        if let word = mostFrequentWord(in: recent) {
            lines.append(L10n.t("가장 많이 쓴 단어: \(word)", "Most used word: \(word)"))
        }

        let text = lines.joined(separator: "\n")
        return String(text.prefix(200))
    }

    private static func mostFrequentWord(in notes: [Note]) -> String? {
        var counts: [String: Int] = [:]
        let separators = CharacterSet.whitespacesAndNewlines
            .union(CharacterSet(charactersIn: ",.;:!?()[]{}<>\"'/\\|#"))
        for note in notes where note.isVault != true && note.isWeekly != true {
            for token in note.body.components(separatedBy: separators) {
                let word = token.trimmingCharacters(in: .whitespacesAndNewlines)
                guard word.count >= 2, Int(word) == nil else { continue }
                counts[word, default: 0] += 1
            }
        }
        return counts
            .filter { $0.value >= 3 }
            .sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .first?.key
    }
}
