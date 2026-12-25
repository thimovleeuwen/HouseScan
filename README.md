# HouseScan

An iPhone app that scans your house room by room with the camera and LiDAR scanner, and turns it into
a 2D floor plan and a 3D model. It uses Apple's RoomPlan. Everything stays on the phone.

| 2D plan | 3D model |
| --- | --- |
| ![Floor plan of a made-up house](docs/plan.png) | ![3D model of the same made-up house](docs/model.png) |

The example is a made-up house (`SampleHouse.swift`), not a real scan.

Needs an iPhone Pro or iPad Pro with LiDAR and iOS 17 or later.

## Put it on your iPhone

1. Install Xcode from the Mac App Store. Open it once and let it add iOS support.
2. Open `HouseScan.xcodeproj`.
3. Xcode > Settings > Accounts: add your Apple Account. A free account works.
4. Create `Config/Local.xcconfig` with one line: `DEVELOPMENT_TEAM = ` and your team ID. It is in the
   project's build settings under Development Team once you choose your team in Signing & Capabilities.
   Git ignores that file. If Xcode says the bundle identifier is taken, change it to something of your own.
5. On the iPhone, turn on Settings > Privacy & Security > Developer Mode.
6. Connect the iPhone, select it at the top of Xcode and press Run.
   If the iPhone doesn't trust the app yet: Settings > General > VPN & Device Management.

With a free account the app stops opening after 7 days. Press Run again to renew it; your scans are kept
as long as you don't delete the app.

## Scan well

- Turn on the lights and open the inside doors before you start.
- Walk slowly along the walls and show the phone every corner, door and window.
- Scan the whole house in one go if you can, and keep the app open between rooms.
- Another day, start in a room you already scanned. The app recognises it and lines up the new rooms.
- If a room can't be lined up it turns orange. Tap Arrange to drag and turn it into place.

Sizes are estimates. Measure by hand before you build or order anything. The scan doesn't know
which way a door opens: tap a door on the 2D plan to change its hinge side or direction.

## Furniture

The app names furniture in three steps: what the scanner reports, the surroundings (a table with an office
chair is a desk), and photos it takes while you scan, which are recognised on the phone itself.

- Hold each item fully in view for a moment, from about 2 metres.
- Orange items with a question mark are guesses. Tap one to see its photo and choose the right type.
- Tap any item to change its type or size, or to delete it. Arrange moves and turns it.
- Lamps, plants, rugs and other things the scanner skips: Rooms > a room > Add furniture.
- Rooms scanned with the first version are upgraded when you open the house. They have no photos.

## Photo view

**Photo** shows the 3D model with the pictures from the scan on the walls and floor. If the LiDAR's distances are
available during the scan, everything in the room appears as coloured points; otherwise the pictures are put on
the furniture shapes. The first time takes a moment. Places the camera never saw get the colour around them.

- Needs rooms scanned with this version. Turn on all lights and move slowly.
- Point the phone at the floor and at every side of the furniture as well.
- The pictures stay on the phone and take up to about 100 MB per room.

## Code

| Folder | What it does |
| --- | --- |
| `HouseScan/Core` | Geometry, house model, wall building, storage |
| `HouseScan/Scan` | RoomPlan and ARKit: scanning, lining up rooms, importing |
| `HouseScan/Rendering` | 2D drawing, 3D scene, PDF, image and USDZ export |
| `HouseScan/Views` | Screens |

`Tests/check.sh` type-checks the iOS code and tests the core on the Mac, without needing Xcode.
Scans are in the Files app under On My iPhone > HouseScan, including RoomPlan's original output.
