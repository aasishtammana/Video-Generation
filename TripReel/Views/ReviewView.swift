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
                    stylePicker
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

    private var stylePicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Style")
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHGrid(rows: [GridItem(.fixed(200), spacing: 14), GridItem(.fixed(200))], spacing: 10) {
                    ForEach(ReelStyle.all) { style in
                        StyleCard(style: style, image: heroImage,
                                  title: model.settings.title.isEmpty ? "TRIP" : model.settings.title,
                                  selected: model.settings.style == style) {
                            Theme.haptic()
                            withAnimation(.spring(response: 0.35, dampingFraction: 0.75)) {
                                model.selectStyle(style)
                            }
                        }
                    }
                }
                .padding(.vertical, 4)
            }
            Text(model.settings.style.blurb)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var lengthPicker: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Length")
            HStack(spacing: 8) {
                ForEach([10, 15, 20, 30, 60], id: \.self) { seconds in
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
            Text("Tap to add or remove. Press and hold a shot to open the reel with it.")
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
                        .contextMenu {
                            Button {
                                withAnimation { model.setOpening(item) }
                            } label: {
                                if model.settings.openingID == item.id {
                                    Label("Choose the opener for me", systemImage: "wand.and.stars")
                                } else {
                                    Label("Open the reel with this", systemImage: "star.fill")
                                }
                            }
                            Button {
                                withAnimation { model.toggle(item) }
                            } label: {
                                if model.included.contains(item.id) {
                                    Label("Leave out", systemImage: "minus.circle")
                                } else {
                                    Label("Put back in", systemImage: "plus.circle")
                                }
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

/// A mini 9:16 poster of the opening shot with the title set in the style's typography.
private struct StyleCard: View {
    let style: ReelStyle
    let image: UIImage?
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 8) {
                ZStack {
                    if let image {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFill()
                    } else {
                        Theme.sunsetDiagonal.opacity(0.5)
                    }
                    LinearGradient(colors: [.black.opacity(0.05), .black.opacity(0.45)],
                                   startPoint: .top, endPoint: .bottom)
                    frameHint
                    titleSample
                        .padding(.horizontal, 6)
                    VStack {
                        HStack {
                            Image(systemName: style.icon)
                                .font(.system(size: 11, weight: .bold))
                                .padding(6)
                                .background(.ultraThinMaterial, in: Circle())
                            Spacer()
                        }
                        Spacer()
                    }
                    .padding(6)
                }
                .frame(width: 96, height: 171)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(selected ? AnyShapeStyle(Theme.sunset) : AnyShapeStyle(Theme.cardBorder),
                                lineWidth: selected ? 3 : 1)
                )
                .shadow(color: selected ? Theme.sunsetColors[1].opacity(0.45) : .clear, radius: 12)
                .scaleEffect(selected ? 1.0 : 0.95)

                Text(style.title)
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .lineLimit(1)
                    .foregroundStyle(selected ? .white : Theme.secondaryText)
            }
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var titleSample: some View {
        let word = title.trimmingCharacters(in: .whitespaces)
        ZStack {
            switch style.titleLook {
            case .reveal, .portal:
                VStack {
                    Text(word.uppercased())
                        .font(.custom("Anton-Regular", size: style.titleLook == .portal ? 44 : 30))
                        .minimumScaleFactor(0.3)
                        .lineLimit(1)
                        .foregroundStyle(style.titleLook == .portal ? AnyShapeStyle(.white.opacity(0.92)) : AnyShapeStyle(.white))
                        .shadow(radius: 4)
                        .padding(.top, style.titleLook == .portal ? 0 : 40)
                    if style.titleLook == .reveal { Spacer() }
                }
            case .punch:
                Text(word.uppercased())
                    .font(.custom("Anton-Regular", size: 28))
                    .minimumScaleFactor(0.3)
                    .lineLimit(1)
                    .shadow(radius: 4)
            case .type:
                VStack(spacing: 2) {
                    Text(word.uppercased())
                        .font(.custom("BebasNeue-Regular", size: 32))
                        .minimumScaleFactor(0.3)
                        .lineLimit(1)
                    Rectangle().fill(.white).frame(height: 2)
                }
                .fixedSize(horizontal: false, vertical: true)
                .shadow(radius: 4)
            case .rise:
                Text(word.uppercased())
                    .font(.system(size: 22, weight: .heavy))
                    .minimumScaleFactor(0.3)
                    .lineLimit(1)
                    .shadow(radius: 4)
            case .elegant:
                VStack {
                    Spacer()
                    Text(word.capitalized)
                        .font(.custom("Didot-Italic", size: 24))
                        .minimumScaleFactor(0.3)
                        .lineLimit(1)
                        .shadow(radius: 4)
                        .padding(.bottom, 60)
                }
            case .wide:
                Text(word.uppercased())
                    .font(.custom("AvenirNext-UltraLight", size: 15))
                    .tracking(5)
                    .minimumScaleFactor(0.3)
                    .lineLimit(1)
                    .shadow(radius: 4)
            case .script:
                VStack {
                    Spacer()
                    Text(word.capitalized)
                        .font(.custom("GreatVibes-Regular", size: 30))
                        .minimumScaleFactor(0.3)
                        .lineLimit(1)
                        .foregroundStyle(style.frame == .journal ? Color(red: 0.16, green: 0.2, blue: 0.32) : .white)
                        .shadow(radius: style.frame == .journal ? 0 : 4)
                        .padding(.bottom, style.frame == .journal ? 14 : 34)
                }
            case .vcr:
                VStack {
                    Spacer()
                    HStack {
                        Text(word.uppercased())
                            .font(.custom("VT323-Regular", size: 20))
                            .lineLimit(1)
                            .minimumScaleFactor(0.3)
                            .shadow(color: .black, radius: 0, x: 1, y: 1)
                        Spacer()
                    }
                    .padding(.leading, 10)
                    .padding(.bottom, 26)
                }
            case .statement:
                VStack(spacing: 0) {
                    Spacer()
                    Text("no signal,")
                        .font(.custom("PlayfairDisplay-Italic", size: 13))
                    Text(word.uppercased())
                        .font(.custom("Anton-Regular", size: 30))
                        .minimumScaleFactor(0.3)
                        .lineLimit(1)
                    Spacer().frame(height: 46)
                }
                .shadow(radius: 4)
            case .none:
                if style.caption == .pov {
                    Text("POV: you made it")
                        .font(.system(size: 9, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 4)
                        .background(.white, in: RoundedRectangle(cornerRadius: 5))
                        .offset(y: 30)
                }
            }
            if style.caption == .countdown {
                VStack {
                    Spacer()
                    Text("5")
                        .font(.custom("Anton-Regular", size: 40))
                        .shadow(radius: 4)
                        .padding(.bottom, 20)
                }
            }
        }
    }

    /// A hint of the style's frame treatment.
    @ViewBuilder private var frameHint: some View {
        switch style.frame {
        case .letterbox:
            VStack {
                Color.black.frame(height: 20)
                Spacer()
                Color.black.frame(height: 20)
            }
        case .camcorder:
            VStack {
                HStack(spacing: 3) {
                    Circle().fill(.red).frame(width: 6, height: 6)
                    Text("REC").font(.custom("VT323-Regular", size: 13))
                    Spacer()
                }
                .padding(.leading, 30)
                .padding(.top, 9)
                Spacer()
            }
        case .filmRoll:
            HStack {
                sprockets
                Spacer()
                sprockets
            }
        case .journal:
            let paper = Color(red: 0.95, green: 0.92, blue: 0.85)
            VStack(spacing: 0) {
                paper.frame(height: 40)
                HStack(spacing: 0) {
                    paper.frame(width: 8)
                    Spacer()
                    paper.frame(width: 8)
                }
                paper.frame(height: 40)
            }
        case .prints:
            RoundedRectangle(cornerRadius: 2)
                .stroke(.white, lineWidth: 5)
                .padding(EdgeInsets(top: 38, leading: 10, bottom: 38, trailing: 10))
                .rotationEffect(.degrees(-4))
                .shadow(radius: 3)
        case .split:
            VStack(spacing: 0) {
                Spacer()
                Rectangle().fill(.white).frame(height: 2)
                Spacer()
                Rectangle().fill(.white).frame(height: 2)
                Spacer()
            }
        case .none:
            EmptyView()
        }
    }

    private var sprockets: some View {
        VStack(spacing: 6) {
            ForEach(0..<14, id: \.self) { _ in
                RoundedRectangle(cornerRadius: 1).fill(.white.opacity(0.8)).frame(width: 5, height: 7)
            }
        }
        .padding(.vertical, 4)
        .frame(width: 11)
        .background(Color.black)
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
                    HStack(spacing: 3) {
                        Image(systemName: "star.fill")
                        Text("OPENER")
                    }
                    .font(.system(size: 8, weight: .heavy, design: .rounded))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 3)
                    .background(Capsule().fill(Color.yellow))
                    .padding(5)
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
