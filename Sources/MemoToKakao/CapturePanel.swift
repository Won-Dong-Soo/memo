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
    private var pendingThreadID: UUID?
    private var holdTask: Task<Void, Never>?

    var onSubmit: ((String, NoteContext?, UUID?) -> Void)?
    var onHide: (() -> Void)?
    private var chainApplied = false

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
    var isKeyWindow: Bool { panel.isKeyWindow }
    /// 이번 캡처에서 이미 체이닝을 적용했는지 여부입니다. 이후 입력은 더블 프레스로 보지 않습니다.
    var isChainApplied: Bool { chainApplied }

    func toggle() {
        if panel.isVisible { hide() } else { show() }
    }

    func show(prefill: String = "", threadOf: UUID? = nil, threadHint: String? = nil) {
        previousApp = NSWorkspace.shared.frontmostApplication
        previousInputSource = InputSourceEcho.current()
        pendingContext = CaptureContext.snapshot(includeWindowTitle: settings.contextSnifferEnabled)
        pendingThreadID = threadOf
        model.prepareForShow(prefill: prefill)
        model.threadHint = threadHint
        chainApplied = !prefill.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        model.contextLabel = pendingContext?.appName
        positionPanel()
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
        panel.invalidateShadow()
    }

    /// 패널이 이미 열려 있을 때 더블 프레스로 마지막 메모의 태그를 이어 씁니다.
    /// 기존에 입력하던 텍스트는 유지하고 태그를 앞에 붙입니다.
    func chain(prefill: String = "", threadOf: UUID? = nil, threadHint: String? = nil) {
        guard panel.isVisible else {
            show(prefill: prefill, threadOf: threadOf, threadHint: threadHint)
            return
        }
        // 한 캡처 안에서는 체이닝을 한 번만 적용합니다.
        guard !chainApplied else { return }

        holdTask?.cancel()
        holdTask = nil
        let prefix = prefill.trimmingCharacters(in: .whitespacesAndNewlines)
        let existing = model.text.trimmingCharacters(in: .whitespacesAndNewlines)
        let merged = [prefix, existing]
            .filter { !$0.isEmpty }
            .joined(separator: " ")
        chainApplied = true
        pendingThreadID = threadOf
        model.prepareForShow(prefill: merged)
        model.threadHint = threadHint
        model.contextLabel = pendingContext?.appName

        // 위치와 previousApp/previousInputSource/pendingContext는 첫 캡처의 것을 유지합니다.
        NSApp.activate()
        panel.makeKeyAndOrderFront(nil)
    }

    func hide() {
        holdTask?.cancel()
        holdTask = nil
        model.isHolding = false
        chainApplied = false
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
        pendingThreadID = nil
        model.threadHint = nil
        onHide?()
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
        // 엔터를 누른 시점부터 게이트 시간을 계산합니다.
        let start = ProcessInfo.processInfo.systemUptime
        holdTask = Task { @MainActor in
            // 실제 경과 시간을 기준으로 60fps로 계산해 진행 바가 일정한 속도로 줄어듭니다.
            let duration = self.settings.undoGateDuration
            // 마지막 60ms(게이트의 20% 이내)는 0 길이를 보여주는 데 사용해 총 길이를 설정값과 맞춥니다.
            let zeroHold = min(0.06, duration * 0.2)
            let shrinkDuration = max(duration - zeroHold, 0.01)
            while !Task.isCancelled {
                let elapsed = ProcessInfo.processInfo.systemUptime - start
                let fraction = min(max(elapsed / shrinkDuration, 0), 1)
                model.holdProgress = 1 - fraction
                if fraction >= 1 { break }
                try? await Task.sleep(nanoseconds: 16_000_000)
            }
            guard !Task.isCancelled, model.isHolding else { return }
            // 0 길이가 실제로 그려진 뒤 전송해, 전송 순간에 바가 최소가 되도록 합니다.
            model.holdProgress = 0
            try? await Task.sleep(nanoseconds: UInt64(zeroHold * 1_000_000_000))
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
        let threadID = pendingThreadID
        model.text = ""
        hide()

        let trimmed = body.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        onSubmit?(trimmed, context, threadID)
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
