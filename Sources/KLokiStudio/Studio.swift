import CoreMIDI
import Foundation

struct MIDILogEntry: Identifiable {
    let id = UUID()
    let time: Date
    let sourceName: String
    let message: MIDIMessage
}

/// One layer of the sound: a sound bank preset or a sample folder, with its
/// own volume, octave transpose, key range and velocity range.
struct SoundLayer: Codable, Equatable {
    var kind = Synth.SourceKind.preset
    var bankURL: URL?
    var preset: SoundBankPreset?
    var sampleFolder: URL?
    var enabled = false
    /// 0...1
    var volume: Float = 1
    /// Semitones, a multiple of 12 from the octave control.
    var transpose = 0
    var lowKey = 0
    var highKey = 127
    /// The layer only plays notes hit with a velocity in this range.
    var minVelocity = 1
    var maxVelocity = 127
    /// When set, every hit plays this note (e.g. 49, a crash cymbal on a drum kit).
    var fixedNote: Int?
    /// Roll mode: strikes per second while a key is held (nil = normal play).
    var rollRate: Double?

    init(kind: Synth.SourceKind = .preset, bankURL: URL? = nil, preset: SoundBankPreset? = nil,
         sampleFolder: URL? = nil, enabled: Bool = false, volume: Float = 1, transpose: Int = 0,
         lowKey: Int = 0, highKey: Int = 127, minVelocity: Int = 1, maxVelocity: Int = 127, fixedNote: Int? = nil,
         rollRate: Double? = nil) {
        self.kind = kind
        self.bankURL = bankURL
        self.preset = preset
        self.sampleFolder = sampleFolder
        self.enabled = enabled
        self.volume = volume
        self.transpose = transpose
        self.lowKey = lowKey
        self.highKey = highKey
        self.minVelocity = minVelocity
        self.maxVelocity = maxVelocity
        self.fixedNote = fixedNote
        self.rollRate = rollRate
    }

    /// Settings saved by older versions lack the newer fields: use their defaults.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        kind = try c.decodeIfPresent(Synth.SourceKind.self, forKey: .kind) ?? .preset
        bankURL = try c.decodeIfPresent(URL.self, forKey: .bankURL)
        preset = try c.decodeIfPresent(SoundBankPreset.self, forKey: .preset)
        sampleFolder = try c.decodeIfPresent(URL.self, forKey: .sampleFolder)
        enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        volume = try c.decodeIfPresent(Float.self, forKey: .volume) ?? 1
        transpose = try c.decodeIfPresent(Int.self, forKey: .transpose) ?? 0
        lowKey = try c.decodeIfPresent(Int.self, forKey: .lowKey) ?? 0
        highKey = try c.decodeIfPresent(Int.self, forKey: .highKey) ?? 127
        minVelocity = try c.decodeIfPresent(Int.self, forKey: .minVelocity) ?? 1
        maxVelocity = try c.decodeIfPresent(Int.self, forKey: .maxVelocity) ?? 127
        fixedNote = try c.decodeIfPresent(Int.self, forKey: .fixedNote)
        rollRate = try c.decodeIfPresent(Double.self, forKey: .rollRate)
    }

    /// Whether the layer has something to play.
    var hasSound: Bool {
        switch kind {
        case .preset: return preset != nil && bankURL != nil
        case .samples: return sampleFolder != nil
        }
    }

    /// Identifies the sound the layer plays, to know when it must be (re)loaded.
    var soundKey: String? {
        switch kind {
        case .preset:
            guard let preset, let bankURL else { return nil }
            return "preset|\(bankURL.path)|\(preset.id)"
        case .samples:
            return sampleFolder.map { "samples|\($0.path)" }
        }
    }

    var routing: Synth.LayerRouting {
        Synth.LayerRouting(enabled: enabled && hasSound, kind: kind, transpose: transpose,
                           keyRange: min(lowKey, highKey)...max(lowKey, highKey),
                           velocityRange: max(1, min(minVelocity, maxVelocity))...max(1, max(minVelocity, maxVelocity)),
                           fixedNote: fixedNote, rollRate: rollRate)
    }
}

