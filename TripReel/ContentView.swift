import SwiftUI
import Photos

struct ContentView: View {
    @StateObject private var library = PhotoLibrary()
    @State private var start = Calendar.current.date(byAdding: .day, value: -7, to: Date()) ?? Date()
    @State private var end = Date()
    @State private var searched = false

    private var photoCount: Int { library.assets.filter { $0.mediaType == .image }.count }
    private var videoCount: Int { library.assets.filter { $0.mediaType == .video }.count }

    var body: some View {
        NavigationStack {
            Form {
                Section("Trip dates") {
                    DatePicker("Start", selection: $start, displayedComponents: .date)
                    DatePicker("End", selection: $end, in: start..., displayedComponents: .date)
                }

                Section {
                    Button {
                        Task { await findMedia() }
                    } label: {
                        Label("Find trip photos & videos", systemImage: "sparkle.magnifyingglass")
                    }
                }

                if library.status == .denied || library.status == .restricted {
                    Section {
                        Text("Photo access is off. Turn it on in Settings > TripReel > Photos.")
                            .foregroundStyle(.secondary)
                    }
                }

                if searched && library.hasAccess {
                    Section("Found") {
                        Text("\(photoCount) photos, \(videoCount) videos")
                        if !library.assets.isEmpty {
                            ThumbnailStrip(assets: Array(library.assets.prefix(40)))
                                .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
                        }
                    }
                }
            }
            .navigationTitle("TripReel")
        }
    }

    private func findMedia() async {
        if !library.hasAccess {
            await library.requestAccess()
        }
        guard library.hasAccess else { return }
        let cal = Calendar.current
        let dayStart = cal.startOfDay(for: start)
        let dayEnd = cal.date(byAdding: .day, value: 1, to: cal.startOfDay(for: end)) ?? end
        library.fetch(from: dayStart, to: dayEnd)
        searched = true
    }
}

struct ThumbnailStrip: View {
    let assets: [PHAsset]

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            LazyHStack(spacing: 6) {
                ForEach(assets, id: \.localIdentifier) { asset in
                    Thumbnail(asset: asset)
                }
            }
        }
        .frame(height: 96)
    }
}

struct Thumbnail: View {
    let asset: PHAsset
    @State private var image: UIImage?

    var body: some View {
        ZStack(alignment: .bottomTrailing) {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFill()
            } else {
                Color.gray.opacity(0.2)
            }
            if asset.mediaType == .video {
                Image(systemName: "video.fill")
                    .font(.caption2)
                    .foregroundStyle(.white)
                    .padding(4)
            }
        }
        .frame(width: 72, height: 96)
        .clipShape(RoundedRectangle(cornerRadius: 8))
        .task(id: asset.localIdentifier) {
            image = await loadThumbnail()
        }
    }

    private func loadThumbnail() async -> UIImage? {
        await withCheckedContinuation { continuation in
            let options = PHImageRequestOptions()
            options.deliveryMode = .highQualityFormat   // one callback only
            options.isNetworkAccessAllowed = true
            PHImageManager.default().requestImage(
                for: asset,
                targetSize: CGSize(width: 216, height: 288),
                contentMode: .aspectFill,
                options: options
            ) { image, _ in
                continuation.resume(returning: image)
            }
        }
    }
}
