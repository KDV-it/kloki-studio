import AudioToolbox
import AVFoundation
import os

/// The instrument that plays incoming notes: `layerCount` layers (one per
/// keyboard part) that sound together, e.g. strings + brass + timpani.
///
/// Each layer plays one of two kinds of source:
/// - a sound bank preset: Apple's sampler loaded with a SoundFont (.sf2) or
///   DLS preset (the macOS General MIDI bank by default);
/// - a sample instrument: a folder of audio files played by `SamplePlayer`.
///
/// Each layer also has its own volume, transpose, key range and velocity range,
/// so layers can be stacked, split across the keyboard, or play only on soft or
/// hard hits; a layer can also play one fixed note on every hit (an accent).
final class Synth {
    static let layerCount = KeyboardPart.allCases.count
    /// A fixed-note layer (e.g. a crash cymbal on hard hits) ignores new hits
    /// this soon after the last one, so a hard chord triggers it only once.
    static let retriggerGuardNanoseconds: UInt64 = 60_000_000

    enum SourceKind: String, Codable {
        case preset
        case samples
    }

    /// What the MIDI thread needs to know to route a note to a layer.
    struct LayerRouting: Equatable {
        var enabled = false
        var kind = SourceKind.preset
        var transpose = 0
        var keyRange = 0...127
        /// The layer only sounds for note-ons with a velocity in this range.
        var velocityRange = 1...127
        /// When set, every hit plays this note instead of the played one (and
        /// note-offs are ignored so a cymbal rings out).
        var fixedNote: Int?
        /// Strikes per second in Roll mode (repeats while the key is held), nil for normal play.
        var rollRate: Double?
    }

    private struct Layer {
        let sampler = AVAudioUnitSampler()
        let samplePlayer: SamplePlayer
    }

    /// Extra gain of the General MIDI / SoundFont samplers. The macOS bank is
    /// recorded quietly (a piano chord peaks around -16 dBFS at unity gain).
    static let presetGain: Float = 6
    /// Range of the output boost, in dB.
    static let outputGainRange: ClosedRange<Float> = 0...18

    private let engine = AVAudioEngine()
    private let layers: [Layer]
    /// Apple's peak limiter at the end of the chain: its pre-gain is the output
    /// boost, and it keeps loud layered chords from clipping.
    private let limiter = AVAudioUnitEffect(audioComponentDescription: AudioComponentDescription(
        componentType: kAudioUnitType_Effect,
        componentSubType: kAudioUnitSubType_PeakLimiter,
        componentManufacturer: kAudioUnitManufacturer_Apple,
        componentFlags: 0,
        componentFlagsMask: 0
    ))
    /// Read from CoreMIDI's thread, written on the main thread.
    private let routing = OSAllocatedUnfairLock(
        initialState: Array(repeating: LayerRouting(), count: Synth.layerCount)
    )
    /// Uptime of the last hit of each fixed-note layer, for the retrigger guard.
    private let lastFixedHit = OSAllocatedUnfairLock(
        initialState: Array(repeating: UInt64(0), count: Synth.layerCount)
    )
    private var configurationObserver: NSObjectProtocol?
    private var rolls: RollScheduler!

    var volume: Float {
        get { engine.mainMixerNode.outputVolume }
        set { engine.mainMixerNode.outputVolume = newValue }
    }

    /// Boost in dB applied before the limiter, within `outputGainRange`.
    var outputGain: Float = 0 {
        didSet {
            let gain = min(max(outputGain, Self.outputGainRange.lowerBound), Self.outputGainRange.upperBound)
            AudioUnitSetParameter(limiter.audioUnit, kLimiterParam_PreGain, kAudioUnitScope_Global, 0, gain, 0)
        }
    }