/// A ready-made setup of the keyboard parts from General MIDI presets,
/// e.g. an orchestra tutti.
struct SoundCombination: Identifiable {
    struct Part {
        let part: KeyboardPart
        /// 0-based General MIDI program number (a drum kit number when `drums`).
        let program: UInt8
        let volume: Float
        var drums = false
        var transpose = 0
        var keyRange = 0...127
        var velocityRange = 1...127
        var fixedNote: Int? = nil
        var rollRate: Double? = nil
        /// Parts that start switched off are there to be turned on with one click.
        var enabled = true
    }

    let name: String
    /// Split point to turn Split on at, or nil for a full-keyboard stack (Split off).
    var splitPoint: Int? = nil
    var accentSide = AccentSide.any
    /// Scales every part's volume. Stacked ensemble sounds are much louder than
    /// a single piano: the trims bring a normal 5-note chord (velocity 100) to
    /// about -3 dBFS at the default Boost, so the limiter only catches hard hits.
    var trim: Float = 1
    /// Parts not listed are turned off.
    let parts: [Part]
    var id: String { name }

    /// Crash cymbal of the standard drum kit on hard hits (velocity 110 and up).
    static func crash(volume: Float = 0.7) -> Part {
        Part(part: .accent, program: 0, volume: volume, drums: true, velocityRange: 110...127, fixedNote: 49)
    }

    static let all: [SoundCombination] = [
        SoundCombination(name: "Orchestra Tutti", trim: 0.42, parts: [
            Part(part: .upper1, program: 48, volume: 1.0),                      // String Ensemble 1
            Part(part: .upper2, program: 61, volume: 0.65),                     // Brass Section
            Part(part: .upper3, program: 47, volume: 0.8, keyRange: 0...59),    // Timpani, below middle C
            Part(part: .upper4, program: 55, volume: 0.6, velocityRange: 110...127),  // Orchestra Hit on hard hits
            crash(),
        ]),
        SoundCombination(name: "Symphonic Tutti", splitPoint: 48, trim: 0.39, parts: [
            Part(part: .upper1, program: 48, volume: 0.75),                     // String Ensemble 1
            Part(part: .upper2, program: 49, volume: 0.55),                     // Slow Strings
            Part(part: .upper3, program: 52, volume: 0.6),                      // Choir Aahs
            Part(part: .upper4, program: 60, volume: 0.5),                      // French Horns
            Part(part: .upper5, program: 61, volume: 0.45),                     // Brass Section
            Part(part: .lower1, program: 43, volume: 0.75),                     // Contrabass
            Part(part: .lower2, program: 42, volume: 0.55),                     // Cello
            Part(part: .lower3, program: 47, volume: 0.7),                      // Timpani
            crash(volume: 0.65),
        ]),
        SoundCombination(name: "Symphonic Tutti (Roll)", splitPoint: 48, trim: 0.39, parts: [
            Part(part: .upper1, program: 48, volume: 0.75),                     // String Ensemble 1
            Part(part: .upper2, program: 49, volume: 0.55),                     // Slow Strings
            Part(part: .upper3, program: 52, volume: 0.6),                      // Choir Aahs
            Part(part: .upper4, program: 60, volume: 0.5),                      // French Horns
            Part(part: .upper5, program: 61, volume: 0.45),                     // Brass Section
            Part(part: .lower1, program: 43, volume: 0.75),                     // Contrabass
            Part(part: .lower2, program: 42, volume: 0.55),                     // Cello
            Part(part: .lower3, program: 47, volume: 0.45, rollRate: RollScheduler.defaultRate),  // Timpani roll, softer: rolls sustain
            crash(volume: 0.65),
        ]),
        SoundCombination(name: "Orchestra & Choir", trim: 0.33, parts: [
            Part(part: .upper1, program: 48, volume: 0.85),                     // String Ensemble 1
            Part(part: .upper2, program: 52, volume: 0.85),                     // Choir Aahs
            Part(part: .upper3, program: 60, volume: 0.6),                      // French Horns, softer so they blend
        ]),
        SoundCombination(name: "Symphonic Choir", splitPoint: 48, trim: 0.38, parts: [
            Part(part: .upper1, program: 52, volume: 0.9),                      // Choir Aahs
            Part(part: .upper2, program: 49, volume: 0.7),                      // String Ensemble 2 (slow strings)
            Part(part: .upper3, program: 53, volume: 0.5),                      // Voice Oohs, soft
            Part(part: .lower1, program: 43, volume: 0.8),                      // Contrabass for the bass line below C3
        ]),
        SoundCombination(name: "Strings + Choir", trim: 0.29, parts: [
            Part(part: .upper1, program: 48, volume: 1.0),                      // String Ensemble 1
            Part(part: .upper2, program: 49, volume: 0.6),                      // Slow Strings
            Part(part: .upper3, program: 52, volume: 0.5),                      // Choir Aahs
            Part(part: .upper4, program: 43, volume: 0.5, transpose: -12),      // Contrabass, an octave down
        ]),
        SoundCombination(name: "Brass Section", trim: 0.41, parts: [
            Part(part: .upper1, program: 61, volume: 1.0),                      // Brass Section
            Part(part: .upper2, program: 56, volume: 0.6),                      // Trumpet
            Part(part: .upper3, program: 57, volume: 0.6, transpose: -12),      // Trombone, an octave down
            Part(part: .upper4, program: 60, volume: 0.5),                      // French Horns
        ]),
    ]
}

