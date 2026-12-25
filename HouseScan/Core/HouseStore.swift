import Foundation

/// Keeps every house in its own folder: `Documents/Houses/<id>/house.json`, next to the raw scans.
@MainActor
final class HouseStore: ObservableObject {
    @Published private(set) var houses: [House] = []
    @Published var errorMessage: String?

    private let root: URL
    private let files = FileManager.default

    init(root: URL = URL.documentsDirectory.appending(path: "Houses")) {
        self.root = root
        load()
    }

    func house(_ id: UUID) -> House? { houses.first { $0.id == id } }

    func save(_ house: House) {
        if let i = houses.firstIndex(where: { $0.id == house.id }) {
            houses[i] = house
        } else {
            houses.insert(house, at: 0)
        }
        attempt("save \(house.name)") {
            let encoder = JSONEncoder()
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            try write(encoder.encode(house), to: folder(house.id).appending(path: "house.json"))
        }
    }

    func update(_ id: UUID, _ change: (inout House) -> Void) {
        guard var house = house(id) else { return }
        change(&house)
        save(house)
    }

    func delete(_ house: House) {
        attempt("delete \(house.name)") {
            try files.removeItem(at: folder(house.id))
            houses.removeAll { $0.id == house.id }
        }
    }

    func deleteRoom(_ roomID: UUID, from houseID: UUID) {
        for item in house(houseID)?.rooms.first(where: { $0.id == roomID })?.furniture ?? [] {
            try? files.removeItem(at: photoURL(item.id, in: houseID))
        }
        update(houseID) { $0.rooms.removeAll { $0.id == roomID } }
        try? files.removeItem(at: rawScanURL(roomID, in: houseID))
        try? files.removeItem(at: labelsURL(roomID, in: houseID))
        try? files.removeItem(at: framesURL(roomID, in: houseID))
        try? files.removeItem(at: photoModelURL(roomID, in: houseID))
    }

    // MARK: Scan files

    /// The untouched RoomPlan result, kept so a better importer can be run on it later.
    func saveRawScan(_ data: Data, room: UUID, house: UUID) {
        attempt("save the raw scan") { try write(data, to: rawScanURL(room, in: house)) }
    }

    func saveLabels(_ data: Data, room: UUID, house: UUID) {
        attempt("save the photo labels") { try write(data, to: labelsURL(room, in: house)) }
    }

    /// What the image recognition saw per item, as saved with the scan.
    func labels(room: UUID, house: UUID) -> [String: [String: Double]] {
        guard let data = try? Data(contentsOf: labelsURL(room, in: house)) else { return [:] }
        return (try? JSONDecoder().decode([String: [String: Double]].self, from: data)) ?? [:]
    }

    func rawScan(room: UUID, house: UUID) -> Data? { try? Data(contentsOf: rawScanURL(room, in: house)) }

    /// Pictures of single pieces of furniture, taken during the scan. They never leave the phone.
    func savePhoto(_ data: Data, furniture: UUID, house: UUID) {
        attempt("save a furniture photo") { try write(data, to: photoURL(furniture, in: house)) }
    }

    func photo(furniture: UUID, house: UUID) -> Data? { try? Data(contentsOf: photoURL(furniture, in: house)) }

    func deleteFurniture(_ id: UUID, from houseID: UUID) {
        update(houseID) { $0.removeFurniture(id) }
        try? files.removeItem(at: photoURL(id, in: houseID))
    }

    /// ARKit's memory of the house, used to line up rooms that are scanned another day.
    func saveWorldMap(_ data: Data, house: UUID) {
        attempt("save the position map") { try write(data, to: worldMapURL(house)) }
    }

    func worldMap(for house: UUID) -> Data? { try? Data(contentsOf: worldMapURL(house)) }

    /// The scan pictures of a room, and the photo model made from them.
    func framesURL(_ room: UUID, in house: UUID) -> URL { folder(house).appending(path: "frames/\(room.uuidString)") }
    func photoModelURL(_ room: UUID, in house: UUID) -> URL { folder(house).appending(path: "photo3d/\(room.uuidString)") }

    // MARK: Private

    private func folder(_ id: UUID) -> URL { root.appending(path: id.uuidString) }
    private func worldMapURL(_ id: UUID) -> URL { folder(id).appending(path: "world.armap") }
    private func labelsURL(_ room: UUID, in house: UUID) -> URL {
        folder(house).appending(path: "labels/\(room.uuidString).json")
    }
    private func photoURL(_ id: UUID, in house: UUID) -> URL { folder(house).appending(path: "photos/\(id.uuidString).jpg") }
    private func rawScanURL(_ room: UUID, in house: UUID) -> URL {
        folder(house).appending(path: "scans/\(room.uuidString).json")
    }

    private func write(_ data: Data, to url: URL) throws {
        try files.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
    }

    private func attempt(_ what: String, _ work: () throws -> Void) {
        do { try work() } catch { errorMessage = "Could not \(what): \(error.localizedDescription)" }
    }

    private func load() {
        let folders = (try? files.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? []
        var unreadable = 0
        for folder in folders {
            let url = folder.appending(path: "house.json")
            guard files.fileExists(atPath: url.path) else { continue }
            do { houses.append(try JSONDecoder().decode(House.self, from: Data(contentsOf: url))) } catch { unreadable += 1 }
        }
        houses.sort { $0.createdAt > $1.createdAt }
        if unreadable > 0 {
            errorMessage = "\(unreadable) house file(s) could not be read. They were left untouched in the Files app."
        }
    }
}
