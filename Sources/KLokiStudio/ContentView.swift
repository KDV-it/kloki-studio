import AppKit
import SwiftUI
import UniformTypeIdentifiers

/// Colors of the dark "display" look.
enum Panel {
    static let background = Color(red: 0.07, green: 0.08, blue: 0.10)
    static let display = Color(red: 0.11, green: 0.13, blue: 0.16)
    static let tile = Color(red: 0.16, green: 0.18, blue: 0.22)
    static let tileHighlight = Color(red: 0.22, green: 0.25, blue: 0.30)
    static let text = Color(white: 0.92)
    static let dim = Color(white: 0.6)

    static func color(for part: KeyboardPart) -> Color {
        switch part {
        case .upper1: return .orange
        case .upper2: return .green
        case .upper3: return .purple
        case .upper4: return .pink
        case .upper5: return .yellow
        case .lower1: return .cyan
        case .lower2: return .teal
        case .lower3: return .blue
        case .accent: return .red
        }
    }
}

struct ContentView: View {
    @EnvironmentObject private var studio: Studio
    @EnvironmentObject private var midi: MIDIManager
    @EnvironmentObject private var browser: SoundBrowser

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            switch browser.page {
            case .sounds:
                SoundsPage()
            case .midi:
                MIDIPage()
            }
            PianoKeyboardView(
                activeNotes: studio.activeNotes,
                splitPoint: studio.splitEnabled ? studio.splitPoint : nil,
                onPress: studio.pressKey,
                onRelease: studio.releaseKey
            )
            .frame(height: 130)
            .padding([.horizontal, .bottom], 10)
            .padding(.top, 6)
        }
        .background(Panel.background)
        .foregroundColor(Panel.text)
    }

    private var header: some View {
        HStack(spacing: 16) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(AppInfo.name).font(.title3.weight(.semibold))
                Text(AppInfo.version).font(.caption).foregroundColor(Panel.dim)
            }

            Picker("", selection: $browser.page) {
                ForEach(SoundBrowser.Page.allCases) { page in
                    Text(page.rawValue).tag(page)
                }
            }
            .pickerStyle(.segmented)
            .labelsHidden()
            .frame(width: 180)

            if let error = studio.soundError {
                Text(error)
                    .foregroundColor(.red)
                    .lineLimit(1)
                    .help(error)
            }

            Spacer()

            Label(midi.sources.isEmpty ? "No MIDI input" : "\(midi.sources.count) MIDI input(s)",
                  systemImage: "cable.connector")
                .foregroundColor(midi.sources.isEmpty ? Panel.dim : .green)
                .onTapGesture { browser.page = .midi }
                .help(midi.sources.map(\.name).joined(separator: "\n"))

            HStack {
                Image(systemName: "speaker.wave.2")
                Slider(value: $studio.volume, in: 0...1)
                    .frame(width: 110)
                    .help("Master volume")
            }

            HStack(spacing: 4) {
                Text("Boost")
                Slider(value: $studio.outputGain, in: Synth.outputGainRange)
                    .frame(width: 90)
                Text(String(format: "+%.0f dB", studio.outputGain))
                    .monospacedDigit()
                    .frame(width: 46, alignment: .leading)
            }
            .help("Makes the whole sound louder. A limiter keeps loud chords from distorting.")

            Button("All Notes Off") { studio.panic() }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
    }
}

// MARK: - Sounds page

struct SoundsPage: View {
    @EnvironmentObject private var studio: Studio
    @EnvironmentObject private var browser: SoundBrowser

    var body: some View {
        VStack(spacing: 8) {
            VStack(spacing: 8) {
                partRow("UPPER", parts: KeyboardPart.uppers, extra: nil)
                partRow("LOWER", parts: KeyboardPart.lowers, extra: AnyView(AccentTile()))
                HStack(spacing: 14) {
                    SplitControls()
                    Spacer()
                }
                PerformanceButtons()
            }
            .padding(8)
            .background(RoundedRectangle(cornerRadius: 10).fill(Panel.display))

            HStack(alignment: .top, spacing: 10) {
                CategoryGrid()
                    .frame(width: 400)
                SoundGrid()
            }
        }
        .padding(.horizontal, 10)
        .padding(.top, 8)
    }

