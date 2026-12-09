import SwiftUI
import UIKit

/// First screen: pick the trip's dates or an album.
struct SetupView: View {
    @EnvironmentObject var model: AppModel
    @State private var preset: DatePreset = .week
    @State private var appeared = false
    @State private var mode: Mode = .dates

    enum Mode: String, CaseIterable, Identifiable {
        case dates = "Dates"
        case album = "Album"
        var id: String { rawValue }
    }

    enum DatePreset: String, CaseIterable, Identifiable {
        case week = "Last 7 days"
        case twoWeeks = "Last 14 days"
        case month = "Last 30 days"
        case custom = "Custom"

        var id: String { rawValue }

        var days: Int? {
            switch self {
            case .week: return 7
            case .twoWeeks: return 14
            case .month: return 30
            case .custom: return nil
            }
        }
    }

    var body: some View {
        ZStack {
            AuroraBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 30) {
                    header
                    if !model.savedReels.isEmpty {
                        yourReels
                    } else {
                        steps
                    }
                    sourcePicker
                    if mode == .dates {
                        datesCard
                    } else {
                        albumsCard
                    }
                    if let error = model.errorMessage {
                        errorCard(error)
                    }
                }
                .padding(.horizontal, 22)
                .padding(.top, 24)
                .padding(.bottom, 40)
                .opacity(appeared ? 1 : 0)
                .offset(y: appeared ? 0 : 24)
            }
            .scrollIndicators(.hidden)
        }
        .safeAreaInset(edge: .bottom) {
            Button {
                Theme.haptic(.medium)
                model.findShots()
            } label: {
                Label("Find my best shots", systemImage: "sparkles")
            }
            .buttonStyle(GlowButtonStyle())
            .disabled(mode == .album && !albumChosen)
            .opacity(mode == .album && !albumChosen ? 0.5 : 1)
            .padding(.horizontal, 22)
            .padding(.bottom, 8)
        }
        .onAppear {
            if albumChosen { mode = .album }
            model.refreshLibrary()
            withAnimation(.spring(response: 0.7, dampingFraction: 0.8)) { appeared = true }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "film.stack.fill")
                    .foregroundStyle(Theme.sunset)
                Text("TRIPREEL")
                    .font(.system(size: 13, weight: .heavy, design: .rounded))
                    .tracking(3)
            }
            (Text("Your trip,\ncut like a\n") + Text("creator.").foregroundStyle(Theme.sunset))
                .font(Theme.display(46))
                .lineSpacing(-4)
            Text("Pick the dates or an album. TripReel finds your best shots and edits them into a 9:16 reel with beat cuts, motion and titles.")
                .font(.system(size: 16, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var steps: some View {
        HStack(spacing: 10) {
            StepBadge(icon: "wand.and.stars", text: "Picks the\nbest shots")
            StepBadge(icon: "metronome.fill", text: "Cuts to\nthe beat")
            StepBadge(icon: "paperplane.fill", text: "Ready for\nInstagram")
        }
    }

    private var yourReels: some View {
        VStack(alignment: .leading, spacing: 12) {
            SectionLabel(text: "Your reels")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 12) {
                    ForEach(model.savedReels) { reel in
                        SavedReelCard(reel: reel) {
                            Theme.haptic()
                            model.openSaved(reel.id)
                        }
                        .contextMenu {
                            Button(role: .destructive) {
                                model.deleteSaved(reel.id)
                            } label: {
                                Label("Delete", systemImage: "trash")
                            }
                        }
                    }
                }
                .padding(.vertical, 2)
            }
            Text("Tap one to watch it again or change anything in it.")
                .font(.system(size: 12, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.secondaryText)
        }
    }

    private var albumChosen: Bool {
        if case .album = model.settings.source { return true }
        return false
    }

    private var sourcePicker: some View {
        HStack(spacing: 0) {
            ForEach(Mode.allCases) { option in
                Button {
                    Theme.haptic()
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.8)) { mode = option }
                    if option == .dates {
                        model.settings.source = .dates
                    } else if model.albums.isEmpty {
                        model.loadAlbums()
                    }
                } label: {
                    Label(option.rawValue, systemImage: option == .dates ? "calendar" : "rectangle.stack.fill")
                        .font(.system(size: 15, weight: .bold, design: .rounded))
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 12)
                        .foregroundStyle(mode == option ? .black : .white.opacity(0.75))
                        .background {
                            if mode == option {
                                Capsule().fill(.white)
                            }
                        }
                }
                .buttonStyle(.plain)
            }
        }
        .padding(4)
        .background(Capsule().fill(Theme.card))
        .overlay(Capsule().stroke(Theme.cardBorder))
    }

    private var albumsCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionLabel(text: "Which album?")
            if model.albumsLoading && model.albums.isEmpty {
                HStack(spacing: 10) {
                    ProgressView().tint(.white)
                    Text("Loading albums")
                        .font(.system(size: 15, weight: .semibold, design: .rounded))
                        .foregroundStyle(Theme.secondaryText)
                }
                .frame(maxWidth: .infinity, minHeight: 120)
            } else if model.albums.isEmpty {
                Text("No albums yet. Make one in Photos, or pick dates instead.")
                    .font(.system(size: 15, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryText)
            } else {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 12), GridItem(.flexible())], spacing: 14) {
                    ForEach(model.albums) { album in
                        AlbumTile(album: album, selected: model.settings.source == .album(id: album.id, title: album.title)) {
                            Theme.haptic()
                            withAnimation(.spring(response: 0.3, dampingFraction: 0.75)) {
                                model.settings.source = .album(id: album.id, title: album.title)
                            }
                        }
                    }
                }
            }
        }
        .card()
    }

    private var datesCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            SectionLabel(text: "When was the trip?")
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    ForEach(DatePreset.allCases) { option in
                        Chip(title: option.rawValue, selected: preset == option) {
                            preset = option
                            apply(option)
                        }
                    }
                }
            }
            VStack(spacing: 0) {
                DatePicker("From", selection: $model.settings.startDate, displayedComponents: .date)
                Divider().overlay(Theme.cardBorder).padding(.vertical, 8)
                DatePicker("To", selection: $model.settings.endDate,
                           in: model.settings.startDate..., displayedComponents: .date)
            }
            .font(.system(size: 16, weight: .semibold, design: .rounded))
            .tint(Theme.accent)
            .onChange(of: model.settings.startDate) { _, _ in syncPreset() }
            .onChange(of: model.settings.endDate) { _, _ in syncPreset() }

            Text(rangeSummary)
                .font(.system(size: 13, weight: .medium, design: .rounded))
                .foregroundStyle(Theme.secondaryText)
        }
        .card()
    }

    private func errorCard(_ message: String) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundStyle(Color.orange)
            if message.contains("Settings") {
                Button("Open Settings") {
                    if let url = URL(string: UIApplication.openSettingsURLString) {
                        UIApplication.shared.open(url)
                    }
                }
                .buttonStyle(GlassButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .card()
    }

    private var rangeSummary: String {
        let calendar = Calendar.current
        let days = (calendar.dateComponents([.day], from: calendar.startOfDay(for: model.settings.startDate),
                                            to: calendar.startOfDay(for: model.settings.endDate)).day ?? 0) + 1
        let formatter = DateFormatter()
        formatter.dateFormat = "MMM d"
        return "\(formatter.string(from: model.settings.startDate)) – \(formatter.string(from: model.settings.endDate))  ·  \(max(days, 1)) day\(days == 1 ? "" : "s")"
    }

    private func apply(_ option: DatePreset) {
        guard let days = option.days else { return }
        let now = Date()
        model.settings.endDate = now
        model.settings.startDate = Calendar.current.date(byAdding: .day, value: -(days - 1), to: now) ?? now
    }

    private func syncPreset() {
        let calendar = Calendar.current
        let span = (calendar.dateComponents([.day], from: calendar.startOfDay(for: model.settings.startDate),
                                            to: calendar.startOfDay(for: model.settings.endDate)).day ?? 0) + 1
        let endsToday = calendar.isDateInToday(model.settings.endDate)
        let match = DatePreset.allCases.first { $0.days == span && endsToday }
        preset = match ?? .custom
    }
}