    /// With `offlineFormat`, the engine does not play to the speakers but
    /// renders on demand through `renderOffline(_:)` (used for tests and,
    /// later, for exporting audio).
    init(offlineFormat: AVAudioFormat? = nil) {
        if let offlineFormat {
            do {
                try engine.enableManualRenderingMode(.offline, format: offlineFormat, maximumFrameCount: 4096)
            } catch {
                print("Could not enable offline rendering: \(error)")
            }
        }
        let outputRate = offlineFormat?.sampleRate ?? engine.outputNode.outputFormat(forBus: 0).sampleRate
        let sampleRate = outputRate > 0 ? outputRate : 44_100
        layers = (0..<Synth.layerCount).map { _ in Layer(samplePlayer: SamplePlayer(sampleRate: sampleRate)) }

        for layer in layers {
            engine.attach(layer.sampler)
            engine.connect(layer.sampler, to: engine.mainMixerNode, format: nil)
            engine.attach(layer.samplePlayer.node)
            engine.connect(layer.samplePlayer.node, to: engine.mainMixerNode, format: nil)
            layer.sampler.overallGain = Self.presetGain
        }

        // Main mixer -> limiter -> output.
        let mixFormat = engine.mainMixerNode.outputFormat(forBus: 0)
        engine.attach(limiter)
        engine.disconnectNodeOutput(engine.mainMixerNode)
        engine.connect(engine.mainMixerNode, to: limiter, format: mixFormat)
        engine.connect(limiter, to: engine.outputNode, format: mixFormat)
        AudioUnitSetParameter(limiter.audioUnit, kLimiterParam_AttackTime, kAudioUnitScope_Global, 0, 0.005, 0)
        AudioUnitSetParameter(limiter.audioUnit, kLimiterParam_DecayTime, kAudioUnitScope_Global, 0, 0.05, 0)
        rolls = RollScheduler(layerCount: Synth.layerCount) { [weak self] layer, note, velocity in
            self?.strike(layer: layer, note: note, velocity: velocity)
        }
        startEngine()

        // Restart when the audio output changes (headphones plugged in, etc.).
        configurationObserver = NotificationCenter.default.addObserver(
            forName: .AVAudioEngineConfigurationChange, object: engine, queue: .main
        ) { [weak self] _ in
            self?.startEngine()
        }
    }

    deinit {
        if let configurationObserver {
            NotificationCenter.default.removeObserver(configurationObserver)
        }
    }

    /// Renders the next frames when the engine was created with `offlineFormat`.
    func renderOffline(_ buffer: AVAudioPCMBuffer) throws {
        _ = try engine.renderOffline(buffer.frameCapacity, to: buffer)
    }

    // MARK: - Layer setup (main thread)

    /// Loads one preset of a SoundFont or DLS file into a layer's sampler.
    func loadPreset(_ preset: SoundBankPreset, from bankURL: URL, layer: Int) throws {
        try layers[layer].sampler.loadSoundBankInstrument(
            at: bankURL,
            program: preset.program,
            bankMSB: preset.samplerBankMSB,
            bankLSB: preset.samplerBankLSB
        )
        layers[layer].sampler.overallGain = Self.presetGain
    }

    func setSampleInstrument(_ instrument: SampleInstrument?, layer: Int) {
        layers[layer].samplePlayer.setInstrument(instrument)
    }

    /// Envelope and loop settings, shared by the sample instruments of all layers.
    func setSampleSettings(_ settings: SamplePlayerSettings) {
        layers.forEach { $0.samplePlayer.setSettings(settings) }
    }

    func setRouting(_ newRouting: LayerRouting, layer: Int) {
        let changed = routing.withLock { all -> Bool in
            defer { all[layer] = newRouting }
            return all[layer] != newRouting
        }
        // Held notes were started with the old routing: stop them so none hang.
        if changed { stopNotes(layer: layer) }
    }

    /// Volume of one layer, 0...1.
    func setVolume(_ volume: Float, layer: Int) {
        layers[layer].sampler.volume = volume
        layers[layer].samplePlayer.node.volume = volume
    }

    // MARK: - Playing (safe to call from CoreMIDI's thread)

