import SwiftUI
import UIKit

/// Steps 2 to 5 (Shots, Style, Title, Edit): the top bar, the step bar, the reel playing live
/// (from Style on), the step's controls and its button to go on.
struct FlowView: View {
    @EnvironmentObject var model: AppModel
    @FocusState private var focus: TitleField?
    @State private var replacing = false

    private var showsStage: Bool { [.style, .title, .edit].contains(model.phase) }

    var body: some View {
        GeometryReader { geo in
            VStack(spacing: 0) {
                FlowTopBar()
                StepBar()
                if showsStage {
                    LiveStage(live: model.live, height: stageHeight(geo.size.height))
                        .padding(.bottom, 4)
                        .animation(.easeInOut(duration: 0.25), value: model.phase)
                        .animation(.easeInOut(duration: 0.25), value: focus)
                }
                Group {
                    switch model.phase {
                    case .shots: ShotsStep()
                    case .style: StyleStep()
                    case .title: TitleStep(focus: $focus)
                    case .edit: EditStep(replacing: $replacing)
                    default: Color.clear
                    }
                }
                .frame(maxHeight: .infinity)
            }
        }
        .background(Theme.background.ignoresSafeArea())
        .safeAreaInset(edge: .bottom) {
            if focus == nil {
                VStack(spacing: 8) {
                    if let error = model.errorMessage {
                        Text(error)
                            .font(.system(size: 13, weight: .semibold, design: .rounded))
                            .foregroundStyle(.orange)
                            .multilineTextAlignment(.center)
                    }
                    cta
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 4)
                .background(
                    LinearGradient(colors: [Theme.background.opacity(0), Theme.background],
                                   startPoint: .top, endPoint: .init(x: 0.5, y: 0.35))
                        .ignoresSafeArea()
                )
            }
        }
        .overlay(alignment: .bottom) {
            ToastView()
                .padding(.bottom, focus == nil ? 92 : 12)
                .animation(.spring(response: 0.35, dampingFraction: 0.8), value: model.toast)
        }
        .confirmationDialog("Save this reel before you go?", isPresented: $model.confirmLeave, titleVisibility: .visible) {
            Button("Save and leave") { model.saveAndLeave() }
            Button("Leave without saving", role: .destructive) { model.leave(force: true) }
            Button("Keep editing", role: .cancel) {}
        } message: {
            Text("It goes to Your reels, ready to open and finish later.")
        }
        .sheet(isPresented: $replacing) {
            let slot = model.slot
            ReplaceSheet(current: model.plan?.segments.indices.contains(slot) == true ? model.plan?.segments[slot].item.id : nil) { item in
                Theme.haptic(.medium)
                replacing = false
                model.replaceSlot(slot, with: item)
            }
            .environmentObject(model)
            .presentationDetents([.medium, .large])
        }
    }

    private func stageHeight(_ total: CGFloat) -> CGFloat {
        if focus != nil { return max(150, total * 0.24) }
        switch model.phase {
        case .style: return total * 0.42
        case .title: return total * 0.36
        default: return total * 0.38
        }
    }

    @ViewBuilder private var cta: some View {
        switch model.phase {
        case .shots:
            let n = model.included.count
            Button {
                Theme.haptic(.medium)
                model.go(.style)
            } label: {
                Text(n > 0 ? "Next: choose a style" : "Pick at least one shot")
            }
            .buttonStyle(GlowButtonStyle(enabled: n > 0))
            .disabled(n == 0)
        case .style:
            Button {
                Theme.haptic(.medium)
                model.go(.title)
            } label: {
                Text("Next: name your trip")
            }
            .buttonStyle(GlowButtonStyle())
        case .title:
            Button {
                Theme.haptic(.medium)
                model.go(.edit)
            } label: {
                Text("Next: fine-tune")
            }
            .buttonStyle(GlowButtonStyle())
        case .edit:
            HStack(spacing: 10) {
                Button {
                    Theme.haptic()
                    model.saveDraft()
                } label: {
                    Label(model.hasUnsavedChanges ? "Save" : "Saved", systemImage: model.hasUnsavedChanges ? "tray.and.arrow.down" : "checkmark")
                        .padding(.vertical, 6)
                }
                .buttonStyle(GlassButtonStyle())
                .disabled(!model.hasUnsavedChanges)
                Button {
                    Theme.haptic(.medium)
                    model.makeVideo()
                } label: {
                    Label(model.videoIsCurrent ? "Watch video" : "Make video", systemImage: "film.stack.fill")
                }
                .buttonStyle(GlowButtonStyle())
            }
        default:
            EmptyView()
        }
    }
}

