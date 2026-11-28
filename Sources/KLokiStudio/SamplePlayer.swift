import AVFoundation
import os

/// Envelope and loop settings for the sample instrument.
struct SamplePlayerSettings: Equatable {
    /// Seconds to fade in after a key is pressed.
    var attack: Double = 0.005
    /// Seconds to fade out after a key (and the sustain pedal) is released.
    var release: Double = 0.3
    /// Loop the sample while the key is held: uses the loop points stored in
    /// the WAV file, or the whole sample when it has none.
    var loop: Bool = false
}

/// A polyphonic sample playback engine running inside an AVAudioSourceNode.
///
/// MIDI arrives on CoreMIDI's thread and the main thread, while audio is
/// rendered on the real-time audio thread. Events go through a small queue
/// guarded by a lock that the audio thread only ever tries (never waits on),
/// and the render code does not allocate memory.
final class SamplePlayer {
    private enum Event {
        case noteOn(note: Int, velocity: Int)
        case noteOff(note: Int)
        case sustain(Bool)
        case pitchBend(semitones: Double)
        case settings(SamplePlayerSettings)
        case instrument
        case allNotesOff
    }

    private struct Voice {
        enum Stage { case idle, attack, hold, release }

        var stage: Stage = .idle
        var note = 0
        var zoneIndex = 0
        var position = 0.0
        /// Playback speed at no pitch bend, in source frames per output frame.
        var baseStep = 1.0
        var gain: Float = 1
        var level: Float = 0
        var keyDown = false
        var age = 0
    }

    let node: AVAudioSourceNode

    private let outputRate: Double
    private let maxVoices = 64
    private let queueCapacity = 1024
    private let lock: UnsafeMutablePointer<os_unfair_lock>
    private let queue: UnsafeMutablePointer<Event>
    private var queueCount = 0
    /// Set by the main thread, picked up by the audio thread through `.instrument`.
    private var pendingInstrument: SampleInstrument?
    /// Keeps the instrument the audio thread may still be using alive, so it is
    /// never freed on the audio thread.
    private var retainedInstruments: [SampleInstrument] = []

    // Owned by the audio thread.
    private let voices: UnsafeMutablePointer<Voice>
    private var instrument: SampleInstrument?
    private var settings = SamplePlayerSettings()
    private var sustainDown = false
    private var bendRatio = 1.0
    private var voiceCounter = 0

    init(sampleRate: Double) {
        outputRate = sampleRate
        lock = .allocate(capacity: 1)
        lock.initialize(to: os_unfair_lock())
        queue = .allocate(capacity: queueCapacity)
        voices = .allocate(capacity: maxVoices)
        voices.initialize(repeating: Voice(), count: maxVoices)

        let format = AVAudioFormat(standardFormatWithSampleRate: sampleRate, channels: 2)!
        weak var renderer: SamplePlayer?
        node = AVAudioSourceNode(format: format) { isSilence, _, frameCount, bufferList in
            renderer?.render(frameCount: Int(frameCount), bufferList: bufferList, isSilence: isSilence) ?? noErr
        }
        renderer = self
    }

    deinit {
        voices.deinitialize(count: maxVoices)
        voices.deallocate()
        queue.deinitialize(count: queueCount)
        queue.deallocate()
        lock.deinitialize(count: 1)
        lock.deallocate()
    }

    // MARK: - Control (any thread except the audio thread)

    func setInstrument(_ newInstrument: SampleInstrument?) {
        os_unfair_lock_lock(lock)
        pendingInstrument = newInstrument
        // Keep the current and the new one: the audio thread holds the current one until it swaps.
        retainedInstruments = [instrument, newInstrument].compactMap { $0 }
        os_unfair_lock_unlock(lock)
        send(.instrument)
    }

    func setSettings(_ settings: SamplePlayerSettings) { send(.settings(settings)) }
    func noteOn(_ note: UInt8, velocity: UInt8) { send(.noteOn(note: Int(note), velocity: Int(velocity))) }
    func noteOff(_ note: UInt8) { send(.noteOff(note: Int(note))) }
    func allNotesOff() { send(.allNotesOff) }

    func controlChange(_ controller: UInt8, value: UInt8) {
        switch controller {
        case 64: send(.sustain(value >= 64))
        case 120, 123: send(.allNotesOff)
        default: break
        }
    }

    /// 14-bit value, 8192 = center, range ±2 semitones.
    func pitchBend(_ value: UInt16) {
        send(.pitchBend(semitones: (Double(value) - 8192) / 8192 * 2))
    }

    private func send(_ event: Event) {
        os_unfair_lock_lock(lock)
        if queueCount < queueCapacity {
            (queue + queueCount).initialize(to: event)
            queueCount += 1
        }
        os_unfair_lock_unlock(lock)
    }

    // MARK: - Audio thread