    private func partRow(_ label: String, parts: [KeyboardPart], extra: AnyView?) -> some View {
        HStack(alignment: .top, spacing: 8) {
            Text(label)
                .font(.caption2.weight(.heavy))
                .foregroundColor(Panel.dim)
                .rotationEffect(.degrees(-90))
                .fixedSize()
                .frame(width: 14)
                .frame(maxHeight: .infinity)
            ForEach(parts) { part in
                PartTile(part: part)
            }
            if let extra { extra }
        }
        .fixedSize(horizontal: false, vertical: true)
    }
}

/// Title row shared by the part tiles: name, settings button and power button.
struct PartHeader: View {
    let part: KeyboardPart
    var title: String? = nil
    @EnvironmentObject private var studio: Studio
    @EnvironmentObject private var browser: SoundBrowser

    var body: some View {
        let layer = studio.layers[part.layer]
        let color = Panel.color(for: part)
        HStack(spacing: 6) {
            Text((title ?? part.title).uppercased())
                .font(.caption.weight(.bold))
                .foregroundColor(color)
                .lineLimit(1)
            Spacer(minLength: 0)
            Button {
                browser.settingsPart = part
            } label: {
                Image(systemName: "slider.horizontal.3").foregroundColor(Panel.dim)
            }
            .buttonStyle(.plain)
            .help("Velocity and key range of \(part.title)")
            .popover(isPresented: Binding(
                get: { browser.settingsPart == part },
                set: { if !$0 { browser.settingsPart = nil } }
            )) {
                PartSettingsView(part: part)
            }
            Button {
                studio.setEnabled(!layer.enabled, layer: part.layer)
            } label: {
                Image(systemName: layer.enabled ? "power.circle.fill" : "power.circle")
                    .font(.title3)
                    .foregroundColor(layer.enabled ? color : Panel.dim)
            }
            .buttonStyle(.plain)
            .disabled(!layer.hasSound)
            .help(layer.enabled ? "Turn \(part.title) off" : "Turn \(part.title) on")
        }
    }
}

/// One keyboard part: its sound, on/off, volume and octave. Clicking the
/// tile makes it the part that the sound grid assigns to.
struct PartTile: View {
    let part: KeyboardPart
    @EnvironmentObject private var studio: Studio
    @EnvironmentObject private var browser: SoundBrowser

    var body: some View {
        let layer = studio.layers[part.layer]
        let silent = part.isLower && !studio.splitEnabled

        return VStack(alignment: .leading, spacing: 4) {
            PartHeader(part: part)
            Text(soundName(layer))
                .font(.headline)
                .lineLimit(1)
                .minimumScaleFactor(0.7)
            Text(silent && layer.enabled ? "Plays when Split is on" : soundDetail(layer))
                .font(.caption2)
                .foregroundColor(Panel.dim)
                .lineLimit(1)
            HStack(spacing: 4) {
                VolumeSlider(part: part)
                OctaveControl(part: part)
            }
        }
        .modifier(TileStyle(part: part, dimmed: !layer.enabled || silent))
    }

    private func soundName(_ layer: SoundLayer) -> String {
        switch layer.kind {
        case .preset: return studio.item(for: part)?.name ?? layer.preset?.name ?? "—"
        case .samples: return layer.sampleFolder?.lastPathComponent ?? "—"
        }
    }

    private func soundDetail(_ layer: SoundLayer) -> String {
        var text: String
        switch layer.kind {
        case .preset:
            text = studio.item(for: part)?.category.title ?? "No sound"
        case .samples:
            if let instrument = studio.sampleInstruments[part.layer] {
                text = "Samples · \(instrument.zones.count) files"
            } else {
                text = studio.loadingLayers.contains(part.layer) ? "Loading samples…" : "Samples"
            }
        }
        if let rate = layer.rollRate {
            text += " · roll \(Int(rate))/s"
        }
        if layer.minVelocity > 1 || layer.maxVelocity < 127 {
            text += " · vel \(layer.minVelocity)–\(layer.maxVelocity)"
        }
        if layer.lowKey > 0 || layer.highKey < 127 {
            text += " · \(NoteName.name(for: UInt8(layer.lowKey)))–\(NoteName.name(for: UInt8(layer.highKey)))"
        }
        return text
    }
}

