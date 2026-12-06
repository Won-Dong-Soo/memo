import AppKit
import SwiftUI
import Network

/// 노트 상세 보기 창. 잘린 메시지의 링크가 가리키는 실제 착지점입니다.
@MainActor
final class NoteViewerController {
    private let store: OutboxStore
    private var window: NSWindow?
    private var onOpenNote: ((UUID) -> Void)?

    init(store: OutboxStore) {
        self.store = store
    }

    var isVisible: Bool { window?.isVisible ?? false }

    func owns(_ candidate: NSWindow) -> Bool { window === candidate }

    func show(noteID: UUID) {
        let view = NoteViewerView(
            store: store,
            noteID: noteID,
            onOpenNote: { [weak self] id in self?.show(noteID: id) },
            onClose: { [weak self] in self?.close() }
        )
        let hosting = NSHostingView(rootView: view)

        if let window {
            window.contentView = hosting
            window.makeKeyAndOrderFront(nil)
        } else {
            // 전체 화면 콘텐츠(.fullSizeContentView)를 쓰면 신호등이 콘텐츠 아래로 들어가
            // 닫기 버튼이 먹히지 않는 경우가 있어, 표준 타이틀바 창으로 띄웁니다.
            let window = DismissableWindow(
                contentRect: NSRect(x: 0, y: 0, width: 560, height: 540),
                styleMask: [.titled, .closable, .resizable],
                backing: .buffered,
                defer: false
            )
            window.title = L10n.t("메모", "Memo")
            window.contentView = hosting
            window.contentMinSize = NSSize(width: 420, height: 320)
            window.isReleasedWhenClosed = false
            window.onCancel = { [weak self] in self?.close() }
            window.center()
            window.makeKeyAndOrderFront(nil)
            self.window = window
        }
        NSApp.activate(ignoringOtherApps: true)
    }

    func close() {
        window?.orderOut(nil)
        window?.close()
    }

    /// 키 창이 이 뷰어라면 닫고 true를 돌려줍니다.
    func closeIfVisible() -> Bool {
        guard isVisible else { return false }
        close()
        return true
    }
}

/// Esc(cancelOperation)로 닫히는 표준 창.
final class DismissableWindow: NSWindow {
    var onCancel: (() -> Void)?

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

struct NoteViewerView: View {
    @ObservedObject var store: OutboxStore
    let noteID: UUID
    let onOpenNote: (UUID) -> Void
    let onClose: () -> Void

    @State private var revealedVaultText: String?
    @State private var copied = false

