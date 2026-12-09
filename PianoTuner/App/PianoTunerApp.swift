import SwiftUI

@main
struct PianoTunerApp: App {
    @State private var tuner = TunerEngine()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(tuner)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    switch phase {
                    case .active:
                        tuner.refreshPermission()
                        UIApplication.shared.isIdleTimerDisabled = true
                        tuner.start()
                    case .background:
                        UIApplication.shared.isIdleTimerDisabled = false
                        tuner.stop()
                    default:
                        break
                    }
                }
        }
    }
}
