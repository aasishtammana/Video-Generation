import SwiftUI
import UIKit

/// Colours, gradients and reusable styles for TripReel's look: dark, cinematic, sunset accents.
enum Theme {
    static let background = Color(red: 0.035, green: 0.035, blue: 0.05)
    static let card = Color.white.opacity(0.06)
    static let cardBorder = Color.white.opacity(0.09)
    static let secondaryText = Color.white.opacity(0.6)

    static let sunsetColors: [Color] = [
        Color(red: 1.00, green: 0.62, blue: 0.24),
        Color(red: 1.00, green: 0.30, blue: 0.45),
        Color(red: 0.62, green: 0.30, blue: 1.00),
    ]
    static let accent = Color(red: 1.00, green: 0.36, blue: 0.42)

    static var sunset: LinearGradient {
        LinearGradient(colors: sunsetColors, startPoint: .leading, endPoint: .trailing)
    }

    static var sunsetDiagonal: LinearGradient {
        LinearGradient(colors: sunsetColors, startPoint: .topLeading, endPoint: .bottomTrailing)
    }

    static func display(_ size: CGFloat) -> Font {
        .system(size: size, weight: .heavy, design: .rounded)
    }

    static func haptic(_ style: UIImpactFeedbackGenerator.FeedbackStyle = .light) {
        UIImpactFeedbackGenerator(style: style).impactOccurred()
    }

    static func success() {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
    }
}

/// Slowly drifting glow blobs behind the content.
struct AuroraBackground: View {
    @State private var animate = false

    var body: some View {
        ZStack {
            Theme.background
            Circle()
                .fill(Theme.sunsetColors[0].opacity(0.35))
                .frame(width: 420, height: 420)
                .blur(radius: 110)
                .offset(x: animate ? -120 : -40, y: animate ? -300 : -220)
            Circle()
                .fill(Theme.sunsetColors[1].opacity(0.30))
                .frame(width: 380, height: 380)
                .blur(radius: 120)
                .offset(x: animate ? 140 : 60, y: animate ? -40 : -120)
            Circle()
                .fill(Theme.sunsetColors[2].opacity(0.30))
                .frame(width: 460, height: 460)
                .blur(radius: 130)
                .offset(x: animate ? -60 : 40, y: animate ? 340 : 260)
        }
        .ignoresSafeArea()
        .onAppear {
            withAnimation(.easeInOut(duration: 9).repeatForever(autoreverses: true)) {
                animate = true
            }
        }
    }
}

/// Big gradient call-to-action button.
struct GlowButtonStyle: ButtonStyle {
    var enabled: Bool = true

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 18, weight: .bold, design: .rounded))
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .padding(.vertical, 18)
            .background(
                Capsule()
                    .fill(enabled ? AnyShapeStyle(Theme.sunset) : AnyShapeStyle(Color.white.opacity(0.12)))
            )
            .shadow(color: enabled ? Theme.sunsetColors[1].opacity(0.55) : .clear, radius: 18, y: 8)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Small round glass button used in toolbars and action rows.
struct GlassButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.system(size: 15, weight: .semibold, design: .rounded))
            .foregroundStyle(.white)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Theme.cardBorder))
            .scaleEffect(configuration.isPressed ? 0.95 : 1)
            .animation(.spring(response: 0.25, dampingFraction: 0.6), value: configuration.isPressed)
    }
}

/// Rounded translucent card.
struct CardModifier: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(18)
            .background(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .fill(Theme.card)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(Theme.cardBorder)
            )
    }
}

extension View {
    func card() -> some View { modifier(CardModifier()) }
}

/// A selectable pill ("15s", "Last 7 days"...).
struct Chip: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button {
            Theme.haptic()
            action()
        } label: {
            Text(title)
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .foregroundStyle(selected ? Color.black : Color.white)
                .background(
                    Capsule().fill(selected ? AnyShapeStyle(Color.white) : AnyShapeStyle(Theme.card))
                )
                .overlay(Capsule().stroke(selected ? Color.clear : Theme.cardBorder))
        }
        .buttonStyle(.plain)
        .animation(.spring(response: 0.3, dampingFraction: 0.7), value: selected)
    }
}

struct SectionLabel: View {
    let text: String

    var body: some View {
        Text(text.uppercased())
            .font(.system(size: 12, weight: .bold, design: .rounded))
            .tracking(1.6)
            .foregroundStyle(Theme.secondaryText)
    }
}

/// Circular gradient progress ring.
struct ProgressRing: View {
    let progress: Double
    var lineWidth: CGFloat = 10

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color.white.opacity(0.08), lineWidth: lineWidth)
            Circle()
                .trim(from: 0, to: max(0.001, min(1, progress)))
                .stroke(
                    AngularGradient(colors: Theme.sunsetColors + [Theme.sunsetColors[0]], center: .center),
                    style: StrokeStyle(lineWidth: lineWidth, lineCap: .round)
                )
                .rotationEffect(.degrees(-90))
                .animation(.easeOut(duration: 0.3), value: progress)
        }
    }
}
