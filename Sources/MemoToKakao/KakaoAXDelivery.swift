import AppKit
import ApplicationServices

/// ③ 전달 사다리 Tier 1: AXUIElement로 카카오톡 "나와의 채팅" 입력창에 값을 넣고 전송 버튼을 누릅니다.
/// 실험적 기능이며, 설정에서 명시적으로 켠 경우에만 시도합니다.
/// - "나와의 채팅" 창인지 확인한 뒤에만 입력합니다. 확인할 수 없으면 Tier 3으로 폴백합니다.
/// - 카카오톡을 활성화하지 않아 포커스 에코를 깨지 않습니다.
/// - 전송 후 입력창이 비워졌거나 같은 텍스트의 말풍선이 생겼는지 확인합니다.
enum KakaoAXDelivery {
    /// 비동기 함수이므로 MainActor 밖(협력 스레드)에서 실행됩니다. AX 순회와 대기가 UI를 멈추지 않습니다.
    static func send(text: String) async -> Bool {
        guard AXIsProcessTrusted(), let app = kakaoApp() else { return false }
        let axApp = AXUIElementCreateApplication(app.processIdentifier)

        guard let window = myChatWindow(axApp),
              let input = findInput(in: window),
              let sendButton = findSendButton(in: window) else {
            return false
        }

        guard AXUIElementSetAttributeValue(input, kAXValueAttribute as CFString, text as CFString) == .success else {
            return false
        }

        // 입력값이 실제로 반영됐는지 확인합니다.
        let reflected = (stringAttribute(input, kAXValueAttribute) ?? "")
            .contains(String(text.prefix(24)))
        guard reflected else { return false }

        // 앱이 값을 처리할 짧은 여유를 준 뒤 전송합니다.
        try? await Task.sleep(nanoseconds: 100_000_000)
        guard AXUIElementPerformAction(sendButton, kAXPressAction as CFString) == .success else {
            return false
        }

        // 전송 반영 확인: 입력창이 비워졌거나 같은 텍스트의 말풍선이 나타나야 성공입니다.
        try? await Task.sleep(nanoseconds: 350_000_000)
        let inputAfter = (stringAttribute(input, kAXValueAttribute) ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        if inputAfter.isEmpty { return true }
        return containsSentBubble(in: window, text: text)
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

    /// "나와의 채팅" 창만 대상으로 합니다. 제목이나 선택된 채팅에서 확인할 수 없으면
    /// 잘못된 방에 보내지 않도록 Tier 1을 포기합니다.
    private static func myChatWindow(_ app: AXUIElement) -> AXUIElement? {
        guard let windows = copyAttribute(app, kAXWindowsAttribute) as? [AXUIElement] else { return nil }
        return windows.first(where: isMyChatWindow)
    }

    private static func isMyChatWindow(_ window: AXUIElement) -> Bool {
        for attribute in [kAXTitleAttribute, kAXDescriptionAttribute] {
            if let value = stringAttribute(window, attribute), matchesMyChat(value) {
                return true
            }
        }
        return hasSelectedMyChat(in: window)
    }

    private static func hasSelectedMyChat(in window: AXUIElement) -> Bool {
        let candidates = findElements(
            in: window,
            roles: ["AXRow", "AXCell", "AXStaticText", "AXButton", "AXGroup"],
            maxDepth: 10,
            maxItems: 800
        )
        for element in candidates {
            let values = [kAXTitleAttribute, kAXValueAttribute, kAXDescriptionAttribute]
                .compactMap { stringAttribute(element, $0) }
            guard values.contains(where: matchesMyChat) else { continue }

            // 채팅 목록의 제목이 자식 StaticText에 있고 선택 상태는 부모 Row에 있는 경우를 위해
            // 위로 몇 단계 올라가며 selected/focused를 확인합니다.
            var current = element
            for _ in 0..<4 {
                if boolAttribute(current, kAXSelectedAttribute) == true { return true }
                if boolAttribute(current, kAXFocusedAttribute) == true { return true }
                guard let parentValue = copyAttribute(current, kAXParentAttribute) else { break }
                current = unsafeBitCast(parentValue, to: AXUIElement.self)
            }
        }
        return false
    }

    private static func matchesMyChat(_ value: String) -> Bool {
        let normalized = value
            .replacingOccurrences(of: " ", with: "")
            .replacingOccurrences(of: "\u{00a0}", with: "")
            .replacingOccurrences(of: "\n", with: "")
            .lowercased()
        return normalized.contains("나와의채팅") || normalized.contains("mychat")
    }

    /// 검색창이 아니라 메시지 입력창을 우선 선택합니다.
    private static func findInput(in root: AXUIElement) -> AXUIElement? {
        let candidates = findElements(
            in: root,
            roles: ["AXTextArea", "AXTextField"],
            maxDepth: 10,
            maxItems: 700
        )
        let withPlaceholder = candidates.first { element in
            let placeholder = (stringAttribute(element, kAXPlaceholderValueAttribute) ?? "").lowercased()
            return placeholder.contains("메시지") || placeholder.contains("message")
        }
        if let withPlaceholder { return withPlaceholder }
        return candidates.first { stringAttribute($0, kAXRoleAttribute) == kAXTextAreaRole }
            ?? candidates.first
    }

    private static func findSendButton(in root: AXUIElement) -> AXUIElement? {
        let buttons = findElements(in: root, roles: [kAXButtonRole], maxDepth: 10, maxItems: 700)
        return buttons.first { element in
            let title = (stringAttribute(element, kAXTitleAttribute) ?? "").lowercased()
            let description = (stringAttribute(element, kAXDescriptionAttribute) ?? "").lowercased()
            return title.contains("전송")
                || description.contains("전송")
                || title.contains("보내기")
                || description.contains("보내기")
                || title == "send"
                || description == "send"
        }
    }

    private static func containsSentBubble(in root: AXUIElement, text: String) -> Bool {
        let needle = String(text.prefix(24)).lowercased()
        guard !needle.isEmpty else { return false }
        let candidates = findElements(
            in: root,
            roles: ["AXStaticText", "AXHeading"],
            maxDepth: 10,
            maxItems: 900
        )
        return candidates.contains { element in
            let values = [kAXValueAttribute, kAXTitleAttribute, kAXDescriptionAttribute]
                .compactMap { stringAttribute(element, $0) }
            return values.contains { $0.lowercased().contains(needle) }
        }
    }

    private static func findElements(
        in root: AXUIElement,
        roles: Set<String>,
        maxDepth: Int,
        maxItems: Int
    ) -> [AXUIElement] {
        var queue: [(AXUIElement, Int)] = [(root, 0)]
        var result: [AXUIElement] = []
        var visited = 0
        while !queue.isEmpty, visited < maxItems {
            let (element, depth) = queue.removeFirst()
            visited += 1
            if let role = stringAttribute(element, kAXRoleAttribute), roles.contains(role) {
                result.append(element)
            }
            if depth < maxDepth {
                for child in children(element) {
                    queue.append((child, depth + 1))
                }
            }
        }
        return result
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

    private static func boolAttribute(_ element: AXUIElement, _ attribute: String) -> Bool? {
        guard let value = copyAttribute(element, attribute) else { return nil }
        if let bool = value as? Bool { return bool }
        return (value as? NSNumber)?.boolValue
    }
}