/// Routes MIDI from the controller (and the on-screen keyboard) to the synth,
/// and keeps the state the UI shows.
final class Studio: ObservableObject {
    @Published private(set) var activeNotes: Set<UInt8> = []
    @Published private(set) var log: [MIDILogEntry] = []
    @Published var volume: Float = 0.8 {
        didSet {
            synth.volume = volume
            defaults.set(volume, forKey: Keys.volume)
        }
    }
    /// Output boost in dB (see `Synth.outputGainRange`), with a limiter against clipping.
    @Published var outputGain: Float = 6 {
        didSet {
            synth.outputGain = outputGain
            defaults.set(outputGain, forKey: Keys.outputGain)
        }
    }

    // MARK: Sound state

    /// The SoundFont or DLS file the user opened last (the macOS General MIDI
    /// bank when none). Its presets are browsable next to the built-in ones.
    @Published private(set) var soundBank: SoundBank?
    /// The macOS General MIDI bank, always browsable.
    @Published private(set) var systemBank: SoundBank?
    /// Every sound the browser offers, with its category.
    @Published private(set) var soundItems: [SoundItem] = []
    /// Sample folders used recently, newest first.
    @Published private(set) var recentSampleFolders: [URL] = []

    /// When on, Lower plays the keys below `splitPoint` and the Upper parts the rest.
    @Published var splitEnabled = false {
        didSet { applySplit() }
    }
    /// The lowest key of the Upper parts when split is on.
    @Published var splitPoint = 54 {  // F#3
        didSet { applySplit() }
    }
    /// The next key played sets the split point.
    @Published var isLearningSplit = false
    /// Which keys' hard hits fire the Accent part.
    @Published var accentSide = AccentSide.any {
        didSet {
            defaults.set(accentSide.rawValue, forKey: Keys.accentSide)
            applyLayer(KeyboardPart.accent.layer)
        }
    }
    @Published private(set) var layers = Array(repeating: SoundLayer(), count: Synth.layerCount)
    /// The loaded sample instrument of each layer that uses a sample folder.
    @Published private(set) var sampleInstruments: [SampleInstrument?] = Array(repeating: nil, count: Synth.layerCount)
    @Published private(set) var loadingLayers: Set<Int> = []
    @Published var sampleSettings = SamplePlayerSettings() {
        didSet {
            synth.setSampleSettings(sampleSettings)
            saveSampleSettings()
        }
    }
    /// The last problem loading a sound, shown in the UI.
    @Published var soundError: String?

    var usesSamples: Bool { layers.contains { $0.kind == .samples && $0.enabled } }

    let midi = MIDIManager()
    private let synth = Synth()
    private let maxLogEntries = 200
    private let defaults: UserDefaults
    /// `SoundLayer.soundKey` of what each layer of the synth has loaded.
    private var loadedSoundKeys: [String?] = Array(repeating: nil, count: Synth.layerCount)

