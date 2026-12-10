import AVFoundation
import Photos
import SwiftUI
import UIKit

// MARK: - The live player

/// The reel playing live, 9:16, with a loading ring, tap to play or pause, and a thin bar to scrub.
struct LiveStage: View {
    @ObservedObject var live: LivePlayer
    let height: CGFloat

    var body: some View {
        VStack(spacing: 6) {
            ZStack {
                LivePlayerView(player: live.player)
                if live.isLoading {
                    ProgressView()
                        .tint(.white)
                        .padding(12)
                        .background(.ultraThinMaterial, in: Circle())
                } else if !live.isPlaying {
                    Image(systemName: "play.fill")
                        .font(.system(size: 22, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(16)
                        .background(.black.opacity(0.35), in: Circle())
                        .allowsHitTesting(false)
                }
            }
            .aspectRatio(9 / 16, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(Theme.cardBorder))
            .contentShape(Rectangle())
            .onTapGesture {
                Theme.haptic()
                live.toggle()
            }
            .accessibilityLabel(live.isPlaying ? "Pause the reel" : "Play the reel")
            .accessibilityAddTraits(.isButton)

            ScrubBar(clock: live.clock) { live.seek($0) }
                .frame(width: max(60, (height - 30) * 9 / 16))
        }
        .frame(height: height)
        .frame(maxWidth: .infinity)
    }
}

/// Where playback is, and a place to drag to jump.
private struct ScrubBar: View {
    @ObservedObject var clock: PlayerClock
    let seek: (Double) -> Void

    var body: some View {
        GeometryReader { geo in
            let fraction = clock.duration > 0 ? min(1, max(0, clock.time / clock.duration)) : 0
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.14))
                Capsule().fill(Theme.sunset)
                    .frame(width: max(4, geo.size.width * fraction))
            }
            .frame(height: 4)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { value in
                guard clock.duration > 0, geo.size.width > 0 else { return }
                seek(min(1, max(0, value.location.x / geo.size.width)) * clock.duration)
            })
        }
        .frame(height: 18)
        .accessibilityLabel("Playback position")
    }
}

// MARK: - Bars

/// Back, the step's title, and undo / redo.
struct FlowTopBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        HStack(spacing: 10) {
            RoundButton(icon: "chevron.left", label: "Back") { model.back() }
            VStack(alignment: .leading, spacing: 1) {
                Text(titles.0)
                    .font(.system(size: 18, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                Text(titles.1)
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if [.style, .title, .edit].contains(model.phase) {
                RoundButton(icon: "arrow.uturn.backward", label: "Undo", enabled: model.canUndo) { model.undo() }
                RoundButton(icon: "arrow.uturn.forward", label: "Redo", enabled: model.canRedo) { model.redo() }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
    }

    private var titles: (String, String) {
        switch model.phase {
        case .shots:
            return ("Pick your shots", "\(model.included.count) picked · \(model.items.count) photos & videos")
        case .style:
            let length = model.plan.map { " · \(Int($0.duration.rounded())) s" } ?? ""
            return ("Choose a style", model.settings.style.title + length)
        case .title:
            return ("Name your trip", "It shows on the opening shot")
        case .edit:
            guard let plan = model.plan else { return ("Fine-tune your reel", "") }
            return ("Fine-tune your reel", "\(plan.segments.count) shots · \(String(format: "%.1f", plan.duration)) s")
        default:
            return ("", "")
        }
    }
}

struct RoundButton: View {
    let icon: String
    let label: String
    var enabled: Bool = true
    let action: () -> Void

    var body: some View {
        Button {
            Theme.haptic()
            action()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 15, weight: .bold))
                .frame(width: 40, height: 40)
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(Theme.cardBorder))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }
}

/// 1 Trip · 2 Shots · 3 Style · 4 Title · 5 Edit
struct StepBar: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let now = AppModel.steps.firstIndex { $0.phase == model.phase } ?? 0
        HStack(spacing: 6) {
            ForEach(Array(AppModel.steps.enumerated()), id: \.offset) { i, step in
                let reachable = model.canReach(step.phase)
                    && (step.phase == .setup || step.phase == .shots || model.plan != nil || i <= now + 1)
                Button {
                    Theme.haptic()
                    model.go(step.phase)
                } label: {
                    VStack(alignment: .leading, spacing: 5) {
                        Capsule()
                            .fill(i <= now ? AnyShapeStyle(Theme.sunset) : AnyShapeStyle(Color.white.opacity(0.14)))
                            .frame(height: 4)
                        Text("\(i + 1) \(step.label)")
                            .font(.system(size: 11, weight: i == now ? .heavy : .semibold, design: .rounded))
                            .foregroundStyle(i == now ? .white : Theme.secondaryText)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(!reachable || i == now)
                .opacity(reachable ? 1 : 0.4)
                .accessibilityLabel("Step \(i + 1), \(step.label)")
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
    }
}

/// A short message at the bottom, maybe with an action.
struct ToastView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if let toast = model.toast {
            HStack(spacing: 12) {
                Text(toast.text)
                    .font(.system(size: 14, weight: .semibold, design: .rounded))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
                if let action = toast.action {
                    Button(action) {
                        Theme.haptic()
                        model.runToastAction()
                    }
                    .font(.system(size: 14, weight: .heavy, design: .rounded))
                    .foregroundStyle(Theme.sunsetColors[0])
                }
            }
            .padding(.horizontal, 18)
            .padding(.vertical, 12)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(Capsule().stroke(Theme.cardBorder))
            .padding(.horizontal, 20)
            .transition(.move(edge: .bottom).combined(with: .opacity))
            .id(toast.id)
        }
    }
}

// MARK: - Shots

/// A thumbnail of a shot in the picker: tick when it's in, a star to open the reel with it.
struct ShotTile: View {
    let item: MediaItem
    let isIncluded: Bool
    let isOpener: Bool
    let toggle: () -> Void
    let star: () -> Void