/// The Accent part: on every hard hit it plays one drum note (a crash by
/// default), once per chord.
struct AccentTile: View {
    @EnvironmentObject private var studio: Studio

    var body: some View {
        let part = KeyboardPart.accent
        let layer = studio.layers[part.layer]

        return VStack(alignment: .leading, spacing: 4) {
            PartHeader(part: part, title: "Accent · hard hits")
            HStack(spacing: 6) {
                Text(layer.preset?.name ?? "—")
                    .font(.headline)
                    .lineLimit(1)
                if layer.fixedNote != nil {
                    Picker("", selection: Binding(
                        get: { layer.fixedNote ?? 49 },
                        set: { studio.setFixedNote($0, part: part) }
                    )) {
                        ForEach(AccentNote.choices, id: \.note) { choice in
                            Text(choice.name).tag(choice.note)
                        }
                    }
                    .labelsHidden()
                    .controlSize(.small)
                    .frame(maxWidth: 140)
                }
            }
            HStack(spacing: 4) {
                Text("Vel ≥")
                    .font(.caption)
                    .foregroundColor(Panel.dim)
                Stepper(value: Binding(
                    get: { layer.minVelocity },
                    set: { studio.setVelocityRange(low: $0, high: 127, part: part) }
                ), in: 1...127, step: 5) {
                    Text("\(layer.minVelocity)")
                        .font(.caption.monospacedDigit())
                        .frame(width: 26)
                }
                .controlSize(.small)
                Picker("", selection: $studio.accentSide) {
                    ForEach(AccentSide.allCases) { side in
                        Text(side.title).tag(side)
                    }
                }
                .labelsHidden()
                .controlSize(.small)
                .frame(maxWidth: 110)
                .help("Which keys fire the accent when hit hard")
            }
            VolumeSlider(part: part)
        }
        .modifier(TileStyle(part: part, dimmed: !layer.enabled))
        .help("Plays the chosen drum note once when you hit keys at least this hard. Pick a drum kit in Drum Kits, or any sound to play the keys you hit hard.")
    }
}

struct VolumeSlider: View {
    let part: KeyboardPart
    @EnvironmentObject private var studio: Studio

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: "speaker.wave.1").foregroundColor(Panel.dim).font(.caption)
            Slider(value: Binding(
                get: { studio.layers[part.layer].volume },
                set: { studio.setVolume($0, layer: part.layer) }
            ), in: 0...1)
            .controlSize(.mini)
        }
    }
}

struct OctaveControl: View {
    let part: KeyboardPart
    @EnvironmentObject private var studio: Studio

    var body: some View {
        let transpose = studio.layers[part.layer].transpose
        HStack(spacing: 2) {
            Button { studio.setTranspose(max(transpose - 12, -24), layer: part.layer) } label: {
                Image(systemName: "minus").font(.caption)
            }
            .buttonStyle(.borderless)
            Text("\(transpose >= 0 ? "+" : "")\(transpose / 12)")
                .font(.caption.monospacedDigit())
                .frame(width: 18)
            Button { studio.setTranspose(min(transpose + 12, 24), layer: part.layer) } label: {
                Image(systemName: "plus").font(.caption)
            }
            .buttonStyle(.borderless)
        }
        .foregroundColor(Panel.text)
        .help("Octave")
    }
}

/// Background, selection border and click-to-select of a part tile.
struct TileStyle: ViewModifier {
    let part: KeyboardPart
    let dimmed: Bool
    @EnvironmentObject private var studio: Studio
    @EnvironmentObject private var browser: SoundBrowser

    func body(content: Content) -> some View {
        let selected = browser.selectedPart == part
        let color = Panel.color(for: part)
        return content
            .padding(8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .background(RoundedRectangle(cornerRadius: 8).fill(selected ? Panel.tileHighlight : Panel.tile))
            .overlay(RoundedRectangle(cornerRadius: 8).stroke(selected ? color : Color.clear, lineWidth: 2))
            .opacity(dimmed ? 0.6 : 1)
            .contentShape(Rectangle())
            .onTapGesture {
                browser.select(part, playing: studio.item(for: part), in: studio.soundItems)
            }
    }
}

/// Velocity range and key range of one part.
struct PartSettingsView: View {
    let part: KeyboardPart
    @EnvironmentObject private var studio: Studio

