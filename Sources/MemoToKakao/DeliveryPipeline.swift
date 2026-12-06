import Foundation
import AppKit
import Combine
import UserNotifications

/// Tier 3 클립보드 폴백: 사용자가 붙여넣을 시간을 준 뒤 원래 클립보드로 되돌립니다.
enum ClipboardRestore {
    static let restoreDelay: TimeInterval = 20

    static func copyTemporarily(_ text: String) {
        let pasteboard = NSPasteboard.general
        let saved = pasteboard.pasteboardItems
        pasteboard.clearContents()
        pasteboard.setString(text, forType: .string)
        let ourChange = pasteboard.changeCount

        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(restoreDelay * 1_000_000_000))
            // 사용자가 그사이 다른 것을 복사했다면 건드리지 않습니다.
            guard pasteboard.changeCount == ourChange,
                  pasteboard.string(forType: .string) == text else { return }
            pasteboard.clearContents()
            if let saved, !saved.isEmpty {
                pasteboard.writeObjects(saved)
            }
        }
    }
}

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
              existing.state != .sent,
              existing.state != .uncertain else { return }

        inFlight.insert(noteID)
        defer { inFlight.remove(noteID) }

        // 같은 본문이 방금 전송됐다면 중복 말풍선을 만들지 않습니다.
        if store.isRecentlySent(body: existing.body, excluding: noteID) {
            store.markManual(
                id: noteID,
                reason: L10n.t(
                    "중복 방지 — 같은 내용이 방금 전송되어 다시 보내지 않았습니다.",
                    "Duplicate skipped — the same note was just sent."
                )
            )
            lastStatus = L10n.t("중복 건너뜀", "Duplicate skipped")
            return
        }

        // 볼트 메모는 카톡에 흔적도 남기지 않을 수 있습니다.
        if existing.isVaultNote, settings.vaultSilentSend {
            store.markManual(
                id: noteID,
                reason: L10n.t("볼트에만 저장됨 — 카톡으로 보내지 않았습니다.", "Saved only to the vault — not sent to Kakao.")
            )
            lastStatus = L10n.t("볼트에만 저장됨", "Saved to the vault only")
            return
        }

        // 설정/로그인 전 캡처는 버리지 않고 큐에 그대로 둡니다. 로그인하면 자동으로 다시 흐릅니다.
        guard settings.isConfigured else {
            store.update(id: noteID) {
                $0.state = .queued
                $0.nextAttemptAt = nil
                $0.lastError = nil
            }
            lastStatus = L10n.t("REST API 키 필요 · 대기 \(store.pending.count)건", "REST API key needed · \(store.pending.count) pending")
            return
        }
        guard auth.isLoggedIn else {
            store.update(id: noteID) {
                $0.state = .queued
                $0.nextAttemptAt = nil
                $0.lastError = nil
            }
            lastStatus = L10n.t("카카오 로그인 필요 · 대기 \(store.pending.count)건", "Kakao sign-in needed · \(store.pending.count) pending")
            return
        }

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

        do {
            let receipt = try await sendWithAuthRetry(formatted: formatted)
            store.markSent(id: noteID, externalID: receipt.externalID, tier: receipt.tier)
            lastStatus = L10n.t(
                "전송 완료 · \(MessageFormatter.timeFormatter.string(from: Date()))",
                "Sent · \(MessageFormatter.timeFormatter.string(from: Date()))"
            )
        } catch {
            if let sendError = error as? KakaoSendError, case .unauthorized = sendError {
                // 재로그인 전까지는 노트를 버리지 않고 큐에 남겨 둡니다.
                auth.logout()
                store.requeue(id: noteID)
                store.update(id: noteID) {
                    $0.lastError = L10n.t("세션 만료 — 다시 로그인하면 자동으로 전송됩니다.", "Session expired — this will send after you sign in again.")
                    $0.state = .queued
                }
                lastStatus = L10n.t("세션 만료 · 다시 로그인", "Session expired · sign in again")
                return
            }

            // ③ 전달 사다리: Tier 0 실패 → (옵트인) Tier 1 AX 자동 입력 → 재시도 → Tier 3 클립보드+알림.
            if settings.kakaoAutomationEnabled, await KakaoAXDelivery.send(text: formatted.text) {
                store.markSent(id: noteID, externalID: nil, tier: "ax")
                lastStatus = L10n.t(
                    "전송 완료 (자동 입력) · \(MessageFormatter.timeFormatter.string(from: Date()))",
                    "Sent (auto-fill) · \(MessageFormatter.timeFormatter.string(from: Date()))"
                )
                return
            }

            // 응답이 유실됐을 수 있는 실패는 중복 전송을 막기 위해 자동 재시도하지 않습니다.
            if isAmbiguousFailure(error) {
                store.markUncertain(
                    id: noteID,
                    reason: L10n.t(
                        "응답을 받지 못했습니다. 카카오톡을 확인한 뒤 '대기열 재전송'을 눌러 주세요.",
                        "No response. Check KakaoTalk, then press 'Retry queue' if it is missing."
                    )
                )
                lastStatus = L10n.t("전송 확인 필요", "Needs confirmation")
                return
            }

            let attempts = store.note(id: noteID)?.attempts ?? maxAttempts
            if attempts >= maxAttempts {
                fallbackToClipboard(
                    noteID: noteID,
                    text: formatted.text,
                    reason: "전송 실패 — \(error.localizedDescription)"
                )
                return
            }

            let index = min(max(attempts - 1, 0), backoff.count - 1)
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

    /// 401이면 토큰을 강제로 한 번 갱신해 같은 메시지를 다시 보냅니다.
    private func sendWithAuthRetry(formatted: FormattedMessage) async throws -> DeliveryReceipt {
        let token = try await auth.refreshIfNeeded(settings: settings)
        do {
            return try await KakaoDelivery.send(formatted: formatted, accessToken: token)
        } catch let error as KakaoSendError {
            guard case .unauthorized = error else { throw error }
            let refreshed = try await auth.refresh(settings: settings)
            return try await KakaoDelivery.send(formatted: formatted, accessToken: refreshed)
        }
    }

    private func isAmbiguousFailure(_ error: Error) -> Bool {
        if let urlError = error as? URLError {
            return urlError.code == .timedOut || urlError.code == .networkConnectionLost
        }
        let nsError = error as NSError
        guard nsError.domain == NSURLErrorDomain else { return false }
        return nsError.code == NSURLErrorTimedOut || nsError.code == NSURLErrorNetworkConnectionLost
    }

    func retryAll() {
        for note in store.notes where note.needsAttention {
            store.requeue(id: note.id)
        }
        retryDue()
    }

    private func fallbackToClipboard(noteID: UUID, text: String, reason: String) {
        ClipboardRestore.copyTemporarily(text)
        store.markManual(
            id: noteID,
            reason: L10n.t(
                "\(reason) — 클립보드에 복사했습니다. \(Int(ClipboardRestore.restoreDelay))초 뒤 원래 클립보드로 돌아갑니다.",
                "\(reason) — copied to the clipboard. It will restore in \(Int(ClipboardRestore.restoreDelay))s."
            )
        )
        lastStatus = L10n.t("클립보드 복사됨", "Copied to clipboard")
        Notifier.post(
            title: L10n.t("메모를 클립보드에 넣었습니다", "Memo copied to the clipboard"),
            body: L10n.t("카카오톡 '나와의 채팅'에서 ⌘V로 붙여넣으세요.", "Paste it into KakaoTalk's 'My Chat' with ⌘V.")
        )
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
