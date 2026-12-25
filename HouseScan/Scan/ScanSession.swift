import ARKit
import AVFoundation
import RoomPlan
import SwiftUI

/// Runs one visit through the house: any number of rooms in a single shared coordinate space.
@MainActor
final class ScanSession: ObservableObject {
    enum Phase: Equatable {
        /// Between two rooms: ARKit keeps tracking while the user walks.
        case walking
        case locating
        case scanning
        case processing
        case review
        case failed(String)
    }

    /// Where the rooms scanned right now belong.
    private enum Space {
        case house
        /// Not lined up with the house. All rooms of this space share one parking placement.
        case detached(Placement?)
    }

    @Published private(set) var phase: Phase = .scanning
    @Published private(set) var suggestedName: String?
    @Published private(set) var savedCount = 0
    /// What was recognised in the room under review.
    @Published private(set) var foundFurniture: [Furniture] = []

    let arSession = ARSession()
    private(set) lazy var captureView: RoomCaptureView = {
        // Never start at size zero: RoomPlan's renderer then cannot create its first image. Layout sets the real size.
        let view = RoomCaptureView(frame: CGRect(x: 0, y: 0, width: 402, height: 874), arSession: arSession)
        view.delegate = receiver
        return view
    }()

    private let store: HouseStore
    private let houseID: UUID
    private lazy var receiver = CaptureReceiver(session: self)
    private var space: Space = .house
    private var worldMap: ARWorldMap?
    /// ARKit's current coordinates no longer match `space`.
    private var positionLost: Bool
    private var result: CapturedRoom?
    private var draft: Room?
    private var photos = FurniturePhotoResult()
    private let camera = FrameCollector()
    private var archive: FrameArchive?
    private var depthTask: Task<Void, Never>?
    /// Asking for depth during a RoomPlan scan isn't documented. It is switched off for good if a scan fails with it.
    private var askedForDepth = false
    private static let depthBlockedKey = "depthBlocked"
    private var locatingTask: Task<Void, Never>?
    private var isClosed = false

    init(store: HouseStore, houseID: UUID) {
        self.store = store
        self.houseID = houseID
        positionLost = !(store.house(houseID)?.rooms.isEmpty ?? true)
        if let data = store.worldMap(for: houseID) {
            worldMap = try? NSKeyedUnarchiver.unarchivedObject(ofClass: ARWorldMap.self, from: data)
        }
    }

    // MARK: Steps

    func beginRoom() async {
        guard await AVCaptureDevice.requestAccess(for: .video) else {
            phase = .failed("HouseScan may not use the camera. Turn it on in Settings > Apps > HouseScan > Camera.")
            return
        }
        guard !isClosed else { return }
        result = nil
        draft = nil
        archive = nil
        foundFurniture = []
        suggestedName = nil
        if !positionLost {
            capture()
        } else if worldMap != nil {
            locate()
        } else {
            startDetached()
        }
    }

    func finishRoom() {
        guard phase == .scanning else { return }
        phase = .processing
        // Keeping ARKit running is what lets the next room land in the right spot.
        captureView.captureSession.stop(pauseARSession: false)
    }

    /// Gives up on lining up; the rooms are placed next to the house to be arranged by hand.
    func skipLocating() {
        guard phase == .locating else { return }
        locatingTask?.cancel()
        startDetached()
    }

    func saveRoom(name: String, level: Int) async {
        guard let result, var room = draft, let house = store.house(houseID) else { return }
        self.result = nil
        draft = nil
        room.name = name
        room.level = level
        if case .detached(let shared) = space {
            let placement = shared ?? house.parkingPlacement(for: room)
            space = .detached(placement)
            room.placement = placement
            room.needsPlacement = true
        }
        store.update(houseID) {
            $0.rooms.append(room)
            $0.straighten()
        }
        if let archive {
            self.archive = nil
            let folder = store.framesURL(room.id, in: houseID)
            // The room itself is safe already; without the pictures it only lacks the photo view.
            await Task.detached(priority: .userInitiated) { try? archive.save(to: folder) }.value
        }
        if let raw = try? JSONEncoder().encode(result) { store.saveRawScan(raw, room: room.id, house: houseID) }
        for (id, photo) in photos.photos where room.furniture.contains(where: { $0.id == id }) {
            store.savePhoto(photo, furniture: id, house: houseID)
        }
        if let labels = try? JSONEncoder().encode(photos.labels) { store.saveLabels(labels, room: room.id, house: houseID) }
        photos = FurniturePhotoResult()
        savedCount += 1
        phase = .walking
        await rememberPosition()
    }

    func close() {
        isClosed = true
        locatingTask?.cancel()
        depthTask?.cancel()
        camera.clear()
        captureView.captureSession.stop()
        arSession.pause()
    }

    /// iOS stops the camera in the background, after which ARKit no longer knows where it is.
    func appWentToBackground() {
        guard !isClosed else { return }
        positionLost = true
        switch phase {
        case .scanning:
            phase = .failed("The scan stopped because the app went to the background. Please scan this room again.")
            camera.clear()
            captureView.captureSession.stop()
        case .locating:
            locatingTask?.cancel()
            phase = .failed("The app went to the background. Try again to continue.")
        case .walking, .processing, .review, .failed:
            break
        }
    }

    // MARK: Results from RoomPlan

