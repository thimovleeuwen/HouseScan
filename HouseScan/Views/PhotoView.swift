import SwiftUI

/// Makes the photo models of a house when they are first needed, and keeps them for the next time.
@MainActor
final class PhotoLibrary: ObservableObject {
    @Published private(set) var models: [UUID: PhotoModel] = [:]
    @Published private(set) var progress: Double?
    /// Counts up when `models` changes, so that the 3D view knows it has to redraw.
    @Published private(set) var revision = 0
    private var keys: [UUID: String] = [:]

    func load(_ house: House, from store: HouseStore) async {
        for room in house.rooms {
            let frames = store.framesURL(room.id, in: house.id), saved = store.photoModelURL(room.id, in: house.id)
            let key = PhotoModel.key(for: room)
            guard keys[room.id] != key, FrameArchive.exists(in: frames) else { continue }
            let work = Task.detached(priority: .userInitiated) { [weak self] () -> PhotoModel? in
                if let model = PhotoModel.load(from: saved, key: key) { return model }
                guard let archive = try? FrameArchive(folder: frames) else { return nil }
                let model = PhotoBaker.bake(room, from: archive) { value in Task { @MainActor in self?.report(value) } }
                guard !Task.isCancelled else { return nil }
                try? model.save(to: saved, key: key)
                return model
            }
            let model = await withTaskCancellationHandler { await work.value } onCancel: { work.cancel() }
            guard !Task.isCancelled else { break }
            keys[room.id] = key
            models[room.id] = model
            revision += 1
        }
        progress = nil
    }

    private func report(_ value: Double) { progress = value < 1 ? value : nil }
}

struct PhotoView: View {
    let house: House
    let level: Int?
    @EnvironmentObject private var store: HouseStore
    @StateObject private var library = PhotoLibrary()

    var body: some View {
        let missing = house.rooms.filter { !FrameArchive.exists(in: store.framesURL($0.id, in: house.id)) }
        Group {
            if missing.count == house.rooms.count {
                ContentUnavailableView("Scan again for photos", systemImage: "camera.viewfinder",
                    description: Text("These rooms were scanned before the app kept pictures. Rooms you scan from now on appear here with their real colors."))
            } else {
                ModelView(house: house, level: level, photos: library.models, revision: library.revision)
                    .overlay(alignment: .top) {
                        VStack {
                            if let progress = library.progress {
                                ProgressView(value: progress) { Text("Putting the photos in place…").font(.subheadline) }
                            } else if !missing.isEmpty {
                                Text("Without photos: \(missing.map(\.name).joined(separator: ", "))").font(.subheadline).foregroundStyle(.secondary)
                            }
                        }
                        .padding(10)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 12))
                        .padding()
                        .opacity(library.progress == nil && missing.isEmpty ? 0 : 1)
                    }
            }
        }
        .task(id: house.rooms.map(PhotoModel.key)) { await library.load(house, from: store) }
    }
}
