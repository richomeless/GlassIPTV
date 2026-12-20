import SwiftUI
import UIKit

// ───────────────────────────────────────────────────────────────
// الألوان: نفس DarkPal / LightPal / monoPal في نسخة الأندرويد
// ───────────────────────────────────────────────────────────────

extension Color {
    init(hex: UInt32, alpha: Double = 1) {
        self.init(.sRGB,
                  red: Double((hex >> 16) & 255) / 255,
                  green: Double((hex >> 8) & 255) / 255,
                  blue: Double(hex & 255) / 255,
                  opacity: alpha)
    }
}

struct Pal {
    let dark: Bool
    let bg1: Color, bg2: Color, blob1: Color, blob2: Color
    let text: Color, textDim: Color
    let chipHi: Color
    let accent: Color
    let tileFill: [Color]
    let tileStroke: [Color]

    static func make(dark: Bool, mono: Bool) -> Pal {
        let darkStroke = [Color.white.opacity(0.65), Color.white.opacity(0.10), Color.white.opacity(0.40)]
        let darkFill = [Color.white.opacity(0.20), Color.white.opacity(0.06)]
        if mono {
            if dark {
                return Pal(dark: true, bg1: Color(hex: 0x000000), bg2: Color(hex: 0x0E0E0E),
                           blob1: Color.white.opacity(0.19), blob2: Color.white.opacity(0.12),
                           text: Color(hex: 0xF2F2F2), textDim: Color(hex: 0xF2F2F2, alpha: 0.62),
                           chipHi: Color.white.opacity(0.20), accent: .white,
                           tileFill: darkFill, tileStroke: darkStroke)
            }
            return Pal(dark: false, bg1: Color(hex: 0xF5F5F5), bg2: Color(hex: 0xE6E6E6),
                       blob1: Color.black.opacity(0.15), blob2: Color.black.opacity(0.09),
                       text: Color(hex: 0x111111), textDim: Color(hex: 0x111111, alpha: 0.6),
                       chipHi: Color.black.opacity(0.12), accent: Color(hex: 0x222222),
                       tileFill: [Color.white.opacity(0.80), Color.white.opacity(0.42)],
                       tileStroke: [Color.white.opacity(0.95), Color(hex: 0x8C8C8C, alpha: 0.30), Color.white.opacity(0.75)])
        }
        if dark {
            return Pal(dark: true, bg1: Color(hex: 0x040508), bg2: Color(hex: 0x0C0E18),
                       blob1: Color(hex: 0x4B3AA8, alpha: 0.40), blob2: Color(hex: 0x0A6C94, alpha: 0.33),
                       text: .white, textDim: Color.white.opacity(0.65),
                       chipHi: Color.white.opacity(0.22), accent: .white,
                       tileFill: darkFill, tileStroke: darkStroke)
        }
        return Pal(dark: false, bg1: Color(hex: 0xF2F4FB), bg2: Color(hex: 0xE3E7F6),
                   blob1: Color(hex: 0x8C7BFF, alpha: 0.33), blob2: Color(hex: 0x58B6E8, alpha: 0.27),
                   text: Color(hex: 0x12141C), textDim: Color(hex: 0x12141C, alpha: 0.6),
                   chipHi: Color(hex: 0x5B6CFF, alpha: 0.20), accent: Color(hex: 0x3F4BD6),
                   tileFill: [Color.white.opacity(0.80), Color.white.opacity(0.42)],
                   tileStroke: [Color.white.opacity(0.95), Color(hex: 0x8E98BD, alpha: 0.30), Color.white.opacity(0.75)])
    }
}

private struct PalKey: EnvironmentKey {
    static let defaultValue = Pal.make(dark: true, mono: false)
}

extension EnvironmentValues {
    var pal: Pal {
        get { self[PalKey.self] }
        set { self[PalKey.self] = newValue }
    }
}

// ───────────────────────────────────────────────────────────────
// الخلفية: ثابتة تماماً (تدرج + بقعتين) فما تكلّف شي وقت التمرير
// ───────────────────────────────────────────────────────────────

struct GlassBackground: View {
    @Environment(\.pal) private var pal
    var body: some View {
        ZStack {
            LinearGradient(colors: [pal.bg1, pal.bg2], startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [pal.blob1, .clear], center: UnitPoint(x: 0.1, y: 0.05),
                           startRadius: 0, endRadius: 420)
            RadialGradient(colors: [pal.blob2, .clear], center: UnitPoint(x: 0.95, y: 0.95),
                           startRadius: 0, endRadius: 420)
        }
        .ignoresSafeArea()
    }
}

