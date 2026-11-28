import Foundation
import os

/// Plays rolls (tremolo): while a key is held on a layer in Roll mode, the
/// note is struck again and again, like a timpani or cymbal roll.
///
/// Strikes come from a timer on its own high-priority queue, not the main
/// thread, so rolls stay steady while the UI is busy. Timing varies by ±10%
/// and velocity by ±8, with a slight left/right stick alternation, so the
/// roll sounds played rather than mechanical.
///
/// Dynamics start from the key velocity. The mod wheel (CC1) and aftertouch
/// (channel or per-note) add a live crescendo: at 127 every strike is at
/// full velocity; going back down is a diminuendo to the key velocity.
final class RollScheduler {
    /// Plays one strike: layer index, note, velocity.
    typealias Strike = (_ layer: Int, _ note: UInt8, _ velocity: UInt8) -> Void

    static let defaultRate = 14.0
    static let rateRange = 8.0...24.0

    private struct RollingNote {
        /// The key that was played (for per-note aftertouch).
        let playedNote: UInt8
        let velocity: Int
        let rate: Double
        var keyDown = true
        var nextStrike: UInt64
        var rightStick = false
    }

    private struct State {
        /// Rolling notes per layer, keyed by the note that sounds.
        var notes: [[UInt8: RollingNote]]
        var sustainDown = false
        var modWheel = 0
        var channelPressure = 0
        var polyPressure: [UInt8: Int] = [:]
        var timerRunning = false
    }

    private let state: OSAllocatedUnfairLock<State>
    private let queue = DispatchQueue(label: "KLokiStudio.roll", qos: .userInteractive)
    private var timer: DispatchSourceTimer?
    private let strike: Strike

    init(layerCount: Int, strike: @escaping Strike) {
        self.strike = strike
        state = OSAllocatedUnfairLock(uncheckedState: State(notes: Array(repeating: [:], count: layerCount)))
    }

    deinit {
        timer?.cancel()
    }

    // MARK: - Input (any thread)

    /// The first strike is played by the caller; the roll continues from here.
    func start(layer: Int, note: UInt8, playedNote: UInt8, velocity: UInt8, rate: Double) {
        let rate = min(max(rate, Self.rateRange.lowerBound), Self.rateRange.upperBound)
        let first = Self.now() + Self.period(rate)
        let needsTimer = state.withLock { s -> Bool in
            s.notes[layer][note] = RollingNote(playedNote: playedNote, velocity: Int(velocity), rate: rate, nextStrike: first)
            defer { s.timerRunning = true }
            return !s.timerRunning
        }
        if needsTimer { queue.async { self.startTimer() } }
    }

    /// Key released: the roll stops, unless the sustain pedal is down.
    /// Returns true when the roll stopped now.
    @discardableResult
    func release(layer: Int, note: UInt8) -> Bool {
        state.withLock { s in
            guard s.notes[layer][note] != nil else { return false }
            if s.sustainDown {
                s.notes[layer][note]?.keyDown = false
                return false
            }
            s.notes[layer][note] = nil
            return true
        }
    }

    /// Sustain pedal: releasing it stops the rolls whose keys are up.
    func setSustain(_ down: Bool) {
        state.withLock { s in
            s.sustainDown = down
            guard !down else { return }
            for layer in s.notes.indices {
                s.notes[layer] = s.notes[layer].filter { $0.value.keyDown }
            }
        }
    }

    func setModWheel(_ value: UInt8) {
        state.withLock { $0.modWheel = Int(value) }
    }

    func setChannelPressure(_ value: UInt8) {
        state.withLock { $0.channelPressure = Int(value) }
    }

    func setPolyPressure(note: UInt8, value: UInt8) {
        state.withLock { $0.polyPressure[note] = Int(value) }
    }

    func stop(layer: Int) {
        state.withLock { $0.notes[layer].removeAll() }
    }

    func stopAll() {
        state.withLock { s in
            for layer in s.notes.indices { s.notes[layer].removeAll() }
        }
    }

    var isRolling: Bool {
        state.withLock { s in s.notes.contains { !$0.isEmpty } }
    }

    // MARK: - Timer (roll queue)

    private func startTimer() {
        guard timer == nil else { return }
        let source = DispatchSource.makeTimerSource(flags: .strict, queue: queue)
        source.schedule(deadline: .now(), repeating: .milliseconds(2), leeway: .microseconds(500))
        source.setEventHandler { [weak self] in self?.tick() }
        timer = source
        source.resume()
    }

    private func tick() {
        let now = Self.now()
        let (strikes, idle) = state.withLock { s -> ([(Int, UInt8, UInt8)], Bool) in
            var strikes: [(Int, UInt8, UInt8)] = []
            let control = max(s.modWheel, s.channelPressure)
            for layer in s.notes.indices {
                for (note, rolling) in s.notes[layer] where rolling.nextStrike <= now {
                    let pressure = max(control, s.polyPressure[rolling.playedNote] ?? 0)
                    // Crescendo: from the key velocity up to 127 as the control rises.
                    let base = Double(rolling.velocity) + Double(pressure) / 127 * Double(127 - rolling.velocity)
                    let stick = rolling.rightStick ? -3.0 : 3.0
                    let velocity = Int((base + stick + Double.random(in: -8...8)).rounded())
                    strikes.append((layer, note, UInt8(min(max(velocity, 1), 127))))
                    var next = rolling
                    next.rightStick.toggle()
                    next.nextStrike = now + Self.period(rolling.rate)
                    s.notes[layer][note] = next
                }
            }
            if s.notes.allSatisfy({ $0.isEmpty }) {
                s.timerRunning = false
                return (strikes, true)
            }
            return (strikes, false)
        }
        for (layer, note, velocity) in strikes {
            strike(layer, note, velocity)
        }
        if idle {
            timer?.cancel()
            timer = nil
        }
    }

    /// Time to the next strike: one period at `rate`, ±10%.
    private static func period(_ rate: Double) -> UInt64 {
        UInt64(1_000_000_000 / rate * Double.random(in: 0.9...1.1))
    }

    private static func now() -> UInt64 {
        DispatchTime.now().uptimeNanoseconds
    }
}
