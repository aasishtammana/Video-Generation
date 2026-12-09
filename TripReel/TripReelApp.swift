import SwiftUI

@main
struct TripReelApp: App {
    @StateObject private var model = AppModel()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(model)
                .preferredColorScheme(.dark)
                .task {
                    if AutoTest.isEnabled {
                        await AutoTest.run(model: model)
                    }
                }
        }
    }
}
