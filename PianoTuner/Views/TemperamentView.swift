import Charts
import SwiftUI

/// Choose the temperament (and its key) the piano is tuned in.
struct TemperamentView: View {
    @Environment(TunerEngine.self) private var tuner
    @State private var editing: Temperament?

    private var current: Temperament { tuner.profile.temperament }
    private var root: Int { tuner.profile.temperamentRoot }

    var body: some View {
        List {
            Section {
                TemperamentBars(offsets: current.offsets(root: root))
                    .frame(height: 120)
                    .padding(.vertical, 4)
                if !current.isEqual {
                    Picker("Key", selection: Binding(get: { root }, set: { tuner.setTemperament(current, root: $0) })) {
                        ForEach(0..<12, id: \.self) { Text(Temperament.noteNames[$0]).tag($0) }
                    }
                }
            } header: {
                Text(current.name)
            } footer: {
                Text(current.isEqual
                     ? "Cents from equal temperament for each note name. Choose another temperament below to hear the different colour of each key."
                     : "Cents from equal temperament, with A kept at concert pitch. \(current.detail) Key moves the whole pattern, so the purest thirds fall in that key.")
            }

            ForEach(Temperament.Category.allCases.filter { $0 != .custom }, id: \.self) { cat in
                Section(cat.title) {
                    ForEach(Temperament.builtIn.filter { $0.category == cat }) { row($0) }
                }
            }

            Section {
                ForEach(tuner.library.customTemperaments) { t in
                    row(t)
                        .swipeActions {
                            Button("Delete", role: .destructive) {
                                if current.id == t.id { tuner.setTemperament(.equal, root: 0) }
                                tuner.deleteCustomTemperament(t.id)
                            }
                            Button("Edit") { editing = t }
                        }
                }
                Button {
                    var t = current
                    t.id = UUID().uuidString
                    t.category = .custom
                    t.name = current.isEqual ? "My temperament" : "\(current.name) (copy)"
                    t.offsets = current.offsets(root: root)
                    editing = t
                } label: { Label("New temperament", systemImage: "plus") }
            } header: {
                Text(Temperament.Category.custom.title)
            } footer: {
                Text("Starts from the selected temperament. Swipe one of yours to edit or delete it.")
            }
        }
        .navigationTitle("Temperament")
        .navigationBarTitleDisplayMode(.inline)
        .sheet(item: $editing) { t in
            TemperamentEditor(temperament: t) { saved in
                tuner.saveCustomTemperament(saved)
                tuner.setTemperament(saved, root: 0)
            }
        }
    }

    private func row(_ t: Temperament) -> some View {
        Button {
            tuner.setTemperament(t, root: t.id == current.id ? root : 0)
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t.name).foregroundStyle(.primary)
                    if let y = t.year { Text(String(y)).font(.caption).foregroundStyle(.secondary) }
                }
                Spacer()
                if t.id == current.id { Image(systemName: "checkmark").foregroundStyle(Theme.inTune) }
            }
            .contentShape(Rectangle())
        }
    }
}

/// Offsets of the 12 note names as small bars.
struct TemperamentBars: View {
    let offsets: [Double]

    private struct Bar: Identifiable { let pc: Int; let cents: Double; var id: Int { pc } }

    var body: some View {
        Chart((0..<12).map { Bar(pc: $0, cents: offsets[$0]) }) { b in
            BarMark(x: .value("Note", Temperament.noteNames[b.pc]), y: .value("Cents", b.cents))
                .foregroundStyle(b.cents >= 0 ? Theme.sharp.opacity(0.8) : Theme.flat.opacity(0.8))
            RuleMark(y: .value("ET", 0)).foregroundStyle(Theme.hairline)
        }
        .chartXScale(domain: Temperament.noteNames)
        .chartYAxisLabel("cents")
    }
}

/// Name a temperament and set each note's offset.
struct TemperamentEditor: View {
    @State var temperament: Temperament
    var onSave: (Temperament) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $temperament.name)
                Section {
                    TemperamentBars(offsets: temperament.offsets(root: 0)).frame(height: 110)
                    ForEach(0..<12, id: \.self) { i in
                        Stepper(value: $temperament.offsets[i], in: -50...50, step: 0.5) {
                            HStack {
                                Text(Temperament.noteNames[i]).frame(width: 36, alignment: .leading)
                                Spacer()
                                Text(String(format: "%+.1f¢", temperament.offsets[i])).monospacedDigit().foregroundStyle(.secondary)
                            }
                        }
                    }
                } header: {
                    Text("Cents from equal temperament")
                } footer: {
                    Text("Raise or lower each note name. The pattern is shifted so A stays at concert pitch.")
                }
            }
            .navigationTitle("Temperament")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if temperament.name.trimmingCharacters(in: .whitespaces).isEmpty { temperament.name = "My temperament" }
                        onSave(temperament)
                        dismiss()
                    }
                }
            }
        }
    }
}