    fileprivate func received(_ room: CapturedRoom, error: Error?) async {
        guard phase == .processing else { return }
        if let error {
            blockDepthIfAsked()
            phase = .failed(error.localizedDescription)
        } else if room.walls.isEmpty {
            blockDepthIfAsked()
            phase = .failed("No walls were found. Walk slowly and point the phone at the walls, corners and doors.")
        } else {
            let frames = camera.frames
            camera.clear()
            let (draft, photos) = await Task.detached(priority: .userInitiated) {
                let plain = RoomImporter.room(from: room, name: "", level: 0)
                let photos = PhotoClassifier.look(at: RoomImporter.detections(in: room).map(\.item),
                                                  floorY: RoomImporter.floorHeight(of: room), walls: plain.walls, in: frames)
                return (RoomImporter.room(from: room, name: "", level: 0, photos: photos.guesses), photos)
            }.value
            guard phase == .processing, !isClosed else { return }
            result = room
            self.draft = draft
            self.photos = photos
            archive = frames.isEmpty ? nil : FrameArchive(floorY: RoomImporter.floorHeight(of: room), frames: frames)
            foundFurniture = draft.furniture
            suggestedName = RoomImporter.suggestedName(for: room)
            phase = .review
        }
    }

    /// RoomPlan also stops by itself, for example when the room is too large or the phone too hot.
    /// Returns false for a scan that was given up, so that its late result is ignored.
    fileprivate func captureEnded() -> Bool {
        camera.stop()
        if phase == .scanning { phase = .processing }
        return phase == .processing
    }

    // MARK: Private

    private func startDetached() {
        let houseHasRooms = !(store.house(houseID)?.rooms.isEmpty ?? true)
        space = houseHasRooms ? .detached(nil) : .house
        worldMap = nil
        positionLost = false
        arSession.run(ARWorldTrackingConfiguration(), options: [.resetTracking, .removeExistingAnchors])
        capture()
    }

    private func capture() {
        phase = .scanning
        captureView.captureSession.run(configuration: RoomCaptureSession.Configuration())
        camera.start(arSession)
        askForDepth()
    }

    /// The photo model needs LiDAR distances, which RoomPlan often leaves out of the camera frames.
    private func askForDepth() {
        askedForDepth = false
        depthTask?.cancel()
        guard !UserDefaults.standard.bool(forKey: Self.depthBlockedKey), ARWorldTrackingConfiguration.supportsFrameSemantics(.sceneDepth) else { return }
        depthTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(1.5))
            guard let self, !Task.isCancelled, self.phase == .scanning, let frame = self.arSession.currentFrame,
                  frame.sceneDepth == nil, frame.smoothedSceneDepth == nil,
                  let configuration = self.arSession.configuration?.copy() as? ARWorldTrackingConfiguration else { return }
            self.askedForDepth = true
            // RoomPlan's own settings plus depth, without resetting anything.
            configuration.frameSemantics.insert(.sceneDepth)
            self.arSession.run(configuration)
        }
    }

    private func blockDepthIfAsked() {
        if askedForDepth { UserDefaults.standard.set(true, forKey: Self.depthBlockedKey) }
    }

    private func locate() {
        phase = .locating
        let configuration = ARWorldTrackingConfiguration()
        configuration.initialWorldMap = worldMap
        arSession.run(configuration, options: [.resetTracking, .removeExistingAnchors])
        locatingTask?.cancel()
        locatingTask = Task { [weak self] in
            // The first frames can still carry the state from before the reset.
            try? await Task.sleep(for: .seconds(1))
            while !Task.isCancelled {
                guard let self else { return }
                if case .normal = self.arSession.currentFrame?.camera.trackingState {
                    self.positionLost = false
                    self.capture()
                    return
                }
                try? await Task.sleep(for: .milliseconds(250))
            }
        }
    }

    private func rememberPosition() async {
        guard !positionLost else { return }
        let map: ARWorldMap? = await withCheckedContinuation { continuation in
            arSession.getCurrentWorldMap { map, _ in continuation.resume(returning: map) }
        }
        guard let map, !positionLost else { return }
        worldMap = map
        // A detached map has another origin, so it must not replace the one of the house.
        if case .house = space,
           let data = try? NSKeyedArchiver.archivedData(withRootObject: map, requiringSecureCoding: true) {
            store.saveWorldMap(data, house: houseID)
        }
    }
}

/// RoomPlan wants an `NSCoding` delegate, which is why this is a separate object.
@objc(CaptureReceiver)
private final class CaptureReceiver: NSObject, RoomCaptureViewDelegate {
    private weak var session: ScanSession?

    init(session: ScanSession) { self.session = session }
    required init?(coder: NSCoder) { nil }
    func encode(with coder: NSCoder) {}

    func captureView(shouldPresent roomDataForProcessing: CapturedRoomData, error: Error?) -> Bool {
        // RoomPlan calls its view delegate on the main thread.
        guard Thread.isMainThread else { return true }
        return MainActor.assumeIsolated { session?.captureEnded() ?? false }
    }

    func captureView(didPresent processedResult: CapturedRoom, error: Error?) {
        Task { @MainActor [weak session] in await session?.received(processedResult, error: error) }
    }
}

struct CaptureViewContainer: UIViewRepresentable {
    let session: ScanSession
    func makeUIView(context: Context) -> RoomCaptureView { session.captureView }
    func updateUIView(_ view: RoomCaptureView, context: Context) {}
}

/// Plain camera picture, shown while ARKit looks for a place it knows.
struct CameraView: UIViewRepresentable {
    let arSession: ARSession
    func makeUIView(context: Context) -> ARSCNView {
        let view = ARSCNView()
        view.session = arSession
        return view
    }
    func updateUIView(_ view: ARSCNView, context: Context) {}
}
