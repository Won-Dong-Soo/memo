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

        try? FileManager.default.removeItem(at: directory)

        if failures == 0 {
            print("SELFTEST OK")
            return 0
        }
        print("SELFTEST FAILED: \(failures)")
        return 1
    }
}
