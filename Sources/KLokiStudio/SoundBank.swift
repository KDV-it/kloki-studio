import AudioToolbox
import Foundation

/// One playable instrument inside a SoundFont (.sf2) or DLS file.
struct SoundBankPreset: Identifiable, Hashable, Codable {
    let name: String
    let program: UInt8
    /// Bank number as the file stores it (SoundFont: 0–128, DLS: CC0 value).
    let fileBank: Int
    let isPercussion: Bool
    /// Bank select values the Apple sampler expects when loading this preset.
    let samplerBankMSB: UInt8
    let samplerBankLSB: UInt8

    var id: String { "\(samplerBankMSB)-\(samplerBankLSB)-\(program)" }

    /// Text for menus, e.g. "000:004  Electric Piano".
    var displayName: String {
        let bank = String(format: "%03d", fileBank)
        let number = String(format: "%03d", Int(program) + 1)
        return "\(isPercussion ? "Drums " : "")\(bank):\(number)  \(name)"
    }
}

/// A SoundFont 2 or DLS file and the list of presets it contains.
struct SoundBank: Equatable {
    enum Format: String {
        case soundFont = "SoundFont"
        case dls = "DLS"
    }

    let url: URL
    let name: String
    let format: Format
    let presets: [SoundBankPreset]

    /// The General MIDI bank that ships with macOS.
    static let systemURL = URL(
        fileURLWithPath: "/System/Library/Components/CoreAudio.component/Contents/Resources/gs_instruments.dls"
    )

    var isSystemBank: Bool { url.standardizedFileURL == Self.systemURL.standardizedFileURL }

    static func == (lhs: SoundBank, rhs: SoundBank) -> Bool { lhs.url == rhs.url }

    /// Reads the preset list of an .sf2 or .dls file.
    static func load(from url: URL) throws -> SoundBank {
        let reader = try RIFFReader(url: url)
        let root = try reader.root()
        let fallbackName = url.deletingPathExtension().lastPathComponent
        switch root.listType {
        case "sfbk":
            let (name, presets) = try parseSoundFont(reader, root: root)
            return SoundBank(url: url, name: name ?? fallbackName, format: .soundFont, presets: presets)
        case "DLS ":
            let (name, presets) = try parseDLS(reader, root: root)
            let bankName = url == systemURL ? "macOS General MIDI" : (name ?? fallbackName)
            return SoundBank(url: url, name: bankName, format: .dls, presets: presets)
        default:
            throw SoundBankError.unsupportedFormat
        }
    }

    /// The preset to use when a MIDI Program Change arrives: same bank as the
    /// current preset if possible, otherwise the first melodic match.
    func preset(forProgram program: UInt8, near current: SoundBankPreset?) -> SoundBankPreset? {
        if let current, let match = presets.first(where: {
            $0.program == program && $0.samplerBankMSB == current.samplerBankMSB && $0.samplerBankLSB == current.samplerBankLSB
        }) {
            return match
        }
        return presets.first { $0.program == program && !$0.isPercussion }
    }

    // MARK: - SoundFont 2

    /// Preset headers live in RIFF "sfbk" > LIST "pdta" > "phdr", 38 bytes each.
    private static func parseSoundFont(_ reader: RIFFReader, root: RIFFChunk) throws -> (String?, [SoundBankPreset]) {
        var bankName: String?
        var presets: [SoundBankPreset] = []
        for list in try reader.children(of: root) where list.id == "LIST" {
            if list.listType == "INFO" {
                if let inam = try reader.children(of: list).first(where: { $0.id == "INAM" }) {
                    bankName = reader.string(in: inam.body)
                }
            } else if list.listType == "pdta" {
                guard let phdr = try reader.children(of: list).first(where: { $0.id == "phdr" }) else { continue }
                let recordSize = 38
                let count = phdr.body.count / recordSize
                // The last record is the "EOP" terminator.
                for index in 0..<max(count - 1, 0) {
                    let start = phdr.body.lowerBound + index * recordSize
                    let name = reader.string(in: start..<(start + 20))
                    let program = Int(reader.uint16(at: start + 20))
                    let bank = Int(reader.uint16(at: start + 22))
                    guard program < 128 else { continue }
                    let isPercussion = bank == 128
                    presets.append(SoundBankPreset(
                        name: name.isEmpty ? "Preset \(program + 1)" : name,
                        program: UInt8(program),
                        fileBank: bank,
                        isPercussion: isPercussion,
                        samplerBankMSB: UInt8(isPercussion ? kAUSampler_DefaultPercussionBankMSB : kAUSampler_DefaultMelodicBankMSB),
                        samplerBankLSB: isPercussion ? 0 : UInt8(min(bank, 127))
                    ))
                }
            }
        }
        guard !presets.isEmpty else { throw SoundBankError.noPresets }
        return (bankName, sorted(presets))
    }