    private static let stamp: DateFormatter = {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "ko_KR")
        formatter.dateFormat = "yyyy.M.d HH:mm"
        return formatter
    }()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let note = store.note(id: noteID) {
                header(note)
                Divider().opacity(0.4)
                ScrollView {
                    Text(displayBody(for: note))
                        .font(.system(size: 14))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 6)
                }
                contextSection(note)
                if let threadID = note.threadID, let previous = store.note(id: threadID) {
                    Button {
                        onOpenNote(threadID)
                    } label: {
                        Label(
                            L10n.t("↳ 이전 메모: \(firstLine(of: previous.body))", "↳ Continued from: \(firstLine(of: previous.body))"),
                            systemImage: "arrow.turn.up.left"
                        )
                        .font(.caption)
                    }
                    .memoGlassButton()
                }
                footer(note)
            } else {
                Spacer()
                Text(L10n.t("메모를 찾을 수 없습니다.", "This memo could not be found."))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity)
                Spacer()
                HStack {
                    Spacer()
                    Button(L10n.t("닫기 (esc)", "Close (esc)"), action: onClose)
                        .memoGlassButton(prominent: true)
                }
            }
        }
        .padding(20)
        .padding(.top, 14)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(Color(nsColor: .windowBackgroundColor))
        .onExitCommand(perform: onClose)
    }

    private func header(_ note: Note) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(Self.stamp.string(from: note.createdAt))
                    .font(.system(size: 12, weight: .semibold, design: .monospaced))
                    .foregroundStyle(.secondary)
                ForEach(note.tags, id: \.self) { tag in
                    Text("#\(tag)")
                        .font(.system(size: 11, weight: .medium))
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(Capsule().fill(Color.accentColor.opacity(0.16)))
                        .foregroundStyle(Color.accentColor)
                }
                Spacer()
            }
            HStack(spacing: 8) {
                if let app = note.sourceApp, !app.isEmpty {
                    Text("via \(app)")
                }
                Text(stateText(note))
                if note.isVaultNote {
                    Text("🔒 \(L10n.t("볼트", "vault"))")
                }
                if note.truncatedForDisplay {
                    Text(L10n.t("카톡에는 요약이 전송됨", "Summary was sent to Kakao"))
                }
            }
            .font(.system(size: 11))
            .foregroundStyle(.tertiary)
        }
    }

    private func contextSection(_ note: Note) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            if let title = note.context?.windowTitle, !title.isEmpty {
                Text("🪟 \(title)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            if let urlString = note.context?.url, let url = URL(string: urlString) {
                Link(destination: url) {
                    Label(urlString, systemImage: "link")
                        .font(.caption)
                        .lineLimit(1)
                }
            }
            if let path = note.context?.filePath, !path.isEmpty {
                Button {
                    NSWorkspace.shared.activateFileViewerSelecting([URL(fileURLWithPath: path)])
                } label: {
                    Label(path, systemImage: "doc")
                        .font(.caption)
                        .lineLimit(1)
                }
                .buttonStyle(.plain)
                .foregroundStyle(.secondary)
            }
        }
    }

    private func footer(_ note: Note) -> some View {
        HStack(spacing: 8) {
            if note.isVaultNote {
                Button(revealedVaultText == nil ? L10n.t("볼트 본문 보기", "Reveal vault text") : L10n.t("본문 숨기기", "Hide text")) {
                    if revealedVaultText == nil {
                        revealedVaultText = store.vaultText(for: note.id)
                    } else {
                        revealedVaultText = nil
                    }
                }
                .memoGlassButton()
            }
            Spacer()
            if copied {
                Text(L10n.t("복사됨", "Copied"))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Button(L10n.t("전문 복사", "Copy text")) {
                let text = revealedVaultText ?? store.fullText(for: note.id) ?? note.body
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                copied = true
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 1_500_000_000)
                    copied = false
                }
            }
            .memoGlassButton(prominent: true)
            Button(L10n.t("닫기 (esc)", "Close (esc)"), action: onClose)
                .memoGlassButton()
        }
    }

    private func displayBody(for note: Note) -> String {
        if let revealedVaultText { return revealedVaultText }
        if note.isVaultNote {
            return L10n.t(
                "🔒 볼트에 저장된 메모입니다. '볼트 본문 보기'를 누르면 이 맥에서만 복호화됩니다.",
                "This memo is in the encrypted vault. Press 'Reveal vault text' to decrypt it on this Mac."
            )
        }
        return store.fullText(for: note.id) ?? note.body
    }

    private func firstLine(of text: String) -> String {
        let line = text.components(separatedBy: .newlines).first ?? text
        return String(line.prefix(28))
    }

    private func stateText(_ note: Note) -> String {
        switch note.state {
        case .queued: return L10n.t("대기", "Queued")
        case .sending: return L10n.t("전송 중", "Sending")
        case .sent: return L10n.t("전송 완료", "Sent")
        case .uncertain: return L10n.t("확인 필요", "Needs confirmation")
        case .failed: return L10n.t("실패", "Failed")
        case .manual: return L10n.t("수동", "Manual")
        }
    }
}

private extension Note {
    /// 카톡 예산(200자)을 넘겨 요약이 전송된 메모인지 대략 판단합니다.
    var truncatedForDisplay: Bool { body.count > 160 }
}

/// 메시지 링크를 실제로 열어 주는 로컬 노트 뷰어 서버(127.0.0.1 전용).
@MainActor
final class NoteViewerServer {
    private let store: OutboxStore
    private let port: NWEndpoint.Port
    private var listener: NWListener?
    private let queue = DispatchQueue(label: "com.wondongsoo.memotokakao.viewer")

    init(store: OutboxStore, port: UInt16 = AppSettings.viewerPort) {
        self.store = store
        self.port = NWEndpoint.Port(rawValue: port) ?? 8766
    }

    func start() {
        guard listener == nil else { return }
        do {
            let parameters = NWParameters.tcp
            parameters.allowLocalEndpointReuse = true
            let listener = try NWListener(using: parameters, on: port)
            listener.newConnectionHandler = { [weak self] connection in
                Task { @MainActor in self?.handle(connection) }
            }
            listener.stateUpdateHandler = { [weak self] state in
                if case .failed(let error) = state {
                    Task { @MainActor in
                        self?.store.report(L10n.t(
                            "노트 뷰어 서버를 시작하지 못했습니다: \(error.localizedDescription)",
                            "Could not start the note viewer server: \(error.localizedDescription)"
                        ))
                        self?.listener?.cancel()
                        self?.listener = nil
                    }
                }
            }
            self.listener = listener
            listener.start(queue: queue)
        } catch {
            store.report(L10n.t(
                "노트 뷰어 서버를 시작하지 못했습니다: \(error.localizedDescription)",
                "Could not start the note viewer server: \(error.localizedDescription)"
            ))
        }
    }

    func stop() {
        listener?.cancel()
        listener = nil
    }

