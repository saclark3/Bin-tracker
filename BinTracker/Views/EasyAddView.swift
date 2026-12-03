import SwiftUI

/// Easy Add: say what's going into a bin ("Bin 12: three extension cords, a hammer and
/// two boxes of screws"), check the list Bins made of it, then save it in one tap.
struct EasyAddView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(HouseholdStore.self) private var store

    /// Where the items go.
    enum Target: Hashable {
        case none
        case existing(String)
        /// A bin ID that was spoken but doesn't exist yet; it's created on save.
        case new(String)
    }

    /// Set when Easy Add was opened from a bin's own screen.
    private let fixedBinId: String?

    @State private var voice = VoiceTranscriber()
    @State private var target: Target
    @State private var spokenNewCode: String?
    @State private var items: [ParsedItem] = []
    @State private var reading = false
    @State private var usedSmartModel = false
    /// Transcript text already turned into items, so "Record more" only reads the new part.
    @State private var readText = ""
    @State private var startedOnce = false

    init(bin: Bin? = nil) {
        fixedBinId = bin?.id
        _target = State(initialValue: bin.map { .existing($0.id) } ?? .none)
    }

    var body: some View {
        NavigationStack {
            Form {
                binSection
                speechSection
                itemsSection
            }
            .navigationTitle("Easy Add")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(saveTitle, action: save).bold().disabled(!canSave)
                }
            }
            .task {
                // Start listening as soon as Easy Add opens.
                guard !startedOnce else { return }
                startedOnce = true
                await voice.start(hints: hints)
            }
            .onChange(of: voice.phase) { old, new in
                if new == .idle, old != .idle { readNewSpeech() }
            }
            .onDisappear { voice.cancel() }
        }
    }

    // MARK: - Sections

    @ViewBuilder private var binSection: some View {
        Section {
            if let fixedBinId, let bin = store.bin(fixedBinId) {
                HStack(spacing: 12) {
                    BinBadge(code: bin.code, colorName: bin.colorName)
                    VStack(alignment: .leading) {
                        Text(bin.displayName).font(.headline)
                        Text(store.locationPath(of: bin)).font(.subheadline).foregroundStyle(.secondary)
                    }
                }
            } else {
                Picker("Bin", selection: $target) {
                    Text("Choose a bin").tag(Target.none)
                    if let spokenNewCode {
                        Text("New bin \(spokenNewCode)").tag(Target.new(spokenNewCode))
                    }
                    ForEach(sortedBins) { bin in
                        Text(bin.name.isEmpty ? bin.code : "\(bin.code) · \(bin.name)").tag(Target.existing(bin.id))
                    }
                }
                if case .new(let code) = target {
                    Text("There's no bin \(code) yet. Saving creates it; you can set its name and location afterwards.")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }
        } header: {
            Text("Bin")
        } footer: {
            if fixedBinId == nil, target == .none {
                Text("Say the bin ID, like \u{201C}bin 12\u{201D}, or pick it here.")
            }
        }
    }

    private var speechSection: some View {
        Section {
            HStack(spacing: 12) {
                Button(action: toggleListening) {
                    Label(micTitle, systemImage: voice.phase == .listening ? "stop.fill" : "mic.fill")
                        .frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .tint(voice.phase == .listening ? .red : .accentColor)
                .disabled(voice.phase == .finishing)

                if voice.phase == .listening {
                    Image(systemName: "waveform")
                        .font(.title2)
                        .foregroundStyle(.red)
                        .symbolEffect(.variableColor.iterative, isActive: true)
                        .accessibilityLabel("Listening")
                }
            }

            TextField("Or type it: three extension cords, a hammer and two boxes of screws",
                      text: Bindable(voice).transcript, axis: .vertical)
                .lineLimit(2...8)
                .disabled(voice.phase != .idle)

            if let problem = voice.problem {
                Label(problem, systemImage: "exclamationmark.triangle").font(.footnote).foregroundStyle(.orange)
            }

            if voice.phase == .idle, !voice.transcript.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    rereadAll()
                } label: {
                    Label(items.isEmpty ? "Make items from this" : "Read it again (replaces the list)",
                          systemImage: "arrow.clockwise")
                }
            }
        } header: {
            Text("What's going in")
        } footer: {
            Text(voice.phase == .listening
                 ? "Listening… Tap Stop when you're done."
                 : "Example: \u{201C}Bin 12: three extension cords, a hammer and two boxes of screws.\u{201D}")
        }
    }

    @ViewBuilder private var itemsSection: some View {
        Section {
            if reading {
                HStack { ProgressView(); Text("Working out the items…").foregroundStyle(.secondary) }
            }
            ForEach($items) { $item in
                HStack {
                    TextField("Item name", text: $item.name)
                    Stepper(value: $item.quantity, in: 1...9999) {
                        Text("×\(item.quantity)").monospacedDigit().foregroundStyle(.secondary)
                    }
                    .fixedSize()
                }
            }
            .onDelete { items.remove(atOffsets: $0) }
            Button {
                items.append(ParsedItem(name: "", quantity: 1))
            } label: {
                Label("Add an item", systemImage: "plus")
            }
        } header: {
            Text(items.isEmpty ? "Items" : "Items (\(items.count))")
        } footer: {
            if !items.isEmpty {
                Text(usedSmartModel
                     ? "Sorted out by Apple Intelligence on this device. Fix anything it got wrong, then tap Add."
                     : "Check the list and fix anything misheard, then tap Add. Swipe left to remove an item.")
            }
        }
    }

    // MARK: - Actions

    private var micTitle: String {
        switch voice.phase {
        case .listening: "Stop"
        case .finishing: "Finishing…"
        case .idle: voice.transcript.isEmpty ? "Start talking" : "Record more"
        }
    }

    private var hints: [String] {
        store.bins.map(\.code) + ["bin", "box", "tote"]
    }

    private var sortedBins: [Bin] {
        store.bins.sorted { $0.code.localizedStandardCompare($1.code) == .orderedAscending }
    }

    private func toggleListening() {
        if voice.phase == .listening {
            voice.stop()
        } else {
            Task { await voice.start(hints: hints) }
        }
    }

    /// Reads only the speech added since the last read, so earlier edits to the list are kept.
    private func readNewSpeech() {
        let full = voice.transcript
        let newPart: String
        if !readText.isEmpty, full.hasPrefix(readText) {
            newPart = String(full.dropFirst(readText.count))
        } else if readText.isEmpty {
            newPart = full
        } else {
            // The text was edited by hand; leave the list alone until they tap "Read it again".
            return
        }
        guard !newPart.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        read(newPart, replacing: false)
        readText = full
    }

    private func rereadAll() {
        readText = voice.transcript
        read(voice.transcript, replacing: true)
    }

    private func read(_ text: String, replacing: Bool) {
        let codes = store.bins.map(\.code)
        reading = true
        Task {
            let note = await ItemParser.parse(text, knownCodes: codes)
            reading = false
            usedSmartModel = note.usedSmartModel
            items = ItemParser.merged((replacing ? [] : items) + note.items)
            applySpokenBin(note.binCode)
        }
    }

    private func applySpokenBin(_ code: String?) {
        guard fixedBinId == nil, let code, !code.isEmpty else { return }
        if let bin = store.find(code: code) {
            target = .existing(bin.id)
        } else if code.count <= BinCode.maxLength {
            spokenNewCode = code
            target = .new(code)
        }
    }

    private var cleanedItems: [ParsedItem] {
        ItemParser.merged(items.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty })
    }

    private var canSave: Bool {
        target != .none && !cleanedItems.isEmpty && !reading && voice.phase == .idle
    }

    private var saveTitle: String {
        let count = cleanedItems.count
        return count == 0 ? "Add" : "Add \(count)"
    }

    private func save() {
        let entries = cleanedItems.map { (name: $0.name, quantity: $0.quantity) }
        switch target {
        case .none:
            return
        case .existing(let id):
            guard let bin = store.bin(id) else { return }
            store.addItems(entries, to: bin)
        case .new(let code):
            if let existing = store.find(code: code) {
                store.addItems(entries, to: existing)
            } else {
                var bin = Bin(id: "", code: code)
                bin.id = store.createBin(bin)
                store.addItems(entries, to: bin)
            }
        }
        dismiss()
    }
}
