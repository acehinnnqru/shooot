import SwiftUI

@main
struct ShoootApp: App {
    var body: some Scene {
        Window("Shooot", id: "capture") {
            ContentView()
        }
        .windowResizability(.contentSize)
    }
}
