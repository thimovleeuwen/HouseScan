import RoomPlan
import SwiftUI

struct ScanView: View {
    let store: HouseStore
    let houseID: UUID
    let startLevel: Int

    var body: some View {
        if RoomCaptureSession.isSupported {
            LiveScanView(store: store, houseID: houseID, level: startLevel)
        } else {
            UnsupportedView()
        }
    }
}

private struct UnsupportedView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            ContentUnavailableView("LiDAR needed", systemImage: "sensor.fill",
                description: Text("Scanning works on an iPhone Pro or iPad Pro with a LiDAR scanner, not in the simulator."))
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { dismiss() } } }
        }
    }
}

private struct LiveScanView: View {
    @StateObject private var session: ScanSession
    @State private var level: Int
    @State private var name = ""
    @State private var isSaving = false
    @State private var confirmClose = false
    @Environment(\.dismiss) private var dismiss

    init(store: HouseStore, houseID: UUID, level: Int) {
        _session = StateObject(wrappedValue: ScanSession(store: store, houseID: houseID))
        _level = State(initialValue: level)
    }

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            CaptureViewContainer(session: session).ignoresSafeArea()
            if session.phase == .locating || session.phase == .walking {
                CameraView(arSession: session.arSession).ignoresSafeArea()
            }
            VStack {
                topBar
                Spacer()
                panel
            }
            .padding()
        }
        .onAppear {
            UIApplication.shared.isIdleTimerDisabled = true
        }
        .task { await session.beginRoom() }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            session.close()
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didEnterBackgroundNotification)) { _ in
            session.appWentToBackground()
        }
        .onChange(of: session.phase) { _, phase in
            if phase == .review { name = session.suggestedName ?? "" }
        }
        .confirmationDialog("Stop without saving this room?", isPresented: $confirmClose, titleVisibility: .visible) {
            Button("Discard this room", role: .destructive) { dismiss() }
            Button("Keep scanning", role: .cancel) {}
        } message: {
            Text("Rooms you saved earlier are kept.")
        }
    }

    private var topBar: some View {
        HStack {
            Button {
                if session.phase == .walking { dismiss() } else { confirmClose = true }
            } label: {
                Image(systemName: "xmark").font(.headline).padding(12).background(.regularMaterial, in: Circle())
            }
            .accessibilityLabel("Close scanner")
            Spacer()
            if session.savedCount > 0 {
                Label("\(session.savedCount) saved", systemImage: "checkmark.circle.fill")
                    .font(.subheadline.weight(.medium))
                    .padding(.horizontal, 12).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule())
            }
        }
    }

    @ViewBuilder private var panel: some View {
        switch session.phase {
        case .scanning:
            Button { session.finishRoom() } label: {
                Text("Finish room").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
        case .walking:
            card {
                Text("Walk to the next room").font(.headline)
                Text("Keep the app open and the phone pointing ahead of you. Start once you are inside the room.")
                    .font(.subheadline).foregroundStyle(.secondary)
                Button { begin() } label: { Text("Start this room").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
                Button("Finish for now") { dismiss() }.frame(maxWidth: .infinity)
            }
        case .locating:
            card {
                Text("Finding your place").font(.headline)
                Text("Stand in a room you already scanned and slowly look around. New rooms then line up with it.")
                    .font(.subheadline).foregroundStyle(.secondary)
                HStack {
                    ProgressView()
                    Spacer()
                    Button("Skip and place by hand") { session.skipLocating() }
                }
            }
        case .processing:
            card { HStack { ProgressView(); Text("Building the room and naming the furniture…") } }
        case .review:
            review
        case .failed(let message):
            card {
                Text("This room was not saved").font(.headline)
                Text(message).font(.subheadline).foregroundStyle(.secondary)
                Button { begin() } label: { Text("Scan again").frame(maxWidth: .infinity) }
                    .buttonStyle(.borderedProminent)
            }
        }
    }

    private var review: some View {
        card {
            TextField("Room name", text: $name).textFieldStyle(.roundedBorder)
            Stepper(House.levelName(level), value: $level, in: -3...10)
            if !session.foundFurniture.isEmpty {
                Label(FurnitureSummary.text(for: session.foundFurniture), systemImage: "sofa")
                    .font(.subheadline).foregroundStyle(.secondary)
            }
            Button { save(continuing: true) } label: {
                Text("Save and go to next room").frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            HStack {
                Button("Scan again") { begin() }
                Spacer()
                Button("Save and finish") { save(continuing: false) }
            }
        }
        .disabled(isSaving)
    }

    private func card(@ViewBuilder _ content: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 12, content: content)
            .frame(maxWidth: 480, alignment: .leading)
            .padding()
            .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 20))
    }

    private func begin() { Task { await session.beginRoom() } }

    private func save(continuing: Bool) {
        isSaving = true
        let title = name.trimmingCharacters(in: .whitespaces)
        Task {
            await session.saveRoom(name: title.isEmpty ? "Room" : title, level: level)
            isSaving = false
            if !continuing { dismiss() }
        }
    }
}
