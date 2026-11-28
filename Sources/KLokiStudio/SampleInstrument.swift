import AVFoundation
import Foundation

/// One audio file mapped to a range of keys and velocities.
struct SampleZone {
    let fileName: String
    let rootNote: Int
    var lowKey: Int
    var highKey: Int
    var lowVelocity: Int
    var highVelocity: Int
    let sampleRate: Double
    let frameCount: Int
    let channelCount: Int
    /// Loop points in frames, from the WAV "smpl" chunk, if the file has one.
    let loop: Range<Int>?
    /// Planar Float32 audio: channel 0 frames, then channel 1 frames.
    let samples: UnsafeMutablePointer<Float>

    func contains(note: Int, velocity: Int) -> Bool {
        (lowKey...highKey).contains(note) && (lowVelocity...highVelocity).contains(velocity)
    }
}

/// A multi-sample instrument built from a folder of audio files whose names
/// say which note they are, e.g. "C4.wav", "Piano_F#3_v100.wav" or "060.wav".
final class SampleInstrument {
    let name: String
    let folder: URL
    let zones: [SampleZone]
    /// Files that were skipped, with the reason.
    let skipped: [String]

    var velocityLayerCount: Int { Set(zones.map(\.lowVelocity)).count }

    static let audioExtensions: Set<String> = ["wav", "wave", "aif", "aiff", "caf", "flac", "mp3", "m4a"]

    private init(name: String, folder: URL, zones: [SampleZone], skipped: [String]) {
        self.name = name
        self.folder = folder
        self.zones = zones
        self.skipped = skipped
    }

    deinit {
        for zone in zones {
            zone.samples.deallocate()
        }
    }

    /// Reads every audio file in `folder` (not recursive) and maps them to keys.
    /// Slow for large folders: call it off the main thread.
    static func load(from folder: URL) throws -> SampleInstrument {
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            .filter { audioExtensions.contains($0.pathExtension.lowercased()) }
            .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        guard !files.isEmpty else { throw SampleInstrumentError.noAudioFiles }

        var zones: [SampleZone] = []
        var velocities: [Int] = []
        var skipped: [String] = []
        for file in files {
            let baseName = file.deletingPathExtension().lastPathComponent
            guard let mapping = SampleFileName.parse(baseName) else {
                skipped.append("\(file.lastPathComponent): no note in the file name")
                continue
            }
            do {
                zones.append(try readZone(file, rootNote: mapping.note))
                velocities.append(mapping.velocity ?? 127)
            } catch {
                skipped.append("\(file.lastPathComponent): \(error.localizedDescription)")
            }
        }
        guard !zones.isEmpty else {
            throw SampleInstrumentError.noUsableFiles(skipped.first ?? "")
        }
        let mapped = assignRanges(zones: zones, velocities: velocities)
        return SampleInstrument(name: folder.lastPathComponent, folder: folder, zones: mapped, skipped: skipped)
    }

    /// Spreads the samples over the keyboard: each velocity layer covers
    /// the velocities up to its own value, and each sample covers the keys
    /// halfway to its neighbours.
    private static func assignRanges(zones: [SampleZone], velocities: [Int]) -> [SampleZone] {
        let layers = Array(Set(velocities)).sorted()
        var result: [SampleZone] = []
        for (layerIndex, velocity) in layers.enumerated() {
            let lowVelocity = layerIndex == 0 ? 0 : layers[layerIndex - 1] + 1
            let highVelocity = layerIndex == layers.count - 1 ? 127 : velocity
            var layer: [SampleZone] = []
            for (index, zone) in zones.enumerated() where velocities[index] == velocity {
                // Two files for the same note and layer: keep the first one.
                if layer.contains(where: { $0.rootNote == zone.rootNote }) {
                    zone.samples.deallocate()
                    continue
                }
                layer.append(zone)
            }
            layer.sort { $0.rootNote < $1.rootNote }
            for index in layer.indices {
                layer[index].lowKey = index == 0 ? 0 : (layer[index - 1].rootNote + layer[index].rootNote) / 2 + 1
                layer[index].highKey = index == layer.count - 1 ? 127 : (layer[index].rootNote + layer[index + 1].rootNote) / 2
                layer[index].lowVelocity = lowVelocity
                layer[index].highVelocity = highVelocity
            }
            result.append(contentsOf: layer)
        }
        return result
    }

    private static func readZone(_ url: URL, rootNote: Int) throws -> SampleZone {
        let file = try AVAudioFile(forReading: url)
        let format = file.processingFormat
        let frameCount = Int(file.length)
        guard frameCount > 0,
              let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(frameCount)) else {
            throw SampleInstrumentError.emptyFile
        }
        try file.read(into: buffer)
        guard let channels = buffer.floatChannelData else { throw SampleInstrumentError.emptyFile }

        let frames = Int(buffer.frameLength)
        let channelCount = min(Int(format.channelCount), 2)
        let samples = UnsafeMutablePointer<Float>.allocate(capacity: frames * channelCount)
        for channel in 0..<channelCount {
            (samples + channel * frames).update(from: channels[channel], count: frames)
        }

