import SwiftUI

/// Progress screen for analysing shots and for rendering (with a live peek at the frames).
struct WorkingView: View {
    enum Mode {
        case analyzing, rendering
    }

    @EnvironmentObject var model: AppModel
    let mode: Mode
    @State private var tipIndex = 0
    @State private var pulse = false

    private let analyzingTips = [
        "Checking sharpness",
        "Spotting near-duplicates",
        "Finding faces and smiles",
        "Reading the light",
        "Looking for the best moment in each video",
    ]
    private let renderingTips = [
        "Cutting on the beat",
        "Adding camera moves",
        "Whipping between shots",
        "Animating your title",
        "Colour grading",
    ]

    private var tips: [String] { mode == .analyzing ? analyzingTips : renderingTips }

    var body: some View {
        ZStack {
            AuroraBackground()
            VStack(spacing: 28) {
                Spacer(minLength: 20)
                if mode == .rendering {
                    renderPeek
                } else {
                    ring
                }
                VStack(spacing: 10) {
                    Text(mode == .analyzing ? "Finding your best shots" : "Making your reel")
                        .font(Theme.display(28))
                        .multilineTextAlignment(.center)
                    Text(tips[tipIndex % tips.count])
                        .font(.system(size: 16, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryText)
                        .id(tipIndex)
                        .transition(.asymmetric(insertion: .move(edge: .bottom).combined(with: .opacity),
                                                removal: .opacity))
                    Text(model.progressText)
                        .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
                        .foregroundStyle(Theme.secondaryText.opacity(0.8))
                }
                .padding(.horizontal, 30)
                Spacer()
                if mode == .rendering {
                    Label("Keep TripReel open while it renders", systemImage: "iphone")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryText)
                }
                Button("Cancel") {
                    Theme.haptic()
                    model.cancel()
                }
                .buttonStyle(GlassButtonStyle())
                .padding(.bottom, 20)
            }
        }
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 2_200_000_000)
                withAnimation(.spring(response: 0.5, dampingFraction: 0.8)) { tipIndex += 1 }
            }
        }
        .onAppear {
            withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) { pulse = true }
        }
    }

    private var ring: some View {
        ZStack {
            Circle()
                .fill(Theme.sunsetDiagonal)
                .frame(width: 150, height: 150)
                .blur(radius: 60)
                .opacity(pulse ? 0.55 : 0.25)
            ProgressRing(progress: model.progress, lineWidth: 12)
                .frame(width: 200, height: 200)
            VStack(spacing: 2) {
                Text("\(Int((model.progress * 100).rounded()))%")
                    .font(Theme.display(44).monospacedDigit())
                Image(systemName: "sparkles")
                    .foregroundStyle(Theme.sunset)
            }
        }
    }

    private var renderPeek: some View {
        ZStack(alignment: .bottom) {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .fill(Color.white.opacity(0.05))
            if let frame = model.livePreview {
                Image(uiImage: frame)
                    .resizable()
                    .scaledToFill()
                    .transition(.opacity)
            }
            // Progress bar along the bottom of the peek.
            GeometryReader { geo in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18))
                    Capsule().fill(Theme.sunset)
                        .frame(width: geo.size.width * CGFloat(min(1, max(0, model.progress))))
                        .animation(.easeOut(duration: 0.3), value: model.progress)
                }
            }
            .frame(height: 6)
            .padding(16)
        }
        .frame(width: 220, height: 391)
        .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Theme.cardBorder))
        .shadow(color: Theme.sunsetColors[1].opacity(pulse ? 0.45 : 0.2), radius: 40)
    }
}