    var body: some View {
        let layer = studio.layers[part.layer]
        VStack(alignment: .leading, spacing: 10) {
            Text(part.title).font(.headline)

            Text("Plays notes hit with velocity").font(.caption).foregroundColor(.secondary)
            HStack {
                Text("from").frame(width: 34, alignment: .leading)
                Slider(value: Binding(
                    get: { Double(layer.minVelocity) },
                    set: { studio.setVelocityRange(low: Int($0), high: max(Int($0), layer.maxVelocity), part: part) }
                ), in: 1...127)
                Text("\(layer.minVelocity)").monospacedDigit().frame(width: 28)
            }
            HStack {
                Text("to").frame(width: 34, alignment: .leading)
                Slider(value: Binding(
                    get: { Double(layer.maxVelocity) },
                    set: { studio.setVelocityRange(low: min(layer.minVelocity, Int($0)), high: Int($0), part: part) }
                ), in: 1...127)
                Text("\(layer.maxVelocity)").monospacedDigit().frame(width: 28)
            }

            Text("Keys (inside its Upper/Lower side)").font(.caption).foregroundColor(.secondary)
            HStack {
                notePicker(layer.lowKey) { studio.setKeyRange(low: $0, high: max($0, layer.highKey), part: part) }
                Text("–")
                notePicker(layer.highKey) { studio.setKeyRange(low: min(layer.lowKey, $0), high: $0, part: part) }
            }

            if part != .accent {
                Text("Play mode").font(.caption).foregroundColor(.secondary)
                Picker("", selection: Binding(
                    get: { layer.rollRate != nil },
                    set: { studio.setRoll($0 ? (layer.rollRate ?? RollScheduler.defaultRate) : nil, part: part) }
                )) {
                    Text("Normal").tag(false)
                    Text("Roll").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .help("Roll: the note is struck again and again while the key is held (timpani, cymbal or snare roll). Mod wheel or aftertouch make it louder.")
                if let rate = layer.rollRate {
                    HStack {
                        Text("Speed").frame(width: 44, alignment: .leading)
                        Slider(value: Binding(
                            get: { rate },
                            set: { studio.setRoll($0.rounded(), part: part) }
                        ), in: RollScheduler.rateRange)
                        Text("\(Int(rate))/s").monospacedDigit().frame(width: 36)
                    }
                }
            }

            Button("Reset to all keys and velocities") {
                studio.setVelocityRange(low: 1, high: 127, part: part)
                studio.setKeyRange(low: 0, high: 127, part: part)
            }
        }
        .padding(14)
        .frame(width: 300)
    }

    private func notePicker(_ value: Int, set: @escaping (Int) -> Void) -> some View {
        Picker("", selection: Binding(get: { value }, set: set)) {
            ForEach(0..<128) { note in
                Text(NoteName.name(for: UInt8(note))).tag(note)
            }
        }
        .labelsHidden()
        .frame(width: 80)
    }
}

struct SplitControls: View {
    @EnvironmentObject private var studio: Studio

    var body: some View {
        HStack(spacing: 8) {
            Toggle("Split", isOn: $studio.splitEnabled)
                .toggleStyle(.switch)
            Button { studio.splitPoint = max(studio.splitPoint - 1, 1) } label: { Image(systemName: "chevron.left") }
                .buttonStyle(.borderless)
            Text(NoteName.name(for: UInt8(studio.splitPoint)))
                .font(.body.monospacedDigit().weight(.semibold))
                .frame(width: 44)
            Button { studio.splitPoint = min(studio.splitPoint + 1, 127) } label: { Image(systemName: "chevron.right") }
                .buttonStyle(.borderless)
            Button(studio.isLearningSplit ? "Press a key…" : "Set by Key") {
                studio.isLearningSplit.toggle()
            }
            .help("The next key you play becomes the split point")
        }
        .help("Lower parts play the keys below the split point, Upper parts play from it up")
    }
}

struct PerformanceButtons: View {
    @EnvironmentObject private var studio: Studio
    @EnvironmentObject private var browser: SoundBrowser

