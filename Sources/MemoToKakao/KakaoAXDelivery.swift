import AppKit
import ApplicationServices

/// ③ 전달 사다리 Tier 1: AXUIElement로 카카오톡 입력창에 값을 넣고 전송 버튼을 누릅니다.
/// 실험적 기능이며, 설정에서 명시적으로 켠 경우에만 시도합니다. 실패하면 클립보드 폴백으로 내려갑니다.
enum KakaoAXDelivery {
    static func send(text: String) -> Bool {
        guard AXIsProcessTrusted(), let app = kakaoApp() else { return false }

        app.activate(options: [.activateIgnoringOtherApps])
        // 활성화 직후에는 AX 트리가 갱신 중일 수 있어 잠깐 기다립니다.
        Thread.sleep(forTimeInterval: 0.25)

        let axApp = AXUIElementCreateApplication(app.processIdentifier)
        guard let window = focusedWindow(axApp) ?? firstWindow(axApp),
              let input = findElement(in: window, roles: ["AXTextArea", "AXTextField"], maxDepth: 8),
              let sendButton = findSendButton(in: window, maxDepth: 9) else {
            return false
        }

        guard AXUIElementSetAttributeValue(input, kAXValueAttribute as CFString, text as CFString) == .success else {
            return false
        }
        Thread.sleep(forTimeInterval: 0.1)
        guard AXUIElementPerformAction(sendButton, kAXPressAction as CFString) == .success else {
            return false
        }
        return true
    }

    private static func kakaoApp() -> NSRunningApplication? {
        let identifiers = ["com.kakao.KakaoTalkMac", "com.kakao.KakaoTalk"]
        for identifier in identifiers {
            if let app = NSRunningApplication.runningApplications(withBundleIdentifier: identifier).first {
                return app
            }
        }
        return NSWorkspace.shared.runningApplications.first {
            let name = $0.localizedName ?? ""
            return name == "KakaoTalk" || name == "카카오톡"
        }
    }

    private static func focusedWindow(_ app: AXUIElement) -> AXUIElement? {
        copyAttribute(app, kAXFocusedWindowAttribute).map { unsafeBitCast($0, to: AXUIElement.self) }
    }

    private static func firstWindow(_ app: AXUIElement) -> AXUIElement? {
        guard let value = copyAttribute(app, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        return value.first
    }

    private static func findElement(in root: AXUIElement, roles: Set<String>, maxDepth: Int) -> AXUIElement? {
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var visited = 0
        while !queue.isEmpty, visited < 400 {
            let (element, depth) = queue.removeFirst()
            visited += 1
            if let role = stringAttribute(element, kAXRoleAttribute), roles.contains(role) {
                return element
            }
            if depth < maxDepth {
                for child in children(element) {
                    queue.append((child, depth + 1))
                }
            }
        }
        return nil
    }

    private static func findSendButton(in root: AXUIElement, maxDepth: Int) -> AXUIElement? {
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var visited = 0
        while !queue.isEmpty, visited < 500 {
            let (element, depth) = queue.removeFirst()
            visited += 1
            if stringAttribute(element, kAXRoleAttribute) == kAXButtonRole {
                let title = (stringAttribute(element, kAXTitleAttribute) ?? "").lowercased()
                let description = (stringAttribute(element, kAXDescriptionAttribute) ?? "").lowercased()
                if title.contains("전송") || description.contains("전송") || title == "send" {
                    return element
                }
            }
            if depth < maxDepth {
                for child in children(element) {
                    queue.append((child, depth + 1))
                }
            }
        }
        return nil
    }

    private static func children(_ element: AXUIElement) -> [AXUIElement] {
        guard let value = copyAttribute(element, kAXChildrenAttribute) else { return [] }
        return value as? [AXUIElement] ?? []
    }

    private static func copyAttribute(_ element: AXUIElement, _ attribute: String) -> CFTypeRef? {
        var value: CFTypeRef?
        guard AXUIElementCopyAttributeValue(element, attribute as CFString, &value) == .success else {
            return nil
        }
        return value
    }

    private static func stringAttribute(_ element: AXUIElement, _ attribute: String) -> String? {
        copyAttribute(element, attribute) as? String
    }
}