// ───────────────────────────────────────────────────────────────
// زجاج خفيف للبطاقات والشيبس: بدون أي تمويه حي، عشان القائمة تبقى سلسة
// ───────────────────────────────────────────────────────────────

struct TileGlass: ViewModifier {
    let radius: CGFloat
    var tint: Color?
    @Environment(\.pal) private var pal

    func body(content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        content
            .background {
                ZStack {
                    shape.fill(LinearGradient(colors: pal.tileFill, startPoint: .topLeading, endPoint: .bottomTrailing))
                    if let tint { shape.fill(tint) }
                }
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: pal.tileStroke, startPoint: .topLeading,
                                                  endPoint: .bottomTrailing), lineWidth: 1)
            }
    }
}

// ───────────────────────────────────────────────────────────────
// الزجاج المصنفر الحقيقي (للهيدر وأزرار المشغّل فقط):
// iOS 26 = Liquid Glass الأصلي، وقبله مادة النظام الجاهزة. النظام هو اللي يموّه، بدون ما نلمس الفيديو.
// ───────────────────────────────────────────────────────────────

struct Frost<S: InsettableShape>: ViewModifier {
    let shape: S
    var tint: Color?
    var interactive: Bool

    func body(content: Content) -> some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            content.glassEffect(Self.style(tint: tint, interactive: interactive), in: shape)
        } else {
            legacy(content)
        }
        #else
        legacy(content)
        #endif
    }

    #if compiler(>=6.2)
    @available(iOS 26.0, *)
    private static func style(tint: Color?, interactive: Bool) -> Glass {
        var g = Glass.regular
        if let tint { g = g.tint(tint) }
        if interactive { g = g.interactive() }
        return g
    }
    #endif

    private func legacy(_ content: Content) -> some View {
        content
            .background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if let tint { shape.fill(tint) }
                    shape.fill(LinearGradient(colors: [Color.white.opacity(0.18), Color.white.opacity(0.04)],
                                              startPoint: .top, endPoint: .bottom))
                }
            }
            .overlay {
                shape.strokeBorder(LinearGradient(colors: [Color.white.opacity(0.62), Color.white.opacity(0.10),
                                                           Color.white.opacity(0.36)],
                                                  startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1)
            }
            .clipShape(shape)
    }
}

// يجمع عناصر زجاجية متجاورة (على iOS 26 تتمازج مع بعض مثل الزجاج الحقيقي)
struct FrostGroup<Content: View>: View {
    var spacing: CGFloat = 10
    @ViewBuilder var content: () -> Content

    var body: some View {
        #if compiler(>=6.2)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content() }
        } else {
            content()
        }
        #else
        content()
        #endif
    }
}

extension View {
    func tileGlass(_ radius: CGFloat = 22, tint: Color? = nil) -> some View {
        modifier(TileGlass(radius: radius, tint: tint))
    }
    func frost<S: InsettableShape>(_ shape: S, tint: Color? = nil, interactive: Bool = true) -> some View {
        modifier(Frost(shape: shape, tint: tint, interactive: interactive))
    }
}

// ينكمش وقت الضغط ويرتد مثل زر الأندرويد، مع هزة خفيفة
struct GlassPress: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.9 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.58), value: configuration.isPressed)
            .onChange(of: configuration.isPressed) { _, pressed in
                if pressed { Haptics.tap() }
            }
    }
}

enum Haptics {
    static var enabled = true
    private static let light = UIImpactFeedbackGenerator(style: .light)
    private static let notif = UINotificationFeedbackGenerator()
    private static let sel = UISelectionFeedbackGenerator()

    static func tap() { if enabled { light.impactOccurred() } }
    static func success() { if enabled { notif.notificationOccurred(.success) } }
    static func tick() { if enabled { sel.selectionChanged() } }
}

extension Font {
    static func app(_ size: CGFloat, bold: Bool = false) -> Font {
        .custom(bold ? "InstrumentSans-Bold" : "InstrumentSans-Regular", size: size)
    }
    static func title(_ size: CGFloat) -> Font {
        .custom("Tektur-Medium", size: size)
    }
}