enum TitleField: Hashable {
    case title, subtitle, caption
}

// MARK: - Step 2: shots

struct ShotsStep: View {
    @EnvironmentObject var model: AppModel
    @State private var filter: Filter = .all

    enum Filter { case all, picked, out }

    private let columns = [GridItem(.adaptive(minimum: 84), spacing: 4)]

    var body: some View {
        let items = model.items
        let out = items.filter { !model.included.contains($0.id) }
        let shown: [MediaItem] = {
            switch filter {
            case .all: return items
            case .picked: return items.filter { model.included.contains($0.id) }
            case .out: return out
            }
        }()
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text("Tap a shot to add or remove it. Tap ☆ to open the reel with it.")
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryText)
                HStack(spacing: 8) {
                    Chip(title: "All \(items.count)", selected: filter == .all) { filter = .all }
                    Chip(title: "Picked \(model.included.count)", selected: filter == .picked) { filter = .picked }
                    Chip(title: "Left out \(out.count)", selected: filter == .out) { filter = .out }
                }
                if filter == .out, !model.rejectionSummary.isEmpty {
                    Text("Left out by TripReel: \(model.rejectionSummary)")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryText)
                }
                if model.cutStale {
                    Text("Your reel is cut again with these picks when you go on.")
                        .font(.system(size: 12, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.sunsetColors[0])
                }
                if shown.isEmpty {
                    Text(filter == .out ? "Nothing left out." : "No shots picked yet.")
                        .font(.system(size: 14, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryText)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 40)
                } else {
                    LazyVGrid(columns: columns, spacing: 4) {
                        ForEach(shown) { item in
                            ShotTile(item: item, isIncluded: model.included.contains(item.id),
                                     isOpener: model.settings.openingID == item.id,
                                     toggle: {
                                         Theme.haptic()
                                         withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { model.toggle(item) }
                                     },
                                     star: {
                                         Theme.haptic(.medium)
                                         withAnimation(.spring(response: 0.3, dampingFraction: 0.7)) { model.setOpening(item) }
                                     })
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
    }
}

// MARK: - Step 3: style

struct StyleStep: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        let style = model.settings.style
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                (Text(style.title).bold() + Text(" · \(style.blurb)"))
                    .font(.system(size: 13, weight: .medium, design: .rounded))
                    .foregroundStyle(.white.opacity(0.85))
                    .fixedSize(horizontal: false, vertical: true)

                SectionLabel(text: "Style")
                ScrollViewReader { reader in
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(spacing: 10) {
                            ForEach(ReelStyle.all) { option in
                                StyleCard(style: option, image: model.thumb(for: option), selected: option == style) {
                                    Theme.haptic()
                                    model.chooseStyle(option)
                                }
                                .id(option.id)
                            }
                        }
                        .padding(.vertical, 6)
                        .padding(.horizontal, 2)
                    }
                    .onAppear { reader.scrollTo(style.id, anchor: .center) }
                }

                SongCard(songs: model.songIdeas()) { model.copySong($0) }

                SectionLabel(text: "Length")
                HStack(spacing: 8) {
                    ForEach([10, 15, 20, 30, 60], id: \.self) { seconds in
                        Chip(title: "\(seconds) s", selected: model.settings.lengthSeconds == seconds) {
                            model.chooseLength(seconds)
                        }
                    }
                }

                SectionLabel(text: "Colour")
                FlowChips(items: Look.allCases.map { (id: $0.id, title: $0.title) }, selected: model.settings.look.id) { id in
                    if let look = Look(rawValue: id) { model.chooseLook(look) }
                }

                Text("Every change plays right away. Undo is at the top.")
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryText)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .onAppear { model.makeStyleThumbs() }
    }
}

/// Chips that wrap onto as many rows as they need.
struct FlowChips: View {
    let items: [(id: String, title: String)]
    let selected: String?
    let pick: (String) -> Void