    func noteOn(_ note: UInt8, velocity: UInt8) {
        let current = routing.withLock { $0 }
        let now = DispatchTime.now().uptimeNanoseconds
        for (index, route) in current.enumerated() where route.enabled && route.keyRange.contains(Int(note)) {
            guard route.velocityRange.contains(Int(velocity)) else { continue }
            let target: Int
            if let fixed = route.fixedNote {
                let allowed = lastFixedHit.withLock { last -> Bool in
                    guard now &- last[index] >= Self.retriggerGuardNanoseconds else { return false }
                    last[index] = now
                    return true
                }
                guard allowed else { continue }
                target = fixed
            } else {
                target = Int(note) + route.transpose
            }
            guard (0...127).contains(target) else { continue }
            strike(layer: index, note: UInt8(target), velocity: velocity, kind: route.kind)
            if let rate = route.rollRate, route.fixedNote == nil {
                rolls.start(layer: index, note: UInt8(target), playedNote: note, velocity: velocity, rate: rate)
            }
        }
    }

    /// Plays one note on a layer (also used by the roll timer).
    private func strike(layer index: Int, note: UInt8, velocity: UInt8, kind: SourceKind? = nil) {
        let kind = kind ?? routing.withLock { $0[index].kind }
        switch kind {
        case .preset: layers[index].sampler.startNote(note, withVelocity: velocity, onChannel: 0)
        case .samples: layers[index].samplePlayer.noteOn(note, velocity: velocity)
        }
    }

    /// Sent to every layer that covers the key, whatever the velocity was:
    /// a note-off for a note that never started is harmless.
    func noteOff(_ note: UInt8) {
        let current = routing.withLock { $0 }
        for (index, route) in current.enumerated()
        where route.enabled && route.fixedNote == nil && route.keyRange.contains(Int(note)) {
            let target = Int(note) + route.transpose
            guard (0...127).contains(target) else { continue }
            if route.rollRate != nil {
                rolls.release(layer: index, note: UInt8(target))
            }
            let layer = layers[index]
            switch route.kind {
            case .preset: layer.sampler.stopNote(UInt8(target), onChannel: 0)
            case .samples: layer.samplePlayer.noteOff(UInt8(target))
            }
        }
    }

    /// Forwards controllers such as the sustain pedal (64) and mod wheel (1) to every layer.
    func controlChange(_ controller: UInt8, value: UInt8) {
        switch controller {
        case 1: rolls.setModWheel(value)
        case 64: rolls.setSustain(value >= 64)
        case 120, 123: rolls.stopAll()
        default: break
        }
        for layer in layers {
            layer.sampler.sendController(controller, withValue: value, onChannel: 0)
            layer.samplePlayer.controlChange(controller, value: value)
        }
    }

    /// Channel aftertouch: crescendo for rolls.
    func channelPressure(_ value: UInt8) {
        rolls.setChannelPressure(value)
    }

    /// Per-note aftertouch: crescendo for the roll on that key.
    func polyPressure(note: UInt8, value: UInt8) {
        rolls.setPolyPressure(note: note, value: value)
    }

    func pitchBend(_ value: UInt16) {
        for layer in layers {
            layer.sampler.sendPitchBend(value, onChannel: 0)
            layer.samplePlayer.pitchBend(value)
        }
    }

    func allNotesOff() {
        for index in layers.indices {
            stopNotes(layer: index)
        }
    }

    private func stopNotes(layer index: Int) {
        rolls.stop(layer: index)
        let sampler = layers[index].sampler
        sampler.sendController(64, withValue: 0, onChannel: 0)
        for note in UInt8(0)...UInt8(127) {
            sampler.stopNote(note, onChannel: 0)
        }
        layers[index].samplePlayer.allNotesOff()
    }

    private func startEngine() {
        guard !engine.isRunning else { return }
        do {
            try engine.start()
        } catch {
            print("Could not start the audio engine: \(error)")
        }
    }
}
