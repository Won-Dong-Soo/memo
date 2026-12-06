import AppKit
import Carbon.HIToolbox
import ApplicationServices

/// ⑨ 컨텍스트 스니퍼: 캡처 시점의 전면 앱과 (옵트인 시) 윈도우 제목.
///     ② 커서 앵커드 패널: 접근성 권한이 있을 때 텍스트 커서 위치를 돌려줍니다.
enum CaptureContext {
    static func snapshot(includeWindowTitle: Bool) -> NoteContext? {
        guard let app = NSWorkspace.shared.frontmostApplication else { return nil }
        let name = app.localizedName
        var title: String?
        var url: String?
        var filePath: String?
        if includeWindowTitle, AXIsProcessTrusted() {
            title = windowTitle(pid: app.processIdentifier)
            if let document = documentLocation(pid: app.processIdentifier) {
                if document.lowercased().hasPrefix("file://") {
                    filePath = URL(string: document)?.path ?? document
                } else {
                    url = document
                }
            }
        }
        if (name ?? "").isEmpty && title == nil && url == nil && filePath == nil { return nil }
        return NoteContext(appName: name, windowTitle: title, url: url, filePath: filePath)
    }

    /// 브라우저·편집기가 노출하는 문서 위치(AXDocument). 없으면 nil.
    private static func documentLocation(pid: pid_t) -> String? {
        let axApp = AXUIElementCreateApplication(pid)
        var windowValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &windowValue) == .success,
              let windowValue else { return nil }
        let window = unsafeBitCast(windowValue, to: AXUIElement.self)
        for attribute in ["AXDocument", "AXURL"] {
            var value: CFTypeRef?
            if AXUIElementCopyAttributeValue(window, attribute as CFString, &value) == .success,
               let text = value as? String,
               !text.isEmpty {
                return text
            }
        }
        return nil
    }

    private static func windowTitle(pid: pid_t) -> String? {
        let axApp = AXUIElementCreateApplication(pid)
        var windowValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(axApp, kAXFocusedWindowAttribute as CFString, &windowValue) == .success,
              let windowValue else { return nil }
        let window = unsafeBitCast(windowValue, to: AXUIElement.self)
        var titleValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(window, kAXTitleAttribute as CFString, &titleValue) == .success else {
            return nil
        }
        return titleValue as? String
    }
}

enum CaretLocator {
    /// 접근성 권한이 없거나 커서 위치를 얻지 못하면 nil을 돌려주고, 호출부가 마우스/화면 상단으로 폴백합니다.
    static func caretRect() -> NSRect? {
        guard AXIsProcessTrusted() else { return nil }
        let system = AXUIElementCreateSystemWide()

        var focusedValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(system, kAXFocusedUIElementAttribute as CFString, &focusedValue) == .success,
              let focusedValue else { return nil }
        let element = unsafeBitCast(focusedValue, to: AXUIElement.self)

        var rangeValue: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, kAXSelectedTextRangeAttribute as CFString, &rangeValue) == .success,
              let rangeValue else { return nil }
        let axRange = unsafeBitCast(rangeValue, to: AXValue.self)
        var range = CFRange()
        guard AXValueGetValue(axRange, .cfRange, &range) else { return nil }

        var mutableRange = range
        guard let rangeObject = AXValueCreate(.cfRange, &mutableRange) else { return nil }
        var boundsValue: CFTypeRef?
        guard AXUIElementCopyParameterizedAttributeValue(
            element,
            kAXBoundsForRangeParameterizedAttribute as CFString,
            rangeObject,
            &boundsValue
        ) == .success, let boundsValue else { return nil }

        let axBounds = unsafeBitCast(boundsValue, to: AXValue.self)
        var rect = CGRect.zero
        guard AXValueGetValue(axBounds, .cgRect, &rect), rect.height > 0 else { return nil }

        // AX는 주 화면 좌상단이 원점, Cocoa는 좌하단이 원점입니다.
        guard let primary = NSScreen.screens.first else { return nil }
        return NSRect(
            x: rect.minX,
            y: primary.frame.height - rect.maxY,
            width: rect.width,
            height: rect.height
        )
    }
}

/// ⑦ 포커스 에코: 한/영 입력 소스를 복원합니다.
enum InputSourceEcho {
    static func current() -> TISInputSource? {
        TISCopyCurrentKeyboardInputSource()?.takeRetainedValue()
    }

    static func restore(_ source: TISInputSource?) {
        guard let source else { return }
        TISSelectInputSource(source)
    }
}
