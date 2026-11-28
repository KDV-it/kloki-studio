import Foundation

/// Sound categories for browsing, in the order the category buttons show them.
enum SoundCategory: String, CaseIterable, Identifiable, Codable {
    case piano, electricPiano, mallet, organ, accordion, guitar, bass, strings
    case ensemble, brass, reed, pipe, synthLead, synthPad, synthFX, ethnic
    case percussion, sfx, drums, user, favorites

    var id: String { rawValue }

    var title: String {
        switch self {
        case .piano: return "Piano"
        case .electricPiano: return "E.Piano"
        case .mallet: return "Mallet & Bell"
        case .organ: return "Organ"
        case .accordion: return "Accordion"
        case .guitar: return "Guitar"
        case .bass: return "Bass"
        case .strings: return "Strings"
        case .ensemble: return "Ensemble & Choir"
        case .brass: return "Brass"
        case .reed: return "Sax & Reed"
        case .pipe: return "Woodwind"
        case .synthLead: return "Synth Lead"
        case .synthPad: return "Synth Pad"
        case .synthFX: return "Synth FX"
        case .ethnic: return "Ethnic"
        case .percussion: return "Percussion"
        case .sfx: return "SFX"
        case .drums: return "Drum Kits"
        case .user: return "User"
        case .favorites: return "Favorites"
        }
    }

    /// SF Symbol shown on the category button.
    var symbol: String {
        switch self {
        case .piano: return "pianokeys"
        case .electricPiano: return "pianokeys.inverse"
        case .mallet: return "bell"
        case .organ: return "building.columns"
        case .accordion: return "rectangle.split.3x1"
        case .guitar: return "guitars"
        case .bass: return "waveform.path"
        case .strings: return "music.quarternote.3"
        case .ensemble: return "person.3"
        case .brass: return "megaphone"
        case .reed: return "music.note"
        case .pipe: return "wind"
        case .synthLead: return "waveform"
        case .synthPad: return "cloud"
        case .synthFX: return "sparkles"
        case .ethnic: return "globe.asia.australia"
        case .percussion: return "circle.grid.cross"
        case .sfx: return "speaker.wave.3"
        case .drums: return "square.grid.3x3"
        case .user: return "folder"
        case .favorites: return "star.fill"
        }
    }

    /// The category of a General MIDI program (0-based), by program family.
    static func forGMProgram(_ program: Int) -> SoundCategory {
        switch program {
        case 0...3, 6: return .piano          // Pianos, harpsichord
        case 4, 5, 7: return .electricPiano   // E.pianos, clavi
        case 8...15: return .mallet
        case 16...20: return .organ
        case 21...23: return .accordion
        case 24...31: return .guitar
        case 32...39: return .bass
        case 40...47: return .strings
        case 48...55: return .ensemble
        case 56...63: return .brass
        case 64...71: return .reed
        case 72...79: return .pipe
        case 80...87: return .synthLead
        case 88...95: return .synthPad
        case 96...103: return .synthFX
        case 104...111: return .ethnic
        case 112...119: return .percussion
        default: return .sfx
        }
    }

    /// Keywords used for presets of banks that are not laid out like General MIDI.
    /// Checked in order, so more specific words come first.
    private static let keywords: [(SoundCategory, [String])] = [
        (.electricPiano, ["e.piano", "epiano", "e piano", "electric piano", "rhodes", "wurli", "clav"]),
        (.piano, ["piano", "grand", "upright", "harpsi"]),
        (.organ, ["organ", "hammond", "b3"]),
        (.accordion, ["accordion", "harmonica", "bandoneon", "musette"]),
        (.mallet, ["vibra", "marimba", "xylo", "celesta", "glock", "bell", "music box", "kalimba"]),
        (.bass, ["bass"]),
        (.guitar, ["guitar", "gtr", "nylon", "steel gt", "steel-str", "jazz gt", "dist"]),
        (.ensemble, ["choir", "voice", "vox", "aah", "ooh", "ensemble", "orchestra", "tutti", "hit"]),
        (.strings, ["string", "violin", "viola", "cello", "harp", "pizz", "timpani"]),
        (.brass, ["brass", "trumpet", "trombone", "horn", "tuba", "cornet"]),
        (.reed, ["sax", "oboe", "clarinet", "bassoon", "reed"]),
        (.pipe, ["flute", "piccolo", "recorder", "whistle", "pan", "ocarina", "shakuhachi"]),
        (.synthPad, ["pad", "sweep", "warm", "atmos"]),
        (.synthLead, ["lead", "saw", "square", "synth"]),
        (.ethnic, ["sitar", "koto", "shamisen", "erhu", "dan ", "bagpipe", "shanai", "banjo", "zither"]),
        (.percussion, ["perc", "conga", "bongo", "tabla", "steel drum", "taiko"]),
        (.drums, ["drum", "kit"]),
    ]