    private func handle(_ connection: NWConnection) {
        connection.start(queue: queue)
        connection.receive(minimumIncompleteLength: 1, maximumLength: 8 * 1024) { [weak self] data, _, _, _ in
            guard let self else {
                connection.cancel()
                return
            }
            guard let data,
                  let request = String(data: data, encoding: .utf8),
                  let firstLine = request.components(separatedBy: "\r\n").first,
                  let target = firstLine.split(separator: " ").dropFirst().first,
                  let url = URLComponents(string: "http://127.0.0.1\(target)") else {
                Task { @MainActor in
                    self.respond(connection, status: "400 Bad Request", html: Self.page(title: "잘못된 요청", body: ""))
                }
                return
            }

            let path = url.path
            guard path.hasPrefix("/note/"),
                  let id = UUID(uuidString: String(path.dropFirst("/note/".count))) else {
                let page = Self.page(
                    title: L10n.t("메모를 찾을 수 없습니다", "Memo not found"),
                    body: L10n.t("MemoToKakao에서 보낸 메시지의 링크를 그대로 열어 주세요.", "Open the link from a MemoToKakao message.")
                )
                Task { @MainActor in
                    self.respond(connection, status: "404 Not Found", html: page)
                }
                return
            }

            Task { @MainActor [weak self] in
                guard let self else { return }
                if let note = self.store.note(id: id) {
                    let body = note.isVaultNote
                        ? L10n.t("🔒 볼트에 암호화되어 저장된 메모입니다.", "This memo is encrypted in the vault.")
                        : (self.store.fullText(for: id) ?? note.body)
                    self.respond(connection, status: "200 OK", html: Self.page(note: note, body: body))
                } else {
                    self.respond(connection, status: "404 Not Found", html: Self.page(
                        title: L10n.t("메모를 찾을 수 없습니다", "Memo not found"),
                        body: L10n.t("이 맥의 MemoToKakao에 기록이 없습니다.", "There is no record in MemoToKakao on this Mac.")
                    ))
                }
            }
        }
    }

    private func respond(_ connection: NWConnection, status: String, html: String) {
        let body = Data(html.utf8)
        let headers = "HTTP/1.1 \(status)\r\nContent-Type: text/html; charset=utf-8\r\nContent-Length: \(body.count)\r\nCache-Control: no-store\r\nConnection: close\r\n\r\n"
        var payload = Data(headers.utf8)
        payload.append(body)
        connection.send(content: payload, completion: .contentProcessed { _ in
            connection.cancel()
        })
    }

    nonisolated private static func page(note: Note, body: String) -> String {
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "ko_KR")
        stamp.dateFormat = "yyyy.M.d HH:mm"
        let meta = [
            stamp.string(from: note.createdAt),
            note.tags.map { "#\($0)" }.joined(separator: " "),
            note.sourceApp.map { "via \($0)" },
            note.isVaultNote ? "🔒" : nil
        ].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
        return page(title: meta, body: body)
    }

    nonisolated private static func page(title: String, body: String) -> String {
        let safeTitle = escape(title)
        let safeBody = escape(body)
        return """
        <!doctype html>
        <html lang="ko"><head><meta charset="utf-8">
        <meta name="viewport" content="width=device-width, initial-scale=1">
        <title>\(safeTitle) · MemoToKakao</title>
        <style>
        :root { color-scheme: light dark; }
        body { margin: 0; font-family: -apple-system, BlinkMacSystemFont, "Apple SD Gothic Neo", sans-serif;
               background: #f6f7f9; color: #1c1c1e; }
        @media (prefers-color-scheme: dark) { body { background: #171719; color: #f2f2f7; } .card { background: #232326 !important; } }
        .wrap { max-width: 680px; margin: 0 auto; padding: 48px 20px 80px; }
        .meta { font-size: 13px; opacity: .6; font-variant-numeric: tabular-nums; }
        .card { background: #fff; border-radius: 18px; padding: 22px; margin-top: 14px;
                box-shadow: 0 10px 40px rgba(0,0,0,.06); }
        pre { white-space: pre-wrap; word-break: break-word; font: 15px/1.65 ui-monospace, SFMono-Regular, Menlo, monospace; margin: 0; }
        .foot { margin-top: 18px; font-size: 12px; opacity: .45; text-align: center; }
        </style></head>
        <body><div class="wrap">
        <div class="meta">\(safeTitle)</div>
        <div class="card"><pre>\(safeBody)</pre></div>
        <div class="foot">MemoToKakao · \(escape(L10n.t("이 맥에만 저장된 기록", "Stored only on this Mac")))</div>
        </div></body></html>
        """
    }

    nonisolated private static func escape(_ text: String) -> String {
        text
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
    }
}
