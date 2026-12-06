import Foundation
import AppKit
import Combine
import UserNotifications

@MainActor
final class DeliveryPipeline: ObservableObject {
    @Published private(set) var lastStatus = L10n.t("대기 중", "Idle")

    private let store: OutboxStore
    private let auth: KakaoAuth
    private let settings: AppSettings
    private var retryTimer: Timer?
    private var inFlight: Set<UUID> = []

    /// ⑧ 지수 백오프: 2s, 8s, 30s, 2m, 10m
    private let backoff: [TimeInterval] = [2, 8, 30, 120, 600]
    private let maxAttempts = 5

    init(store: OutboxStore, auth: KakaoAuth, settings: AppSettings) {
        self.store = store
        self.auth = auth
        self.settings = settings
    }

    func start() {
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(withTimeInterval: 10, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.retryDue() }
        }
    }

    func stop() {
        retryTimer?.invalidate()
        retryTimer = nil
    }

    func retryDue() {
        let now = Date()
        for note in store.pending where note.attempts < maxAttempts {
            if let next = note.nextAttemptAt, next > now { continue }
            Task { await deliver(noteID: note.id) }
        }
    }

    func deliver(noteID: UUID) async {
        guard !inFlight.contains(noteID),
              let existing = store.note(id: noteID),
              existing.state != .sent else { return }

        inFlight.insert(noteID)
        defer { inFlight.remove(noteID) }

        store.markSending(id: noteID)
        guard let current = store.note(id: noteID) else { return }

        let formatted = MessageFormatter.format(
            note: current,
            linkBase: settings.linkBase,
            frontApp: current.sourceApp
        )
        if !current.isVaultNote {
            // ④ 전문 아카이브 — 잘렸든 아니든 로컬에 남겨 노트 링크에서 복원할 수 있게 합니다.
            store.archiveFullBody(current.body, for: noteID)
        }

        guard settings.isConfigured, auth.isLoggedIn else {
            fallbackToClipboard(noteID: noteID, text: formatted.text, reason: "카카오 로그인 전")
            return
        }

        do {
            let token = try await auth.refreshIfNeeded(settings: settings)
            let receipt = try await KakaoDelivery.send(formatted: formatted, accessToken: token)
            store.markSent(id: noteID, externalID: receipt.externalID, tier: receipt.tier)
            lastStatus = L10n.t(
                "전송 완료 · \(MessageFormatter.timeFormatter.string(from: Date()))",
                "Sent · \(MessageFormatter.timeFormatter.string(from: Date()))"
            )
        } catch {
            if let sendError = error as? KakaoSendError, case .unauthorized = sendError {
                auth.logout()
                store.markManual(id: noteID, reason: L10n.t("인증 만료 — 다시 로그인하세요.", "Session expired — sign in again."))
                lastStatus = L10n.t("인증 만료 · 다시 로그인", "Session expired · sign in again")
                return
            }

            // ③ 전달 사다리: Tier 0 실패 → (옵트인) Tier 1 AX 자동 입력 → 재시도 → Tier 3 클립보드+알림.
            if settings.kakaoAutomationEnabled, KakaoAXDelivery.send(text: formatted.text) {
                store.markSent(id: noteID, externalID: nil, tier: "ax")
                lastStatus = L10n.t(
                    "전송 완료 (자동 입력) · \(MessageFormatter.timeFormatter.string(from: Date()))",
                    "Sent (auto-fill) · \(MessageFormatter.timeFormatter.string(from: Date()))"
                )
                return
            }

            if current.attempts >= maxAttempts {
                fallbackToClipboard(
                    noteID: noteID,
                    text: formatted.text,
                    reason: "전송 실패 — \(error.localizedDescription)"
                )
                return
            }

            let index = min(max(current.attempts - 1, 0), backoff.count - 1)
            store.markFailed(
                id: noteID,
                error: error.localizedDescription,
                nextAttempt: Date().addingTimeInterval(backoff[index])
            )
            lastStatus = L10n.t(
                "전송 실패 · \(Int(backoff[index]))초 후 재시도",
                "Send failed · retrying in \(Int(backoff[index]))s"
            )
        }
    }

    func retryAll() {
        for note in store.notes where note.state == .failed || note.state == .manual {
            store.requeue(id: note.id)
        }
        retryDue()
    }

    private func fallbackToClipboard(noteID: UUID, text: String, reason: String) {
        copyToClipboard(text)
        store.markManual(
            id: noteID,
            reason: L10n.t("\(reason) — 클립보드에 복사했습니다.", "\(reason) — copied to the clipboard.")
        )
        lastStatus = L10n.t("클립보드 복사됨", "Copied to clipboard")
        Notifier.post(
            title: L10n.t("메모를 클립보드에 넣었습니다", "Memo copied to the clipboard"),
            body: L10n.t("카카오톡 '나와의 채팅'에서 ⌘V로 붙여넣으세요.", "Paste it into KakaoTalk's 'My Chat' with ⌘V.")
        )
    }

    private func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}

/// ③ 전달 사다리의 최후 단계(Tier 3): 클립보드 + 알림.
enum Notifier {
    static func post(title: String, body: String) {
        let center = UNUserNotificationCenter.current()
        center.requestAuthorization(options: [.alert, .sound]) { granted, _ in
            guard granted else { return }
            let content = UNMutableNotificationContent()
            content.title = title
            content.body = body
            content.sound = .default
            let request = UNNotificationRequest(
                identifier: UUID().uuidString,
                content: content,
                trigger: nil
            )
            center.add(request)
        }
    }
}
