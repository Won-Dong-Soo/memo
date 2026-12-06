import AppKit
import SwiftUI
import Carbon.HIToolbox

final class CapturePanel: NSPanel {
    override var canBecomeKey: Bool { true }
    override var canBecomeMain: Bool { false }

    init() {
        super.init(
            contentRect: NSRect(x: 0, y: 0, width: 632, height: 242),
            styleMask: [.borderless],
            backing: .buffered,
            defer: false
        )
        isOpaque = false
        backgroundColor = .clear
        // 투명 보더리스 창의 윈도우 섀도는 유리 가장자리에 검은 테두리처럼 보입니다.
        // 그림자는 SwiftUI 쪽에서 창 안쪽 여백에만 그립니다.
        hasShadow = false
        level = .floating
        isFloatingPanel = true
        collectionBehavior = [.canJoinAllSpaces, .fullScreenAuxiliary, .transient]
        hidesOnDeactivate = false
        becomesKeyOnlyIfNeeded = false
        animationBehavior = .utilityWindow
        isReleasedWhenClosed = false
    }
}

@MainActor
final class CapturePanelController {
    private let panel = CapturePanel()
    private let model = CaptureViewModel()
    private let settings: AppSettings
    private var previousApp: NSRunningApplication?
    private var previousInputSource: TISInputSource?
    private var pendingContext: NoteContext?
    private var holdTask: Task<Void, Never>?

    var onSubmit: ((String, NoteContext?) -> Void)?

    init(settings: AppSettings) {
        self.settings = settings
        let root = CaptureRootView(
            model: model,
            settings: settings,
            onSubmit: { [weak self] in self?.submit() },
            onCancel: { [weak self] in self?.cancel() }
        )
        let hosting = NSHostingView(rootView: root)
        hosting.frame = NSRect(origin: .zero, size: panel.frame.size)
        hosting.autoresizingMask = [.width, .height]
        hosting.wantsLayer = true
        hosting.layer?.backgroundColor = NSColor.clear.cgColor
        hosting.layer?.isOpaque = false
        panel.contentView = hosting
        panel.contentView?.wantsLayer = true
        panel.contentView?.layer?.backgroundColor = NSColor.clear.cgColor
        panel.contentView?.layer?.isOpaque = false
    }

    var isVisible: Bool { panel.isVisible }

    func toggle() {
        if panel.isVisible { hide() } else { show() }
    }

    func show(prefill: String = "") {
        previousApp = NSWorkspace.shared.frontmostApplication
        previousInputSource = InputSourceEcho.current()
        pendingContext = CaptureContext.snapshot(includeWindowTitle: settings.contextSnifferEnabled)
        model.prepareForShow(prefill: prefill)
        model.contextLabel = pendingContext?.appName
        positionPanel()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
    }

    /// 패널이 이미 열려 있을 때 더블 프레스로 마지막 메모의 태그를 이어 씁니다.
    /// 기존에 입력하던 텍스트는 유지하고 태그를 앞에 붙입니다.
    func chain(prefill: String = "") {
        guard panel.isVisible else {
            show(prefill: prefill)
            return
        }

        holdTask?.cancel()
        holdTask = nil

        let prefix = prefill.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = model.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let merged = [prefix, existing]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        model.prepareForShow(prefill: merged)
        model.contextLabel = pendingContext?.appName

        // 위치와 previousApp/previousInputSource/pendingContext는 첫 캡처의 것을 유지합니다.
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        holdTask?.cancel()
        holdTask = nil
        model.isHolding = false
        panel.orderOut(nil)

        if let previousApp,
           previousApp.processIdentifier != ProcessInfo.processInfo.processIdentifier {
            previousApp.activate()
        }

        // ⑦ 포커스 에코: 원래 앱의 한/영 입력 소스를 되돌립니다.
        if let source = previousInputSource {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) {
                InputSourceEcho.restore(source)
            }
        }

        previousApp = nil
        previousInputSource = nil
        pendingContext = nil
    }

    func submit() {
        guard !model.isHolding else { return }
        let trimmed = model.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            hide()
            return
        }

        model.isHolding = true
        model.holdProgress = 1
        holdTask?.cancel()
        holdTask = Task { @MainActor in
            // 12단계 sleep은 메인 스레드 지터 때문에 진행 바가 일정하게 줄지 않습니다.
            // 실제 경과 시간을 기준으로 60fps로 계산해 속도를 일정하게 유지합니다.
            let start = ProcessInfo.processInfo.systemUptime
            let duration = 0.6
            while !Task.isCancelled {
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                let fraction = min(max(elapsed / duration, 0), 1)
                model.holdProgress = 1 - fraction
                if fraction >= 1 { break }
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
            guard !Task.isCancelled, model.isHolding else { return }
            commit()
        }
    }

    func cancel() {
        if model.isHolding {
            cancelHold()
        } else {
            hide()
        }
    }

    private func cancelHold() {
        holdTask?.cancel()
        holdTask = nil
        model.isHolding = false
        model.holdProgress = 1
        panel.makeKeyAndOrderFront(nil)
    }

    private func commit() {
        holdTask?.cancel()
        holdTask = nil
        model.isHolding = false

        let body = model.text
        let context = pendingContext
        model.text = ""
        hide()

        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSubmit?(trimmed, context)
    }

    private func positionPanel() {
        let size = panel.frame.size

        // ② 커서 앵커드 고스트 패널: 접근성 권한이 있으면 커서 근처, 아니면 마우스 근처.
        if settings.caretAnchoringEnabled, let caret = CaretLocator.caretRect() {
            let screen = NSScreen.screens.first {
                $0.frame.contains(NSPoint(x: caret.midX, y: caret.midY))
            } ?? NSScreen.main
            if let visible = screen?.visibleFrame {
                var origin = NSPoint(x: caret.minX, y: caret.minY - size.height - 10)
                if origin.y < visible.minY {
                    origin.y = caret.maxY + 10
                }
                origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
                origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
                panel.setFrameOrigin(origin)
                return
            }
        }

        let mouse = NSEvent.mouseLocation
        let screen = NSScreen.screens.first(where: { NSMouseInRect(mouse, $0.frame, false) }) ?? NSScreen.main
        guard let visible = screen?.visibleFrame else { return }
        var origin = NSPoint(x: mouse.x + 12, y: mouse.y - size.height - 12)
        origin.x = min(max(origin.x, visible.minX + 8), visible.maxX - size.width - 8)
        origin.y = min(max(origin.y, visible.minY + 8), visible.maxY - size.height - 8)
        panel.setFrameOrigin(origin)
    }
}
