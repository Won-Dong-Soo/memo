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
                VStack(alignment: .leading, spacing: 4) {
                    Text("MemoToKakao")
                        .font(.system(size: 20, weight: .semibold))
                    Text("⌃⌥M 으로 메모를 띄우고, 카카오톡 나와의 채팅으로 보냅니다.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        Text("카카오 디벨로퍼스 > 내 애플리케이션 > 앱 키 > REST API 키")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        HStack {
                            SecureField("REST API 키", text: $apiKeyDraft)
                                .textFieldStyle(.roundedBorder)
                            Button("붙여넣기") {
                                apiKeyDraft = (NSPasteboard.general.string(forType: .string) ?? "")
                                    .trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                            Button("저장") {
                                settings.setRestAPIKey(apiKeyDraft)
                            }
                        }
                        HStack {
                            SecureField("클라이언트 시크릿 (사용 중일 때만)", text: $clientSecretDraft)
                                .textFieldStyle(.roundedBorder)
                            Button("붙여넣기") {
                                clientSecretDraft = (NSPasteboard.general.string(forType: .string) ?? "")
                                    .trimmingCharacters(in: .whitespacesAndNewlines)
                            }
                            Button("저장") {
                                settings.setClientSecret(clientSecretDraft)
                            }
                        }
                        HStack(spacing: 8) {
                            Circle()
                                .fill(auth.isLoggedIn ? Color.green : Color.orange)
                                .frame(width: 8, height: 8)
                            Text(auth.isLoggedIn ? "카카오 로그인됨" : "카카오 로그인 필요")
                                .font(.callout)
                            Spacer()
                            if auth.isLoggedIn {
                                Button("로그아웃", action: onLogout)
                            } else {
                                Button("카카오 로그인", action: onLogin)
                            }
                        }
                        HStack(spacing: 8) {
                            Button("메시지 전송 권한 다시 받기", action: onReconsent)
                                .controlSize(.small)
                            Text("전송이 -402로 실패하면 동의항목을 켜고 이 버튼을 누르세요.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        if let error = auth.lastError {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                                .textSelection(.enabled)
                        }
                        Text("카카오 콘솔의 [앱] > [플랫폼 키] > REST API 키에 아래 리다이렉트 URI를 그대로 등록하고, [카카오 로그인] > [동의항목]에서 '카카오톡 메시지 전송(talk_message)'을 사용으로 켜세요. 클라이언트 시크릿을 켠 경우에만 위 칸에 입력합니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                } label: {
                    Label("카카오 연동", systemImage: "message.fill")
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("리다이렉트 URI")
                                .frame(width: 100, alignment: .leading)
                            TextField("http://127.0.0.1:8765/oauth", text: $settings.redirectURI)
                                .textFieldStyle(.roundedBorder)
                        }
                        HStack {
                            Text("노트 링크")
                                .frame(width: 100, alignment: .leading)
                            TextField("https://example.com/n", text: $settings.linkBase)
                                .textFieldStyle(.roundedBorder)
                        }
                        Text("200자를 넘는 메모는 잘라 보내고 전문은 로컬 아카이브에 저장합니다. 링크는 노트 상세 주소로 쓰입니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                } label: {
                    Label("메시지 규칙", systemImage: "textformat")
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        Toggle("커서 근처에 패널 표시 (접근성 권한 필요)", isOn: $settings.caretAnchoringEnabled)
                        Toggle("컨텍스트 스니퍼 — 전면 앱·창 제목 기록", isOn: $settings.contextSnifferEnabled)
                        Toggle("위클리 에코 — 일요일 21시 요약 전송", isOn: $settings.weeklyEchoEnabled)
                        Toggle("카카오톡 자동 입력 (접근성 권한, 실험적)", isOn: $settings.kakaoAutomationEnabled)
                        Text("자동 입력은 카카오톡에 열려 있는 대화방에 AX로 입력합니다. 실패하면 API 재시도 후 클립보드로 폴백합니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        Text("#private/#vault 태그는 카톡으로 보내지 않고 로컬 암호화 볼트에 저장합니다. /link <url>, /todo <text>, /cal <text> 슬래시 커맨드를 지원합니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                } label: {
                    Label("캡처 동작", systemImage: "bolt")
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("대기 \(store.pending.count)건")
                                .font(.callout)
                            Text("· 전송 완료 \(store.sentCount)건")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Text("· 🔒 \(store.vaultCount)건")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("지금 재전송", action: onRetryAll)
                            Button("테스트 전송", action: onTestSend)
                        }
                        if let error = store.lastError {
                            Text(error)
                                .font(.caption)
                                .foregroundStyle(.red)
                        }
                        Text("전송 실패는 2초·8초·30초·2분·10분 간격으로 최대 5회 재시도하고, 이후에는 본문을 클립보드에 넣고 알림을 띄웁니다. 모든 메모는 로컬 아웃박스에 먼저 저장됩니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                } label: {
                    Label("로컬 아웃박스", systemImage: "tray.full")
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("본문·태그·앱으로 검색", text: $searchQuery)
                            .textFieldStyle(.roundedBorder)
                        let hits = store.search(searchQuery)
                        if !searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            if hits.isEmpty {
                                Text("일치하는 메모가 없습니다.")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            } else {
                                ForEach(Array(hits.prefix(8))) { note in
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(String(note.body.replacingOccurrences(of: "\n", with: " ").prefix(90)))
                                            .font(.caption)
                                            .lineLimit(2)
                                        Text("\(MessageFormatter.timeFormatter.string(from: note.createdAt)) · \(note.state.rawValue)\(note.isVaultNote ? " · 🔒" : "")")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                        }
                        Text("로컬 미러 검색 · 액션 초안 \(ActionLog.read().count)건")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(6)
                } label: {
                    Label("기록 검색", systemImage: "magnifyingglass")
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 8) {
                        let vaultNotes = store.notes.filter { $0.isVaultNote }
                        if vaultNotes.isEmpty {
                            Text("볼트에 저장된 메모가 없습니다.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(Array(vaultNotes.prefix(6))) { note in
                                HStack {
                                    Text("\(MessageFormatter.timeFormatter.string(from: note.createdAt)) · \(note.tags.map { "#\($0)" }.joined(separator: " "))")
                                        .font(.caption)
                                    Spacer()
                                    Button("본문 복사") {
                                        copyVaultBody(id: note.id)
                                    }
                                    .controlSize(.small)
                                }
                            }
                        }
                        if let vaultMessage {
                            Text(vaultMessage)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Text("#private/#vault 본문은 AES-GCM으로 암호화되어 이 맥에만 저장됩니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .padding(6)
                } label: {
                    Label("프라이버시 볼트", systemImage: "lock.fill")
                }

                GroupBox {
                    VStack(alignment: .leading, spacing: 6) {
                        let actions = ActionLog.read()
                        if actions.isEmpty {
                            Text("라우팅된 액션 초안이 없습니다.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(Array(actions.prefix(5))) { action in
                                Text("\(action.kind == "todo" ? "미리알림" : "캘린더") 초안 · \(action.text)")
                                    .font(.caption)
                                    .lineLimit(1)
                            }
                        }
                    }
                    .padding(6)
                } label: {
                    Label("액션 초안", systemImage: "checklist")
                }
            }
            .padding(20)
        }
        .frame(minWidth: 580, minHeight: 600)
        .onAppear {
            apiKeyDraft = settings.restAPIKey
            clientSecretDraft = settings.clientSecret
        }
    }

    private func copyVaultBody(id: UUID) {
        do {
            guard let text = try VaultStore.load(id: id) else {
                vaultMessage = "볼트 본문을 찾지 못했습니다."
                return
            }
            NSPasteboard.general.clearContents()
            NSPasteboard.general.setString(text, forType: .string)
            vaultMessage = "볼트 본문을 클립보드에 복사했습니다."
        } catch {
            vaultMessage = error.localizedDescription
        }
    }
}