    private enum Keys {
        static let soundBankPath = "soundBankPath"
        static let volume = "masterVolume"
        static let outputGain = "outputGain"
        static let splitEnabled = "splitEnabled"
        static let accentSide = "accentSide"
        static let splitPoint = "splitPoint"
        static let recentSampleFolders = "recentSampleFolders"
        static let layers = "soundLayers.v2"
        static let attack = "sampleAttack"
        static let release = "sampleRelease"
        static let loop = "sampleLoop"
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if defaults.object(forKey: Keys.volume) != nil {
            volume = defaults.float(forKey: Keys.volume)
        }
        if defaults.object(forKey: Keys.outputGain) != nil {
            outputGain = defaults.float(forKey: Keys.outputGain)
        }
        synth.volume = volume
        synth.outputGain = outputGain
        restoreSounds()
        midi.onMessage = { [weak self] message, sourceID in
            self?.handleIncoming(message, sourceID: sourceID)
        }
        midi.start()
    }

    // MARK: - Sound banks

    /// Opens a SoundFont (.sf2) or DLS (.dls) file for the preset menus, and
    /// plays its first preset on layer 1 if that layer uses a preset.
    func loadSoundBank(from url: URL) {
        do {
            let bank = try SoundBank.load(from: url)
            setSoundBank(bank)
            if layers[0].kind == .preset, let first = bank.presets.first {
                setPreset(first, layer: 0)
            }
        } catch {
            soundError = "Could not open \(url.lastPathComponent): \(error.localizedDescription)"
        }
    }

    /// Goes back to the General MIDI bank that ships with macOS.
    func useSystemSoundBank() {
        loadSoundBank(from: SoundBank.systemURL)
    }

    private func setSoundBank(_ bank: SoundBank) {
        soundError = nil
        soundBank = bank
        defaults.set(bank.isSystemBank ? nil : bank.url.path, forKey: Keys.soundBankPath)
        rebuildSoundItems()
    }

    private func rebuildSoundItems() {
        var items = systemBank.map { SoundLibrary.items(in: $0, shortName: "GM") } ?? []
        if let bank = soundBank, !bank.isSystemBank {
            items += SoundLibrary.items(in: bank, shortName: bank.name)
        }
        soundItems = items
    }

    // MARK: - Keyboard parts

    /// Plays a browser entry on a keyboard part and turns the part on.
    func assign(_ item: SoundItem, to part: KeyboardPart) {
        let index = part.layer
        layers[index].kind = .preset
        layers[index].bankURL = item.bankURL
        layers[index].preset = item.preset
        layers[index].rollRate = item.rollRate
        layers[index].enabled = true
        // A sound picked by hand covers the whole part.
        layers[index].lowKey = 0
        layers[index].highKey = 127
        if part == .accent {
            // A drum kit plays its fixed note (a crash by default); any other
            // sound plays the keys that were hit hard.
            layers[index].fixedNote = item.preset.isPercussion ? (layers[index].fixedNote ?? 49) : nil
        }
        applyLayer(index)
    }

    /// Only notes hit with a velocity in `low...high` play the part.
    func setVelocityRange(low: Int, high: Int, part: KeyboardPart) {
        let index = part.layer
        layers[index].minVelocity = max(1, min(low, 127))
        layers[index].maxVelocity = max(layers[index].minVelocity, min(high, 127))
        applyLayer(index)
    }

    /// Only the keys in `low...high` play the part (inside its Upper/Lower side).
    func setKeyRange(low: Int, high: Int, part: KeyboardPart) {
        let index = part.layer
        layers[index].lowKey = max(0, min(low, 127))
        layers[index].highKey = max(layers[index].lowKey, min(high, 127))
        applyLayer(index)
    }

    /// Roll mode for a part: strikes per second while a key is held, or nil for normal play.
    func setRoll(_ rate: Double?, part: KeyboardPart) {
        layers[part.layer].rollRate = rate
        applyLayer(part.layer)
    }

    /// The drum note the Accent part plays on every hard hit.
    func setFixedNote(_ note: Int, part: KeyboardPart) {
        layers[part.layer].fixedNote = note
        applyLayer(part.layer)
    }

    /// The browser entry a part is playing, if it plays a preset.
    func item(for part: KeyboardPart) -> SoundItem? {
        let layer = layers[part.layer]
        guard layer.kind == .preset, let preset = layer.preset, let url = layer.bankURL else { return nil }
        return soundItems.first { $0.bankURL == url && $0.preset.id == preset.id && ($0.rollRate != nil) == (layer.rollRate != nil) }
            ?? soundItems.first { $0.bankURL == url && $0.preset.id == preset.id }
            ?? SoundItem(bankURL: url, bankName: url.deletingPathExtension().lastPathComponent, preset: preset,
                         category: preset.isPercussion ? .drums : SoundCategory.forGMProgram(Int(preset.program)))
    }

