import SceneKit
import SwiftUI

enum ExportKind: String, CaseIterable, Identifiable {
    case pdf = "Floor plan (PDF, to scale)"
    case png = "Floor plan (image)"
    case usdz = "3D model (USDZ)"
    var id: Self { self }
}

@MainActor
enum Exporter {
    struct Failure: LocalizedError {
        var errorDescription: String?
    }

    static func export(_ house: House, as kind: ExportKind) throws -> [URL] {
        let folder = FileManager.default.temporaryDirectory.appending(path: "Export-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let name = house.name.components(separatedBy: CharacterSet(charactersIn: "/:\\")).joined(separator: "-")
        switch kind {
        case .pdf:
            let url = folder.appending(path: "\(name).pdf")
            try writePDF(house, to: url)
            return [url]
        case .png:
            return try house.levels.map { level in
                let url = folder.appending(path: "\(name) - \(House.levelName(level)).png")
                try writePNG(house, level: level, to: url)
                return url
            }
        case .usdz:
            let url = folder.appending(path: "\(name).usdz")
            let scene = HouseScene.make(for: house, options: SceneOptions(cutWalls: false))
            guard scene.write(to: url, options: nil, delegate: nil, progressHandler: nil) else {
                throw Failure(errorDescription: "The 3D model could not be written.")
            }
            return [url]
        }
    }

    // MARK: PDF

    static let scales = [20.0, 25, 50, 75, 100, 150, 200, 250, 500, 1000]
    private static let pointsPerMetre = 72 / 0.0254

    /// One A4 page per level, at the largest common scale that fits.
    private static func writePDF(_ house: House, to url: URL) throws {
        var box = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let pdf = CGContext(url as CFURL, mediaBox: &box, nil) else {
            throw Failure(errorDescription: "The PDF could not be created.")
        }
        for level in house.levels {
            let page = PlanPage(house: house, level: level)
            let renderer = ImageRenderer(content: page)
            renderer.render { size, draw in
                var media = CGRect(origin: .zero, size: size)
                pdf.beginPage(mediaBox: &media)
                draw(pdf)
                pdf.endPage()
            }
        }
        pdf.closePDF()
    }

    struct PlanPage: View {
        let house: House
        let level: Int

        var body: some View {
            let rooms = house.placedRooms(on: level)
            let drawing = FloorPlanDrawing(rooms: rooms)
            let bounds = drawing.bounds ?? Bounds([.zero])!
            let landscape = bounds.width > bounds.height
            let page = landscape ? CGSize(width: 842, height: 595) : CGSize(width: 595, height: 842)
            let area = CGSize(width: page.width - 72, height: page.height - 130)
            let ratio = Exporter.scales.first {
                bounds.width * Exporter.pointsPerMetre / $0 <= area.width
                    && bounds.height * Exporter.pointsPerMetre / $0 <= area.height
            } ?? 1000
            VStack(alignment: .leading, spacing: 0) {
                HStack(alignment: .firstTextBaseline) {
                    Text(house.name).font(.system(size: 18, weight: .bold))
                    Text(House.levelName(level)).font(.system(size: 14))
                    Spacer()
                    Text(Format.area(rooms.reduce(0) { $0 + $1.area })).font(.system(size: 14))
                }
                .frame(height: 30)
                Canvas { context, size in
                    drawing.draw(in: context, viewport: .centered(on: bounds.center, scale: Exporter.pointsPerMetre / ratio, in: size),
                                 style: .print)
                }
                .frame(width: area.width, height: area.height)
                HStack {
                    Text("Scale 1:\(Int(ratio)) when printed on A4 at 100%")
                    Spacer()
                    Text("Made from a phone scan. Measure on site before you build or order.")
                }
                .font(.system(size: 9))
                .frame(height: 28)
            }
            .foregroundStyle(.black)
            .padding(36)
            .frame(width: page.width, height: page.height)
            .background(.white)
        }
    }

    // MARK: Image

    private static func writePNG(_ house: House, level: Int, to url: URL) throws {
        let drawing = FloorPlanDrawing(rooms: house.placedRooms(on: level))
        guard let bounds = drawing.bounds else { throw Failure(errorDescription: "This floor has no rooms.") }
        let scale = min(100, 2400 / max(bounds.width, bounds.height))
        let size = CGSize(width: bounds.width * scale + 80, height: bounds.height * scale + 80)
        let renderer = ImageRenderer(content: Canvas { context, size in
            drawing.draw(in: context, viewport: .centered(on: bounds.center, scale: scale, in: size), style: .print)
        }
        .frame(width: size.width, height: size.height)
        .background(.white))
        renderer.scale = 2
        guard let image = renderer.cgImage,
              let out = CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil) else {
            throw Failure(errorDescription: "The image could not be created.")
        }
        CGImageDestinationAddImage(out, image, nil)
        guard CGImageDestinationFinalize(out) else { throw Failure(errorDescription: "The image could not be saved.") }
    }
}
