import AppKit
import SwiftUI

enum AppTheme: String, CaseIterable, Identifiable {
    case liquidGlass = "liquid_glass"
    case teal = "teal"
    case sunset = "sunset"
    case amethyst = "amethyst"
    case emerald = "emerald"
    case ocean = "ocean"
    case mono = "mono"

    var id: String { rawValue }

    var name: String {
        switch self {
        case .liquidGlass: return "Liquid Glass"
        case .teal: return "Electric Teal"
        case .sunset: return "Vice Sunset"
        case .amethyst: return "Amethyst"
        case .emerald: return "Emerald"
        case .ocean: return "Cobalt"
        case .mono: return "Graphite"
        }
    }

    var subtitle: String {
        switch self {
        case .liquidGlass: return "Native macOS optical glass"
        case .teal: return "Cyan & teal over slate"
        case .sunset: return "Warm coral & amber"
        case .amethyst: return "Violet & magenta glow"
        case .emerald: return "Crisp mint & jade"
        case .ocean: return "Sapphire & ice blue"
        case .mono: return "Minimal silver & ink"
        }
    }

    var isGlass: Bool { self == .liquidGlass }

    var accent: Color {
        switch self {
        case .liquidGlass:
            return Color(nsColor: NSColor(name: nil) { look in
                look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(srgbRed: 0.32, green: 0.72, blue: 1.00, alpha: 1)
                    : NSColor(srgbRed: 0.00, green: 0.48, blue: 1.00, alpha: 1)
            })
        case .teal:
            return Color(nsColor: NSColor(name: nil) { look in
                look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(srgbRed: 0.18, green: 0.82, blue: 0.69, alpha: 1)
                    : NSColor(srgbRed: 0.05, green: 0.56, blue: 0.49, alpha: 1)
            })
        case .sunset:
            return Color(nsColor: NSColor(name: nil) { look in
                look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(srgbRed: 1.00, green: 0.42, blue: 0.56, alpha: 1)
                    : NSColor(srgbRed: 0.86, green: 0.24, blue: 0.40, alpha: 1)
            })
        case .amethyst:
            return Color(nsColor: NSColor(name: nil) { look in
                look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(srgbRed: 0.72, green: 0.52, blue: 1.00, alpha: 1)
                    : NSColor(srgbRed: 0.48, green: 0.26, blue: 0.86, alpha: 1)
            })
        case .emerald:
            return Color(nsColor: NSColor(name: nil) { look in
                look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(srgbRed: 0.26, green: 0.86, blue: 0.54, alpha: 1)
                    : NSColor(srgbRed: 0.08, green: 0.60, blue: 0.34, alpha: 1)
            })
        case .ocean:
            return Color(nsColor: NSColor(name: nil) { look in
                look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(srgbRed: 0.34, green: 0.66, blue: 1.00, alpha: 1)
                    : NSColor(srgbRed: 0.10, green: 0.42, blue: 0.88, alpha: 1)
            })
        case .mono:
            return Color(nsColor: NSColor(name: nil) { look in
                look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(srgbRed: 0.86, green: 0.88, blue: 0.92, alpha: 1)
                    : NSColor(srgbRed: 0.24, green: 0.26, blue: 0.30, alpha: 1)
            })
        }
    }

    var accentSecondary: Color {
        switch self {
        case .liquidGlass:
            return Color(nsColor: NSColor(name: nil) { look in
                look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(srgbRed: 0.50, green: 0.88, blue: 1.00, alpha: 1)
                    : NSColor(srgbRed: 0.18, green: 0.66, blue: 0.98, alpha: 1)
            })
        case .teal:
            return Color(nsColor: NSColor(name: nil) { look in
                look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(srgbRed: 0.22, green: 0.62, blue: 0.96, alpha: 1)
                    : NSColor(srgbRed: 0.09, green: 0.43, blue: 0.78, alpha: 1)
            })
        case .sunset:
            return Color(nsColor: NSColor(name: nil) { look in
                look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(srgbRed: 1.00, green: 0.68, blue: 0.28, alpha: 1)
                    : NSColor(srgbRed: 0.88, green: 0.46, blue: 0.10, alpha: 1)
            })
        case .amethyst:
            return Color(nsColor: NSColor(name: nil) { look in
                look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(srgbRed: 0.98, green: 0.44, blue: 0.82, alpha: 1)
                    : NSColor(srgbRed: 0.78, green: 0.22, blue: 0.62, alpha: 1)
            })
        case .emerald:
            return Color(nsColor: NSColor(name: nil) { look in
                look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(srgbRed: 0.18, green: 0.78, blue: 0.84, alpha: 1)
                    : NSColor(srgbRed: 0.04, green: 0.56, blue: 0.62, alpha: 1)
            })
        case .ocean:
            return Color(nsColor: NSColor(name: nil) { look in
                look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(srgbRed: 0.22, green: 0.86, blue: 0.96, alpha: 1)
                    : NSColor(srgbRed: 0.06, green: 0.62, blue: 0.78, alpha: 1)
            })
        case .mono:
            return Color(nsColor: NSColor(name: nil) { look in
                look.bestMatch(from: [.aqua, .darkAqua]) == .darkAqua
                    ? NSColor(srgbRed: 0.58, green: 0.61, blue: 0.66, alpha: 1)
                    : NSColor(srgbRed: 0.44, green: 0.46, blue: 0.52, alpha: 1)
            })
        }
    }

