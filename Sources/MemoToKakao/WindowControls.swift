import AppKit
import SwiftUI

enum WindowControlKind {
    case close
    case miniaturize
    case zoom

    var color: Color {
        switch self {
        case .close:
            return Color(red: 1.00, green: 0.37, blue: 0.34)
        case .miniaturize:
            return Color(red: 1.00, green: 0.74, blue: 0.18)
        case .zoom:
            return Color(red: 0.16, green: 0.78, blue: 0.25)
        }
    }

    var symbol: String {
        switch self {
        case .close: return "xmark"
        case .miniaturize: return "minus"
        case .zoom: return "plus"
        }
    }

    var label: String {
        switch self {
        case .close: return L10n.t("닫기", "Close")
        case .miniaturize: return L10n.t("최소화", "Minimize")
        case .zoom: return L10n.t("확대", "Zoom")
        }
    }
}

/// 사진 속 신호등처럼 좌상단에 놓이는 Liquid Glass 윈도우 제어 버튼.
struct GlassWindowButton: View {
    let kind: WindowControlKind
    let action: () -> Void

    @State private var isHovering = false
    @Environment(\.controlActiveState) private var controlActiveState

    var body: some View {
        Button(action: action) {
            ZStack {
                if #available(macOS 26.0, *) {
                    Circle()
                        .fill(Color.clear)
                        .glassEffect(
                            .regular.tint(kind.color.opacity(0.78)).interactive(),
                            in: Circle()
                        )
                } else {
                    Circle().fill(kind.color)
                }

                if isHovering {
                    Image(systemName: kind.symbol)
                        .font(.system(size: 7, weight: .bold))
                        .foregroundStyle(Color.black.opacity(0.55))
                }
            }
            .frame(width: 12, height: 12)
            .overlay(Circle().strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5))
            .shadow(color: kind.color.opacity(0.28), radius: 2, y: 0.5)
            .opacity(controlActiveState == .inactive ? 0.55 : 1)
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .onHover { inside in
            withAnimation(.easeOut(duration: 0.12)) { isHovering = inside }
        }
        .help(kind.label)
        .accessibilityLabel(kind.label)
    }
}

/// 표준 신호등 자리에 글래스 버튼을 설치합니다.
/// 버튼은 타이틀바 위에 놓여 클릭이 정상 동작하고, 기존 신호등은 숨깁니다.
@MainActor
func installGlassWindowControls(on window: NSWindow) {
    guard #available(macOS 26.0, *) else { return }
    guard let close = window.standardWindowButton(.closeButton),
          let mini = window.standardWindowButton(.miniaturizeButton),
          let zoom = window.standardWindowButton(.zoomButton),
          let container = close.superview,
          let titlebar = container.superview else { return }

    let pairs: [(NSButton, WindowControlKind)] = [
        (close, .close),
        (mini, .miniaturize),
        (zoom, .zoom)
    ]

    // 신호등을 숨기기 전에 위치를 타이틀바 좌표로 변환해 둡니다.
    let frames = pairs.map { container.convert($0.0.frame, to: titlebar) }
    guard frames.allSatisfy({ $0.width > 0 && $0.height > 0 }) else { return }

    for (button, _) in pairs {
        button.isHidden = true
    }

    for ((_, kind), frame) in zip(pairs, frames) {
        let action: () -> Void
        switch kind {
        case .close:
            action = { [weak window] in window?.performClose(nil) }
        case .miniaturize:
            action = { [weak window] in window?.miniaturize(nil) }
        case .zoom:
            action = { [weak window] in window?.zoom(nil) }
        }

        let host = NSHostingView(rootView: GlassWindowButton(kind: kind, action: action))
        host.frame = frame
        host.autoresizingMask = []
        host.wantsLayer = true
        host.layer?.backgroundColor = NSColor.clear.cgColor
        host.layer?.isOpaque = false
        titlebar.addSubview(host)
    }
}