private struct StepBadge: View {
    let icon: String
    let text: String

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Image(systemName: icon)
                .font(.system(size: 18, weight: .semibold))
                .foregroundStyle(Theme.sunsetDiagonal)
            Text(text)
                .font(.system(size: 13, weight: .semibold, design: .rounded))
                .foregroundStyle(.white.opacity(0.85))
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(14)
        .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(Theme.card))
        .overlay(RoundedRectangle(cornerRadius: 18, style: .continuous).stroke(Theme.cardBorder))
    }
}

private struct AlbumTile: View {
    let album: AlbumInfo
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                ZStack(alignment: .topLeading) {
                    if let cover = album.cover {
                        AssetThumbnail(asset: cover)
                    } else {
                        Theme.sunsetDiagonal.opacity(0.4)
                    }
                    if album.isSmart {
                        Image(systemName: icon)
                            .font(.system(size: 11, weight: .bold))
                            .padding(6)
                            .background(.ultraThinMaterial, in: Circle())
                            .padding(6)
                    }
                }
                .aspectRatio(1, contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(selected ? AnyShapeStyle(Theme.sunset) : AnyShapeStyle(Theme.cardBorder),
                                lineWidth: selected ? 3 : 1)
                )
                .overlay(alignment: .bottomTrailing) {
                    if selected {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(.white, Theme.sunsetColors[1])
                            .padding(8)
                    }
                }
                Text(album.title)
                    .font(.system(size: 14, weight: .bold, design: .rounded))
                    .lineLimit(1)
                Text(detail)
                    .font(.system(size: 12, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
            .scaleEffect(selected ? 1 : 0.97)
        }
        .buttonStyle(.plain)
    }