        var loop: Range<Int>?
        if ["wav", "wave"].contains(url.pathExtension.lowercased()),
           let points = try? WAVLoopReader.loop(in: url),
           points.lowerBound < points.upperBound, points.upperBound <= frames {
            loop = points
        }

        return SampleZone(
            fileName: url.lastPathComponent, rootNote: rootNote,
            lowKey: rootNote, highKey: rootNote, lowVelocity: 0, highVelocity: 127,
            sampleRate: format.sampleRate, frameCount: frames, channelCount: channelCount,
            loop: loop, samples: samples
        )
    }
}

/// Reads the note (and optional velocity layer) from a sample's file name.
enum SampleFileName {
    private static let noteOffsets: [Character: Int] = ["C": 0, "D": 2, "E": 4, "F": 5, "G": 7, "A": 9, "B": 11]
    private static let dynamics: [String: Int] = ["ppp": 16, "pp": 32, "p": 48, "mp": 64, "mf": 80, "f": 96, "ff": 112, "fff": 127]

    /// Note names use middle C = C4 = 60. Velocity comes from a "v100" / "vel100"
    /// token or a dynamic marking such as "pp" or "mf" separated by "_", "-" or spaces.
    static func parse(_ name: String) -> (note: Int, velocity: Int?)? {
        var velocity: Int?
        var remaining: [String] = []
        let tokens = name.split(whereSeparator: { "_- .".contains($0) }).map(String.init)
        for token in tokens {
            let lower = token.lowercased()
            if let value = velocityValue(lower) {
                velocity = value
            } else if let value = dynamics[lower] {
                velocity = value
            } else {
                remaining.append(token)
            }
        }
        let rest = remaining.joined(separator: " ")
        if let note = noteName(in: rest) ?? midiNumber(in: rest) {
            return (note, velocity)
        }
        return nil
    }

    private static func velocityValue(_ token: String) -> Int? {
        for prefix in ["vel", "v"] where token.hasPrefix(prefix) {
            if let value = Int(token.dropFirst(prefix.count)), (1...127).contains(value) {
                return value
            }
        }
        return nil
    }

    /// Finds e.g. "C4", "F#3", "Bb2", "Cs5" or "A-1", not preceded by a letter.
    private static func noteName(in text: String) -> Int? {
        let pattern = #"(?<![A-Za-z])([A-Ga-g])(#|♯|b|♭|s)?(-?[0-9])(?![0-9])"#
        guard let regex = try? NSRegularExpression(pattern: pattern),
              let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)),
              let letterRange = Range(match.range(at: 1), in: text),
              let octaveRange = Range(match.range(at: 3), in: text),
              let octave = Int(text[octaveRange]),
              let base = noteOffsets[Character(text[letterRange].uppercased())] else {
            return nil
        }
        var offset = base
        if let accidentalRange = Range(match.range(at: 2), in: text) {
            offset += ["b", "♭"].contains(String(text[accidentalRange])) ? -1 : 1
        }
        let note = (octave + 1) * 12 + offset
        return (0...127).contains(note) ? note : nil
    }

    /// Finds a standalone MIDI note number such as "060" or "72".
    private static func midiNumber(in text: String) -> Int? {
        guard let regex = try? NSRegularExpression(pattern: #"(?<![0-9])([0-9]{1,3})(?![0-9])"#) else { return nil }
        for match in regex.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            if let range = Range(match.range(at: 1), in: text), let value = Int(text[range]), (0...127).contains(value) {
                return value
            }
        }
        return nil
    }
}

/// Reads the first sustain loop from a WAV file's "smpl" chunk.
enum WAVLoopReader {
    static func loop(in url: URL) throws -> Range<Int>? {
        let reader = try RIFFReader(url: url)
        let root = try reader.root()
        guard root.listType == "WAVE",
              let smpl = try reader.children(of: root).first(where: { $0.id == "smpl" }),
              smpl.body.count >= 36 + 24 else {
            return nil
        }
        let loopCount = reader.uint32(at: smpl.body.lowerBound + 28)
        guard loopCount > 0 else { return nil }
        // Each loop record: id, type, start, end, fraction, play count. End is inclusive.
        let record = smpl.body.lowerBound + 36
        let start = Int(reader.uint32(at: record + 8))
        let end = Int(reader.uint32(at: record + 12)) + 1
        return start..<end
    }
}

enum SampleInstrumentError: LocalizedError {
    case noAudioFiles
    case noUsableFiles(String)
    case emptyFile

    var errorDescription: String? {
        switch self {
        case .noAudioFiles:
            return "The folder has no audio files (WAV, AIFF, CAF, FLAC, MP3, M4A)."
        case let .noUsableFiles(example):
            return "No file could be used. Name each file after its note, e.g. C4.wav or Piano_F#3.wav. \(example)"
        case .emptyFile:
            return "The audio file is empty."
        }
    }
}
