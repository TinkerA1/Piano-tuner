import SwiftUI

/// Named snapshots of the tuning curve. Tuning to one keeps the targets fixed,
/// even after the piano is measured again or the style changes.
struct SavedTuningsView: View {
    @Environment(TunerEngine.self) private var tuner
    @State private var naming = false
    @State private var renaming: SavedTuning?
    @State private var name = ""

    var body: some View {
        let p = tuner.profile
        List {
            Section {
                Button {
                    tuner.activateTuning(nil)
                } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("Calculated").foregroundStyle(.primary)
                            Text("\(p.style.title) · \(p.temperament.name) · \(String(format: "%.1f Hz", p.a4))")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if p.activeTuningID == nil { Image(systemName: "checkmark").foregroundStyle(Theme.inTune) }
                    }
                    .contentShape(Rectangle())
                }
                Button { name = ""; naming = true } label: { Label("Save the calculated tuning", systemImage: "square.and.arrow.down") }
            } footer: {
                Text("The calculated tuning follows this piano's latest measurements and settings.")
            }

            if !p.savedTunings.isEmpty {
                Section {
                    ForEach(p.savedTunings) { t in
                        Button { tuner.activateTuning(t.id) } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(t.name).foregroundStyle(.primary)
                                    Text("\(t.date.formatted(date: .abbreviated, time: .shortened)) · \(t.styleTitle) · \(t.temperamentName) · \(String(format: "%.1f Hz", t.a4))")
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer()
                                if p.activeTuningID == t.id { Image(systemName: "checkmark").foregroundStyle(Theme.inTune) }
                            }
                            .contentShape(Rectangle())
                        }
                        .swipeActions {
                            Button("Delete", role: .destructive) { tuner.deleteTuning(t.id) }
                            Button("Rename") { name = t.name; renaming = t }
                        }
                    }
                } header: {
                    Text("Saved")
                } footer: {
                    Text("Tap one to tune to it exactly as it was saved. Swipe to rename or delete.")
                }
            }
        }
        .navigationTitle("Saved tunings")
        .navigationBarTitleDisplayMode(.inline)
        .alert("Save tuning", isPresented: $naming) {
            TextField("Name (e.g. Concert, May 2027)", text: $name)
            Button("Cancel", role: .cancel) {}
            Button("Save") { tuner.saveCurrentTuning(name: name) }
        }
        .alert("Rename", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
            TextField("Name", text: $name)
            Button("Cancel", role: .cancel) { renaming = nil }
            Button("Save") { if let t = renaming { tuner.renameTuning(t.id, to: name) }; renaming = nil }
        }
    }
}