    var body: some View {
        HStack(spacing: 8) {
            Text("PERFORMANCES").font(.caption2.weight(.heavy)).foregroundColor(Panel.dim)
            ForEach(SoundCombination.all) { combination in
                Button(combination.name) {
                    studio.applyCombination(combination)
                    browser.select(.upper1, playing: studio.item(for: .upper1), in: studio.soundItems)
                }
            }
            Button("Upper 1 Only") { studio.clearLayers() }
                .help("Turn off every part except Upper 1")
            Spacer(minLength: 0)
        }
    }
}

// MARK: - Category buttons

struct CategoryGrid: View {
    @EnvironmentObject private var browser: SoundBrowser

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: 4)

    var body: some View {
        LazyVGrid(columns: columns, spacing: 6) {
            ForEach(SoundCategory.allCases) { category in
                let selected = browser.query.isEmpty && browser.category == category
                Button {
                    browser.query = ""
                    browser.category = category
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: category.symbol).font(.body)
                        Text(category.title)
                            .font(.caption.weight(.semibold))
                            .lineLimit(1)
                            .minimumScaleFactor(0.7)
                    }
                    .frame(maxWidth: .infinity, minHeight: 44)
                    .foregroundColor(selected ? .black : Panel.text)
                    .background(RoundedRectangle(cornerRadius: 6).fill(selected ? Color.accentColor : Panel.tile))
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - Sound grid

struct SoundGrid: View {
    @EnvironmentObject private var studio: Studio
    @EnvironmentObject private var browser: SoundBrowser

    private let columns = Array(repeating: GridItem(.flexible(), spacing: 6), count: Paging.columns)

    var body: some View {
        let items = browser.visibleItems(from: studio.soundItems)
        let pageCount = Paging.pageCount(items.count)
        let start = browser.pageIndex * Paging.pageSize
        let current = studio.item(for: browser.selectedPart)

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundColor(Panel.dim)
                TextField("Search all sounds", text: $browser.query)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 260)
                Text(browser.query.isEmpty ? browser.category.title : "Search results")
                    .font(.headline)
                Text("\(items.count) sounds → \(browser.selectedPart.title)")
                    .foregroundColor(Panel.color(for: browser.selectedPart))
                Spacer()
                Button { browser.showPage(browser.pageIndex - 1, itemCount: items.count) } label: {
                    Image(systemName: "chevron.left")
                }
                .disabled(browser.pageIndex == 0)
                Text("\(browser.pageIndex + 1) / \(pageCount)")
                    .monospacedDigit()
                Button { browser.showPage(browser.pageIndex + 1, itemCount: items.count) } label: {
                    Image(systemName: "chevron.right")
                }
                .disabled(browser.pageIndex >= pageCount - 1)
            }

            if browser.query.isEmpty && browser.category == .user {
                UserSoundsBar()
            }

            if items.isEmpty {
                Text(emptyText)
                    .foregroundColor(Panel.dim)
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else {
                LazyVGrid(columns: columns, spacing: 6) {
                    ForEach(Array(Paging.page(items, index: browser.pageIndex).enumerated()), id: \.element.id) { offset, item in
                        SoundButton(item: item,
                                    isCurrent: item == current,
                                    isHighlighted: browser.highlight == start + offset)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .padding(10)
        .background(RoundedRectangle(cornerRadius: 10).fill(Panel.display))
        .modifier(GridKeyboardNavigation(itemCount: items.count) { index in
            guard items.indices.contains(index) else { return }
            studio.assign(items[index], to: browser.selectedPart)
        })
    }

    private var emptyText: String {
        if !browser.query.isEmpty { return "No sound matches “\(browser.query)”." }
        switch browser.category {
        case .favorites: return "No favorites yet. Click the star on a sound to add it here."
        case .user: return "Open a SoundFont/DLS file or a sample folder above."
        default: return "No sounds in this category for the open banks."
        }
    }
}

struct SoundButton: View {
    let item: SoundItem
    let isCurrent: Bool
    let isHighlighted: Bool
    @EnvironmentObject private var studio: Studio
    @EnvironmentObject private var browser: SoundBrowser

    var body: some View {
        let color = Panel.color(for: browser.selectedPart)
        let favorite = browser.isFavorite(item)

        return Button {
            studio.assign(item, to: browser.selectedPart)
        } label: {
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name)
                    .font(.body.weight(.semibold))
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(item.detail)
                    .font(.caption2)
                    .foregroundColor(isCurrent ? .black.opacity(0.7) : Panel.dim)
                    .lineLimit(1)
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, minHeight: 48, alignment: .leading)
            .foregroundColor(isCurrent ? .black : Panel.text)
            .background(RoundedRectangle(cornerRadius: 6).fill(isCurrent ? color : Panel.tile))
            .overlay(RoundedRectangle(cornerRadius: 6).stroke(isHighlighted ? Color.white : Color.clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .overlay(alignment: .topTrailing) {
            Button { browser.toggleFavorite(item) } label: {
                Image(systemName: favorite ? "star.fill" : "star")
                    .font(.caption)
                    .foregroundColor(favorite ? .yellow : (isCurrent ? .black.opacity(0.5) : Panel.dim))
                    .padding(5)
            }
            .buttonStyle(.plain)
            .help(favorite ? "Remove from Favorites" : "Add to Favorites")
        }
        .contextMenu {
            ForEach(KeyboardPart.allCases) { part in
                Button("Assign to \(part.title)") { studio.assign(item, to: part) }
            }
            Divider()
            Button(favorite ? "Remove from Favorites" : "Add to Favorites") { browser.toggleFavorite(item) }
        }
    }
}

/// Opening sound banks and sample folders, shown in the User category.
struct UserSoundsBar: View {
    @EnvironmentObject private var studio: Studio
    @EnvironmentObject private var browser: SoundBrowser

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Button("Open SF2/DLS…", action: chooseSoundBank)
                if let bank = studio.soundBank, !bank.isSystemBank {
                    Text("\(bank.name) · \(bank.presets.count) presets")
                        .foregroundColor(Panel.dim)
                        .help(bank.url.path)
                    Button("Close Bank") { studio.useSystemSoundBank() }
                }
                Divider().frame(height: 18)
                Button("Sample Folder for \(browser.selectedPart.title)…", action: chooseSampleFolder)
                if studio.usesSamples {
                    SampleSettingsControls()
                }
            }
            if !studio.recentSampleFolders.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        Text("Recent folders:").font(.caption).foregroundColor(Panel.dim)
                        ForEach(studio.recentSampleFolders, id: \.self) { folder in
                            Button(folder.lastPathComponent) {
                                studio.loadSampleFolder(from: folder, layer: browser.selectedPart.layer)
                            }
                            .help(folder.path)
                        }
                    }
                }
            }
            Text("Presets of an opened SoundFont that is not a General MIDI bank are listed here when their name gives no category. Sample folders: name each file after its note, e.g. C4.wav or F#3_v100.wav.")
                .font(.caption)
                .foregroundColor(Panel.dim)
        }
    }