    private func applySplit() {
        defaults.set(splitEnabled, forKey: Keys.splitEnabled)
        defaults.set(splitPoint, forKey: Keys.splitPoint)
        for index in layers.indices {
            applyLayer(index)
        }
    }

    /// Sets the split point from a played key when learning.
    private func learnSplit(from note: UInt8) {
        guard isLearningSplit else { return }
        isLearningSplit = false
        splitPoint = Int(note)
        splitEnabled = true
    }

    // MARK: - Layers

    /// Plays a preset of the current sound bank on a layer and turns it on.
    func setPreset(_ preset: SoundBankPreset, layer index: Int) {
        guard let bank = soundBank else { return }
        layers[index].kind = .preset
        layers[index].bankURL = bank.url
        layers[index].preset = preset
        layers[index].enabled = true
        applyLayer(index)
    }

    /// Builds an instrument from a folder of audio files named after their
    /// notes and plays it on a layer. Reading the files happens in the background.
    func loadSampleFolder(from url: URL, layer index: Int) {
        layers[index].kind = .samples
        layers[index].sampleFolder = url
        layers[index].enabled = true
        layers[index].lowKey = 0
        layers[index].highKey = 127
        recentSampleFolders = [url] + recentSampleFolders.filter { $0 != url }.prefix(7)
        defaults.set(recentSampleFolders.map(\.path), forKey: Keys.recentSampleFolders)
        applyLayer(index)
    }

    func setEnabled(_ enabled: Bool, layer index: Int) {
        layers[index].enabled = enabled
        applyLayer(index)
    }

    func setVolume(_ volume: Float, layer index: Int) {
        layers[index].volume = volume
        synth.setVolume(volume, layer: index)
        saveLayers()
    }

    func setTranspose(_ semitones: Int, layer index: Int) {
        layers[index].transpose = semitones
        applyLayer(index)
    }

    /// Turns off every part except Upper 1.
    func clearLayers() {
        for index in layers.indices.dropFirst() {
            layers[index].enabled = false
            applyLayer(index)
        }
    }

    /// Sets all layers from a ready-made combination. Uses the current bank
    /// when it has the General MIDI programs needed (so a better GM SoundFont
    /// gives a better result), otherwise the macOS bank.
    func applyCombination(_ combination: SoundCombination) {
        func presets(in bank: SoundBank) -> [SoundBankPreset]? {
            let found = combination.parts.compactMap { part in
                bank.presets.first {
                    $0.program == part.program && $0.isPercussion == part.drums && ($0.fileBank == 0 || part.drums)
                }
            }
            return found.count == combination.parts.count ? found : nil
        }

        var bank = soundBank
        var found = bank.flatMap(presets(in:))
        if found == nil, let system = try? SoundBank.load(from: SoundBank.systemURL) {
            bank = system
            found = presets(in: system)
        }
        guard let bank, let found else {
            soundError = "The sound bank has no General MIDI presets for \(combination.name)."
            return
        }
        if bank != soundBank { setSoundBank(bank) }
        if let point = combination.splitPoint {
            splitPoint = point
            splitEnabled = true
        } else {
            splitEnabled = false
        }

        accentSide = combination.accentSide
        for part in KeyboardPart.allCases {
            let index = part.layer
            if let specIndex = combination.parts.firstIndex(where: { $0.part == part }) {
                let spec = combination.parts[specIndex]
                layers[index] = SoundLayer(
                    kind: .preset, bankURL: bank.url, preset: found[specIndex], sampleFolder: layers[index].sampleFolder,
                    enabled: spec.enabled, volume: spec.part == .accent ? spec.volume : spec.volume * combination.trim,
                    transpose: spec.transpose,
                    lowKey: spec.keyRange.lowerBound, highKey: spec.keyRange.upperBound,
                    minVelocity: spec.velocityRange.lowerBound, maxVelocity: spec.velocityRange.upperBound,
                    fixedNote: spec.fixedNote, rollRate: spec.rollRate
                )
            } else {
                layers[index].enabled = false
            }
            applyLayer(index)
        }
    }