    var brandGradient: LinearGradient {
        LinearGradient(
            colors: [accent, accentSecondary],
            startPoint: .topLeading,
            endPoint: .bottomTrailing
        )
    }

    var foregroundOnAccent: Color {
        self == .mono ? Color(nsColor: .windowBackgroundColor) : .white
    }

    var swatchColors: [Color] {
        switch self {
        case .liquidGlass:
            return [Color(red: 0.28, green: 0.72, blue: 1.0), Color(red: 0.86, green: 0.94, blue: 1.0)]
        default:
            return [accent, accentSecondary]
        }
    }
}

final class ThemeManager: ObservableObject {
    static let shared = ThemeManager()

    private static let themeKey = "appTheme"
    private static let railSideKey = "railSide"

    @Published var current: AppTheme {
        didSet { UserDefaults.standard.set(current.rawValue, forKey: Self.themeKey) }
    }

    /// "left" or "right"
    @Published var railSide: String {
        didSet { UserDefaults.standard.set(railSide, forKey: Self.railSideKey) }
    }

    private init() {
        let saved = UserDefaults.standard.string(forKey: Self.themeKey) ?? AppTheme.liquidGlass.rawValue
        self.current = AppTheme(rawValue: saved) ?? .liquidGlass
        let side = UserDefaults.standard.string(forKey: Self.railSideKey) ?? "left"
        self.railSide = (side == "right") ? "right" : "left"
    }

    var isRightRail: Bool { railSide == "right" }
}

/// Static accessors backed by ThemeManager so existing views automatically stay in sync.
enum Theme {
    static var current: AppTheme { ThemeManager.shared.current }
    static var accent: Color { ThemeManager.shared.current.accent }
    static var accentSecondary: Color { ThemeManager.shared.current.accentSecondary }
    static var brandGradient: LinearGradient { ThemeManager.shared.current.brandGradient }
    static var surface: Color {
        ThemeManager.shared.current.isGlass
            ? Color.clear
            : Color(nsColor: .controlBackgroundColor)
    }
    /// Inner card / list fill: transparent tint on Liquid Glass, solid control background otherwise.
    static var cardFill: Color {
        ThemeManager.shared.current.isGlass
            ? Color.primary.opacity(0.045)
            : Color(nsColor: .controlBackgroundColor)
    }
    static var border: Color {
        ThemeManager.shared.current.isGlass
            ? Color.primary.opacity(0.08)
            : Color.primary.opacity(0.08)
    }
    static let navSpring = Animation.spring(response: 0.28, dampingFraction: 0.84)
    static let pageTransition = Animation.easeOut(duration: 0.18)
}

extension View {
    /// Applies real native macOS 26+ Liquid Glass as a static background layer
    /// so scrolling/animating child content never forces the glass surface to rebuild.
    @ViewBuilder
    func adaptiveGlassPanel(isGlass: Bool, cornerRadius: CGFloat = 20, interactive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if isGlass {
            if #available(macOS 26.0, *) {
                self.background {
                    Color.clear
                        .glassEffect(
                            interactive ? .clear.interactive() : .clear,
                            in: shape
                        )
                        .allowsHitTesting(false)
                }
            } else {
                self.background(.ultraThinMaterial, in: shape)
            }
        } else {
            self
                .background(Theme.surface.opacity(0.86), in: shape)
                .overlay(shape.strokeBorder(Theme.border, lineWidth: 1))
        }
    }

    /// Applies lightweight tinted Liquid Glass to buttons/pills on macOS 26+.
    @ViewBuilder
    func adaptiveGlassPill(isGlass: Bool, tint: Color, cornerRadius: CGFloat = 12, interactive: Bool = false) -> some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        if isGlass {
            if #available(macOS 26.0, *) {
                self.glassEffect(
                    interactive ? .regular.tint(tint).interactive() : .regular.tint(tint),
                    in: shape
                )
            } else {
                self.background(tint.gradient, in: shape)
            }
        } else {
            self.background(Theme.brandGradient, in: shape)
        }
    }

    /// Groups sibling Liquid Glass elements so they merge and refract together natively.
    @ViewBuilder
    func adaptiveGlassGroup(isGlass: Bool, spacing: CGFloat = 12) -> some View {
        if isGlass {
            if #available(macOS 26.0, *) {
                GlassEffectContainer(spacing: spacing) {
                    self
                }
            } else {
                self
            }
        } else {
            self
        }
    }
}

/// Behind-window translucency helper for macOS 15 fallback or clear desktop bleed.
struct ClearWindowBackdrop: NSViewRepresentable {
    func makeNSView(context: Context) -> NSVisualEffectView {
        let view = NSVisualEffectView()
        view.material = .underWindowBackground
        view.blendingMode = .behindWindow
        view.state = .active
        return view
    }

    func updateNSView(_ view: NSVisualEffectView, context: Context) {
        view.state = .active
    }
}
