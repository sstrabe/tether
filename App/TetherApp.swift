import SwiftUI

@main
struct TetherApp: App {
    @StateObject private var model = TunnelModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                // one look, day and night: the app lives on its own dark ground
                .preferredColorScheme(.dark)
                .tint(Tide.mint)
        }
    }
}
