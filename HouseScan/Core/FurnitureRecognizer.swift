import Foundation

/// One object as the scanner reported it, before the app decides what it is.
struct Detection {
    enum Seat { case swivel, stool, dining }
    enum Use { case coffee, dining }
    enum Zone { case living, bedroom, bathroom, kitchen, dining }

    /// `kind` is the scanner's own broad category: chair, table, storage and so on.
    var item: Furniture
    var isConfident = true
    /// The table a chair belongs to, or the cabinet a hob is built into.
    var parent: UUID?
    var seat: Seat?
    var hasBack: Bool?
    var isSingleSeat = false
    var isLShaped = false
    var use: Use?
    var isShelf = false
    var zone: Zone?
}

/// What the photos of an item show, with a confidence from 0 to 1.
struct PhotoGuess: Equatable {
    var kind: Furniture.Kind
    var confidence: Double
}

/// Turns broad categories into real furniture, using details, surroundings, sizes and photos.
enum FurnitureRecognizer {
    static let version = 3

    static func recognize(_ input: [Detection], photos: [UUID: PhotoGuess] = [:]) -> [Furniture] {
        var repaired: Set<UUID> = []
        var found = input.map { detection -> Detection in
            // The scanner sometimes sees only a flat patch of an item. Give it a normal height and ask the user.
            var d = detection
            if d.item.height < 0.1, [.chair, .table, .sofa, .bed, .storage].contains(d.item.kind) {
                d.item.bottom = 0
                d.item.height = d.item.kind.typicalSize.height
                repaired.insert(d.item.id)
            }
            // These stand on the floor; a gap below is a part the scanner missed, like a washer under a dryer.
            if [.washerDryer, .refrigerator].contains(d.item.kind), (0.2...1).contains(d.item.bottom),
               !input.contains(where: { $0.item.id != d.item.id && $0.item.bottom < 0.1 && d.item.overlap(with: $0.item) > 0.5 }) {
                d.item.height = d.item.top
                d.item.bottom = 0
            }
            return d
        }
        found = withoutDuplicates(found, repaired)
        let kinds = found.map { d -> (kind: Furniture.Kind, isExplained: Bool) in
            let rule = kind(of: d, among: found)
            guard let photo = photos[d.item.id] else { return rule }
            // Clear evidence from the scan is only overruled by a very clear photo.
            if photo.kind == rule.kind { return (rule.kind, true) }
            return photo.confidence >= (rule.isExplained ? 0.7 : 0.25) ? (photo.kind, true) : rule
        }
        return zip(found, kinds).map { d, decision in
            var item = d.item
            item.kind = decision.kind
            // A chair can be pushed under a high table, but not into a low one.
            let isImpossible = d.item.kind == .chair && found.contains {
                $0.item.kind == .table && $0.item.top < 0.62 && d.item.overlap(with: $0.item) > 0.5
            }
            let isDoubtful = repaired.contains(item.id) || isImpossible
                || (!decision.isExplained && !d.isConfident)
            item.isUnsure = isDoubtful ? true : nil
            return item
        }
    }

    /// Two boxes of the same category in the same place are one item, seen twice.
    private static func withoutDuplicates(_ all: [Detection], _ repaired: Set<UUID>) -> [Detection] {
        func rank(_ d: Detection) -> Int { (repaired.contains(d.item.id) ? 0 : 2) + (d.isConfident ? 1 : 0) }
        var kept: [Detection] = []
        for d in all.sorted(by: { rank($0) > rank($1) }) {
            let isDuplicate = kept.contains { k in
                // A flat patch where something real stands is a false alarm.
                if repaired.contains(d.item.id), !repaired.contains(k.item.id), k.item.bottom < 0.1,
                   max(d.item.overlap(with: k.item), k.item.overlap(with: d.item)) > 0.2 { return true }
                guard k.item.kind == d.item.kind else { return false }
                let shared = min(k.item.top, d.item.top) - max(k.item.bottom, d.item.bottom)
                return shared > 0.5 * min(k.item.height, d.item.height)
                    && max(d.item.overlap(with: k.item), k.item.overlap(with: d.item)) > 0.6
            }
            if !isDuplicate { kept.append(d) }
        }
        return kept
    }

