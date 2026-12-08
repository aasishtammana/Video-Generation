import AVKit
import Photos
import SwiftUI

struct ContentView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        switch model.phase {
        case .setup:
            SetupView()
        case .analyzing:
            WorkingView(title: "Finding your best shots",
                        note: "Checking for blur, bad exposure and duplicates.")
        case .review:
            ReviewView()
        case .rendering:
            WorkingView(title: "Making your reel",
                        note: "Keep TripReel open until it's done.")
        case .finished:
            PreviewView()
        }
    }
}

// MARK: - Setup

struct SetupView: View {
    @EnvironmentObject var model: AppModel

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    DatePicker("First day", selection: $model.settings.startDate, displayedComponents: .date)
                    DatePicker("Last day", selection: $model.settings.endDate,
                               in: model.settings.startDate..., displayedComponents: .date)
                } header: {
                    Text("Trip dates")
                } footer: {
                    Text("TripReel looks at every photo and video from these days, keeps the best ones and cuts them into a 9:16 reel.")
                }

                Section {
                    Button {
                        model.findShots()
                    } label: {
                        Label("Find my best shots", systemImage: "sparkles")
                            .font(.headline)
                    }
                }

                if let error = model.errorMessage {
                    Section {
                        Text(error).foregroundStyle(.red)
                    }
                }
            }
            .navigationTitle("TripReel")
        }
    }
}

// MARK: - Progress

struct WorkingView: View {
    @EnvironmentObject var model: AppModel
    let title: String
    let note: String

    var body: some View {
        VStack(spacing: 24) {
            Spacer()
            Text(title)
                .font(.title2.bold())
            ProgressView(value: model.progress)
                .progressViewStyle(.linear)
                .padding(.horizontal, 40)
            Text(model.progressText)
                .font(.subheadline.monospacedDigit())
                .foregroundStyle(.secondary)
            Text(note)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 40)
            Spacer()
            Button("Cancel", role: .cancel) {
                model.cancel()
            }
            .padding(.bottom, 30)
        }
    }
}

// MARK: - Review

struct ReviewView: View {
    @EnvironmentObject var model: AppModel
    @State private var showLeftOut = false

    private let columns = [GridItem(.adaptive(minimum: 84), spacing: 4)]

    private var visibleItems: [MediaItem] {
        showLeftOut ? model.items : model.items.filter { model.included.contains($0.id) }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    styleCard
                    textCard

                    VStack(alignment: .leading, spacing: 6) {
                        Text("Using \(model.keptCount) of \(model.items.count) shots")
                            .font(.headline)
                        if !model.rejectionSummary.isEmpty {
                            Text("Left out: \(model.rejectionSummary)")
                                .font(.footnote)
                                .foregroundStyle(.secondary)
                        }
                        Toggle("Show left-out shots", isOn: $showLeftOut)
                            .font(.subheadline)
                        Text("Tap a shot to add or remove it. The reel picks the strongest of these for the length you chose.")
                            .font(.footnote)
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal)

                    LazyVGrid(columns: columns, spacing: 4) {
                        ForEach(visibleItems) { item in
                            ShotCell(item: item, isIncluded: model.included.contains(item.id))
                                .onTapGesture { model.toggle(item) }
                        }
                    }
                    .padding(.horizontal, 4)
                }
                .padding(.vertical)
                .padding(.bottom, 90)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 6) {
                    if let error = model.errorMessage {
                        Text(error).font(.footnote).foregroundStyle(.red)
                    }
                    Button {
                        model.makeReel()
                    } label: {
                        Label("Make my reel", systemImage: "film.stack")
                            .font(.headline)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(model.keptCount == 0)
                }
                .padding()
                .background(.ultraThinMaterial)
            }
            .navigationTitle("Your trip")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Dates") { model.startOver() }
                }
            }
        }
    }

    private var styleCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Vibe").font(.subheadline.bold())
            Picker("Vibe", selection: $model.settings.vibe) {
                ForEach(Vibe.allCases) { vibe in
                    Text(vibe.title).tag(vibe)
                }
            }
            .pickerStyle(.segmented)

            Text("Length").font(.subheadline.bold())
            Picker("Length", selection: $model.settings.lengthSeconds) {
                ForEach([15, 30, 45, 60], id: \.self) { seconds in
                    Text("\(seconds)s").tag(seconds)
                }
            }
            .pickerStyle(.segmented)

            Text("Look").font(.subheadline.bold())
            Picker("Look", selection: $model.settings.look) {
                ForEach(Look.allCases) { look in
                    Text(look.title).tag(look)
                }
            }
            .pickerStyle(.segmented)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemBackground)))
        .padding(.horizontal)
    }

    private var textCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("Titles").font(.subheadline.bold())
            TextField("Title (e.g. place name)", text: $model.settings.title)
                .textFieldStyle(.roundedBorder)
                .textInputAutocapitalization(.characters)
            TextField("Subtitle (e.g. dates)", text: $model.settings.subtitle)
                .textFieldStyle(.roundedBorder)
            Toggle("\"Day 1, Day 2\" labels", isOn: $model.settings.showDayLabels)
                .font(.subheadline)
        }
        .padding()
        .background(RoundedRectangle(cornerRadius: 14).fill(Color(.secondarySystemBackground)))
        .padding(.horizontal)
    }
}