    var body: some View {
        ZStack {
            Button(action: toggle) {
                AssetThumbnail(asset: item.asset)
                    .aspectRatio(3 / 4, contentMode: .fill)
                    .overlay { if !isIncluded { Color.black.opacity(0.55) } }
                    .overlay(alignment: .bottomLeading) {
                        HStack(spacing: 3) {
                            if item.kind == .video {
                                Image(systemName: "play.fill")
                                Text(durationText)
                            }
                            if !isIncluded, let reason = item.rejectReason {
                                Text(reason)
                            }
                        }
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.6), radius: 2)
                        .padding(5)
                    }
                    .overlay(alignment: .topTrailing) {
                        ZStack {
                            Circle().fill(isIncluded ? AnyShapeStyle(Theme.sunset) : AnyShapeStyle(Color.black.opacity(0.3)))
                            Circle().stroke(Color.white, lineWidth: 1.5)
                            if isIncluded {
                                Image(systemName: "checkmark")
                                    .font(.system(size: 10, weight: .black))
                                    .foregroundStyle(.white)
                            }
                        }
                        .frame(width: 20, height: 20)
                        .padding(5)
                    }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 8, style: .continuous)
                            .stroke(isOpener ? Color.yellow : Color.clear, lineWidth: 2.5)
                    )
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("\(isIncluded ? "Remove" : "Add") this \(item.kind == .video ? "video" : "photo")")
        }
        .overlay(alignment: .topLeading) {
            Button(action: star) {
                HStack(spacing: 3) {
                    Image(systemName: isOpener ? "star.fill" : "star")
                    if isOpener { Text("OPENER") }
                }
                .font(.system(size: isOpener ? 9 : 12, weight: .heavy, design: .rounded))
                .foregroundStyle(isOpener ? Color.black : Color.white)
                .padding(.horizontal, isOpener ? 6 : 5)
                .padding(.vertical, 4)
                .background(Capsule().fill(isOpener ? AnyShapeStyle(Color.yellow) : AnyShapeStyle(Color.black.opacity(0.35))))
                .padding(4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(isOpener ? "Stop opening with this" : "Open the reel with this")
        }
    }

    private var durationText: String {
        let seconds = Int(item.duration.rounded())
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

struct AssetThumbnail: View {
    let asset: PHAsset
    var side: CGFloat = 300
    @State private var image: UIImage?

    var body: some View {
        Color.white.opacity(0.05)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                        .transition(.opacity)
                }
            }
            .clipped()
            .task(id: asset.localIdentifier) {
                if let cgImage = await PhotoLoader.image(for: asset, side: side, fast: true) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        image = UIImage(cgImage: cgImage)
                    }
                }
            }
    }
}

// MARK: - Style