    private static func kind(of d: Detection, among all: [Detection]) -> (kind: Furniture.Kind, isExplained: Bool) {
        let item = d.item
        func others(_ kinds: Furniture.Kind..., within distance: Double) -> [Detection] {
            all.filter { kinds.contains($0.item.kind) && $0.item.id != item.id && $0.item.gap(to: item) <= distance }
        }

        switch item.kind {
        case .chair:
            switch d.seat {
            case .swivel: return (.officeChair, true)
            case .stool: return (.stool, true)
            case .dining: return (.chair, true)
            case nil: break
            }
            if d.hasBack == false, item.height < 0.8 { return (.stool, true) }
            if d.parent != nil || !others(.table, within: 0.1).filter({ $0.item.top > 0.62 }).isEmpty { return (.chair, true) }
            // Wide and standing on its own: a chair to relax in.
            if min(item.width, item.depth) >= 0.55, max(item.width, item.depth) >= 0.65 { return (.armchair, true) }
            return (.chair, false)

        case .sofa:
            if d.isSingleSeat { return (.armchair, true) }
            return (d.isLShaped ? .cornerSofa : .sofa, true)

        case .table:
            if item.longSide < 0.65, item.top < 0.8, !others(.bed, within: 0.3).isEmpty { return (.nightstand, true) }
            if d.use == .coffee { return (item.longSide < 0.6 ? .sideTable : .coffeeTable, true) }
            if d.use == .dining { return (.diningTable, true) }
            // A coffee table doesn't stand against the TV unit; a rack or small table does.
            if item.top < 0.7, all.contains(where: { tv in
                tv.item.kind == .television && all.contains {
                    $0.item.kind == .storage && $0.item.overlap(with: tv.item) + tv.item.overlap(with: $0.item) > 0.5 && $0.item.gap(to: item) < 0.12
                }
            }) { return (.sideTable, true) }
            if item.top < 0.62 { return (item.longSide >= 0.7 ? .coffeeTable : .sideTable, true) }
            let chairs = all.filter { $0.item.kind == .chair && ($0.parent == item.id || $0.item.gap(to: item) <= 0.45) }
            let swivels = chairs.filter { $0.seat == .swivel }.count
            if swivels > 0, swivels * 2 >= chairs.count, item.longSide >= 0.8, item.top < 1.3 { return (.desk, true) }
            if chairs.count >= 2 { return (.diningTable, true) }
            return (.table, item.top < 0.9)

        case .storage:
            if item.bottom > 1 { return (.wallCabinet, true) }
            if d.isShelf { return (.bookshelf, true) }
            if (0.75...1.2).contains(item.top) {
                let builtIn = all.contains { o in
                    [.stove, .sink, .oven, .dishwasher].contains(o.item.kind)
                        && (o.parent == item.id || o.item.overlap(with: item) > 0.5)
                }
                if builtIn || (d.zone == .kitchen && item.depth > 0.5) { return (.kitchenCounter, true) }
            }
            if all.contains(where: { $0.item.kind == .sink && $0.item.bottom > item.top - 0.2 && $0.item.overlap(with: item) > 0.5 }) {
                return (.storage, true)
            }
            if all.contains(where: { $0.item.kind == .television && $0.item.bottom > item.top - 0.15 && $0.item.overlap(with: item) > 0.5 }) {
                return (.tvUnit, true)
            }
            if item.longSide < 0.65, item.top < 0.75, !others(.bed, within: 0.4).isEmpty { return (.nightstand, true) }
            if d.zone == .bedroom { return (item.top >= 1.6 ? .wardrobe : .dresser, true) }
            return (.storage, false)

        case .television:
            let isOnDesk = all.contains { $0.item.kind == .table && $0.item.top > 0.62 && item.overlap(with: $0.item) > 0.5 }
            return (item.width < 0.85 && isOnDesk ? .monitor : .television, true)

        default:
            return (item.kind, true)
        }
    }
}

extension FurnitureRecognizer {
    /// Applies better rules to a room that may have been corrected by hand: only names the app was unsure or
    /// vague about change. Moved, added, deleted and edited items stay as they are.
    static func refine(_ current: [Furniture], with input: [Detection], photos: [UUID: PhotoGuess]) -> [Furniture] {
        let renewed = Dictionary(uniqueKeysWithValues: recognize(input, photos: photos).map { ($0.id, $0) })
        let scanned = Dictionary(uniqueKeysWithValues: input.map { ($0.item.id, $0.item) })
        return current.map { old in
            guard old.isEdited != true, let new = renewed[old.id], let raw = scanned[old.id] else { return old }
            var item = old
            if [.chair, .table, .storage, .coffeeTable].contains(old.kind) {
                item.kind = new.kind
                item.isUnsure = old.isUnsure == true ? new.isUnsure : nil
            }
            if old.kind == new.kind, abs(old.height - raw.height) < 0.001, abs(old.bottom - raw.bottom) < 0.001 {
                item.height = new.height
                item.bottom = new.bottom
            }
            return item
        }
    }
}

extension Furniture {
    var longSide: Double { max(width, depth) }
}
