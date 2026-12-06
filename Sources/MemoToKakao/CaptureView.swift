import SwiftUI
import AppKit

final class CaptureViewModel: ObservableObject {
    @Published var text = ""
    @Published var focusToken = UUID()
    @Published var isHolding = false
    @Published var holdProgress: Double = 1
    @Published var contextLabel: String?
    @Published var threadHint: String?

    func prepareForShow(prefill: String = "") {
        text = prefill
        focusToken = UUID()
        isHolding = false
        holdProgress = 1
        threadHint = nil
    }

    var charCount: Int { text.count }
    var tags: [String] { TagParser.tags(in: text) }
}

struct CaptureRootView: View {
    @ObservedObject var model: CaptureViewModel
    @ObservedObject var settings: AppSettings
    let onSubmit: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            header

            ZStack(alignment: .topLeading) {
                MemoTextEditor(
                    text: $model.text,
                    focusToken: model.focusToken,
                    isHolding: model.isHolding,
                    onSubmit: onSubmit,
                    onCancel: onCancel
                )
                if model.text.isEmpty {
                    Text(L10n.t("무엇을 기억할까요?", "What do you want to remember?"))
                        .font(.system(size: 15.5))
                        .foregroundStyle(.tertiary)
                        .padding(.top, 9)
                        .padding(.leading, 6)
                        .allowsHitTesting(false)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if model.isHolding {
                // ⑥ 설정된 언두 게이트 길이
                VStack(alignment: .leading, spacing: 5) {
                    GeometryReader { proxy in
                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.primary.opacity(0.12))
                            Capsule()
                                .fill(Color.accentColor)
                                .frame(width: proxy.size.width * CGFloat(min(max(model.holdProgress, 0), 1)))
                        }
                    }
                    .frame(height: 4)
                    .animation(nil, value: model.holdProgress)
                    Text(L10n.t("전송 중… esc 또는 ⌘Z로 취소", "Sending… esc or ⌘Z to cancel"))
                        .font(.system(size: 10))
                        .foregroundStyle(.secondary)
                }
            }

            footer
        }
        .padding(18)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .memoGlassPanel(cornerRadius: 26)
        .overlay(
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.20), radius: 16, y: 6)
        // 창 가장자리에서 그림자가 잘려 검게 보이지 않도록 투명 여백을 둡니다.
        .padding(16)
    }

    private var header: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(Color.accentColor.opacity(0.16))
                    .frame(width: 28, height: 28)
                Image(systemName: "tray.and.arrow.down.fill")
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.accentColor)
            }

            VStack(alignment: .leading, spacing: 1) {
                Text(L10n.t("나와의 채팅으로", "Send to My Chat"))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(.secondary)
                if let label = model.contextLabel, !label.isEmpty {
                    Text(L10n.t("\(label)에서 캡처", "Captured from \(label)"))
                        .font(.system(size: 10))
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                if let hint = model.threadHint, !hint.isEmpty {
                    Text(L10n.t("↳ 이전 메모: \(hint)", "↳ Continued from: \(hint)"))
                        .font(.system(size: 10))
                        .foregroundStyle(Color.accentColor.opacity(0.85))
                        .lineLimit(1)
                }
            }

            Spacer()

            Text("\(model.charCount) / 200")
                .font(.system(size: 11, design: .monospaced))
                .foregroundStyle(model.charCount > 200 ? Color.orange : Color.secondary)
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Capsule().fill(Color.primary.opacity(0.06)))

            // 마우스만으로도 캡처 창을 닫을 수 있게 합니다. (esc/⌘W와 동일)
            Button(action: onCancel) {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 14))
                    .foregroundStyle(.tertiary)
            }
            .buttonStyle(.plain)
            .help(L10n.t("닫기 (esc)", "Close (esc)"))
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            if let tag = model.tags.first {
                Text("#\(tag)")
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Capsule().fill(Color.accentColor.opacity(0.18)))
                    .foregroundStyle(Color.accentColor)
            }

            Spacer()

            Text(L10n.t("⏎ 전송 · ⇧⏎ 줄바꿈 · esc 취소", "⏎ send · ⇧⏎ newline · esc cancel"))
                .font(.system(size: 11))
                .foregroundStyle(.tertiary)

            Button(action: onSubmit) {
                Image(systemName: "arrow.up")
                    .font(.system(size: 12, weight: .bold))
                    .frame(width: 28, height: 28)
            }
            .memoGlassButton(prominent: true)
            .buttonBorderShape(.circle)
            .help(L10n.t("보내기", "Send"))
            .disabled(model.isHolding || model.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
        }
    }
}

