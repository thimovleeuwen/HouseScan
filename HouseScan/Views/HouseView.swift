import SwiftUI

struct HouseView: View {
    let houseID: UUID

    private enum Tab: String, CaseIterable { case plan = "2D", model = "3D", photo = "Photo", rooms = "Rooms" }

    @EnvironmentObject private var store: HouseStore
    @State private var tab: Tab = .plan
    @State private var level: Int?
    @State private var isScanning = false
    @State private var shared: SharedFiles?
    @State private var exportError: String?

    var body: some View {
        if let house = store.house(houseID) {
            content(house)
                .navigationTitle(house.name)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar(house) }
                .task { await RoomImporter.upgradeFurniture(of: houseID, in: store) }
                .fullScreenCover(isPresented: $isScanning) {
                    ScanView(store: store, houseID: houseID, startLevel: level ?? house.rooms.last?.level ?? 0)
                }
                .sheet(item: $shared) { ShareSheet(urls: $0.urls) }
                .alert("Export failed", isPresented: .init(get: { exportError != nil }, set: { if !$0 { exportError = nil } })) {
                    Button("OK") {}
                } message: {
                    Text(exportError ?? "")
                }
        }
    }

    @ViewBuilder private func content(_ house: House) -> some View {
        if house.rooms.isEmpty {
            ContentUnavailableView {
                Label("Scan your first room", systemImage: "viewfinder")
            } description: {
                Text("Turn on the lights and open the inside doors. Then walk slowly along the walls.")
            } actions: {
                Button("Start scanning") { isScanning = true }.buttonStyle(.borderedProminent)
            }
        } else {
            VStack(spacing: 0) {
                HStack {
                    Picker("View", selection: $tab) {
                        ForEach(Tab.allCases, id: \.self) { Text($0.rawValue) }
                    }
                    .pickerStyle(.segmented)
                    if tab != .rooms, house.levels.count > 1 { levelMenu(house) }
                }
                .padding(.horizontal).padding(.vertical, 8)
                switch tab {
                case .plan: FloorPlanView(house: house, level: planLevel(house)).id(planLevel(house))
                case .model: ModelView(house: house, level: level)
                case .photo: PhotoView(house: house, level: level)
                case .rooms: RoomListView(house: house)
                }
            }
        }
    }

    private func planLevel(_ house: House) -> Int {
        if let level, house.levels.contains(level) { return level }
        return house.levels.contains(0) ? 0 : house.levels[0]
    }

    private func levelMenu(_ house: House) -> some View {
        Menu {
            Picker("Floor", selection: $level) {
                if tab == .model || tab == .photo { Text("All floors").tag(Int?.none) }
                ForEach(house.levels.reversed(), id: \.self) { Text(House.levelName($0)).tag(Int?.some($0)) }
            }
        } label: {
            Label((tab == .model || tab == .photo) && level == nil ? "All floors" : House.levelName(planLevel(house)),
                  systemImage: "square.3.layers.3d")
                .font(.subheadline)
                .lineLimit(1)
        }
        .fixedSize()
    }

    @ToolbarContentBuilder private func toolbar(_ house: House) -> some ToolbarContent {
        ToolbarItemGroup(placement: .primaryAction) {
            if !house.rooms.isEmpty {
                Menu("Export", systemImage: "square.and.arrow.up") {
                    ForEach(ExportKind.allCases) { kind in
                        Button(kind.rawValue) { export(house, kind) }
                    }
                }
            }
            Button("Scan rooms", systemImage: "viewfinder") { isScanning = true }
        }
    }

    private func export(_ house: House, _ kind: ExportKind) {
        do { shared = SharedFiles(urls: try Exporter.export(house, as: kind)) } catch { exportError = error.localizedDescription }
    }
}

private struct SharedFiles: Identifiable {
    let id = UUID()
    let urls: [URL]
}

private struct ShareSheet: UIViewControllerRepresentable {
    let urls: [URL]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: urls, applicationActivities: nil)
    }
    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
