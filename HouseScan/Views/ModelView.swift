import SceneKit
import SwiftUI

struct ModelView: View {
    let house: House
    let level: Int?
    var photos: [UUID: PhotoModel] = [:]
    var revision = 0

    @AppStorage("showFurniture") private var showFurniture = true
    @AppStorage("cutWalls") private var cutWalls = true

    var body: some View {
        SceneContainer(house: house, options: SceneOptions(
            level: house.levels.contains(level ?? .min) ? level : nil, showFurniture: showFurniture, cutWalls: cutWalls), photos: photos, revision: revision)
            .accessibilityLabel("3D model of \(house.name)")
            .safeAreaInset(edge: .bottom) {
                HStack {
                    Toggle("Furniture", systemImage: "sofa", isOn: $showFurniture)
                    Toggle("Low walls", systemImage: "square.split.1x2", isOn: $cutWalls)
                    Spacer()
                }
                .toggleStyle(.button)
                .buttonStyle(.bordered)
                .padding()
                .background(.bar)
            }
    }
}

private struct SceneContainer: UIViewRepresentable {
    let house: House
    let options: SceneOptions
    let photos: [UUID: PhotoModel]
    let revision: Int

    final class Coordinator {
        var house: House?
        var options: SceneOptions?
        var revision = 0
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> SCNView {
        let view = FittingSceneView()
        view.backgroundColor = .secondarySystemBackground
        view.antialiasingMode = .multisampling4X
        view.allowsCameraControl = true
        view.defaultCameraController.interactionMode = .orbitTurntable
        view.defaultCameraController.maximumVerticalAngle = 89
        return view
    }

    func updateUIView(_ view: SCNView, context: Context) {
        let previous = context.coordinator
        guard previous.house != house || previous.options != options || previous.revision != revision else { return }
        let keepCamera = previous.house?.id == house.id && previous.options?.level == options.level
        let transform = view.pointOfView?.worldTransform
        previous.house = house
        previous.options = options
        previous.revision = revision

        let scene = HouseScene.make(for: house, options: options, photos: photos)
        HouseScene.addCameraAndLights(to: scene)
        let camera = scene.rootNode.childNode(withName: "Camera", recursively: false)
        let (low, high) = scene.rootNode.childNodes[0].boundingBox
        view.scene = scene
        view.pointOfView = camera
        view.setNeedsLayout()
        view.defaultCameraController.target = SCNVector3((low.x + high.x) / 2, (low.y + high.y) / 2, (low.z + high.z) / 2)
        if keepCamera, let transform { camera?.setWorldTransform(transform) }
    }
}

/// Applies the camera's viewing angle to the short side, so the house fits in portrait and landscape.
private final class FittingSceneView: SCNView {
    override func layoutSubviews() {
        super.layoutSubviews()
        pointOfView?.camera?.projectionDirection = bounds.width < bounds.height ? .horizontal : .vertical
    }
}
