import AVFoundation
import Photos
import SwiftUI
import UniformTypeIdentifiers

/// Changes a finished reel: style, length, title text, font and colour, the look, and the
/// shots (reorder, swap, remove, make longer or shorter, choose which part of a clip plays).
/// The preview shows a real frame of the edited reel; "Render" makes the new video.
struct EditorView: View {
    @EnvironmentObject var model: AppModel
    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab = .shots
    @State private var slot = 0
    @State private var poster: UIImage?
    @State private var posterLoading = false
    @State private var replacing = false
    @State private var heroImage: UIImage?
    @State private var dragged: Int?

    enum Tab: String, CaseIterable, Identifiable {
        case style = "Style", text = "Text", shots = "Shots", look = "Look"
        var id: String { rawValue }
        var icon: String {
            switch self {
            case .style: return "sparkles.rectangle.stack"
            case .text: return "textformat"
            case .shots: return "film.stack"
            case .look: return "camera.filters"
            }
        }
    }

    private var segments: [Segment] { model.plan?.segments ?? [] }

    var body: some View {
        ZStack {
            Theme.background.ignoresSafeArea()
            VStack(spacing: 12) {
                header
                previewPane
                tabBar
                ScrollView {
                    Group {
                        switch tab {
                        case .style: styleTab
                        case .text: textTab
                        case .shots: shotsTab
                        case .look: lookTab
                        }
                    }
                    .padding(.horizontal, 18)
                    .padding(.bottom, 30)
                }
                .scrollIndicators(.hidden)
            }
        }
        .sheet(isPresented: $replacing) {
            ReplaceSheet(current: segments.indices.contains(slot) ? segments[slot].item.id : nil) { item in
                Theme.haptic(.medium)
                model.editPlan { plan, settings, places in
                    ReelPlanner.replace(&plan, slot: slot, with: item, settings: settings, placeNames: places)
                }
                if !model.included.contains(item.id) { model.included.insert(item.id) }
                replacing = false
            }
            .environmentObject(model)
            .presentationDetents([.medium, .large])
        }
        .task(id: posterKey) { await loadPoster() }
        .task { await loadHero() }
    }

    // MARK: Header and preview