    var body: some View {
        WrapLayout(spacing: 8) {
            ForEach(items, id: \.id) { item in
                Chip(title: item.title, selected: item.id == selected) { pick(item.id) }
            }
        }
    }
}

/// Lays views out left to right, wrapping to a new row when one is full.
struct WrapLayout: Layout {
    var spacing: CGFloat = 8

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let width = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, row: CGFloat = 0, widest: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > 0 && x + size.width > width {
                y += row + spacing
                x = 0
                row = 0
            }
            x += size.width + spacing
            row = max(row, size.height)
            widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + row)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, row: CGFloat = 0
        for view in subviews {
            let size = view.sizeThatFits(.unspecified)
            if x > bounds.minX && x + size.width > bounds.maxX {
                y += row + spacing
                x = bounds.minX
                row = 0
            }
            view.place(at: CGPoint(x: x, y: y), proposal: ProposedViewSize(size))
            x += size.width + spacing
            row = max(row, size.height)
        }
    }
}

// MARK: - Step 4: title

struct TitleStep: View {
    @EnvironmentObject var model: AppModel
    var focus: FocusState<TitleField?>.Binding

    var body: some View {
        let style = model.settings.style
        let look = style.titleLook
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                if let own = style.ownMotion {
                    SectionLabel(text: "Animation")
                    MotionPicker(own: own, current: model.currentMotion) { model.chooseMotion($0) }
                    SkylineNote()
                }

                SectionLabel(text: "Title")
                FitTextField(placeholder: "Name your trip", text: model.settings.title, max: 40, focus: focus, field: .title) {
                    model.typed(\.title, $0, kind: "title")
                }
                if look != .portal && look != .none {
                    PlainField(placeholder: look == .statement ? "Small line above (e.g. \"no signal,\")" : "Subtitle (dates, a place, an altitude)",
                               text: model.settings.subtitle, max: 32, focus: focus, field: .subtitle) {
                        model.typed(\.subtitle, $0, kind: "subtitle")
                    }
                }
                if style.caption == .pov {
                    PlainField(placeholder: "POV caption (e.g. you finally made it)", text: model.settings.caption, max: 60,
                               focus: focus, field: .caption) {
                        model.typed(\.caption, $0, kind: "caption")
                    }
                }
                if model.multiDay {
                    Toggle(isOn: Binding(get: { model.settings.showDayLabels }, set: { model.setDayLabels($0) })) {
                        Text("“Day 1 · Place” labels")
                            .font(.system(size: 15, weight: .semibold, design: .rounded))
                    }
                    .tint(Theme.accent)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
                }

                SectionLabel(text: "Font")
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        fontChip(nil)
                        ForEach(TitleFont.allCases) { fontChip($0) }
                    }
                    .padding(.vertical, 2)
                }

                SectionLabel(text: "Colour")
                HStack(spacing: 14) {
                    colorDot(nil)
                    ForEach(TitleColor.allCases) { colorDot($0) }
                }
                .padding(.leading, 4)
            }
            .padding(.horizontal, 16)
            .padding(.top, 6)
            .padding(.bottom, 24)
        }
        .scrollIndicators(.hidden)
        .scrollDismissesKeyboard(.interactively)
    }

    private func fontChip(_ font: TitleFont?) -> some View {
        let selected = model.settings.titleFont == font
        return Button {
            Theme.haptic()
            model.chooseFont(font)
        } label: {
            VStack(spacing: 4) {
                Text(font.map { $0.prefersTitleCase ? "Aa" : "AA" } ?? "AA")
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
        .accessibilityLabel(font?.title ?? "The style's font")
    }

    private func colorDot(_ color: TitleColor?) -> some View {
        let selected = model.settings.titleColor == color
        return Button {
            Theme.haptic()
            model.chooseColor(color)
        } label: {
            ZStack {
                if let rgb = color?.rgb {
                    Circle().fill(Color(red: rgb.r, green: rgb.g, blue: rgb.b))
                } else {
                    Circle().fill(Theme.card)
                    Image(systemName: "wand.and.stars").font(.system(size: 13, weight: .bold))
                }
            }
            .frame(width: 34, height: 34)
            .overlay(Circle().stroke(selected ? AnyShapeStyle(Theme.sunset) : AnyShapeStyle(Theme.cardBorder),
                                     lineWidth: selected ? 3 : 1).padding(-4))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(color?.rawValue ?? "The style's colour")
    }
}

/// The 21 animations in two rows that scroll sideways together, the style's own first.
struct MotionPicker: View {
    let own: TitleMotion
    let current: TitleMotion?
    let pick: (TitleMotion) -> Void

    var body: some View {
        let order = [own] + TitleMotion.allCases.filter { $0 != own }
        let rows = [order.enumerated().filter { $0.offset % 2 == 0 }.map { $0.element },
                    order.enumerated().filter { $0.offset % 2 == 1 }.map { $0.element }]
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(0..<2, id: \.self) { r in
                        HStack(spacing: 8) {
                            ForEach(rows[r]) { motion in
                                chip(motion)
                                    .id(motion.id)
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            .onAppear {
                if let current, current != own { reader.scrollTo(current.id, anchor: .center) }
            }
        }
    }

    private func chip(_ motion: TitleMotion) -> some View {
        let on = motion == current
        return Button {
            Theme.haptic()
            pick(motion)
        } label: {
            HStack(spacing: 0) {
                Text(motion.title)
                if motion == own {
                    Text(" · style").foregroundStyle(on ? Color.black.opacity(0.55) : Theme.secondaryText)
                }
            }
            .font(.system(size: 14, weight: .semibold, design: .rounded))
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .foregroundStyle(on ? Color.black : Color.white)
            .background(Capsule().fill(on ? AnyShapeStyle(Color.white) : AnyShapeStyle(Theme.card)))
            .overlay(Capsule().stroke(on ? Color.clear : Theme.cardBorder))
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(on ? .isSelected : [])
    }
}

/// Says whether Skyline rise is working on this reel, and why not.
struct SkylineNote: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        if model.currentMotion == .skyline {
            Group {
                switch model.skylineStatus {
                case .placed:
                    Text("✓ Rises from behind the skyline in your opening shot.")
                case .twoLines:
                    Text("This name is too long to sit behind the ridge, so it blurs in instead. A shorter name will rise.")
                case .frame:
                    Text("This style's frames hide the sky, so the title blurs in instead.")
                case .noSky:
                    VStack(alignment: .leading, spacing: 6) {
                        Text("Your opening shot has no clear skyline, so the title blurs in instead.")
                        Button {
                            Theme.haptic()
                            model.findSkylineOpener(force: true)
                        } label: {
                            Text(model.skylineSearching ? "Looking…" : "Open on a shot with sky")
                                .font(.system(size: 13, weight: .bold, design: .rounded))
                                .foregroundStyle(Theme.sunsetColors[0])
                        }
                        .buttonStyle(.plain)
                        .disabled(model.skylineSearching)
                    }
                case .none:
                    EmptyView()
                }
            }
            .font(.system(size: 12, weight: .medium, design: .rounded))
            .foregroundStyle(Theme.secondaryText)
            .fixedSize(horizontal: false, vertical: true)
        }
    }
}

/// The title field: its text shrinks until all of it fits, so no letters run past the edge.
struct FitTextField: View {
    let placeholder: String
    let text: String
    let max: Int
    var focus: FocusState<TitleField?>.Binding
    let field: TitleField
    let changed: (String) -> Void

    var body: some View {
        GeometryReader { geo in
            HStack(spacing: 8) {
                TextField(placeholder, text: Binding(get: { text }, set: { changed(String($0.prefix(max))) }))
                    .font(.system(size: fitSize(available: geo.size.width - 28 - 44), weight: .heavy, design: .rounded))
                    .textInputAutocapitalization(.words)
                    .autocorrectionDisabled()
                    .submitLabel(.done)
                    .focused(focus, equals: field)
                    .onSubmit { focus.wrappedValue = nil }
                Text("\(text.count)/\(max)")
                    .font(.system(size: 11, weight: .semibold, design: .rounded).monospacedDigit())
                    .foregroundStyle(Theme.secondaryText)
                    .frame(width: 36, alignment: .trailing)
            }
            .padding(.horizontal, 14)
            .frame(width: geo.size.width, height: geo.size.height)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(focus.wrappedValue == field ? AnyShapeStyle(Theme.sunset) : AnyShapeStyle(Theme.cardBorder),
                            lineWidth: focus.wrappedValue == field ? 2 : 1)
            )
        }
        .frame(height: 62)
    }

    private func fitSize(available: CGFloat) -> CGFloat {
        let largest: CGFloat = 34, smallest: CGFloat = 15
        let shown = text.isEmpty ? placeholder : text
        guard available > 0, !shown.isEmpty else { return largest }
        let base = UIFont.systemFont(ofSize: largest, weight: .heavy)
        let font = base.fontDescriptor.withDesign(.rounded).map { UIFont(descriptor: $0, size: largest) } ?? base
        let width = (shown as NSString).size(withAttributes: [.font: font]).width + 2
        return Swift.min(largest, Swift.max(smallest, floor(largest * available / width)))
    }
}

struct PlainField: View {
    let placeholder: String
    let text: String
    let max: Int
    var focus: FocusState<TitleField?>.Binding
    let field: TitleField
    let changed: (String) -> Void

    var body: some View {
        TextField(placeholder, text: Binding(get: { text }, set: { changed(String($0.prefix(max))) }))
            .font(.system(size: 16, weight: .semibold, design: .rounded))
            .autocorrectionDisabled()
            .submitLabel(.done)
            .focused(focus, equals: field)
            .onSubmit { focus.wrappedValue = nil }
            .padding(.horizontal, 14)
            .padding(.vertical, 13)
            .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Theme.card))
            .overlay(
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .stroke(focus.wrappedValue == field ? AnyShapeStyle(Theme.sunset) : AnyShapeStyle(Theme.cardBorder),
                            lineWidth: focus.wrappedValue == field ? 2 : 1)
            )
    }
}

