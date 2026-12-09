import Charts
import SwiftUI

import UniformTypeIdentifiers

struct PianoView: View {
    @Environment(TunerEngine.self) private var tuner
    @State private var confirmForget = false
    @State private var confirmNewTuning = false
    @State private var confirmDelete = false
    @State private var chooseMeasure = false
    @State private var showResults = false
    @State private var showGuidedSetup = false
    @State private var editing: PianoEditor.Mode?
    @State private var importing = false
    @State private var message: String?

    var body: some View {
        NavigationStack {
            List {
                pianoSection
                beforeSection
                guidedSection
                progressSection
                tuningSection
                curveSection
                inharmonicitySection
                samplesSection
                dataSection
            }
            .navigationTitle(tuner.profile.name)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) { pianoMenu }
            }
            .sheet(item: $editing) { PianoEditor(mode: $0) }
            .sheet(isPresented: $showGuidedSetup) { GuidedSetupView() }
            .sheet(isPresented: $showResults) {
                NavigationStack { ResultsView(onDone: { showResults = false }) }
            }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.json]) { result in
                switch result {
                case .success(let url):
                    do { message = "Added \(try tuner.importPiano(from: url)). Choose it from the Pianos menu." }
                    catch { message = "That file isn't a piano exported from this app." }
                case .failure(let error):
                    message = error.localizedDescription
                }
            }
            .alert(message ?? "", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
                Button("OK") { message = nil }
            }
        }
    }

    // MARK: Pianos

    private var pianoMenu: some View {
        Menu {
            Section("Pianos") {
                ForEach(tuner.library.pianos) { p in
                    Button { tuner.selectPiano(p.id) } label: {
                        if p.id == tuner.profile.id { Label(p.name, systemImage: "checkmark") } else { Text(p.name) }
                    }
                }
            }
            Button { editing = .add } label: { Label("Add a piano", systemImage: "plus") }
            Button { importing = true } label: { Label("Import from file", systemImage: "square.and.arrow.down") }
            Button { editing = .edit } label: { Label("Edit details", systemImage: "pencil") }
        } label: {
            Label("Pianos", systemImage: "pianokeys")
        }
    }

    private var pianoSection: some View {
        let p = tuner.profile
        return Section {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text(p.subtitle).font(.subheadline)
                    if !p.serialNumber.isEmpty {
                        Text("Serial \(p.serialNumber)").font(.caption).foregroundStyle(.secondary)
                    }
                    if p.keyRange != PianoKeys.range {
                        Text("Keys \(PianoKeys.name(p.keyRange.lowerBound))–\(PianoKeys.name(p.keyRange.upperBound))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Text(lastTuned).font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("Edit") { editing = .edit }.font(.subheadline)
            }
            if !p.notes.isEmpty {
                Text(p.notes).font(.subheadline).foregroundStyle(.secondary)
            }
            if tuner.library.pianos.count > 1 {
                Picker("Piano", selection: Binding(get: { tuner.profile.id }, set: { tuner.selectPiano($0) })) {
                    ForEach(tuner.library.pianos) { Text($0.name).tag($0.id) }
                }
            }
        }
    }

    private var lastTuned: String {
        if let last = tuner.profile.history.last {
            return "Last tuned \(last.date.formatted(date: .abbreviated, time: .omitted))"
        }
        return "Not tuned with this app yet"
    }

    // MARK: Measure

    private var beforeSection: some View {
        Section {
            if let s = tuner.surveySummary, let date = tuner.profile.surveyDate {
                Button { showResults = true } label: {
                    HStack {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(String(format: "%+.0f cents on average", s.median)).foregroundStyle(.primary)
                            Text("Measured \(date.formatted(date: .abbreviated, time: .shortened))").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Text("Results").foregroundStyle(.secondary)
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                }
            }
            Button { chooseMeasure = true } label: {
                Label(tuner.profile.surveyDate == nil ? "Measure this piano" : "Measure again", systemImage: "waveform.badge.magnifyingglass")
            }
            .confirmationDialog("How thorough?", isPresented: $chooseMeasure, titleVisibility: .visible) {
                ForEach(MeasureLength.allCases) { l in
                    Button("\(l.title) — \(l.detail)") { tuner.startMeasuring(l) }
                }
            }
        } header: {
            Text("Before you tune")
        } footer: {
            Text("Play each note once so the app can see how far off the piano is and learn its strings. Optional, but it makes the tuning more accurate and tells you whether a pitch raise is needed.")
        }
    }

    // MARK: Guided

    private var guidedSection: some View {
        Section {
            if let s = tuner.session, !s.finished {
                Button { tuner.resumeGuided() } label: {
                    Label("Resume — note \(s.index + 1) of \(s.order.count)", systemImage: "play.fill")
                }
                Button("Start over") { showGuidedSetup = true }
            } else {
                Button { showGuidedSetup = true } label: { Label("Start guided tuning", systemImage: "list.number") }
                if tuner.session?.finished == true {
                    Text("Last session complete.").font(.caption).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Guided tuning")
        } footer: {
            Text("Optional. Takes you note by note in the right order, with unisons and pin checks along the way.")
        }
    }

    // MARK: Progress

    private var progressSection: some View {
        let total = tuner.profile.keyRange.count
        return Section {
            VStack(alignment: .leading, spacing: 8) {
                HStack(alignment: .firstTextBaseline) {
                    Text("\(tuner.tunedCount)").font(.system(.title, weight: .semibold).monospacedDigit())
                    Text("of \(total) notes tuned").foregroundStyle(.secondary)
                }
                ProgressView(value: Double(min(tuner.tunedCount, total)), total: Double(total)).tint(Theme.inTune)
            }
            .padding(.vertical, 4)
            Button("Clear progress") { confirmNewTuning = true }
                .disabled(tuner.tunedCount == 0)
                .confirmationDialog("Clear the ticks and start again? Measurements are kept.",
                                    isPresented: $confirmNewTuning, titleVisibility: .visible) {
                    Button("Clear progress", role: .destructive) { tuner.startNewTuning() }
                }
        } header: { Text("Progress") }
    }

    // MARK: Tuning settings

    private var tuningSection: some View {
        let p = tuner.profile
        return Section {
            if let saved = p.activeTuning {
                Label("Tuning to saved \"\(saved.name)\". Pitch, style and temperament changes apply when you switch back to Calculated.",
                      systemImage: "lock")
                    .font(.footnote).foregroundStyle(.secondary)
            }
            Stepper(value: Binding(get: { p.a4 }, set: { tuner.setA4($0) }), in: 400...480, step: 0.5) {
                HStack {
                    Text("Pitch (A4)")
                    Spacer()
                    Text(String(format: "%.1f Hz", p.a4)).monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if p.a4 != 440 {
                Button("Reset to 440 Hz") { tuner.setA4(440) }
            }
            NavigationLink { StyleEditorView() } label: { LabeledContent("Tuning style", value: p.style.title) }
            NavigationLink { TemperamentView() } label: {
                LabeledContent("Temperament", value: p.temperament.isEqual || p.temperamentRoot == 0
                               ? p.temperament.name : "\(p.temperament.name) in \(Temperament.noteNames[p.temperamentRoot])")
            }
            NavigationLink { SavedTuningsView() } label: {
                LabeledContent("Tuning", value: p.activeTuning?.name ?? "Calculated")
            }
            NavigationLink { IntervalGraphView() } label: { Text("Interval graphs") }
        } header: {
            Text("Settings for this piano")
        } footer: {
            Text("Leave pitch at 440 Hz unless the piano is far below it or you play with an ensemble using another standard.")
        }
    }

    // MARK: Charts

    private var curveSection: some View {
        Section {
            TuningCurveChart(height: 180).padding(.vertical, 6)
        } header: {
            Text("Tuning curve")
        } footer: {
            Text("Each note's target, in cents from mathematically equal temperament. The treble is set slightly higher and the bass slightly lower (\"stretch\") to suit the strings. Green points are tuned notes.")
        }
    }

    private var inharmonicitySection: some View {
        Section {
            StiffnessChart(height: 160)
                .padding(.vertical, 6)
            NavigationLink { StiffnessReadingsView() } label: { Text("Readings") }
                .disabled(tuner.profile.measuredKeys.isEmpty)
        } header: {
            Text("String stiffness · \(tuner.profile.measuredKeys.count) notes measured")
        } footer: {
            Text("Stiffer strings need more stretch. Dots are measured notes (crosses are left out); the solid line is the curve fitted to this piano and the dashed line is typical for its type. A sudden jump in the tenor is normal: it's where the copper-wound bass strings end.")
        }
    }

    // MARK: Samples & data

    @State private var confirmDeleteSamples = false
    @AppStorage("showRecordButton") private var showRecordButton = true

    private var samplesSection: some View {
        let _ = tuner.samplesVersion
        let stats = SampleStore.stats()
        return Section {
            Toggle("Record button on Tune screen", isOn: $showRecordButton)
            LabeledContent("Recorded", value: "\(stats.count) · \(ByteCountFormatter.string(fromByteCount: Int64(stats.bytes), countStyle: .file))")
            if stats.count > 0 {
                ShareLink(items: SampleStore.files()) { Label("Share all samples", systemImage: "square.and.arrow.up") }
                Button("Delete all samples", role: .destructive) { confirmDeleteSamples = true }
                    .confirmationDialog("Delete all \(stats.count) recorded samples?", isPresented: $confirmDeleteSamples, titleVisibility: .visible) {
                        Button("Delete samples", role: .destructive) { tuner.deleteAllSamples() }
                    }
            }
        } header: {
            Text("Recorded samples")
        } footer: {
            Text("Tap the red record button (or Record sample in the ••• menu) while a note rings to save the last 5 seconds of audio with the app's readings (about 0.5 MB each). Also in the Files app: On My iPhone › Tuner › Samples.")
        }
    }

    private var dataSection: some View {
        Section {
            ShareLink(item: PianoFile(piano: tuner.profile), preview: SharePreview(tuner.profile.name)) {
                Label("Export this piano", systemImage: "square.and.arrow.up")
            }
            Button("Forget measurements", role: .destructive) { confirmForget = true }
                .confirmationDialog("Erase this piano's measurements and progress?", isPresented: $confirmForget, titleVisibility: .visible) {
                    Button("Erase", role: .destructive) { tuner.forgetMeasurements() }
                }
            if tuner.library.pianos.count > 1 {
                Button("Delete \(tuner.profile.name)", role: .destructive) { confirmDelete = true }
                    .confirmationDialog("Delete \(tuner.profile.name) and everything saved for it?", isPresented: $confirmDelete, titleVisibility: .visible) {
                        Button("Delete piano", role: .destructive) { tuner.deletePiano(tuner.profile.id) }
                    }
            }
        } footer: {
            Text("Export saves everything about this piano as a file you can keep, send, or import on another device (Pianos menu › Import from file).")
        }
    }
}

/// A piano as a shareable .json file (made only when the user shares it).
struct PianoFile: Transferable {
    let piano: PianoProfile

    static var transferRepresentation: some TransferRepresentation {
        DataRepresentation(exportedContentType: .json) { file in try file.piano.exportData() }
            .suggestedFileName { $0.piano.name.isEmpty ? "Piano" : $0.piano.name }
    }
}

/// Add a piano or edit its details.
struct PianoEditor: View {
    enum Mode: String, Identifiable { case add, edit; var id: String { rawValue } }
    let mode: Mode
    @Environment(TunerEngine.self) private var tuner
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var kind: PianoKind = .upright
    @State private var manufacturer = ""
    @State private var model = ""
    @State private var serial = ""
    @State private var notes = ""
    @State private var lowest = 1
    @State private var highest = 88

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name (e.g. Living room)", text: $name)
                    Picker("Type", selection: $kind) {
                        ForEach(PianoKind.allCases) { Text($0.title).tag($0) }
                    }
                } footer: {
                    Text("The type gives the app a better starting point before it has measured the strings. Small pianos have stiffer strings and need more stretch.")
                }
                Section("Details (optional)") {
                    TextField("Make (e.g. Yamaha)", text: $manufacturer)
                    TextField("Model (e.g. U1)", text: $model)
                    TextField("Serial number", text: $serial)
                    TextField("Notes", text: $notes, axis: .vertical).lineLimit(2...6)
                }
                Section {
                    Picker("Lowest key", selection: $lowest) {
                        ForEach(1...40, id: \.self) { Text(PianoKeys.name($0)).tag($0) }
                    }
                    Picker("Highest key", selection: $highest) {
                        ForEach(50...88, id: \.self) { Text(PianoKeys.name($0)).tag($0) }
                    }
                } header: {
                    Text("Keyboard")
                } footer: {
                    Text("Most pianos run from A0 to C8 (88 keys). Older and smaller instruments may have fewer; measuring and guided tuning skip keys outside this range.")
                }
            }
            .navigationTitle(mode == .add ? "New piano" : "Edit piano")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(mode == .add ? "Add" : "Save") { save() }
                }
            }
            .onAppear {
                guard mode == .edit else { return }
                let p = tuner.profile
                name = p.name; kind = p.kind; manufacturer = p.manufacturer; model = p.model
                serial = p.serialNumber; notes = p.notes; lowest = p.lowestKey; highest = p.highestKey
            }
        }
    }

    private func save() {
        if mode == .add { tuner.addPiano(name: name, kind: kind) }
        tuner.edit {
            if !name.isEmpty { $0.name = name }
            $0.kind = kind
            $0.manufacturer = manufacturer.trimmingCharacters(in: .whitespaces)
            $0.model = model.trimmingCharacters(in: .whitespaces)
            $0.serialNumber = serial.trimmingCharacters(in: .whitespaces)
            $0.notes = notes
            $0.lowestKey = lowest
            $0.highestKey = highest
        }
        dismiss()
    }
}