    private func render(frameCount: Int, bufferList: UnsafeMutablePointer<AudioBufferList>,
                        isSilence: UnsafeMutablePointer<ObjCBool>) -> OSStatus {
        let buffers = UnsafeMutableAudioBufferListPointer(bufferList)
        guard buffers.count >= 2,
              let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
              let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else {
            return noErr
        }
        left.update(repeating: 0, count: frameCount)
        right.update(repeating: 0, count: frameCount)

        processEvents()

        guard let instrument else {
            isSilence.pointee = true
            return noErr
        }

        var anyVoice = false
        let attackStep = Float(1 / max(settings.attack * outputRate, 1))
        let releaseStep = Float(1 / max(settings.release * outputRate, 1))
        instrument.zones.withUnsafeBufferPointer { zones in
            for v in 0..<maxVoices where voices[v].stage != .idle {
                anyVoice = true
                renderVoice(&voices[v], zone: zones[voices[v].zoneIndex], frames: frameCount,
                            left: left, right: right, attackStep: attackStep, releaseStep: releaseStep)
            }
        }
        if !anyVoice { isSilence.pointee = true }
        return noErr
    }

    private func renderVoice(_ voice: inout Voice, zone: SampleZone, frames: Int,
                             left: UnsafeMutablePointer<Float>, right: UnsafeMutablePointer<Float>,
                             attackStep: Float, releaseStep: Float) {
        let step = voice.baseStep * bendRatio
        let frameCount = zone.frameCount
        let first = zone.samples
        let second = zone.channelCount > 1 ? zone.samples + frameCount : zone.samples
        let loop: Range<Int>? = settings.loop ? (zone.loop ?? 0..<frameCount) : nil
        let masterGain: Float = 1  // Same level change as the preset samplers' gain.

        for frame in 0..<frames {
            // Envelope.
            switch voice.stage {
            case .attack:
                voice.level += attackStep
                if voice.level >= 1 { voice.level = 1; voice.stage = .hold }
            case .release:
                voice.level -= releaseStep
                if voice.level <= 0 { voice.stage = .idle; return }
            case .hold, .idle:
                break
            }

            // Loop or stop at the end of the sample.
            if let loop, loop.count > 1, voice.position >= Double(loop.upperBound - 1) {
                voice.position -= Double(loop.count)
            }
            let index = Int(voice.position)
            guard index + 1 < frameCount else { voice.stage = .idle; return }

            // Linear interpolation between neighbouring frames.
            let fraction = Float(voice.position - Double(index))
            let l = first[index] + (first[index + 1] - first[index]) * fraction
            let r = second[index] + (second[index + 1] - second[index]) * fraction
            let gain = voice.gain * voice.level * masterGain
            left[frame] += l * gain
            right[frame] += r * gain
            voice.position += step
        }
    }

    private func processEvents() {
        guard os_unfair_lock_trylock(lock) else { return }  // Busy: handle them next cycle.
        for index in 0..<queueCount {
            handle((queue + index).move())
        }
        queueCount = 0
        os_unfair_lock_unlock(lock)
    }

    /// Called with the lock held.
    private func handle(_ event: Event) {
        switch event {
        case let .noteOn(note, velocity):
            startVoice(note: note, velocity: velocity)
        case let .noteOff(note):
            for v in 0..<maxVoices where voices[v].stage != .idle && voices[v].note == note && voices[v].keyDown {
                voices[v].keyDown = false
                if !sustainDown { voices[v].stage = .release }
            }
        case let .sustain(down):
            sustainDown = down
            if !down {
                for v in 0..<maxVoices where voices[v].stage != .idle && !voices[v].keyDown {
                    voices[v].stage = .release
                }
            }
        case let .pitchBend(semitones):
            bendRatio = pow(2, semitones / 12)
        case let .settings(newSettings):
            settings = newSettings
        case .instrument:
            instrument = pendingInstrument
            stopAllVoices()
        case .allNotesOff:
            sustainDown = false
            stopAllVoices()
        }
    }

    private func stopAllVoices() {
        for v in 0..<maxVoices { voices[v].stage = .idle }
    }

    private func startVoice(note: Int, velocity: Int) {
        guard let instrument,
              let zoneIndex = instrument.zones.firstIndex(where: { $0.contains(note: note, velocity: velocity) }) else {
            return
        }
        // Use a free voice, or steal the oldest one.
        var slot = 0
        var oldest = Int.max
        for v in 0..<maxVoices {
            if voices[v].stage == .idle { slot = v; break }
            if voices[v].age < oldest { oldest = voices[v].age; slot = v }
        }
        let zone = instrument.zones[zoneIndex]
        voiceCounter += 1
        voices[slot] = Voice(
            stage: .attack,
            note: note,
            zoneIndex: zoneIndex,
            position: 0,
            baseStep: pow(2, Double(note - zone.rootNote) / 12) * zone.sampleRate / outputRate,
            gain: Float(velocity) / 127,
            level: 0,
            keyDown: true,
            age: voiceCounter
        )
    }
}