    private func chooseSoundBank() {
        let panel = NSOpenPanel()
        panel.title = "Open a SoundFont or DLS file"
        panel.allowedContentTypes = ["sf2", "dls"].compactMap { UTType(filenameExtension: $0) }
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            studio.loadSoundBank(from: url)
        }
    }

    private func chooseSampleFolder() {
        let part = browser.selectedPart
        let panel = NSOpenPanel()
        panel.title = "Choose a folder of samples for \(part.title)"
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        if panel.runModal() == .OK, let url = panel.url {
            studio.loadSampleFolder(from: url, layer: part.layer)
        }
    }
}

struct SampleSettingsControls: View {
    @EnvironmentObject private var studio: Studio

    var body: some View {
        HStack(spacing: 10) {
            HStack(spacing: 4) {
                Text("Attack")
                Slider(value: $studio.sampleSettings.attack, in: 0.001...2).frame(width: 70)
                Text(String(format: "%.2fs", studio.sampleSettings.attack))
                    .monospacedDigit()
                    .frame(width: 42, alignment: .leading)
            }
            HStack(spacing: 4) {
                Text("Release")
                Slider(value: $studio.sampleSettings.release, in: 0.02...5).frame(width: 70)
                Text(String(format: "%.2fs", studio.sampleSettings.release))
                    .monospacedDigit()
                    .frame(width: 42, alignment: .leading)
            }
            Toggle("Loop", isOn: $studio.sampleSettings.loop)
                .help("Loop samples while the key is held (uses the WAV loop points when present)")
        }
        .help("Settings for the parts that play a sample folder")
    }
}