/// Options before starting a guided tuning.
struct GuidedSetupView: View {
    @Environment(TunerEngine.self) private var tuner
    @Environment(\.dismiss) private var dismiss
    @State private var pitchRaise = false
    @State private var unisons = true
    @State private var pins = true
    @State private var layout = PitchRaiseLayout()

    private func keyPicker(_ title: String, _ value: Binding<Int>, _ range: ClosedRange<Int>) -> some View {
        Picker(title, selection: value) {
            ForEach(Array(range), id: \.self) { Text(PianoKeys.name($0)).tag($0) }
        }
    }

    private func strutPicker(_ title: String, index: Int) -> some View {
        Picker(title, selection: Binding(
            get: { index < layout.trebleStruts.count ? layout.trebleStruts[index] : 0 },
            set: { v in
                var s = layout.trebleStruts.filter { $0 != 0 }
                if index < s.count { s.remove(at: index) }
                if v != 0 { s.insert(v, at: min(index, s.count)) }
                layout.trebleStruts = s
            })) {
            Text("None").tag(0)
            ForEach(Array(30...80), id: \.self) { Text(PianoKeys.name($0)).tag($0) }
        }
    }

    private var layoutSection: some View {
        Section {
            keyPicker("Highest note on bass bridge", $layout.highestBassBridgeKey, 10...40)
            keyPicker("Highest wound string", $layout.highestWoundKey, 10...40)
            strutPicker("Note below 1st treble strut", index: 0)
            strutPicker("Note below 2nd treble strut", index: 1)
            Stepper(value: $layout.woundLimit, in: 10...30, step: 1) {
                LabeledContent("Limit, wound strings", value: String(format: "%.0f¢", layout.woundLimit))
            }
            Stepper(value: $layout.plainLimit, in: 15...45, step: 1) {
                LabeledContent("Limit, plain strings", value: String(format: "%.0f¢", layout.plainLimit))
            }
        } header: {
            Text("Piano layout")
        } footer: {
            Text("Look inside the piano: the bass bridge is the separate bridge the long copper-wound strings cross; struts are the metal bars across the plate in the treble. Unsure? The defaults suit most pianos. Limits stop strings being overpulled far enough to risk breaking.")
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Pitch raise (overpull)", isOn: $pitchRaise)
                        .disabled(tuner.surveySummary == nil)
                } footer: {
                    Text(tuner.surveySummary == nil
                         ? "Measure the piano first to enable a pitch raise."
                         : "A first pass from the lowest note to the highest, setting each note slightly past its target so the piano settles near pitch. Tune every string of each note as you go. Follow it with a normal tuning a few days later.")
                }
                if pitchRaise { layoutSection }
                Section {
                    Toggle("Tune unisons as I go", isOn: $unisons)
                    Toggle("Check each pin", isOn: $pins)
                } footer: {
                    Text("Unisons: after each note, match its other strings using the beat detector. Pin check: strike the note hard a few times to make sure it holds.")
                }
            }
            .navigationTitle("Guided tuning")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Start") {
                        if pitchRaise { tuner.setRaiseLayout(layout) }
                        tuner.startGuided(pitchRaise: pitchRaise, unisons: unisons, pins: pins)
                        dismiss()
                    }
                }
            }
            .onAppear {
                layout = tuner.profile.raiseLayout
                pitchRaise = tuner.surveySummary?.recommendation == .pitchCorrection
                unisons = !pitchRaise
                pins = !pitchRaise
            }
            .onChange(of: pitchRaise) { _, on in unisons = !on; pins = !on }
        }
        .presentationDetents([.medium, .large])
    }
}
