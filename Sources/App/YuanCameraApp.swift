import SwiftUI

@main
struct YuanCameraApp: App {
    @StateObject private var lutStore: LUTStore
    @StateObject private var cameraEngine: CameraEngine

    init() {
        let store = LUTStore()
        _lutStore = StateObject(wrappedValue: store)
        _cameraEngine = StateObject(wrappedValue: CameraEngine(lutStore: store))
    }

    var body: some Scene {
        WindowGroup {
            CameraView(cameraEngine: cameraEngine, lutStore: lutStore)
                .preferredColorScheme(.dark)
                .statusBarHidden(true)
        }
    }
}