    private var header: some View {
        HStack {
            Button {
                Theme.haptic()
                dismiss()
            } label: {
                Image(systemName: "xmark").font(.system(size: 16, weight: .bold))
            }
            .buttonStyle(GlassButtonStyle())
            Spacer()
            VStack(spacing: 2) {
                Text("Edit reel")
                    .font(.system(size: 17, weight: .heavy, design: .rounded))
                Text(summary)
                    .font(.system(size: 11, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.secondaryText)
            }
            Spacer()
            Button {
                Theme.haptic(.medium)
                dismiss()
                model.renderEdits()
            } label: {
                Label("Render", systemImage: "play.fill")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 11)
                    .background(Capsule().fill(model.planEdited ? AnyShapeStyle(Theme.sunset) : AnyShapeStyle(Theme.card)))
                    .shadow(color: model.planEdited ? Theme.sunsetColors[1].opacity(0.5) : .clear, radius: 10)
            }
            .buttonStyle(.plain)
            .disabled(!model.planEdited)
            .opacity(model.planEdited ? 1 : 0.5)
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
    }

    private var summary: String {
        guard let plan = model.plan else { return "" }
        return "\(model.settings.style.title) · \(segments.count) shots · \(String(format: "%.1f", plan.duration)) s"
    }

    private var previewPane: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .fill(Color.white.opacity(0.04))
            if let poster {
                Image(uiImage: poster)
                    .resizable()
                    .aspectRatio(9 / 16, contentMode: .fit)
                    .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
                    .transition(.opacity)
            }
            if posterLoading {
                ProgressView().tint(.white)
                    .padding(10)
                    .background(.ultraThinMaterial, in: Circle())
            }
        }
        .aspectRatio(9 / 16, contentMode: .fit)
        .frame(maxHeight: 300)
        .overlay(alignment: .bottom) {
            if segments.indices.contains(slot) {
                Text("Shot \(slot + 1) of \(segments.count)")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(.ultraThinMaterial, in: Capsule())
                    .padding(8)
            }
        }
        .gesture(DragGesture(minimumDistance: 30).onEnded { value in
            // Swipe the preview to step through the shots.
            if value.translation.width < -30 { slot = min(slot + 1, max(0, segments.count - 1)) }
            if value.translation.width > 30 { slot = max(slot - 1, 0) }
        })
    }

    private var tabBar: some View {
        HStack(spacing: 6) {
            ForEach(Tab.allCases) { option in
                Button {
                    Theme.haptic()
                    withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) { tab = option }
                } label: {
                    VStack(spacing: 4) {
                        Image(systemName: option.icon).font(.system(size: 16, weight: .semibold))
                        Text(option.rawValue).font(.system(size: 12, weight: .bold, design: .rounded))
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 8)
                    .foregroundStyle(tab == option ? .black : .white.opacity(0.75))
                    .background {
                        if tab == option {
                            RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white)
                        }
                    }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card))
        .padding(.horizontal, 18)
    }

    // MARK: Style

    private var styleTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("Switching style or length re-cuts the reel from your kept shots, opening on the same shot.")
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.secondaryText)
            SectionLabel(text: "Length")
            HStack(spacing: 8) {
                ForEach([10, 15, 20, 30, 60], id: \.self) { seconds in
                    Chip(title: "\(seconds)s", selected: model.settings.lengthSeconds == seconds) {
                        model.editLength(seconds)
                        slot = 0
                    }
                }
            }
            SectionLabel(text: "Style")
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 3), spacing: 12) {
                ForEach(ReelStyle.all) { style in
                    StyleCard(style: style, image: heroImage,
                              title: model.settings.title.isEmpty ? "TRIP" : model.settings.title,
                              selected: model.settings.style == style) {
                        Theme.haptic()
                        model.editStyle(style)
                        slot = 0
                    }
                }
            }
            Text(model.settings.style.blurb)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.secondaryText)
        }
    }

    // MARK: Text

    private var textTab: some View {
        VStack(alignment: .leading, spacing: 18) {
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Words")
                field("Title", text: $model.settings.title)
                if model.settings.style.titleLook != .portal && model.settings.style.titleLook != .none {
                    field(model.settings.style.titleLook == .statement ? "Small line above" : "Subtitle",
                          text: $model.settings.subtitle)
                }
                if model.settings.style.caption == .pov {
                    field("POV caption", text: $model.settings.caption)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Font")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        fontChip(nil)
                        ForEach(TitleFont.allCases) { fontChip($0) }
                    }
                    .padding(.vertical, 2)
                }
            }
            VStack(alignment: .leading, spacing: 10) {
                SectionLabel(text: "Colour")
                HStack(spacing: 12) {
                    colorDot(nil)
                    ForEach(TitleColor.allCases) { colorDot($0) }
                }
            }
        }
    }

    private func field(_ label: String, text: Binding<String>) -> some View {
        TextField(label, text: text)
            .font(.system(size: 17, weight: .semibold, design: .rounded))
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.cardBorder))
            .submitLabel(.done)
            .onChange(of: text.wrappedValue) { _, _ in model.editTexts() }
    }

    private func fontChip(_ font: TitleFont?) -> some View {
        let selected = model.settings.titleFont == font
        return Button {
            Theme.haptic()
            model.settings.titleFont = font
            model.editTexts()
        } label: {
            VStack(spacing: 4) {
                Text(font == nil ? "Aa" : (font!.prefersTitleCase ? "Aa" : "AA"))
                    .font(font.map { Font.custom($0.fontName, size: 26) } ?? Font.system(size: 22, weight: .heavy))
                    .frame(height: 34)
                Text(font?.title ?? "Style's")
                    .font(.system(size: 11, weight: .bold, design: .rounded))
                    .foregroundStyle(selected ? .white : Theme.secondaryText)
            }
            .frame(width: 74, height: 70)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(selected ? AnyShapeStyle(Theme.sunset) : AnyShapeStyle(Theme.cardBorder),
                            lineWidth: selected ? 2.5 : 1)
            )
        }
        .buttonStyle(.plain)
    }

    private func colorDot(_ color: TitleColor?) -> some View {
        let selected = model.settings.titleColor == color
        return Button {
            Theme.haptic()
            model.settings.titleColor = color
            model.editTexts()
        } label: {
            ZStack {
                if let rgb = color?.rgb {
                    Circle().fill(Color(red: rgb.r, green: rgb.g, blue: rgb.b))
                } else {
                    Circle().fill(Theme.card)
                    Image(systemName: "wand.and.stars").font(.system(size: 13, weight: .bold))
                }
            }
            .frame(width: 36, height: 36)
            .overlay(Circle().stroke(selected ? AnyShapeStyle(Theme.sunset) : AnyShapeStyle(Theme.cardBorder),
                                     lineWidth: selected ? 3 : 1).padding(-4))
        }
        .buttonStyle(.plain)
    }

    // MARK: Shots

    private var shotsTab: some View {
        VStack(alignment: .leading, spacing: 16) {
            ScrollViewReader { reader in
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(Array(segments.enumerated()), id: \.offset) { index, segment in
                            SlotCell(segment: segment, index: index, selected: index == slot)
                                .id(index)
                                .onTapGesture {
                                    Theme.haptic()
                                    slot = index
                                }
                                .onDrag {
                                    dragged = index
                                    return NSItemProvider(object: "\(index)" as NSString)
                                }
                                .onDrop(of: [UTType.text], delegate: SlotDropDelegate(target: index, dragged: $dragged) { from, to in
                                    Theme.haptic(.medium)
                                    model.editPlan { plan, settings, places in
                                        ReelPlanner.move(&plan, from: from, to: to, settings: settings, placeNames: places)
                                    }
                                    slot = to
                                })
                        }
                    }
                    .padding(.vertical, 4)
                }
                .onChange(of: slot) { _, value in
                    withAnimation { reader.scrollTo(value, anchor: .center) }
                }
            }
            Text("Tap a shot to change it. Press and drag to move it.")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.secondaryText)

            if segments.indices.contains(slot) {
                slotControls(segments[slot])
            }

            Button {
                Theme.haptic()
                dismiss()
                model.phase = .review
            } label: {
                Label("Pick different shots", systemImage: "photo.on.rectangle.angled")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(GlassButtonStyle())
        }
    }

    @ViewBuilder private func slotControls(_ segment: Segment) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                action("Replace", icon: "arrow.triangle.2.circlepath") { replacing = true }
                action("Earlier", icon: "arrow.left", enabled: slot > 0) { moveSlot(by: -1) }
                action("Later", icon: "arrow.right", enabled: slot + 1 < segments.count) { moveSlot(by: 1) }
                action("Remove", icon: "trash", enabled: segments.count > 1) {
                    model.editPlan { plan, settings, places in
                        ReelPlanner.remove(&plan, slot: slot, settings: settings, placeNames: places)
                    }
                    slot = min(slot, max(0, segments.count - 1))
                }
            }
            HStack {
                Text("On screen")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Spacer()
                stepper(systemImage: "minus", enabled: segment.duration > (model.plan?.beat ?? 0.5) * 1.01) {
                    resize(-1)
                }
                Text(String(format: "%.1f s", segment.duration))
                    .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                    .frame(width: 62)
                stepper(systemImage: "plus", enabled: true) { resize(1) }
            }
            if segment.item.kind == .video {
                TrimControl(segment: segment) { start in
                    model.editPlan { plan, _, _ in
                        ReelPlanner.trim(&plan, slot: slot, sourceStart: start)
                    }
                }
                .id("\(slot)-\(segment.item.id)-\(segment.duration)")
            }
        }
        .card()
    }

    private func moveSlot(by offset: Int) {
        let target = slot + offset
        guard segments.indices.contains(target) else { return }
        Theme.haptic()
        model.editPlan { plan, settings, places in
            ReelPlanner.move(&plan, from: slot, to: target, settings: settings, placeNames: places)
        }
        slot = target
    }

    private func resize(_ beats: Int) {
        Theme.haptic()
        model.editPlan { plan, settings, places in
            ReelPlanner.resize(&plan, slot: slot, beats: beats, settings: settings, placeNames: places)
        }
    }

    private func action(_ title: String, icon: String, enabled: Bool = true, run: @escaping () -> Void) -> some View {
        Button {
            Theme.haptic()
            run()
        } label: {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 16, weight: .semibold))
                Text(title).font(.system(size: 11, weight: .bold, design: .rounded))
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 10)
            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.08)))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }

    private func stepper(systemImage: String, enabled: Bool, run: @escaping () -> Void) -> some View {
        Button(action: run) {
            Image(systemName: systemImage)
                .font(.system(size: 14, weight: .bold))
                .frame(width: 34, height: 34)
                .background(Circle().fill(Color.white.opacity(0.1)))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
    }

    // MARK: Look

    private var lookTab: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Colour grade")
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                ForEach(Look.allCases) { look in
                    Chip(title: look.title, selected: model.settings.look == look) {
                        model.settings.look = look
                        model.editTexts()
                    }
                }
            }
        }
    }

    // MARK: Loading

    private var posterKey: String { "\(model.planRevision)|\(slot)" }

    /// A moment of the selected shot where the title shows (on the opening shot) or the middle.
    private func posterTime() -> Double {
        guard segments.indices.contains(slot) else { return 0 }
        let segment = segments[slot]
        if slot == 0 { return min(segment.end - 0.1, max(1.8, segment.duration * 0.6)) }
        return segment.start + segment.duration * 0.55
    }

    private func loadPoster() async {
        guard let plan = model.plan, !plan.segments.isEmpty else { return }
        // Wait for the typing or tapping to settle.
        try? await Task.sleep(nanoseconds: 350_000_000)
        if Task.isCancelled { return }
        posterLoading = true
        let renderer = ReelRenderer(plan: plan)
        let image = await renderer.poster(at: posterTime())
        if Task.isCancelled { return }
        posterLoading = false
        if let image {
            withAnimation(.easeOut(duration: 0.15)) { poster = UIImage(cgImage: image) }
        }
    }

    private func loadHero() async {
        guard let hook = segments.first?.item else { return }
        if let image = await PhotoLoader.image(for: hook.asset, side: 400, fast: true) {
            heroImage = UIImage(cgImage: image)
        }
    }
}

