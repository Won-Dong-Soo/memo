import Foundation
import Combine

enum WeeklyEchoKeys {
    static let enabledAt = "weeklyEchoEnabledAt"
    static let lastRun = "weeklyEchoLastRun"
}

/// ⑫ 위클리 에코: 일요일 21시에 지난 7일 메모를 태그·개수·빈도 단어로 요약합니다.
@MainActor
final class WeeklyEcho {
    private let store: OutboxStore
    private let settings: AppSettings
    private var timer: Timer?
    private let lastRunKey = WeeklyEchoKeys.lastRun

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

        guard let scheduled = Self.lastScheduledDate(before: now, calendar: calendar) else { return }
        let lastRun = UserDefaults.standard.object(forKey: lastRunKey) as? Date
        if let lastRun, lastRun >= scheduled { return }

        // 기능을 켠 시점이 가장 최근 예약 시각보다 늦으면 그 예약은 아직 해당되지 않습니다.
        if lastRun == nil,
           let enabledAt = UserDefaults.standard.object(forKey: WeeklyEchoKeys.enabledAt) as? Date,
           enabledAt > scheduled {
            return
        }

        // 일요일 21:00 이전에는 지난주분을 앞당겨 보내지 않고, 곧 도래할 실행을 기다립니다.
        if calendar.component(.weekday, from: now) == 1,
           calendar.component(.hour, from: now) < 21 {
            return
        }

        // 예약 시각(일요일 21:00)에 앱이 잠들어 있거나 종료되어 있었어도
        // 다음 체크에서 밀린 회고를 한 번 보냅니다.
        UserDefaults.standard.set(now, forKey: lastRunKey)
        guard let summary = Self.summary(notes: store.notes, now: now) else { return }
        onCompose?(summary)
    }

    /// `now` 이전(또는 같은 시각)의 가장 최근 일요일 21:00을 돌려줍니다.
    static func lastScheduledDate(before now: Date, calendar: Calendar) -> Date? {
        let weekday = calendar.component(.weekday, from: now) // 1 = Sunday
        let daysBack = (weekday - 1 + 7) % 7
        guard let sunday = calendar.date(byAdding: .day, value: -daysBack, to: now),
              var scheduled = calendar.date(bySettingHour: 21, minute: 0, second: 0, of: sunday) else {
            return nil
        }
        if scheduled > now {
            guard let previous = calendar.date(byAdding: .day, value: -7, to: scheduled) else { return nil }
            scheduled = previous
        }
        return scheduled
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
