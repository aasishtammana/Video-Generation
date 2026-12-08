import CoreImage
import Photos
import SwiftUI
import UIKit

/// Style the reel and check the shots before rendering.
struct ReviewView: View {
    @EnvironmentObject var model: AppModel
    @State private var showLeftOut = false
    @State private var heroImage: UIImage?
    @State private var lookPreviews: [Look: UIImage] = [:]
    @FocusState private var editingTitle: Bool

    private let columns = [GridItem(.adaptive(minimum: 82), spacing: 4)]

    private var visibleItems: [MediaItem] {
        showLeftOut ? model.items : model.items.filter { model.included.contains($0.id) }
    }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            ScrollView {
                VStack(alignment: .leading, spacing: 26) {
                    topBar
                    hero
                    vibePicker
                    lengthPicker
                    lookPicker
                    shotsSection
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 30)
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
        }
        .safeAreaInset(edge: .bottom) {
            VStack(spacing: 8) {
                if let error = model.errorMessage {
                    Text(error)
                        .font(.system(size: 13, weight: .semibold, design: .rounded))
                        .foregroundStyle(.orange)
                }
                Button {
                    Theme.haptic(.medium)
                    editingTitle = false
                    model.makeReel()
                } label: {
                    Label("Make my reel  ·  \(model.settings.lengthSeconds)s", systemImage: "film.stack.fill")
                }
                .buttonStyle(GlowButtonStyle(enabled: model.keptCount > 0))
                .disabled(model.keptCount == 0)
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 6)
            .background(
                LinearGradient(colors: [Theme.background.opacity(0), Theme.background],
                               startPoint: .top, endPoint: .center)
                    .ignoresSafeArea()
            )
        }
        .task(id: model.heroItem?.id) {
            await loadHero()
        }
    }

    // MARK: Sections

    private var topBar: some View {
        HStack {
            Button {
                Theme.haptic()
                model.startOver()
            } label: {
                Image(systemName: "chevron.left")
                    .font(.system(size: 16, weight: .bold))
            }
            .buttonStyle(GlassButtonStyle())
            Spacer()
            VStack(alignment: .trailing, spacing: 2) {
                Text("\(model.keptCount) shots picked")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                Text("from \(model.items.count) photos & videos")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryText)
            }
        }
    }

    /// The opening shot with the title on it, editable in place.
    private var hero: some View {
        ZStack(alignment: .bottomLeading) {
            Group {
                if let image = lookPreviews[model.settings.look] ?? heroImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                } else {
                    Theme.sunsetDiagonal.opacity(0.4)
                }
            }
            .frame(height: 360)
            .frame(maxWidth: .infinity)
            .clipped()

            LinearGradient(colors: [.clear, .black.opacity(0.75)], startPoint: .center, endPoint: .bottom)

            VStack(alignment: .leading, spacing: 4) {
                SectionLabel(text: "Opening title · tap to edit")
                TextField("TITLE", text: $model.settings.title)
                    .font(.system(size: 40, weight: .heavy, design: .rounded))
                    .textInputAutocapitalization(.characters)
                    .focused($editingTitle)
                    .submitLabel(.done)
                TextField("Subtitle", text: $model.settings.subtitle)
                    .font(.system(size: 16, weight: .semibold, design: .rounded))
                    .foregroundStyle(.white.opacity(0.85))
                    .submitLabel(.done)
                Toggle(isOn: $model.settings.showDayLabels) {
                    Text("\"Day 1 · Place\" labels")
                        .font(.system(size: 14, weight: .semibold, design: .rounded))
                }
                .tint(Theme.accent)
                .padding(.top, 6)
            }
            .padding(20)
        }
        .frame(height: 360)
        .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: 28, style: .continuous).stroke(Theme.cardBorder))
        .shadow(color: .black.opacity(0.5), radius: 20, y: 10)
    }

    private var vibePicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Vibe")
            HStack(spacing: 10) {
                ForEach(Vibe.allCases) { vibe in
                    VibeCard(vibe: vibe, selected: model.settings.vibe == vibe) {
                        model.settings.vibe = vibe
                    }
                }
            }
        }
    }

    private var lengthPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Length")
            HStack(spacing: 8) {
                ForEach([15, 30, 45, 60], id: \.self) { seconds in
                    Chip(title: "\(seconds)s", selected: model.settings.lengthSeconds == seconds) {
                        model.settings.lengthSeconds = seconds
                    }
                }
            }
        }
    }

    private var lookPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Look")
            HStack(spacing: 10) {
                ForEach(Look.allCases) { look in
                    Button {
                        Theme.haptic()
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                            model.settings.look = look
                        }
                    } label: {
                        VStack(spacing: 6) {
                            ZStack {
                                if let preview = lookPreviews[look] {
                                    Image(uiImage: preview)
                                        .resizable()
                                        .scaledToFill()
                                } else {
                                    Color.white.opacity(0.06)
                                }
                            }
                            .frame(height: 104)
                            .frame(maxWidth: .infinity)
                            .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 14, style: .continuous)
                                    .stroke(model.settings.look == look ? AnyShapeStyle(Theme.sunset)
                                                                        : AnyShapeStyle(Theme.cardBorder),
                                            lineWidth: model.settings.look == look ? 3 : 1)
                            )
                            Text(look.title)
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundStyle(model.settings.look == look ? .white : Theme.secondaryText)
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    private var shotsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                SectionLabel(text: "Shots")
                Spacer()
                Chip(title: "Picked", selected: !showLeftOut) { showLeftOut = false }
                Chip(title: "All", selected: showLeftOut) { showLeftOut = true }
            }
            if !model.rejectionSummary.isEmpty {
                Text("Left out: \(model.rejectionSummary)")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryText)
            }
            Text("Tap to add or remove. The reel uses the strongest picks that fit the length.")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.secondaryText)
            LazyVGrid(columns: columns, spacing: 4) {
                ForEach(visibleItems) { item in
                    ShotCell(item: item, isIncluded: model.included.contains(item.id),
                             isHero: item.id == model.heroItem?.id)
                        .onTapGesture {
                            Theme.haptic()
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) {
                                model.toggle(item)
                            }
                        }
                }
            }
        }
    }

    // MARK: Images

    private func loadHero() async {
        guard let item = model.heroItem,
              let cgImage = await PhotoLoader.image(for: item.asset, side: 900, fast: true) else { return }
        heroImage = UIImage(cgImage: cgImage)
        let focus = item.focus
        let previews = await Task.detached(priority: .userInitiated) { () -> [Look: UIImage] in
            var result: [Look: UIImage] = [:]
            for look in Look.allCases {
                if let image = LookPreview.render(cgImage, focus: focus, look: look) {
                    result[look] = image
                }
            }
            return result
        }.value
        withAnimation(.easeOut(duration: 0.3)) {
            lookPreviews = previews
        }
    }
}

