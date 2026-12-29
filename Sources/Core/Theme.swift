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
            ? Color.primary.opacity(0.05)
            : Color(nsColor: .controlBackgroundColor).opacity(0.92)
    }
    static var border: Color {
        ThemeManager.shared.current.isGlass
            ? Color.primary.opacity(0.09)
            : Color.primary.opacity(0.10)
    }
    static var subtleHighlight: Color {
        Color.white.opacity(ThemeManager.shared.current.isGlass ? 0.14 : 0.06)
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

// MARK: - Shared Design-System Primitives (matching PerformanceView quality)

enum NoticeTone {
    case warning
    case error
    case info
    case success

    var color: Color {
        switch self {
        case .warning: return .orange
        case .error: return .red
        case .info: return Theme.accent
        case .success: return .green
        }
    }

    var defaultIcon: String {
        switch self {
        case .warning: return "exclamationmark.triangle.fill"
        case .error: return "xmark.octagon.fill"
        case .info: return "info.circle.fill"
        case .success: return "checkmark.circle.fill"
        }
    }
}

/// Unified page header bar with title, subtitle, optional trailing controls, and subtle divider.
struct PageHeader<Trailing: View>: View {
    let title: String
    let subtitle: String?
    @ViewBuilder var trailing: () -> Trailing

    init(
        _ title: String,
        subtitle: String? = nil,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() }
    ) {
        self.title = title
        self.subtitle = subtitle
        self.trailing = trailing
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(alignment: .center, spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.system(size: 20, weight: .bold, design: .rounded))
                    if let subtitle, !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                }
                Spacer(minLength: 8)
                trailing()
            }
            .padding(.horizontal, 24)
            .padding(.top, 20)
            .padding(.bottom, 14)

            Divider().opacity(0.6)
        }
    }
}

/// Clean card container matching PerformanceView (`12 pt` continuous radius, subtle fill + hairline border).
struct SectionSurface<Content: View>: View {
    var title: String? = nil
    var systemImage: String? = nil
    var padding: CGFloat = 16
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let title {
                if let systemImage {
                    Label(title, systemImage: systemImage)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                } else {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                }
            }
            content()
        }
        .padding(padding)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .fill(Theme.cardFill)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .strokeBorder(
                    LinearGradient(
                        colors: [Theme.subtleHighlight, Theme.border, Theme.border],
                        startPoint: .top,
                        endPoint: .bottom
                    ),
                    lineWidth: 0.75
                )
        )
    }
}

/// Compact inline notice banner with subtle tint and hairline border.
struct InlineNotice<Action: View>: View {
    let tone: NoticeTone
    let message: String
    var icon: String? = nil
    @ViewBuilder var action: () -> Action

    init(
        _ message: String,
        tone: NoticeTone = .warning,
        icon: String? = nil,
        @ViewBuilder action: @escaping () -> Action = { EmptyView() }
    ) {
        self.message = message
        self.tone = tone
        self.icon = icon
        self.action = action
    }

    var body: some View {
        HStack(alignment: .center, spacing: 9) {
            Image(systemName: icon ?? tone.defaultIcon)
                .font(.caption.weight(.semibold))
                .foregroundStyle(tone.color)
            Text(message)
                .font(.caption.weight(.medium))
                .foregroundStyle(tone == .warning || tone == .error ? tone.color : .primary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 4)
            action()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8.5)
        .background(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .fill(tone.color.opacity(0.09))
        )
        .overlay(
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(tone.color.opacity(0.26), lineWidth: 0.75)
        )
    }
}

/// Subtle capsule badge for counts, states, and tags.
struct StatusBadge: View {
    let text: String
    var color: Color = .secondary

    var body: some View {
        Text(text)
            .font(.caption2.weight(.semibold).monospacedDigit())
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(Capsule().fill(color.opacity(0.14)))
            .foregroundStyle(color)
    }
}

/// Consistent centered empty state with icon, title, concise description, and optional action.
struct EmptyStatePanel<Action: View>: View {
    let icon: String
    let title: String
    let message: String
    var minHeight: CGFloat = 200
    @ViewBuilder var action: () -> Action

    init(
        icon: String,
        title: String,
        message: String,
        minHeight: CGFloat = 200,
        @ViewBuilder action: @escaping () -> Action = { EmptyView() }
    ) {
        self.icon = icon
        self.title = title
        self.message = message
        self.minHeight = minHeight
        self.action = action
    }

    var body: some View {
        VStack(spacing: 8) {
            Image(systemName: icon)
                .font(.system(size: 28, weight: .light))
                .foregroundStyle(.tertiary)
            Text(title)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(message)
                .font(.caption)
                .foregroundStyle(.tertiary)
                .multilineTextAlignment(.center)
                .frame(maxWidth: 340)
            action()
                .padding(.top, 4)
        }
        .padding(24)
        .frame(maxWidth: .infinity, minHeight: minHeight, maxHeight: .infinity)
    }
}

/// Smooth, understated row hover tint matching PerformanceView.
struct SubtleHoverRow: ViewModifier {
    var cornerRadius: CGFloat = 0
    @State private var hovering = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .background(
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .fill(hovering ? Color.primary.opacity(0.038) : Color.clear)
            )
            .onHover { inside in
                if reduceMotion {
                    hovering = inside
                } else {
                    withAnimation(.easeOut(duration: 0.12)) {
                        hovering = inside
                    }
                }
            }
    }
}

/// Inline status confirmation text with subtle icon and fade transition.
struct InlineStatusText: View {
    let message: String
    var isWarning: Bool = false

    var body: some View {
        HStack(spacing: 5) {
            Image(systemName: isWarning ? "exclamationmark.circle.fill" : "checkmark.circle.fill")
                .font(.caption)
            Text(message)
                .font(.caption.weight(.medium))
                .lineLimit(2)
        }
        .foregroundStyle(isWarning ? Color.orange : Theme.accent)
        .transition(.opacity)
    }
}
