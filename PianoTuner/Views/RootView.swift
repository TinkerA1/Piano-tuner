import SwiftUI

struct RootView: View {
    @Environment(TunerEngine.self) private var tuner
    @AppStorage("hasOnboarded") private var hasOnboarded = false

    var body: some View {
        @Bindable var tuner = tuner
        TabView(selection: $tuner.selectedTab) {
            Tab("Tune", systemImage: "tuningfork", value: AppTab.tune) {
                if tuner.permission == .denied { MicDeniedView() } else { TuneView() }
            }
            Tab("My Piano", systemImage: "pianokeys", value: AppTab.piano) { PianoView() }
            Tab("Guide", systemImage: "book", value: AppTab.guide) { GuideView() }
        }
        .tint(.primary)
        .fullScreenCover(isPresented: Binding(get: { !hasOnboarded }, set: { hasOnboarded = !$0 })) {
            OnboardingView { hasOnboarded = true }
        }
        .fullScreenCover(isPresented: Binding(get: { tuner.measuring != nil }, set: { if !$0 { tuner.cancelMeasuring() } })) {
            MeasureView()
        }
    }
}

struct MicDeniedView: View {
    var body: some View {
        ContentUnavailableView {
            Label("Microphone access is off", systemImage: "mic.slash")
        } description: {
            Text("The tuner needs to hear your piano. Turn on microphone access for this app in Settings.")
        } actions: {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            .buttonStyle(.prominent)
        }
    }
}