/// Applies a colour look to a still, framed 9:16 like the reel.
enum LookPreview {
    private static let context = CIContext(options: [.cacheIntermediates: false])

    static func render(_ cgImage: CGImage, focus: CGPoint, look: Look) -> UIImage? {
        let source = CIImage(cgImage: cgImage)
        let frac = FX.frac(centering: focus, extent: source.extent, zoom: 1)
        let framed = FX.place(source, zoom: 1, frac: frac).cropped(to: FX.canvas)
        let styled = FX.applyLook(look, to: framed, frame: 0)
            .transformed(by: CGAffineTransform(scaleX: 0.4, y: 0.4))
        guard let output = context.createCGImage(styled, from: styled.extent) else { return nil }
        return UIImage(cgImage: output)
    }
}

private struct VibeCard: View {
    let vibe: Vibe
    let selected: Bool
    let action: () -> Void

    private var icon: String {
        switch vibe {
        case .chill: return "leaf.fill"
        case .upbeat: return "sun.max.fill"
        case .hype: return "flame.fill"
        }
    }

    private var blurb: String {
        switch vibe {
        case .chill: return "Slow & dreamy"
        case .upbeat: return "Bright & bouncy"
        case .hype: return "Fast & punchy"
        }
    }

    var body: some View {
        Button {
            Theme.haptic()
            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) { action() }
        } label: {
            VStack(alignment: .leading, spacing: 8) {
                Image(systemName: icon)
                    .font(.system(size: 22, weight: .semibold))
                    .foregroundStyle(selected ? AnyShapeStyle(Color.white) : AnyShapeStyle(Theme.sunsetDiagonal))
                Text(vibe.title)
                    .font(.system(size: 17, weight: .heavy, design: .rounded))
                Text(blurb)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(selected ? .white.opacity(0.85) : Theme.secondaryText)
                Text("\(Int(vibe.params.bpm)) BPM")
                    .font(.system(size: 11, weight: .bold, design: .rounded).monospacedDigit())
                    .foregroundStyle(selected ? .white.opacity(0.85) : Theme.secondaryText)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(14)
            .background(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .fill(selected ? AnyShapeStyle(Theme.sunsetDiagonal) : AnyShapeStyle(Theme.card))
            )
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .stroke(selected ? Color.clear : Theme.cardBorder)
            )
            .scaleEffect(selected ? 1.0 : 0.97)
        }
        .buttonStyle(.plain)
    }
}

struct ShotCell: View {
    let item: MediaItem
    let isIncluded: Bool
    var isHero: Bool = false

    var body: some View {
        AssetThumbnail(asset: item.asset)
            .aspectRatio(3 / 4, contentMode: .fill)
            .overlay {
                if !isIncluded {
                    Color.black.opacity(0.55)
                }
            }
            .overlay(alignment: .topTrailing) {
                ZStack {
                    Circle()
                        .fill(isIncluded ? AnyShapeStyle(Theme.sunset) : AnyShapeStyle(Color.black.opacity(0.3)))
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
            .overlay(alignment: .topLeading) {
                if isHero {
                    Image(systemName: "star.fill")
                        .font(.system(size: 10, weight: .bold))
                        .foregroundStyle(.yellow)
                        .padding(6)
                }
            }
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
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
            .contentShape(Rectangle())
            .scaleEffect(isIncluded ? 1 : 0.94)
    }

    private var durationText: String {
        let seconds = Int(item.duration.rounded())
        return String(format: "%d:%02d", seconds / 60, seconds % 60)
    }
}

struct AssetThumbnail: View {
    let asset: PHAsset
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
                if let cgImage = await PhotoLoader.image(for: asset, side: 300, fast: true) {
                    withAnimation(.easeOut(duration: 0.2)) {
                        image = UIImage(cgImage: cgImage)
                    }
                }
            }
    }
}
