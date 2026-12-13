import SwiftUI

struct RootView: View {
    @EnvironmentObject var camera: CameraManager
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var library: PhotoLibraryManager
    @Environment(\.scenePhase) private var scenePhase

    @State private var showGallery = false
    @State private var showSettings = false

    var body: some View {
        ZStack {
            CameraScreen(showGallery: $showGallery, showSettings: $showSettings)
            if camera.authorization == .denied {
                PermissionView()
            }
        }
        .task {
            camera.attach(settings: settings)
            await camera.start()
            if library.authorization == .notDetermined {
                await library.requestAuthorization()
            }
        }
        .onChange(of: scenePhase) { _, phase in
            if phase == .active {
                Task { await camera.start() }
            } else if phase == .background {
                camera.stop()
            }
        }
        .alert(item: $camera.alert) { alert in
            Alert(title: Text(alert.title), message: Text(alert.message), dismissButton: .default(Text("OK")))
        }
        .fullScreenCover(isPresented: $showGallery) {
            GalleryView()
                .environmentObject(library)
                .environmentObject(settings)
                .preferredColorScheme(.dark)
        }
        .fullScreenCover(item: $camera.pendingReview) { photo in
            EditorView(source: .captured(photo))
                .environmentObject(library)
                .environmentObject(settings)
                .preferredColorScheme(.dark)
        }
        .sheet(isPresented: $showSettings) {
            SettingsView()
                .environmentObject(settings)
                .environmentObject(camera)
                .preferredColorScheme(.dark)
        }
    }
}

struct PermissionView: View {
    var body: some View {
        VStack(spacing: 18) {
            Image(systemName: "camera.aperture").font(.system(size: 44, weight: .ultraLight)).foregroundStyle(Theme.accent)
            Text("Accès à la caméra requis").font(Theme.font(20, .semibold))
            Text("LUMEN a besoin de la caméra pour fonctionner. Autorise-la dans les Réglages.")
                .font(Theme.font(14)).foregroundStyle(Theme.textSecondary).multilineTextAlignment(.center)
            Button("Ouvrir les Réglages") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(.borderedProminent).tint(Theme.accent).foregroundStyle(.black)
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.background)
    }
}