    /// Category from a preset name, or nil if no keyword matches.
    static func fromName(_ name: String) -> SoundCategory? {
        let lower = name.lowercased()
        return keywords.first { _, words in words.contains { lower.contains($0) } }?.0
    }
}

/// One entry of the sound browser: a preset of a sound bank.
struct SoundItem: Identifiable, Hashable {
    let bankURL: URL
    let bankName: String
    let preset: SoundBankPreset
    let category: SoundCategory
    /// Set for sounds played in Roll mode, e.g. "Timpani Roll".
    var rollRate: Double? = nil
    var title: String? = nil

    /// Stable across launches, used for favorites.
    var id: String { "\(bankURL.path)|\(preset.id)\(rollRate == nil ? "" : "|roll")" }
    var name: String { title ?? preset.name }

    /// Small text under the name, e.g. "GM 000:049".
    var detail: String {
        if preset.isPercussion {
            return "\(bankName) Kit \(String(format: "%03d", Int(preset.program) + 1))"
        }
        let number = String(format: "%03d:%03d", preset.fileBank, Int(preset.program) + 1)
        return "\(bankName) \(number)\(rollRate == nil ? "" : " · Roll")"
    }
}

enum SoundLibrary {
    /// A bank counts as General MIDI compatible when bank 0 has most of the
    /// 128 melodic programs: then program numbers tell the category.
    static func isGMCompatible(_ bank: SoundBank) -> Bool {
        let programs = Set(bank.presets.filter { !$0.isPercussion && $0.fileBank == 0 }.map(\.program))
        return programs.count >= 96
    }

    /// The browser entries of a bank, each with its category.
    static func items(in bank: SoundBank, shortName: String) -> [SoundItem] {
        let isGM = isGMCompatible(bank)
        var items = bank.presets.map { preset -> SoundItem in
            let category: SoundCategory
            if preset.isPercussion {
                category = .drums
            } else if isGM {
                category = SoundCategory.forGMProgram(Int(preset.program))
            } else {
                category = SoundCategory.fromName(preset.name) ?? .user
            }
            return SoundItem(bankURL: bank.url, bankName: shortName, preset: preset, category: category)
        }
        // GM has no timpani roll: play Timpani (program 47) in Roll mode.
        if isGM, let timpani = bank.presets.first(where: { $0.program == 47 && $0.fileBank == 0 && !$0.isPercussion }) {
            items.append(SoundItem(bankURL: bank.url, bankName: shortName, preset: timpani, category: .percussion,
                                   rollRate: RollScheduler.defaultRate, title: "Timpani Roll"))
        }
        return items
    }

    /// The entries to show: a search across every category when `query` is
    /// not empty, otherwise the entries of `category`.
    static func filter(_ items: [SoundItem], category: SoundCategory, query: String,
                       favorites: Set<String>) -> [SoundItem] {
        let words = query.split(separator: " ").map(String.init)
        if !words.isEmpty {
            return items.filter { item in
                let text = "\(item.name) \(item.category.title) \(item.bankName)\(item.rollRate == nil ? "" : " roll")"
                return words.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
            }
        }
        switch category {
        case .favorites: return items.filter { favorites.contains($0.id) }
        default: return items.filter { $0.category == category }
        }
    }
}

/// Splits a list into pages for the sound grid.
struct Paging {
    static let columns = 6
    static let rows = 4
    static let pageSize = columns * rows

    static func pageCount(_ itemCount: Int) -> Int {
        max(1, (itemCount + pageSize - 1) / pageSize)
    }

    static func page<T>(_ items: [T], index: Int) -> ArraySlice<T> {
        let start = min(max(index, 0) * pageSize, items.count)
        return items[start..<min(start + pageSize, items.count)]
    }
}
