import AVKit
import SwiftUI

/// Plays the finished reel on a loop with Save / Share / Remix.
struct PreviewView: View {
    @EnvironmentObject var model: AppModel
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    @State private var saved = false
    @State private var saving = false
    @State private var muted = true
    @State private var showToast = false

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            AuroraBackground().opacity(0.6)

            VStack(spacing: 14) {
                topBar
                ZStack {
                    if let player {
                        PlayerSurface(player: player)
                            .aspectRatio(9 / 16, contentMode: .fit)
                            .clipShape(RoundedRectangle(cornerRadius: 26, style: .continuous))
                            .overlay(RoundedRectangle(cornerRadius: 26, style: .continuous).stroke(Theme.cardBorder))
                            .shadow(color: Theme.sunsetColors[1].opacity(0.35), radius: 30)
                            .onTapGesture { togglePlayback() }
                    }
                }
                .frame(maxHeight: .infinity)
                .padding(.horizontal, 24)

                if model.planEdited {
                    Button {
                        Theme.haptic(.medium)
                        player?.pause()
                        model.renderEdits()
                    } label: {
                        Label("You have edits that aren't rendered yet. Render now", systemImage: "play.fill")
                            .font(.system(size: 13, weight: .bold, design: .rounded))
                    }
                    .buttonStyle(GlassButtonStyle())
                }

                Text("Cuts land on a \(Int(model.settings.style.params.bpm)) BPM beat. Add a song with a similar tempo in Instagram.")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryText)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 30)

                actions
                    .padding(.horizontal, 18)
                    .padding(.bottom, 6)
            }

            if showToast {
                VStack {
                    Label("Saved to Photos", systemImage: "checkmark.circle.fill")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .padding(.horizontal, 18)
                        .padding(.vertical, 12)
                        .background(.ultraThinMaterial, in: Capsule())
                        .transition(.move(edge: .top).combined(with: .opacity))
                    Spacer()
                }
                .padding(.top, 60)
            }
        }
        .onAppear(perform: startPlayer)
        .onDisappear { player?.pause() }
        .fullScreenCover(isPresented: $model.editorOpen, onDismiss: { player?.play() }) {
            EditorView()
                .environmentObject(model)
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                Theme.haptic()
                player?.pause()
                model.editorOpen = true
            } label: {
                Label("Edit", systemImage: "slider.horizontal.3")
            }
            .buttonStyle(GlassButtonStyle())
            Spacer()
            Text("Your reel")
                .font(.system(size: 17, weight: .heavy, design: .rounded))
            Spacer()
            Button {
                Theme.haptic()
                player?.pause()
                model.startOver()
            } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .bold))
            }
            .buttonStyle(GlassButtonStyle())
        }
        .padding(.horizontal, 18)
        .padding(.top, 6)
    }

    private var actions: some View {
        HStack(spacing: 10) {
            Button {
                Task {
                    saving = true
                    saved = await model.saveToPhotos()
                    saving = false
                    if saved {
                        Theme.success()
                        withAnimation(.spring(response: 0.4, dampingFraction: 0.75)) { showToast = true }
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        withAnimation(.easeOut) { showToast = false }
                    }
                }
            } label: {
                Label(saved ? "Saved" : "Save", systemImage: saved ? "checkmark" : "arrow.down.to.line")
            }
            .buttonStyle(GlowButtonStyle(enabled: !saved))
            .disabled(saved || saving)

            if let url = model.outputURL {
                ShareLink(item: url) {
                    Image(systemName: "square.and.arrow.up")
                        .font(.system(size: 18, weight: .bold))
                        .frame(width: 26, height: 30)
                }
                .buttonStyle(GlassButtonStyle())
            }

            Button {
                Theme.haptic(.medium)
                player?.pause()
                model.remix()
            } label: {
                Image(systemName: "shuffle")
                    .font(.system(size: 18, weight: .bold))
                    .frame(width: 26, height: 30)
            }
            .buttonStyle(GlassButtonStyle())
        }
    }

    private func startPlayer() {
        saved = false
        guard let url = model.outputURL else { return }
        let item = AVPlayerItem(url: url)
        let queue = AVQueuePlayer()
        queue.isMuted = muted
        looper = AVPlayerLooper(player: queue, templateItem: item)
        player = queue
        queue.play()
    }

    private func togglePlayback() {
        guard let player else { return }
        if player.timeControlStatus == .playing {
            player.pause()
        } else {
            player.play()
        }
    }
}

/// A bare video layer (no system controls), so the reel looks like it will on Instagram.
struct PlayerSurface: UIViewRepresentable {
    let player: AVPlayer

    func makeUIView(context: Context) -> PlayerLayerView {
        let view = PlayerLayerView()
        view.playerLayer.player = player
        view.playerLayer.videoGravity = .resizeAspectFill
        view.backgroundColor = .black
        return view
    }

    func updateUIView(_ uiView: PlayerLayerView, context: Context) {
        uiView.playerLayer.player = player
    }
}

final class PlayerLayerView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}