/// One slot in the editor's timeline.
private struct SlotCell: View {
    let segment: Segment
    let index: Int
    let selected: Bool

    var body: some View {
        AssetThumbnail(asset: segment.item.asset)
            .frame(width: 58, height: 103)
            .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(selected ? AnyShapeStyle(Theme.sunset) : AnyShapeStyle(Theme.cardBorder),
                            lineWidth: selected ? 3 : 1)
            )
            .overlay(alignment: .topLeading) {
                Text("\(index + 1)")
                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                    .padding(4)
                    .background(.ultraThinMaterial, in: Circle())
                    .padding(3)
            }
            .overlay(alignment: .bottom) {
                HStack(spacing: 2) {
                    if segment.item.kind == .video {
                        Image(systemName: "video.fill").font(.system(size: 8))
                    }
                    Text(String(format: "%.1fs", segment.duration))
                        .font(.system(size: 10, weight: .bold, design: .rounded).monospacedDigit())
                }
                .padding(.horizontal, 5)
                .padding(.vertical, 2)
                .background(.black.opacity(0.55), in: Capsule())
                .padding(4)
            }
            .scaleEffect(selected ? 1.04 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: selected)
    }
}

private struct SlotDropDelegate: DropDelegate {
    let target: Int
    @Binding var dragged: Int?
    let move: (Int, Int) -> Void

