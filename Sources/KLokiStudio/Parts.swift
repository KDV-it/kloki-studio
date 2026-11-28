/// The keyboard parts of an arranger keyboard, mapped onto the synth layers:
/// - Upper 1–5 play above the split point (the whole keyboard when split is off);
/// - Lower 1–3 play below the split point, and only when split is on;
/// - Accent plays on hard hits (see `AccentSide` for which keys trigger it),
///   usually a fixed drum note such as a crash cymbal.
enum KeyboardPart: Int, CaseIterable, Identifiable, Codable {
    case upper1, upper2, upper3, upper4, upper5
    case lower1, lower2, lower3
    case accent

    var id: Int { rawValue }
    /// The synth layer that plays this part.
    var layer: Int { rawValue }

    static let uppers: [KeyboardPart] = [.upper1, .upper2, .upper3, .upper4, .upper5]
    static let lowers: [KeyboardPart] = [.lower1, .lower2, .lower3]

    var isUpper: Bool { Self.uppers.contains(self) }
    var isLower: Bool { Self.lowers.contains(self) }

    var title: String {
        switch self {
        case .upper1: return "Upper 1"
        case .upper2: return "Upper 2"
        case .upper3: return "Upper 3"
        case .upper4: return "Upper 4"
        case .upper5: return "Upper 5"
        case .lower1: return "Lower 1"
        case .lower2: return "Lower 2"
        case .lower3: return "Lower 3"
        case .accent: return "Accent"
        }
    }

    /// The keys this part covers for a given split setting, or nil when it is silent.
    func keys(splitEnabled: Bool, splitPoint: Int, accentSide: AccentSide = .any) -> ClosedRange<Int>? {
        let lowerKeys: ClosedRange<Int>? = splitEnabled && splitPoint > 0 ? 0...(splitPoint - 1) : nil
        let upperKeys = splitEnabled ? splitPoint...127 : 0...127
        if isUpper { return upperKeys }
        if isLower { return lowerKeys }
        switch accentSide {
        case .any: return 0...127
        case .upper: return upperKeys
        case .lower: return lowerKeys ?? 0...127  // Without split the left hand is the whole keyboard.
        }
    }

    /// The layer's own routing narrowed to the part's keys. A part outside
    /// its keys (e.g. a Lower part with split off) does not play.
    func routing(for layer: SoundLayer, splitEnabled: Bool, splitPoint: Int,
                 accentSide: AccentSide = .any) -> Synth.LayerRouting {
        var routing = layer.routing
        guard let partKeys = keys(splitEnabled: splitEnabled, splitPoint: splitPoint, accentSide: accentSide) else {
            routing.enabled = false
            return routing
        }
        let low = max(routing.keyRange.lowerBound, partKeys.lowerBound)
        let high = min(routing.keyRange.upperBound, partKeys.upperBound)
        if low > high {
            routing.enabled = false
        } else {
            routing.keyRange = low...high
        }
        return routing
    }
}

/// Which hand's hard hits fire the Accent part.
enum AccentSide: String, CaseIterable, Identifiable, Codable {
    case any, upper, lower

    var id: String { rawValue }

    var title: String {
        switch self {
        case .any: return "Any key"
        case .upper: return "Right hand"
        case .lower: return "Left hand"
        }
    }
}

/// Drum notes offered for the Accent part (General MIDI drum map).
enum AccentNote {
    static let choices: [(note: Int, name: String)] = [
        (49, "Crash Cymbal 1"),
        (57, "Crash Cymbal 2"),
        (55, "Splash Cymbal"),
        (52, "China Cymbal"),
        (51, "Ride Cymbal"),
        (53, "Ride Bell"),
        (36, "Bass Drum"),
        (38, "Snare"),
        (54, "Tambourine"),
    ]

    static func name(_ note: Int) -> String {
        choices.first { $0.note == note }?.name ?? "Note \(note)"
    }
}