struct ShotCell: View {
    let item: MediaItem
    let isIncluded: Bool

    var body: some View {
        AssetThumbnail(asset: item.asset)
            .aspectRatio(3 / 4, contentMode: .fill)
            .overlay(alignment: .topTrailing) {
                Image(systemName: isIncluded ? "checkmark.circle.fill" : "circle")
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(isIncluded ? Color.accentColor : Color.white.opacity(0.8))
                    .shadow(radius: 2)
                    .padding(4)
            }
            .overlay(alignment: .bottomLeading) {
                HStack(spacing: 3) {
                    if item.kind == .video {
                        Image(systemName: "video.fill")
                    }
                    if !isIncluded, let reason = item.rejectReason {
                        Text(reason)
                    }
                }
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white)
                .shadow(radius: 2)
                .padding(4)
            }
            .opacity(isIncluded ? 1 : 0.45)
            .clipShape(RoundedRectangle(cornerRadius: 6))
            .contentShape(Rectangle())
    }
}

struct AssetThumbnail: View {
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        Color(.tertiarySystemBackground)
            .overlay {
                if let image {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .clipped()
            .task(id: asset.localIdentifier) {
                if let cgImage = await PhotoLoader.image(for: asset, side: 300, fast: true) {
                    image = UIImage(cgImage: cgImage)
                }
            }
    }
}

// MARK: - Preview

struct PreviewView: View {
    @EnvironmentObject var model: AppModel
    @State private var player: AVQueuePlayer?
    @State private var looper: AVPlayerLooper?
    @State private var saved = false
    @State private var saving = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                if let player {
                    VideoPlayer(player: player)
                        .aspectRatio(9 / 16, contentMode: .fit)
                        .clipShape(RoundedRectangle(cornerRadius: 16))
                        .padding(.horizontal)
                } else {
                    Spacer()
                }

                Text("Cuts land on a \(Int(model.settings.vibe.params.bpm)) BPM beat. In Instagram, pick a song with a similar tempo.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal)

                HStack(spacing: 12) {
                    Button {
                        Task {
                            saving = true
                            saved = await model.saveToPhotos()
                            saving = false
                        }
                    } label: {
                        Label(saved ? "Saved" : "Save", systemImage: saved ? "checkmark" : "square.and.arrow.down")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(saved || saving)

                    if let url = model.outputURL {
                        ShareLink(item: url) {
                            Label("Share", systemImage: "square.and.arrow.up")
                                .frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.bordered)
                    }

                    Button {
                        model.remix()
                    } label: {
                        Label("Remix", systemImage: "shuffle")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(.bordered)
                }
                .padding(.horizontal)

                if let error = model.errorMessage {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            }
            .padding(.vertical)
            .navigationTitle("Your reel")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("Edit") {
                        player?.pause()
                        model.phase = .review
                    }
                }
            }
        }
        .onAppear(perform: startPlayer)
        .onDisappear {
            player?.pause()
        }
    }

    private func startPlayer() {
        saved = false
        guard let url = model.outputURL else { return }
        let item = AVPlayerItem(url: url)
        let queue = AVQueuePlayer()
        looper = AVPlayerLooper(player: queue, templateItem: item)
        player = queue
        queue.play()
    }
}
