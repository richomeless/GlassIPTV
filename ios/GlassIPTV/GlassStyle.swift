import SwiftUI
import UIKit

// نفس ألوان نسخة الأندرويد (DarkPal / LightPal)
struct Pal {
    let dark: Bool
    let bg1: Color
    let bg2: Color
    let blob1: Color
    let blob2: Color
    let text: Color
    let textDim: Color
    let chipHi: Color

    static func of(_ scheme: ColorScheme) -> Pal {
        if scheme == .dark {
            return Pal(dark: true,
                       bg1: Color(red: 0.016, green: 0.020, blue: 0.031),
                       bg2: Color(red: 0.047, green: 0.055, blue: 0.094),
                       blob1: Color(red: 0.294, green: 0.227, blue: 0.659).opacity(0.40),
                       blob2: Color(red: 0.039, green: 0.424, blue: 0.580).opacity(0.33),
                       text: .white, textDim: .white.opacity(0.65),
                       chipHi: .white.opacity(0.22))
        }
        return Pal(dark: false,
                   bg1: Color(red: 0.949, green: 0.957, blue: 0.984),
                   bg2: Color(red: 0.890, green: 0.906, blue: 0.965),
                   blob1: Color(red: 0.549, green: 0.482, blue: 1.0).opacity(0.33),
                   blob2: Color(red: 0.345, green: 0.714, blue: 0.910).opacity(0.27),
                   text: Color(red: 0.071, green: 0.078, blue: 0.110),
                   textDim: Color(red: 0.071, green: 0.078, blue: 0.110).opacity(0.6),
                   chipHi: Color(red: 0.357, green: 0.424, blue: 1.0).opacity(0.20))
    }
}

struct GlassBackground: View {
    @Environment(\.colorScheme) private var scheme
    var body: some View {
        let pal = Pal.of(scheme)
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

// زجاج مصنفر أصلي: مادة النظام تموّه اللي وراها كل فريم
struct GlassModifier: ViewModifier {
    var radius: CGFloat = 24
    var tint: Color? = nil
    func body(content: Content) -> some View {
        content
            .background {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(.ultraThinMaterial)
                if let tint {
                    RoundedRectangle(cornerRadius: radius, style: .continuous).fill(tint)
                }
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(LinearGradient(colors: [.white.opacity(0.20), .white.opacity(0.05)],
                                         startPoint: .topLeading, endPoint: .bottomTrailing))
            }
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(LinearGradient(colors: [.white.opacity(0.65), .white.opacity(0.10), .white.opacity(0.40)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing),
                                  lineWidth: 1)
            }
            .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
    }
}

extension View {
    func glass(_ radius: CGFloat = 24, tint: Color? = nil) -> some View {
        modifier(GlassModifier(radius: radius, tint: tint))
    }
}

// زر زجاجي ينكمش وقت الضغط مثل نسخة الأندرويد
struct GlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed ? 0.88 : 1)
            .animation(.spring(response: 0.28, dampingFraction: 0.62), value: configuration.isPressed)
    }
}

enum Haptics {
    static var enabled = true
    static func tap() {
        guard enabled else { return }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }
    static func success() {
        guard enabled else { return }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

extension Font {
    static func app(_ size: CGFloat, bold: Bool = false) -> Font {
        .custom(bold ? "InstrumentSans-Bold" : "InstrumentSans-Regular", size: size)
    }
    static func title(_ size: CGFloat) -> Font {
        .custom("Tektur-Medium", size: size)
    }
}
