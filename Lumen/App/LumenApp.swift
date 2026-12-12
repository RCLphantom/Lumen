import SwiftUI

/// Point d'entrée de LUMEN.
@main
struct LumenApp: App {
    @StateObject private var settings = AppSettings()
    @StateObject private var camera = CameraManager()
    @StateObject private var library = PhotoLibraryManager.shared

    var body: some Scene {
        WindowGroup {
            RootView()
                .environmentObject(settings)
                .environmentObject(camera)
                .environmentObject(library)
                .preferredColorScheme(.dark)
                .statusBarHidden(true)
        }
    }
}