/// Arrow keys move the cursor through the sound grid and Return assigns the
/// sound under it. Needs macOS 14; on older systems the grid is mouse only.
struct GridKeyboardNavigation: ViewModifier {
    let itemCount: Int
    let onAssign: (Int) -> Void
    @EnvironmentObject private var browser: SoundBrowser

    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content
                .focusable()
                .focusEffectDisabled()
                .onKeyPress(keys: [.leftArrow, .rightArrow, .upArrow, .downArrow, .return]) { press in
                    switch press.key {
                    case .leftArrow: browser.moveHighlight(dx: -1, dy: 0, itemCount: itemCount)
                    case .rightArrow: browser.moveHighlight(dx: 1, dy: 0, itemCount: itemCount)
                    case .upArrow: browser.moveHighlight(dx: 0, dy: -1, itemCount: itemCount)
                    case .downArrow: browser.moveHighlight(dx: 0, dy: 1, itemCount: itemCount)
                    default:
                        if let highlight = browser.highlight { onAssign(highlight) }
                    }
                    return .handled
                }
        } else {
            content
        }
    }
}

// MARK: - MIDI page

struct MIDIPage: View {
    @EnvironmentObject private var studio: Studio
    @EnvironmentObject private var midi: MIDIManager

    private static let timeFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateFormat = "HH:mm:ss.SSS"
        return formatter
    }()

    var body: some View {
        HSplitView {
            deviceList
                .frame(minWidth: 220, idealWidth: 260, maxWidth: 360)
            monitor
                .frame(minWidth: 420)
        }
    }

    private var deviceList: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("MIDI Inputs").font(.headline)
                Spacer()
                Button {
                    midi.refreshSources()
                } label: {
                    Image(systemName: "arrow.clockwise")
                }
                .buttonStyle(.borderless)
                .help("Rescan MIDI devices")
            }

            if let error = midi.errorMessage {
                Text(error).foregroundColor(.red)
            }

            if midi.sources.isEmpty {
                Text("No MIDI device found.\nPlug your controller in over USB.")
                    .foregroundColor(Panel.dim)
                Spacer()
            } else {
                List(midi.sources) { source in
                    VStack(alignment: .leading, spacing: 2) {
                        Label(source.name, systemImage: "pianokeys")
                        if !source.manufacturer.isEmpty {
                            Text(source.manufacturer)
                                .font(.caption)
                                .foregroundColor(.secondary)
                        }
                    }
                }
            }
        }
        .padding()
    }

    private var monitor: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("MIDI Monitor").font(.headline)
                Spacer()
                Text(activeNotesText)
                    .font(.system(.title3, design: .monospaced))
                    .lineLimit(1)
                Button("Clear") { studio.clearLog() }
            }

            if studio.log.isEmpty {
                Text("Play a key on your controller and the messages will show up here.")
                    .foregroundColor(Panel.dim)
                Spacer()
            } else {
                List(studio.log) { entry in
                    HStack(spacing: 12) {
                        Text(Self.timeFormatter.string(from: entry.time))
                            .foregroundColor(.secondary)
                        Text(entry.message.summary)
                        Spacer()
                        Text(entry.sourceName)
                            .foregroundColor(.secondary)
                    }
                    .font(.system(.body, design: .monospaced))
                }
            }
        }
        .padding()
    }

    private var activeNotesText: String {
        let names = studio.activeNotes.sorted().map { NoteName.name(for: $0) }
        return names.isEmpty ? "–" : names.joined(separator: " ")
    }
}