    /// Sends a layer's settings to the synth, and loads its preset or sample
    /// folder first if it is on and that sound is not loaded yet.
    private func applyLayer(_ index: Int) {
        let layer = layers[index]
        if layer.enabled, let key = layer.soundKey, loadedSoundKeys[index] != key {
            loadedSoundKeys[index] = key
            switch layer.kind {
            case .preset:
                if let preset = layer.preset, let url = layer.bankURL {
                    do {
                        try synth.loadPreset(preset, from: url, layer: index)
                    } catch {
                        loadedSoundKeys[index] = nil
                        layers[index].enabled = false
                        soundError = "Could not load \(preset.name) on layer \(index + 1): \(error.localizedDescription)"
                    }
                }
            case .samples:
                if let folder = layer.sampleFolder {
                    loadSamples(from: folder, layer: index)
                }
            }
        }
        synth.setVolume(layers[index].volume, layer: index)
        let part = KeyboardPart(rawValue: index) ?? .upper1
        synth.setRouting(part.routing(for: layers[index], splitEnabled: splitEnabled, splitPoint: splitPoint,
                                      accentSide: accentSide), layer: index)
        saveLayers()
    }

    private func loadSamples(from folder: URL, layer index: Int) {
        // Already loaded: just reuse it.
        if sampleInstruments[index]?.folder == folder {
            synth.setSampleInstrument(sampleInstruments[index], layer: index)
            return
        }
        loadingLayers.insert(index)
        soundError = nil
        DispatchQueue.global(qos: .userInitiated).async { [weak self] in
            let result = Result { try SampleInstrument.load(from: folder) }
            DispatchQueue.main.async {
                guard let self else { return }
                self.loadingLayers.remove(index)
                // The layer was changed to something else while loading.
                guard self.layers[index].sampleFolder == folder else { return }
                switch result {
                case let .success(instrument):
                    self.sampleInstruments[index] = instrument
                    self.synth.setSampleInstrument(instrument, layer: index)
                    if !instrument.skipped.isEmpty {
                        self.soundError = "Layer \(index + 1): skipped \(instrument.skipped.count) file(s): "
                            + instrument.skipped.prefix(3).joined(separator: "; ")
                    }
                case let .failure(error):
                    self.loadedSoundKeys[index] = nil
                    self.layers[index].enabled = false
                    self.applyLayer(index)
                    self.soundError = "Could not load \(folder.lastPathComponent): \(error.localizedDescription)"
                }
            }
        }
    }

    private func saveLayers() {
        if let data = try? JSONEncoder().encode(layers) {
            defaults.set(data, forKey: Keys.layers)
        }
    }

    private func saveSampleSettings() {
        defaults.set(sampleSettings.attack, forKey: Keys.attack)
        defaults.set(sampleSettings.release, forKey: Keys.release)
        defaults.set(sampleSettings.loop, forKey: Keys.loop)
    }