    // MARK: - DLS

    /// Instruments live in RIFF "DLS " > LIST "lins" > LIST "ins ", each with an
    /// "insh" header (regions, bank, program) and an optional LIST "INFO" > "INAM" name.
    private static func parseDLS(_ reader: RIFFReader, root: RIFFChunk) throws -> (String?, [SoundBankPreset]) {
        var bankName: String?
        var presets: [SoundBankPreset] = []
        for chunk in try reader.children(of: root) where chunk.id == "LIST" {
            if chunk.listType == "INFO" {
                if let inam = try reader.children(of: chunk).first(where: { $0.id == "INAM" }) {
                    bankName = reader.string(in: inam.body)
                }
            } else if chunk.listType == "lins" {
                for instrument in try reader.children(of: chunk) where instrument.listType == "ins " {
                    var name = ""
                    var header: (bank: UInt32, program: UInt32)?
                    for part in try reader.children(of: instrument) {
                        if part.id == "insh", part.body.count >= 12 {
                            header = (reader.uint32(at: part.body.lowerBound + 4), reader.uint32(at: part.body.lowerBound + 8))
                        } else if part.listType == "INFO",
                                  let inam = try reader.children(of: part).first(where: { $0.id == "INAM" }) {
                            name = reader.string(in: inam.body)
                        }
                    }
                    guard let header else { continue }
                    let program = Int(header.program & 0x7F)
                    let isPercussion = header.bank & 0x8000_0000 != 0
                    let bankMSB = Int((header.bank >> 8) & 0x7F)  // CC0
                    let bankLSB = Int(header.bank & 0x7F)         // CC32
                    let variation = bankMSB != 0 ? bankMSB : bankLSB
                    presets.append(SoundBankPreset(
                        name: name.isEmpty ? "Instrument \(program + 1)" : name,
                        program: UInt8(program),
                        fileBank: variation,
                        isPercussion: isPercussion,
                        samplerBankMSB: UInt8(isPercussion ? kAUSampler_DefaultPercussionBankMSB : kAUSampler_DefaultMelodicBankMSB),
                        samplerBankLSB: isPercussion ? 0 : UInt8(variation)
                    ))
                }
            }
        }
        // Keep one entry per sampler address (some banks repeat drum kits).
        var seen = Set<String>()
        presets = presets.filter { seen.insert($0.id).inserted }
        guard !presets.isEmpty else { throw SoundBankError.noPresets }
        return (bankName, sorted(presets))
    }

    /// Melodic presets first (by bank, then program), drum kits last.
    private static func sorted(_ presets: [SoundBankPreset]) -> [SoundBankPreset] {
        presets.sorted {
            if $0.isPercussion != $1.isPercussion { return !$0.isPercussion }
            if $0.fileBank != $1.fileBank { return $0.fileBank < $1.fileBank }
            return $0.program < $1.program
        }
    }
}

enum SoundBankError: LocalizedError {
    case unsupportedFormat
    case noPresets

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat: return "Only SoundFont (.sf2) and DLS (.dls) files are supported."
        case .noPresets: return "The file does not contain any instruments."
        }
    }
}