    private var icon: String {
        switch album.title.lowercased() {
        case let t where t.contains("favo"): return "heart.fill"
        case let t where t.contains("video"): return "video.fill"
        default: return "clock.fill"
        }
    }

    private var detail: String {
        var text = "\(album.count) item\(album.count == 1 ? "" : "s")"
        if let start = album.start, let end = album.end, !album.isSmart {
            let formatter = DateFormatter()
            formatter.dateFormat = Calendar.current.isDate(start, equalTo: end, toGranularity: .year) ? "MMM d" : "MMM yyyy"
            let a = formatter.string(from: start), b = formatter.string(from: end)
            text += " · " + (a == b ? a : "\(a) – \(b)")
        }
        return text
    }
}

/// A reel made before: its cover, title and style.
private struct SavedReelCard: View {
    let reel: ReelLibrary.Summary
    let action: () -> Void
    @State private var cover: UIImage?

    var body: some View {
        Button(action: action) {
            VStack(alignment: .leading, spacing: 5) {
                ZStack {
                    Theme.sunsetDiagonal.opacity(0.3)
                    if let cover {
                        Image(uiImage: cover).resizable().scaledToFill()
                    }
                    if !reel.hasVideo {
                        Image(systemName: "arrow.clockwise.circle.fill")
                            .font(.system(size: 22))
                            .foregroundStyle(.white.opacity(0.85))
                    }
                }
                .frame(width: 92, height: 164)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).stroke(Theme.cardBorder))
                .overlay(alignment: .bottomTrailing) {
                    Text("\(Int(reel.duration.rounded()))s")
                        .font(.system(size: 10, weight: .bold, design: .rounded))
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(.black.opacity(0.55), in: Capsule())
                        .padding(6)
                }
                Text(reel.title)
                    .font(.system(size: 13, weight: .bold, design: .rounded))
                    .lineLimit(1)
                Text(reel.style)
                    .font(.system(size: 11, weight: .medium, design: .rounded))
                    .foregroundStyle(Theme.secondaryText)
                    .lineLimit(1)
            }
            .frame(width: 92)
        }
        .buttonStyle(.plain)
        .task(id: reel.cover) {
            guard let url = reel.cover, let data = try? Data(contentsOf: url) else { return }
            cover = UIImage(data: data)
        }
    }
}
