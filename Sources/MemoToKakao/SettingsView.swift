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
                            TextField("memotokakao://oauth", text: $settings.redirectURI)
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
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("대기 \(store.pending.count)건")
                                .font(.callout)
                            Text("· 전송 완료 \(store.sentCount)건")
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
                        Text("전송 실패는 45초 간격으로 최대 5회 재시도하고, 이후에는 본문을 클립보드에 넣습니다. 모든 메모는 로컬 아웃박스에 먼저 저장됩니다.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .padding(6)
                } label: {
                    Label("로컬 아웃박스", systemImage: "tray.full")
                }
            }
            .padding(20)
        }
        .frame(minWidth: 560, minHeight: 560)
        .onAppear {
            apiKeyDraft = settings.restAPIKey
            clientSecretDraft = settings.clientSecret
        }
    }
}
