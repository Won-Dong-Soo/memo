import Foundation

@MainActor
enum SelfTest {
    static func run() -> Int32 {
        var failures = 0

        func check(_ name: String, _ condition: Bool, _ detail: String = "") {
            if condition {
                print("PASS  \(name)")
            } else {
                failures += 1
                print("FAIL  \(name) \(detail)")
            }
        }

        let tags = TagParser.tags(in: "회의 메모 #아이디어 #회의, 그리고 #아이디어")
        check("tag parsing/dedup", tags == ["아이디어", "회의"], "\(tags)")

        let longBody = String(repeating: "가", count: 400)
        var longNote = Note(body: longBody)
        longNote.tags = ["테스트"]
        let formatted = MessageFormatter.format(
            note: longNote,
            linkBase: "https://example.com/n",
            frontApp: "Xcode"
        )
        check("formatter stays under 200", formatted.text.count <= 200, "\(formatted.text.count)")
        check("formatter flags truncation", formatted.truncated)
        check("formatter keeps full text", formatted.overflow == longBody)
        check(
            "formatter link",
            formatted.linkURL == "https://example.com/n/\(longNote.id.uuidString)",
            formatted.linkURL
        )

        let shortNote = Note(body: "짧은 메모")
        let shortFormatted = MessageFormatter.format(
            note: shortNote,
            linkBase: "https://example.com/n/",
            frontApp: nil
        )
        check("short body untouched", !shortFormatted.truncated && shortFormatted.text.contains("짧은 메모"))
        check(
            "trailing slash normalized",
            shortFormatted.linkURL == "https://example.com/n/\(shortNote.id.uuidString)",
            shortFormatted.linkURL
        )

        let directory = FileManager.default.temporaryDirectory
            .appendingPathComponent("memotokakao-selftest-\(UUID().uuidString)")
        let store = OutboxStore(directory: directory)
        let created = store.enqueue(body: "긴 메모 #회의 " + longBody, frontApp: "Xcode")
        check("enqueue persists one note", store.notes.count == 1)
        check("enqueue extracts tag", created.tags == ["회의"], "\(created.tags)")
        check("enqueue keeps source app", created.sourceApp == "Xcode")

        store.markSending(id: created.id)
        check("state -> sending", store.note(id: created.id)?.state == .sending)
        check("attempt counted", store.note(id: created.id)?.attempts == 1)

        store.markSent(id: created.id, externalID: "msg-1", tier: "api")
        check("state -> sent", store.note(id: created.id)?.state == .sent)

        let reloaded = OutboxStore(directory: directory)
        check(
            "outbox survives reload",
            reloaded.note(id: created.id)?.state == .sent,
            String(describing: reloaded.note(id: created.id)?.state)
        )

        let second = store.enqueue(body: "크래시 복구 테스트")
        store.markSending(id: second.id)
        let recovered = OutboxStore(directory: directory)
        check("stuck sending recovers to queued", recovered.note(id: second.id)?.state == .queued)

        recovered.archiveOverflow("상세 본문", for: created.id)
        check("overflow archive round-trip", recovered.archiveText(for: created.id) == "상세 본문")

        check("idempotency key stable", created.idempotencyKey == created.idempotencyKey)
        check("idempotency key unique", created.idempotencyKey != second.idempotencyKey)
        check("pending excludes sent", recovered.pending.count == 1, "\(recovered.pending.count)")

        // ⑩ 슬래시 커맨드 라우터
        let routed = ActionRouter.route("/link https://example.com/x\n할 일 메모\n/todo 장보기")
        check("router moves link out", routed.linkOverride == "https://example.com/x", routed.linkOverride ?? "nil")
        check("router strips commands", routed.body == "할 일 메모", routed.body)
        check("router records todo", routed.actions.first?.kind == "todo")

        let todoOnly = ActionRouter.route("/todo 장보기")
        let todoOnlyBody = todoOnly.messageBody(original: "/todo 장보기")
        check("command-only body excludes slash command", !todoOnlyBody.contains("/todo"), todoOnlyBody)
        check("command-only body keeps action text", todoOnlyBody.contains("장보기"), todoOnlyBody)

        let linkOnly = ActionRouter.route("/link https://example.com/x")
        check(
            "link-only body is the link",
            linkOnly.messageBody(original: "/link https://example.com/x") == "https://example.com/x"
        )

        // ⑪ 프라이버시 볼트 태그
        check("vault tag detected", VaultTag.isVault(body: "민감 #private"))
        check("normal tag not vault", !VaultTag.isVault(body: "회의 #회의"))

        // ⑫ 위클리 요약
        var weeklyOne = Note(body: "마찰 마찰 마찰 #아이디어")
        weeklyOne.tags = ["아이디어"]
        weeklyOne.state = .sent
        var weeklyTwo = Note(body: "마찰 #할일")
        weeklyTwo.tags = ["할일"]
        weeklyTwo.state = .sent
        let weeklySummary = WeeklyEcho.summary(notes: [weeklyOne, weeklyTwo], now: Date())
        check("weekly summary generated", weeklySummary != nil)
        check("weekly summary counts notes", weeklySummary?.contains("#아이디어 1") == true, weeklySummary ?? "nil")

        var scheduleCalendar = Calendar(identifier: .gregorian)
        scheduleCalendar.locale = Locale(identifier: "ko_KR")
        let scheduleBase = scheduleCalendar.date(
            from: DateComponents(year: 2026, month: 12, day: 6, hour: 20, minute: 0)
        )!
        let scheduleWeekday = scheduleCalendar.component(.weekday, from: scheduleBase)
        let daysToSunday = (1 - scheduleWeekday + 7) % 7
        let sunday20 = scheduleCalendar.date(byAdding: .day, value: daysToSunday, to: scheduleBase)!
        let sunday21 = scheduleCalendar.date(bySettingHour: 21, minute: 0, second: 0, of: sunday20)!
        let previousSunday21 = scheduleCalendar.date(byAdding: .day, value: -7, to: sunday21)!
        check(
            "weekly schedule before 21:00 is previous Sunday",
            WeeklyEcho.lastScheduledDate(before: sunday20, calendar: scheduleCalendar) == previousSunday21
        )
        let sunday22 = scheduleCalendar.date(bySettingHour: 22, minute: 0, second: 0, of: sunday20)!
        check(
            "weekly schedule after 21:00 is today",
            WeeklyEcho.lastScheduledDate(before: sunday22, calendar: scheduleCalendar) == sunday21
        )

        // ⑬ 캡처 리듬
        var rhythmCalendar = Calendar(identifier: .gregorian)
        rhythmCalendar.timeZone = TimeZone(secondsFromGMT: 0)!
        let rhythmNow = rhythmCalendar.date(
            from: DateComponents(year: 2026, month: 12, day: 6, hour: 12)
        )!
        let rhythmYesterday = rhythmCalendar.date(byAdding: .day, value: -1, to: rhythmNow)!
        let rhythmTwoDaysAgo = rhythmCalendar.date(byAdding: .day, value: -2, to: rhythmNow)!
        var rhythmTodayNote = Note(body: "오늘 캡처")
        rhythmTodayNote.createdAt = rhythmNow
        var rhythmYesterdayNote = Note(body: "어제 캡처")
        rhythmYesterdayNote.createdAt = rhythmYesterday
        var rhythmTwoDaysAgoNote = Note(body: "그제 캡처")
        rhythmTwoDaysAgoNote.createdAt = rhythmTwoDaysAgo
        check(
            "rhythm counts today's captures",
            CaptureRhythm.todayCount(
                notes: [rhythmTodayNote, rhythmYesterdayNote],
                now: rhythmNow,
                calendar: rhythmCalendar
            ) == 1
        )
        check(
            "rhythm streak includes consecutive days",
            CaptureRhythm.streak(
                notes: [rhythmTodayNote, rhythmYesterdayNote, rhythmTwoDaysAgoNote],
                now: rhythmNow,
                calendar: rhythmCalendar
            ) == 3
        )
        check(
            "rhythm keeps yesterday's streak",
            CaptureRhythm.streak(
                notes: [rhythmYesterdayNote, rhythmTwoDaysAgoNote],
                now: rhythmNow,
                calendar: rhythmCalendar
            ) == 2
        )
        var rhythmWeeklyNote = Note(body: "위클리")
        rhythmWeeklyNote.createdAt = rhythmNow
        rhythmWeeklyNote.isWeekly = true
        check(
            "rhythm excludes weekly echoes",
            CaptureRhythm.todayCount(
                notes: [rhythmWeeklyNote],
                now: rhythmNow,
                calendar: rhythmCalendar
            ) == 0
        )

        // 링크 오버라이드 + 볼트 마스킹
        var overrideNote = Note(body: "메모")
        overrideNote.linkOverride = "https://example.com/x"
        let overrideFormatted = MessageFormatter.format(
            note: overrideNote,
            linkBase: "https://example.com/n",
            frontApp: nil
        )
        check("link override wins", overrideFormatted.linkURL == "https://example.com/x", overrideFormatted.linkURL)

        var vaultNote = Note(body: "원문")
        vaultNote.isVault = true
        let vaultFormatted = MessageFormatter.format(
            note: vaultNote,
            linkBase: "https://example.com/n",
            frontApp: nil
        )
        check(
            "vault body masked",
            vaultFormatted.text.contains("🔒") && !vaultFormatted.text.contains("원문"),
            vaultFormatted.text
        )

        // ⑤ 로컬 미러 검색
        let searchDirectory = FileManager.default.temporaryDirectory
            .appendingPathComponent("memotokakao-search-\(UUID().uuidString)")
        let searchable = OutboxStore(directory: searchDirectory)
        searchable.enqueue(body: "검색 가능한 메모 #태그", frontApp: "Xcode")
        check("mirror search finds body", searchable.search("검색").count == 1)
        check("mirror search finds tag", searchable.search("태그").count == 1)
        check("mirror search misses", searchable.search("없는단어").isEmpty)
        try? FileManager.default.removeItem(at: searchDirectory)

        try? FileManager.default.removeItem(at: directory)

        if failures == 0 {
            print("SELFTEST OK")
            return 0
        }
        print("SELFTEST FAILED: \(failures)")
        return 1
    }
}