    func performDrop(info: DropInfo) -> Bool {
        defer { dragged = nil }
        guard let from = dragged, from != target else { return false }
        move(from, target)
        return true
    }

    func dropUpdated(info: DropInfo) -> DropProposal? { DropProposal(operation: .move) }
}

/// Chooses which part of a video clip plays in its slot, with a frame from that point.
private struct TrimControl: View {
    let segment: Segment
    let onChange: (Double) -> Void
    @State private var start: Double = 0
    @State private var frame: UIImage?

    var body: some View {
        let range = ReelPlanner.trimRange(segment)
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("Plays from")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Spacer()
                Text(String(format: "%.1f s of %.1f s", start, segment.item.duration))
                    .font(.system(size: 13, weight: .semibold, design: .rounded).monospacedDigit())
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
                if range.upperBound > 0.05 {
                    Slider(value: $start, in: range) { editing in
                        if !editing { onChange(start) }
                    }
                    .tint(Theme.accent)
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

/// Picks a shot from everything the search found to put in a slot.
private struct ReplaceSheet: View {
    @EnvironmentObject var model: AppModel
    let current: String?
    let pick: (MediaItem) -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Swap in a shot")
                .font(.system(size: 20, weight: .heavy, design: .rounded))
                .padding(.horizontal, 18)
                .padding(.top, 18)
            ScrollView {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 4), spacing: 4) {
                    ForEach(model.allShots) { item in
                        Button {
                            pick(item)
                        } label: {
                            ShotCell(item: item, isIncluded: model.included.contains(item.id))
                                .overlay {
                                    if item.id == current {
                                        RoundedRectangle(cornerRadius: 4).stroke(Theme.sunset, lineWidth: 3)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 4)
            }
        }
        .background(Theme.background.ignoresSafeArea())
    }
}
