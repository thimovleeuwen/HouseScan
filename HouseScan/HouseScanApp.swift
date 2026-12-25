import SwiftUI

@main
struct HouseScanApp: App {
    @StateObject private var store = HouseStore()

    var body: some Scene {
        WindowGroup {
            HouseListView().environmentObject(store)
        }
    }
}
