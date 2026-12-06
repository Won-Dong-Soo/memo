import SwiftUI
import AppKit

struct SettingsView: View {
    @ObservedObject var settings: AppSettings
    @ObservedObject var auth: KakaoAuth
    @ObservedObject var store: OutboxStore

    let onLogin: () -> Void
    let onReconsent: () -> Void
    let onLogout: () -> Void
    let onTestSend: () -> Void
    let onRetryAll: () -> Void

    @State private var apiKeyDraft = ""
    @State private var clientSecretDraft = ""
    @State private var searchQuery = ""
    @State private var vaultMessage: String?

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                header
                languageCard
                kakaoCard
                messageCard
                captureCard
                outboxCard
                searchCard
                vaultCard
                actionsCard

                Text("MemoToKakao · Liquid Glass · macOS 27")
                    .font(.system(size: 10))
                    .foregroundStyle(.tertiary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 4)
            }
            .padding(20)
            .padding(.top, 30)
        }
        .background(backdrop)
        .overlay(alignment: .topTrailing) {
            // 창 우상단에 떠 있는 글래스 상태 컨트롤 (헤더 카드의 유리 위가 아닌 배경 위에 놓아 유리가 보이게 합니다).
            StatusPill(isLoggedIn: auth.isLoggedIn)
                .padding(.top, 12)
                .padding(.trailing, 18)
        }
        .frame(minWidth: 600, minHeight: 640)
        .onAppear {
            apiKeyDraft = settings.restAPIKey
            clientSecretDraft = settings.clientSecret
        }
    }

    // MARK: - Header

    private var header: some View {
        HStack(spacing: 14) {
            ZStack {
                RoundedRectangle(cornerRadius: 18, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [Color.accentColor, Color.accentColor.opacity(0.68)],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 58, height: 58)
                    .shadow(color: Color.accentColor.opacity(0.35), radius: 12, y: 6)
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 24, weight: .semibold))
                    .foregroundStyle(.white)
            }

            VStack(alignment: .leading, spacing: 3) {
                Text("MemoToKakao")
                    .font(.system(size: 22, weight: .bold))
                Text(L10n.t("생각이 사라지기 전에, 카카오톡으로.", "Capture thoughts before they vanish."))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }

            Spacer()
        }
        .padding(16)
        .memoGlassCard(cornerRadius: 24)
    }

    // MARK: - Cards

    private var languageCard: some View {
        SettingsCard(icon: "globe", title: L10n.t("언어", "Language")) {
            HStack {
                Text(L10n.t("표시 언어", "Display language"))
                    .font(.callout)
                Spacer()
                Picker("", selection: $settings.language) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.label).tag(language)
                    }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .frame(width: 240)
            }
            Text(L10n.t("시스템은 macOS 언어 설정을 따릅니다.", "System follows your macOS language."))
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    private var kakaoCard: some View {
        SettingsCard(icon: "message.fill", title: L10n.t("카카오 연동", "Kakao connection")) {
            Text(L10n.t(
                "카카오 디벨로퍼스 > 내 애플리케이션 > 앱 키 > REST API 키",
                "Kakao Developers > My Application > App keys > REST API key"
            ))
            .font(.caption)
            .foregroundStyle(.secondary)

            HStack {
                SecureField(L10n.t("REST API 키", "REST API key"), text: $apiKeyDraft)
                    .textFieldStyle(.roundedBorder)
                Button(L10n.t("붙여넣기", "Paste")) {
                    apiKeyDraft = (NSPasteboard.general.string(forType: .string) ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                .memoGlassButton()
                Button(L10n.t("저장", "Save")) {
                    settings.setRestAPIKey(apiKeyDraft)
                }
                .memoGlassButton(prominent: true)
            }

            HStack {
                SecureField(L10n.t("클라이언트 시크릿 (사용 중일 때만)", "Client secret (only if enabled)"), text: $clientSecretDraft)
                    .textFieldStyle(.roundedBorder)
                Button(L10n.t("붙여넣기", "Paste")) {
                    clientSecretDraft = (NSPasteboard.general.string(forType: .string) ?? "")
                        .trimmingCharacters(in: .whitespacesAndNewlines)
                }
                .memoGlassButton()
                Button(L10n.t("저장", "Save")) {
                    settings.setClientSecret(clientSecretDraft)
                }
                .memoGlassButton(prominent: true)
            }

            HStack(spacing: 8) {
                Circle()
                    .fill(auth.isLoggedIn ? Color.green : Color.orange)
                    .frame(width: 8, height: 8)
                Text(auth.isLoggedIn ? L10n.t("카카오 로그인됨", "Signed in with Kakao") : L10n.t("카카오 로그인 필요", "Kakao sign-in required"))
                    .font(.callout)
                Spacer()
                if auth.isLoggedIn {
                    Button(L10n.t("로그아웃", "Sign out"), action: onLogout)
                        .memoGlassButton()
                } else {
                    Button(L10n.t("카카오 로그인", "Sign in with Kakao"), action: onLogin)
                        .memoGlassButton(prominent: true)
                }
            }

            HStack(spacing: 8) {
                Button(L10n.t("메시지 전송 권한 다시 받기", "Re-request message permission"), action: onReconsent)
                    .memoGlassButton()
                    .controlSize(.small)
                Text(L10n.t(
                    "전송이 -402로 실패하면 동의항목을 켜고 이 버튼을 누르세요.",
                    "If sending fails with -402, enable the consent item and press this button."
                ))
                .font(.caption)
                .foregroundStyle(.secondary)
            }

            if let error = auth.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
                    .textSelection(.enabled)
            }

            Text(L10n.t(
                "카카오 콘솔의 [앱] > [플랫폼 키] > REST API 키에 아래 리다이렉트 URI를 그대로 등록하고, [카카오 로그인] > [동의항목]에서 '카카오톡 메시지 전송(talk_message)'을 사용으로 켜세요. 클라이언트 시크릿을 켠 경우에만 위 칸에 입력합니다.",
                "Register the redirect URI below under [App] > [Platform keys] > REST API key, then enable 'Talk message (talk_message)' under [Kakao Login] > [Consent items]. Enter the client secret only if it is enabled."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var messageCard: some View {
        SettingsCard(icon: "textformat", title: L10n.t("메시지 규칙", "Message rules")) {
            HStack {
                Text("Redirect URI")
                    .frame(width: 110, alignment: .leading)
                TextField("http://127.0.0.1:8765/oauth", text: $settings.redirectURI)
                    .textFieldStyle(.roundedBorder)
            }
            HStack {
                Text(L10n.t("노트 링크", "Note link"))
                    .frame(width: 110, alignment: .leading)
                TextField("https://example.com/n", text: $settings.linkBase)
                    .textFieldStyle(.roundedBorder)
            }
            Text(L10n.t(
                "200자를 넘는 메모는 잘라 보내고 전문은 로컬 아카이브에 저장합니다. 링크는 노트 상세 주소로 쓰입니다.",
                "Notes over 200 characters are trimmed for Kakao; the full text stays in the local archive. The link is used as the note's detail URL."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var captureCard: some View {
        SettingsCard(icon: "bolt", title: L10n.t("캡처 동작", "Capture behavior")) {
            Toggle(L10n.t("커서 근처에 패널 표시 (접근성 권한 필요)", "Show panel near the caret (Accessibility permission)"), isOn: $settings.caretAnchoringEnabled)
            Toggle(L10n.t("컨텍스트 스니퍼 — 전면 앱·창 제목 기록", "Context sniffer — record frontmost app and window title"), isOn: $settings.contextSnifferEnabled)
            Toggle(L10n.t("위클리 에코 — 일요일 21시 요약 전송", "Weekly echo — send a recap Sundays at 21:00"), isOn: $settings.weeklyEchoEnabled)
            Toggle(L10n.t("메뉴바에 캡처 리듬 표시 — 오늘 캡처 수·연속 사용일", "Show capture rhythm in menu bar — today's captures · streak"), isOn: $settings.captureRhythmEnabled)
            Text(L10n.t("게임화 없이 숫자만 조용히 표시합니다.", "Numbers only — no gamification."))
                .font(.caption)
                .foregroundStyle(.secondary)
            Toggle(L10n.t("카카오톡 자동 입력 (접근성 권한, 실험적)", "KakaoTalk auto-fill (Accessibility, experimental)"), isOn: $settings.kakaoAutomationEnabled)

            HStack(spacing: 10) {
                Text(L10n.t("언두 게이트 길이", "Undo gate duration"))
                    .font(.callout)
                Spacer()
                Slider(value: $settings.undoGateDuration, in: AppSettings.undoGateRange, step: 0.1)
                    .frame(width: 170)
                Text(String(format: "%.1f", settings.undoGateDuration))
                    .font(.callout.monospacedDigit())
                    .frame(width: 30, alignment: .trailing)
                Text(L10n.t("초", "s"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Text(L10n.t(
                "엔터를 누른 뒤 이 시간 동안 진행 바가 줄어들며, esc 또는 ⌘Z로 취소할 수 있습니다.",
                "After pressing Enter, the bar counts down for this long; press esc or ⌘Z to cancel."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)

            HStack(spacing: 10) {
                Text(L10n.t("메모 체이닝 지연", "Memo chaining delay"))
                    .font(.callout)
                Spacer()
                Slider(value: $settings.chainDelay, in: AppSettings.chainDelayRange, step: 0.1)
                    .frame(width: 170)
                Text(String(format: "%.1f", settings.chainDelay))
                    .font(.callout.monospacedDigit())
                    .frame(width: 30, alignment: .trailing)
                Text(L10n.t("초", "s"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            Text(L10n.t(
                "이 시간 안에 단축키를 다시 누르면 마지막 메모의 태그를 이어 씁니다.",
                "Press the shortcut again within this window to continue the last memo's tags."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)

            Text(L10n.t(
                "#private/#vault 태그는 카톡으로 보내지 않고 로컬 암호화 볼트에 저장합니다. /link <url>, /todo <text>, /cal <text> 슬래시 커맨드를 지원합니다.",
                "Notes tagged #private/#vault stay in the encrypted local vault. Slash commands: /link <url>, /todo <text>, /cal <text>."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
            Text(L10n.t(
                "자동 입력은 카카오톡의 '나와의 채팅' 방이 확인될 때만 AX로 입력하며, 카카오톡을 활성화하지 않습니다. 실패하면 API 재시도 후 클립보드로 폴백합니다.",
                "Auto-fill types into KakaoTalk's 'My Chat' room only when it is confirmed, without activating KakaoTalk. On failure it retries the API, then falls back to the clipboard."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var outboxCard: some View {
        SettingsCard(icon: "tray.full", title: L10n.t("로컬 아웃박스", "Local outbox")) {
            HStack(spacing: 8) {
                Text(L10n.t("대기 \(store.pending.count)건", "\(store.pending.count) pending"))
                    .font(.callout)
                Text(L10n.t("완료 \(store.sentCount)건", "\(store.sentCount) sent"))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Text("🔒 \(store.vaultCount)")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                Spacer()
                Button(L10n.t("지금 재전송", "Retry now"), action: onRetryAll)
                    .memoGlassButton()
                Button(L10n.t("테스트 전송", "Send test"), action: onTestSend)
                    .memoGlassButton(prominent: true)
            }
            if let error = store.lastError {
                Text(error)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
            Text(L10n.t(
                "전송 실패는 2초·8초·30초·2분·10분 간격으로 최대 5회 재시도하고, 이후에는 본문을 클립보드에 넣고 알림을 띄웁니다. 모든 메모는 로컬 아웃박스에 먼저 저장됩니다.",
                "Failed sends retry after 2s, 8s, 30s, 2m, and 10m (up to 5 attempts), then the text goes to the clipboard with a notification. Every note is saved locally first."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
        }
    }

    private var searchCard: some View {
        SettingsCard(icon: "magnifyingglass", title: L10n.t("기록 검색", "Search notes")) {
            TextField(L10n.t("본문·태그·앱으로 검색", "Search body, tags, or app"), text: $searchQuery)
                .textFieldStyle(.roundedBorder)

            if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                let hits = store.search(searchQuery)
                if hits.isEmpty {
                    Text(L10n.t("일치하는 메모가 없습니다.", "No matching notes."))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(Array(hits.prefix(8))) { note in
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(note.body.replacingOccurrences(of: "\n", with: " ").prefix(90)))
                                .font(.caption)
                                .lineLimit(2)
                            Text("\(MessageFormatter.timeFormatter.string(from: note.createdAt)) · \(stateLabel(note.state))\(note.isVaultNote ? " · 🔒" : "")")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                    }
                }
            }

            Text(L10n.t(
                "로컬 미러 검색 · 액션 초안 \(ActionLog.read().count)건",
                "Local mirror search · \(ActionLog.read().count) action drafts"
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var vaultCard: some View {
        SettingsCard(icon: "lock.fill", title: L10n.t("프라이버시 볼트", "Privacy vault")) {
            let vaultNotes = store.notes.filter { $0.isVaultNote }
            if vaultNotes.isEmpty {
                Text(L10n.t("볼트에 저장된 메모가 없습니다.", "No vaulted notes yet."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(vaultNotes.prefix(6))) { note in
                    HStack {
                        Text("\(MessageFormatter.timeFormatter.string(from: note.createdAt)) · \(note.tags.map { "#\($0)" }.joined(separator: " "))")
                            .font(.caption)
                        Spacer()
                        Button(L10n.t("본문 복사", "Copy text")) {
                            copyVaultBody(id: note.id)
                        }
                        .memoGlassButton()
                        .controlSize(.small)
                    }
                }
            }
            if let vaultMessage {
                Text(vaultMessage)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Text(L10n.t(
                "#private/#vault 본문은 AES-GCM으로 암호화되어 이 맥에만 저장됩니다.",
                "#private/#vault bodies are encrypted with AES-GCM and stored only on this Mac."
            ))
            .font(.caption)
            .foregroundStyle(.secondary)
        }
    }

    private var actionsCard: some View {
        SettingsCard(icon: "checklist", title: L10n.t("액션 초안", "Action drafts")) {
            let actions = ActionLog.read()
            if actions.isEmpty {
                Text(L10n.t("라우팅된 액션 초안이 없습니다.", "No routed action drafts."))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                ForEach(Array(actions.prefix(5))) { action in
                    Text("\(action.kind == "todo" ? L10n.t("미리알림", "Reminder") : L10n.t("캘린더", "Calendar")) · \(action.text)")
                        .font(.caption)
                        .lineLimit(1)
                }
            }
        }
    }

    // MARK: - Helpers

    private var backdrop: some View {
        ZStack {
            Color(nsColor: .windowBackgroundColor)
            LinearGradient(
                colors: [Color.white.opacity(0.045), Color.clear, Color.black.opacity(0.07)],
                startPoint: .top,
                endPoint: .bottom
            )
            RadialGradient(
                colors: [Color.accentColor.opacity(0.10), Color.clear],
                center: .topLeading,
                startRadius: 0,
                endRadius: 560
            )
        }
        .ignoresSafeArea()
    }

    private func stateLabel(_ state: NoteState) -> String {
        switch state {
        case .queued: return L10n.t("대기", "Queued")
        case .sending: return L10n.t("전송 중", "Sending")
        case .sent: return L10n.t("완료", "Sent")
        case .failed: return L10n.t("실패", "Failed")
        case .manual: return L10n.t("수동", "Manual")
        }
    }

    private func copyVaultBody(id: UUID) {
        do {
            guard let text = try VaultStore.load(id: id) else {
                vaultMessage = L10n.t("볼트 본문을 찾지 못했습니다.", "Could not find the vaulted text.")
                return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            vaultMessage = L10n.t("볼트 본문을 클립보드에 복사했습니다.", "Copied the vaulted text to the clipboard.")
        } catch {
            vaultMessage = error.localizedDescription
        }
    }
}

/// 설정창 우상단 상태 캡슐. macOS 26+에서는 Liquid Glass, 이전에는 머티리얼 폴백.
private struct StatusPill: View {
    let isLoggedIn: Bool

    var body: some View {
        let content = HStack(spacing: 6) {
            Circle()
                .fill(isLoggedIn ? Color.green : Color.orange)
                .frame(width: 7, height: 7)
            Text(isLoggedIn ? L10n.t("로그인됨", "Signed in") : L10n.t("로그인 필요", "Sign-in required"))
                .font(.system(size: 11, weight: .medium))
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .overlay(Capsule().strokeBorder(Color.white.opacity(0.18), lineWidth: 0.5))
        .shadow(color: .black.opacity(0.14), radius: 6, y: 2)

        if #available(macOS 26.0, *) {
            content.glassEffect(
                .regular
                    .tint(isLoggedIn ? Color.green.opacity(0.26) : Color.orange.opacity(0.26))
                    .interactive(),
                in: Capsule()
            )
        } else {
            content.background(Capsule().fill(Color.primary.opacity(0.08)))
        }
    }
}

private struct SettingsCard<Content: View>: View {
    let icon: String
    let title: String
    let content: Content

    init(icon: String, title: String, @ViewBuilder content: () -> Content) {
        self.icon = icon
        self.title = title
        self.content = content()
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(title, systemImage: icon)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(.secondary)
            content
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .memoGlassCard()
    }
}