    /// Reopens the sound bank and the layer setup used last time.
    private func restoreSounds() {
        if defaults.object(forKey: Keys.attack) != nil {
            sampleSettings = SamplePlayerSettings(
                attack: defaults.double(forKey: Keys.attack),
                release: defaults.double(forKey: Keys.release),
                loop: defaults.bool(forKey: Keys.loop)
            )
        } else {
            synth.setSampleSettings(sampleSettings)
        }

        systemBank = try? SoundBank.load(from: SoundBank.systemURL)
        recentSampleFolders = (defaults.stringArray(forKey: Keys.recentSampleFolders) ?? [])
            .filter { FileManager.default.fileExists(atPath: $0) }
            .map { URL(fileURLWithPath: $0) }

        if let path = defaults.string(forKey: Keys.soundBankPath),
           let bank = try? SoundBank.load(from: URL(fileURLWithPath: path)) {
            setSoundBank(bank)
        } else if let bank = try? SoundBank.load(from: SoundBank.systemURL) {
            setSoundBank(bank)
        } else {
            soundError = "The macOS General MIDI sound bank was not found. Load a SoundFont or DLS file."
        }

        if let data = defaults.data(forKey: Keys.layers),
           var saved = try? JSONDecoder().decode([SoundLayer].self, from: data), !saved.isEmpty {
            if saved.count == 4 {
                // Saved by the version with Upper 1–3 and one Lower part.
                saved = Array(saved[0..<3]) + [SoundLayer(), SoundLayer(), saved[3]]
            }
            saved += Array(repeating: SoundLayer(), count: max(0, layers.count - saved.count))
            if saved[KeyboardPart.accent.layer].preset == nil {
                saved[KeyboardPart.accent.layer] = defaultAccent() ?? SoundLayer()
            }
            for index in layers.indices {
                layers[index] = saved[index]
                let file = saved[index].kind == .preset ? saved[index].bankURL : saved[index].sampleFolder
                if let file, !FileManager.default.fileExists(atPath: file.path) {
                    layers[index].enabled = false  // The file was moved or deleted.
                }
                applyLayer(index)
            }
        } else if let bank = soundBank {
            // First launch: piano on Upper 1, strings ready on Lower.
            if let piano = bank.presets.first { setPreset(piano, layer: KeyboardPart.upper1.layer) }
            if let strings = bank.preset(forProgram: 48, near: nil) { setPreset(strings, layer: KeyboardPart.lower1.layer) }
            if let accent = defaultAccent() {
                layers[KeyboardPart.accent.layer] = accent
                applyLayer(KeyboardPart.accent.layer)
            }
        }

        // After the layers, so applying the split does not save over the restored layers.
        if let raw = defaults.string(forKey: Keys.accentSide), let side = AccentSide(rawValue: raw) {
            accentSide = side
        }
        if defaults.object(forKey: Keys.splitPoint) != nil {
            splitPoint = defaults.integer(forKey: Keys.splitPoint)
            splitEnabled = defaults.bool(forKey: Keys.splitEnabled)
        }
    }

    /// Crash cymbal of the built-in standard drum kit on hard hits, switched off.
    private func defaultAccent() -> SoundLayer? {
        guard let bank = systemBank, let kit = bank.presets.first(where: { $0.isPercussion && $0.program == 0 }) else {
            return nil
        }
        return SoundLayer(kind: .preset, bankURL: bank.url, preset: kit, enabled: false, volume: 0.7,
                          minVelocity: 110, fixedNote: 49)
    }

    // MARK: - On-screen keyboard

    func pressKey(_ note: UInt8) {
        learnSplit(from: note)
        synth.noteOn(note, velocity: 100)
        activeNotes.insert(note)
    }

    func releaseKey(_ note: UInt8) {
        synth.noteOff(note)
        activeNotes.remove(note)
    }

    func clearLog() {
        log.removeAll()
    }

    func panic() {
        synth.allNotesOff()
        activeNotes.removeAll()
    }

    // MARK: - Incoming MIDI

    /// Runs on CoreMIDI's thread: play the sound right away for the lowest
    /// latency, then update the UI on the main thread.
    private func handleIncoming(_ message: MIDIMessage, sourceID: MIDIUniqueID) {
        play(message)
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.updateState(for: message)
            let entry = MIDILogEntry(time: Date(), sourceName: self.midi.sourceName(for: sourceID), message: message)
            self.log.insert(entry, at: 0)
            if self.log.count > self.maxLogEntries {
                self.log.removeLast(self.log.count - self.maxLogEntries)
            }
        }
    }

    private func play(_ message: MIDIMessage) {
        switch message {
        case let .noteOn(_, note, velocity):
            synth.noteOn(note, velocity: velocity)
        case let .noteOff(_, note, _):
            synth.noteOff(note)
        case let .controlChange(_, controller, value):
            synth.controlChange(controller, value: value)
        case let .pitchBend(_, value):
            synth.pitchBend(value)
        case let .channelPressure(_, value):
            synth.channelPressure(value)
        case let .polyPressure(_, note, value):
            synth.polyPressure(note: note, value: value)
        case .programChange:
            break // Handled on the main thread, see updateState(for:).
        }
    }

    private func updateState(for message: MIDIMessage) {
        switch message {
        case let .noteOn(_, note, _):
            activeNotes.insert(note)
            learnSplit(from: note)
        case let .noteOff(_, note, _):
            activeNotes.remove(note)
        case let .programChange(_, newProgram):
            // Changes the preset of layer 1 when it uses the current bank.
            if let bank = soundBank, layers[0].kind == .preset, layers[0].bankURL == bank.url,
               let preset = bank.preset(forProgram: newProgram, near: layers[0].preset) {
                setPreset(preset, layer: 0)
            }
        default:
            break
        }
    }
}
