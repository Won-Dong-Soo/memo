import SwiftUI
import AppKit

enum AppLanguage: String, CaseIterable, Identifiable {
    case system
    case korean
    case english

    var id: String { rawValue }

    var label: String {
        switch self {
        case .system: return L10n.t("시스템", "System")
        case .korean: return "한국어"
        case .english: return "English"
        }
    }
}

enum L10n {
    private static let key = "appLanguage"

    static var language: AppLanguage {
        get { AppLanguage(rawValue: UserDefaults.standard.string(forKey: key) ?? "system") ?? .system }
        set { UserDefaults.standard.set(newValue.rawValue, forKey: key) }
    }

    static var isEnglish: Bool {
        switch language {
        case .english:
            return true
        case .korean:
            return false
        case .system:
            return !(Locale.preferredLanguages.first ?? "en").lowercased().hasPrefix("ko")
        }
    }

    static func t(_ korean: String, _ english: String) -> String {
        isEnglish ? english : korean
    }
}

extension View {
    /// macOS 26+에서는 Liquid Glass, 이전 버전에서는 초박막 머티리얼로 대체합니다.
    @ViewBuilder
    func memoGlassPanel(cornerRadius: CGFloat = 26, tint: Color = Color.accentColor.opacity(0.10)) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular.tint(tint), in: shape)
        } else {
            self
                .background(.ultraThinMaterial, in: shape)
                .overlay(shape.strokeBorder(Color.white.opacity(0.12), lineWidth: 1))
        }
    }

    @ViewBuilder
    func memoGlassCard(cornerRadius: CGFloat = 20) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if #available(macOS 26.0, *) {
            self.glassEffect(.regular, in: shape)
        } else {
            self
                .background(Color.primary.opacity(0.045), in: shape)
                .overlay(shape.strokeBorder(Color.primary.opacity(0.08), lineWidth: 1))
        }
    }

    @ViewBuilder
    func memoGlassButton(prominent: Bool = false) -> some View {
        if #available(macOS 26.0, *) {
            if prominent {
                self.buttonStyle(.glassProminent)
            } else {
                self.buttonStyle(.glass)
            }
        } else {
            if prominent {
                self.buttonStyle(.borderedProminent)
            } else {
                self.buttonStyle(.bordered)
            }
        }
    }
}
