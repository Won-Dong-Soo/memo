import Foundation
import AppKit
import Combine

@MainActor
final class DeliveryPipeline: ObservableObject {
    @Published private(set) var lastStatus = "대기 중"

    private let store: OutboxStore
    private let auth: KakaoAuth
    private let settings: AppSettings
    private var retryTimer: Timer?
    private var inFlight: Set<UUID> = []

    init(store: OutboxStore, auth: KakaoAuth, settings: AppSettings) {
        self.store = store
        self.auth = auth
        self.settings = settings
    }

    func start() {
        retryTimer?.invalidate()
        retryTimer = Timer.scheduledTimer(withTimeInterval: 45, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.retryDue() }
        }
    }

    func stop() {
        retryTimer?.invalidate()
        retryTimer = nil
    }

    func retryDue() {
        let now = Date()
        for note in store.pending where note.attempts < 5 {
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
        if formatted.truncated, let overflow = formatted.overflow {
            store.archiveOverflow(overflow, for: noteID)
        }

        guard settings.isConfigured, auth.isLoggedIn else {
            copyToClipboard(formatted.text)
            store.markManual(id: noteID, reason: "카카오 로그인 전 — 클립보드에 복사했습니다.")
            lastStatus = "로그인 전 · 클립보드 복사됨"
            return
        }

        do {
            let token = try await auth.refreshIfNeeded(settings: settings)
            let receipt = try await KakaoDelivery.send(formatted: formatted, accessToken: token)
            store.markSent(id: noteID, externalID: receipt.externalID, tier: receipt.tier)
            lastStatus = "전송 완료 · \(MessageFormatter.timeFormatter.string(from: Date()))"
        } catch {
            if let sendError = error as? KakaoSendError, case .unauthorized = sendError {
                auth.logout()
                store.markManual(id: noteID, reason: "인증 만료 — 다시 로그인하세요.")
                lastStatus = "인증 만료 · 다시 로그인"
                return
            }

            let retryDelay = min(600.0, 5.0 * Double(1 << min(current.attempts, 6)))
            store.markFailed(
                id: noteID,
                error: error.localizedDescription,
                nextAttempt: Date().addingTimeInterval(retryDelay)
            )

            if current.attempts >= 2 {
                copyToClipboard(formatted.text)
                store.markManual(
                    id: noteID,
                    reason: "전송 실패 — 클립보드에 복사했습니다. \(error.localizedDescription)"
                )
                lastStatus = "전송 실패 · 클립보드 복사됨"
            } else {
                lastStatus = "전송 실패 · 자동 재시도"
            }
        }
    }

    func retryAll() {
        for note in store.notes where note.state == .failed || note.state == .manual {
            store.requeue(id: note.id)
        }
        retryDue()
    }

    private func copyToClipboard(_ text: String) {
        let pasteboard = NSPasteboard.general
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
    }
}