struct MemoTextEditor: NSViewRepresentable {
    @Binding var text: String
    let focusToken: UUID
    let isHolding: Bool
    let onSubmit: () -> Void
    let onCancel: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(self) }

    func makeNSView(context: Context) -> NSScrollView {
        let textView = MemoTextView(frame: NSRect(x: 0, y: 0, width: 560, height: 96))
        textView.delegate = context.coordinator
        textView.onSubmit = onSubmit
        textView.onCancel = onCancel
        textView.isRichText = false
        textView.allowsUndo = true
        textView.isEditable = true
        textView.isSelectable = true
        textView.font = NSFont.systemFont(ofSize: 15.5)
        textView.textColor = .labelColor
        textView.insertionPointColor = .labelColor
        textView.drawsBackground = false
        textView.isVerticallyResizable = true
        textView.isHorizontallyResizable = false
        textView.autoresizingMask = [.width]
        textView.minSize = NSSize(width: 0, height: 0)
        textView.maxSize = NSSize(width: CGFloat.greatestFiniteMagnitude, height: CGFloat.greatestFiniteMagnitude)
        textView.textContainerInset = NSSize(width: 4, height: 6)
        textView.textContainer?.widthTracksTextView = true
        textView.textContainer?.containerSize = NSSize(width: 0, height: CGFloat.greatestFiniteMagnitude)
        textView.string = text

        let scrollView = NSScrollView()
        scrollView.documentView = textView
        scrollView.drawsBackground = false
        scrollView.hasVerticalScroller = true
        scrollView.autohidesScrollers = true
        scrollView.borderType = .noBorder
        scrollView.scrollerStyle = .overlay

        context.coordinator.textView = textView
        context.coordinator.lastFocusToken = focusToken
        DispatchQueue.main.async {
            textView.window?.makeFirstResponder(textView)
        }
        return scrollView
    }

    func updateNSView(_ scrollView: NSScrollView, context: Context) {
        guard let textView = scrollView.documentView as? MemoTextView else { return }

        if textView.string != text, !textView.hasMarkedText() {
            textView.string = text
            textView.setSelectedRange(NSRange(location: (text as NSString).length, length: 0))
        }

        if context.coordinator.lastFocusToken != focusToken {
            context.coordinator.lastFocusToken = focusToken
            DispatchQueue.main.async {
                textView.window?.makeFirstResponder(textView)
            }
        }

        textView.onSubmit = onSubmit
        textView.onCancel = onCancel
        textView.isHolding = isHolding
    }

    final class Coordinator: NSObject, NSTextViewDelegate {
        var parent: MemoTextEditor
        weak var textView: MemoTextView?
        var lastFocusToken: UUID?

        init(_ parent: MemoTextEditor) {
            self.parent = parent
        }

        func textDidChange(_ notification: Notification) {
            guard let textView = notification.object as? NSTextView else { return }
            if parent.text != textView.string {
                parent.text = textView.string
            }
        }
    }
}

final class MemoTextView: NSTextView {
    var onSubmit: (() -> Void)?
    var onCancel: (() -> Void)?
    var isHolding = false

    override func keyDown(with event: NSEvent) {
        let flags = event.modifierFlags.intersection(.deviceIndependentFlagsMask)

        if event.keyCode == 53 {
            onCancel?()
            return
        }

        // 언두 게이트 중에는 ⌘Z가 텍스트 실행 취소 대신 전송을 취소합니다.
        if event.keyCode == 6, flags.contains(.command), isHolding {
            onCancel?()
            return
        }

        if event.keyCode == 36 || event.keyCode == 76 {
            if hasMarkedText() {
                super.keyDown(with: event)
                return
            }
            if flags.contains(.shift) {
                super.keyDown(with: event)
                return
            }
            onSubmit?()
            return
        }

        super.keyDown(with: event)
    }

    override func cancelOperation(_ sender: Any?) {
        onCancel?()
    }
}

struct VisualEffectBackground: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .hudWindow
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ nsView: NSVisualEffectView, context: Context) {}
}