// MARK: - Step 5: edit

struct EditStep: View {
    @EnvironmentObject var model: AppModel
    @Binding var replacing: Bool

    var body: some View {
        if let plan = model.plan, !plan.segments.isEmpty {
            let i = min(model.slot, plan.segments.count - 1)
            let segment = plan.segments[i]
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    TimelineStrip(plan: plan, selected: i, clock: model.live.clock) { model.selectSlot($0) }
                    Text("Tap a shot in the strip to change it.")
                        .font(.system(size: 12, weight: .medium, design: .rounded))
                        .foregroundStyle(Theme.secondaryText)
                    if let song = model.songIdeas().first {
                        Button {
                            model.copySong(song)
                        } label: {
                            (Text("♪ Song idea: ") + Text(song.title).bold() + Text(" · \(song.artist)"))
                                .font(.system(size: 13, weight: .medium, design: .rounded))
                                .foregroundStyle(.white.opacity(0.85))
                                .lineLimit(1)
                        }
                        .buttonStyle(.plain)
                    }
                    shotPanel(plan: plan, i: i, segment: segment)
                    HStack(spacing: 10) {
                        Button {
                            Theme.haptic()
                            model.shuffle()
                        } label: {
                            Label("Shuffle the cut", systemImage: "dice")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(GlassButtonStyle())
                        Button {
                            Theme.haptic()
                            model.go(.shots)
                        } label: {
                            Label("Pick shots", systemImage: "photo.on.rectangle.angled")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(GlassButtonStyle())
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 4)
                .padding(.bottom, 24)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func shotPanel(plan: ReelPlan, i: Int, segment: Segment) -> some View {
        let count = plan.segments.count
        let date = segment.item.date.formatted(.dateTime.month(.abbreviated).day())
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Shot \(i + 1) of \(count)")
                    .font(.system(size: 16, weight: .heavy, design: .rounded))
                Spacer()
                Text("\(segment.item.kind == .video ? "Video" : "Photo") · \(date)\(i == 0 ? " · opener" : "")")
                    .font(.system(size: 12, weight: .semibold, design: .rounded))
                    .foregroundStyle(Theme.secondaryText)
            }
            HStack(spacing: 8) {
                tool("Replace", icon: "arrow.triangle.2.circlepath") { replacing = true }
                tool("Earlier", icon: "arrow.left", enabled: i > 0) { model.moveSlot(from: i, to: i - 1) }
                tool("Later", icon: "arrow.right", enabled: i + 1 < count) { model.moveSlot(from: i, to: i + 1) }
                tool("Remove", icon: "trash", enabled: count > 1) { model.removeSlot(i) }
            }
            HStack {
                Text("On screen")
                    .font(.system(size: 15, weight: .semibold, design: .rounded))
                Spacer()
                stepper(icon: "minus", label: "Shorter", enabled: segment.duration > plan.beat * 1.01) {
                    model.resizeSlot(i, beats: -1)
                }
                Text(String(format: "%.1f s", segment.duration))
                    .font(.system(size: 15, weight: .bold, design: .rounded).monospacedDigit())
                    .frame(width: 62)
                stepper(icon: "plus", label: "Longer", enabled: ReelPlanner.canLengthen(plan, slot: i)) {
                    model.resizeSlot(i, beats: 1)
                }
            }
            if segment.item.kind == .video {
                TrimControl(segment: segment) { start in
                    model.trimSlot(i, sourceStart: start)
                }
                .id("\(i)-\(segment.item.id)-\(segment.duration)-\(segment.sourceStart)")
            }
        }
        .card()
    }

    private func tool(_ title: String, icon: String, enabled: Bool = true, run: @escaping () -> Void) -> some View {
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

    private func stepper(icon: String, label: String, enabled: Bool, run: @escaping () -> Void) -> some View {
        Button {
            Theme.haptic()
            run()
        } label: {
            Image(systemName: icon)
                .font(.system(size: 14, weight: .bold))
                .frame(width: 36, height: 36)
                .background(Circle().fill(Color.white.opacity(0.1)))
        }
        .buttonStyle(.plain)
        .disabled(!enabled)
        .opacity(enabled ? 1 : 0.35)
        .accessibilityLabel(label)
    }
}

/// The shots in order, each as wide as it is long, with the playhead running over them.
struct TimelineStrip: View {
    let plan: ReelPlan
    let selected: Int
    let clock: PlayerClock
    let select: (Int) -> Void

    static let pointsPerSecond: CGFloat = 52
    static let gap: CGFloat = 3

    static func width(_ s: Segment) -> CGFloat { max(34, CGFloat(s.duration) * pointsPerSecond) }

    var body: some View {
        ScrollViewReader { reader in
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: Self.gap) {
                    ForEach(Array(plan.segments.enumerated()), id: \.offset) { k, s in
                        Button {
                            Theme.haptic()
                            select(k)
                        } label: {
                            AssetThumbnail(asset: s.item.asset, side: 200)
                                .frame(width: Self.width(s), height: 64)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                                        .stroke(k == selected ? AnyShapeStyle(Theme.sunset) : AnyShapeStyle(Color.clear),
                                                lineWidth: 3)
                                )
                                .overlay(alignment: .topLeading) {
                                    HStack(spacing: 2) {
                                        Text("\(k + 1)")
                                        if s.item.kind == .video { Image(systemName: "play.fill").font(.system(size: 7)) }
                                    }
                                    .font(.system(size: 10, weight: .heavy, design: .rounded))
                                    .padding(.horizontal, 4)
                                    .padding(.vertical, 2)
                                    .background(.black.opacity(0.5), in: Capsule())
                                    .padding(3)
                                }
                        }
                        .buttonStyle(.plain)
                        .id(k)
                        .accessibilityLabel("Shot \(k + 1), \(String(format: "%.1f", s.duration)) seconds")
                    }
                }
                .overlay(alignment: .topLeading) {
                    Playhead(plan: plan, clock: clock)
                        .allowsHitTesting(false)
                }
                .padding(.vertical, 4)
            }
            .onAppear { reader.scrollTo(selected, anchor: .center) }
            .onChange(of: selected) { _, value in
                withAnimation { reader.scrollTo(value, anchor: .center) }
            }
        }
    }
}

/// The line that runs over the timeline as the reel plays.
private struct Playhead: View {
    let plan: ReelPlan
    @ObservedObject var clock: PlayerClock

    var body: some View {
        Rectangle()
            .fill(.white)
            .frame(width: 2, height: 72)
            .shadow(color: .black.opacity(0.6), radius: 2)
            .offset(x: x(at: clock.time), y: -4)
    }

    private func x(at t: Double) -> CGFloat {
        var x: CGFloat = 0
        for (k, s) in plan.segments.enumerated() {
            let w = TimelineStrip.width(s)
            if t < s.start + s.duration || k == plan.segments.count - 1 {
                return x + CGFloat(min(1, max(0, (t - s.start) / max(0.01, s.duration)))) * w
            }
            x += w + TimelineStrip.gap
        }
        return x
    }
}