/// A style to choose: a real frame of the reel in that style, title on.
struct StyleCard: View {
    let style: ReelStyle
    let image: UIImage?
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                            .transition(.opacity)
                    } else {
                        Theme.sunsetDiagonal.opacity(0.25)
                        ProgressView().tint(.white.opacity(0.7))
                    }
                }
                .frame(width: 88, height: 156)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(selected ? AnyShapeStyle(Theme.sunset) : AnyShapeStyle(Theme.cardBorder),
                                lineWidth: selected ? 3 : 1)
                )
                .shadow(color: selected ? Theme.sunsetColors[1].opacity(0.45) : .clear, radius: 10)

                Text(style.title)
                    .font(.system(size: 12, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                    .foregroundStyle(selected ? .white : Theme.secondaryText)
                    .frame(width: 88, alignment: .leading)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(style.title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

/// Song ideas for the style (names only: the music is added in Instagram or TikTok).
struct SongCard: View {
    let songs: [SongIdea]
    let copy: (SongIdea) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text("♪ Songs that fit")
                    .font(.system(size: 15, weight: .heavy, design: .rounded))
                Spacer()
                Text("Trending on Reels & TikTok · \(Songs.asOf)")
                    .font(.system(size: 10, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.secondaryText)
            }
            ForEach(Array(songs.enumerated()), id: \.element.id) { i, song in
                Button {
                    copy(song)
                } label: {
                    HStack(spacing: 10) {
                        Text("\(i + 1)")
                            .font(.system(size: 13, weight: .heavy, design: .rounded))
                            .foregroundStyle(Theme.secondaryText)
                            .frame(width: 16)
                        VStack(alignment: .leading, spacing: 1) {
                            Text(song.title)
                                .font(.system(size: 14, weight: .bold, design: .rounded))
                            Text(song.artist)
                                .font(.system(size: 12, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.8))
                            Text(song.note)
                                .font(.system(size: 11, weight: .medium, design: .rounded))
                                .foregroundStyle(Theme.secondaryText)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Text("Copy")
                            .font(.system(size: 12, weight: .bold, design: .rounded))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 6)
                            .background(Capsule().fill(Color.white.opacity(0.1)))
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Copy \(song.title) by \(song.artist)")
            }
            Text("Add the song in Instagram or TikTok when you post. Business accounts may not have every song.")
                .font(.system(size: 11, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.secondaryText)
        }
        .card()
    }
}

// MARK: - Edit

/// Picks a shot from everything the search found to put in a slot: picks first, then the rest.
struct ReplaceSheet: View {
    @EnvironmentObject var model: AppModel
    let current: String?
    let pick: (MediaItem) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        let inReel = Set(model.plan?.segments.map { $0.item.id } ?? [])
        let pool = model.kept + model.items.filter { !model.included.contains($0.id) }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Swap in a shot")
                    .font(.system(size: 20, weight: .heavy, design: .rounded))
                Spacer()
                Button("Cancel") { dismiss() }
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
            }
            .padding(.horizontal, 18)
            .padding(.top, 18)
            Text("Your picks first, then the ones left out. A dot marks shots already in the reel.")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.secondaryText)
                .padding(.horizontal, 18)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                    ForEach(pool) { item in
                        Button {
                            pick(item)
                        } label: {
                            AssetThumbnail(asset: item.asset)
                                .aspectRatio(3 / 4, contentMode: .fill)
                                .overlay { if !model.included.contains(item.id) { Color.black.opacity(0.45) } }
                                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                                .overlay {
                                    if item.id == current {
                                        RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Theme.sunset, lineWidth: 3)
                                    }
                                }
                                .overlay(alignment: .topTrailing) {
                                    if inReel.contains(item.id) && item.id != current {
                                        Circle().fill(.white).frame(width: 8, height: 8).padding(6)
                                    }
                                }
                                .overlay(alignment: .bottomLeading) {
                                    if item.kind == .video {
                                        Image(systemName: "play.fill")
                                            .font(.system(size: 10, weight: .bold))
                                            .shadow(radius: 2)
                                            .padding(5)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                        .disabled(item.id == current)
                    }
                }
                .padding(.horizontal, 4)
            }
        }
        .background(Theme.background.ignoresSafeArea())
    }
}

/// Chooses which part of a video clip plays in its slot, with a frame from that point.
struct TrimControl: View {
    let segment: Segment
    let onChange: (Double) -> Void
    @State private var start: Double = 0
    @State private var frame: UIImage?

    var body: some View {
        let range = ReelPlanner.trimRange(segment)
        let used = segment.speed.sourceOffset(u: segment.duration, duration: segment.duration)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Part of the clip")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Spacer()
                Text(String(format: "Plays %.1f – %.1f s of %.1f s", start, start + used, segment.item.duration))
                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
            }
            HStack(spacing: 12) {
                ZStack {
                    Color.white.opacity(0.05)
                    if let frame {
                        Image(uiImage: frame).resizable().scaledToFill()
                    }
                }
                .frame(width: 48, height: 64)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                if range.upperBound - range.lowerBound > 0.1 {
                    Slider(value: $start, in: range) { editing in
                        if !editing { onChange(start) }
                    }
                    .tint(Theme.accent)
                    .accessibilityLabel("Which part of the clip plays")
                } else {
                    Text("The whole clip plays.")
                        .font(.system(size: 13, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryText)
                    Spacer()
                }
            }
        }
        .onAppear { start = segment.sourceStart }
        .task(id: Int(start * 4)) { await loadFrame() }
    }

    private func loadFrame() async {
        try? await Task.sleep(nanoseconds: 120_000_000)
        if Task.isCancelled { return }
        let asset = segment.item.asset
        let at = start
        let image: CGImage? = await withCheckedContinuation { continuation in
            let options = PHVideoRequestOptions()
            options.isNetworkAccessAllowed = true
            options.deliveryMode = .fastFormat
            PHImageManager.default().requestAVAsset(forVideo: asset, options: options) { avAsset, _, _ in
                guard let avAsset else { return continuation.resume(returning: nil) }
                let generator = AVAssetImageGenerator(asset: avAsset)
                generator.appliesPreferredTrackTransform = true
                generator.maximumSize = CGSize(width: 200, height: 200)
                generator.requestedTimeToleranceBefore = CMTime(value: 1, timescale: 10)
                generator.requestedTimeToleranceAfter = CMTime(value: 1, timescale: 10)
                generator.generateCGImageAsynchronously(for: CMTime(seconds: at, preferredTimescale: 600)) { cg, _, _ in
                    continuation.resume(returning: cg)
                }
            }
        }
        if let image, !Task.isCancelled { frame = UIImage(cgImage: image) }
    }
}
