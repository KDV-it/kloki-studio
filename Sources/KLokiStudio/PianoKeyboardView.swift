import SwiftUI

/// An on-screen piano that lights up active notes and can be played with the mouse.
struct PianoKeyboardView: View {
    var lowestNote = 36  // C2
    var highestNote = 96 // C7
    let activeNotes: Set<UInt8>
    /// When set, a marker shows where the split is and the Lower keys are tinted.
    var splitPoint: Int? = nil
    let onPress: (UInt8) -> Void
    let onRelease: (UInt8) -> Void

    // The `@State` attribute is a macro in newer SDKs whose plugin ships only with Xcode,
    // so the State storage is declared explicitly to build with the Command Line Tools.
    private let pointerNoteState = State<Int?>(initialValue: nil)
    private var pointerNote: Int? {
        get { pointerNoteState.wrappedValue }
        nonmutating set { pointerNoteState.wrappedValue = newValue }
    }

    var body: some View {
        GeometryReader { geometry in
            let layout = KeyboardLayout(lowestNote: lowestNote, highestNote: highestNote, size: geometry.size)
            ZStack(alignment: .topLeading) {
                ForEach(layout.whiteKeys) { key in keyView(key) }
                ForEach(layout.blackKeys) { key in keyView(key) }
                if let splitPoint, let x = layout.boundaryX(of: splitPoint) {
                    Rectangle()
                        .fill(Color.red)
                        .frame(width: 3, height: geometry.size.height)
                        .offset(x: x - 1.5)
                        .allowsHitTesting(false)
                    Text("SPLIT \(NoteName.name(for: UInt8(splitPoint)))")
                        .font(.system(size: 9, weight: .bold))
                        .foregroundColor(.white)
                        .padding(.horizontal, 4)
                        .background(Color.red)
                        .offset(x: x + 2, y: geometry.size.height - 16)
                        .allowsHitTesting(false)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height, alignment: .topLeading)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 0)
                    .onChanged { value in
                        let note = layout.note(at: value.location)
                        guard note != pointerNote else { return }
                        if let previous = pointerNote { onRelease(UInt8(previous)) }
                        if let note { onPress(UInt8(note)) }
                        pointerNote = note
                    }
                    .onEnded { _ in
                        if let previous = pointerNote { onRelease(UInt8(previous)) }
                        pointerNote = nil
                    }
            )
        }
    }

    private func keyView(_ key: KeyboardLayout.Key) -> some View {
        let isActive = activeNotes.contains(UInt8(key.note))
        let isLower = splitPoint.map { key.note < $0 } ?? false
        let restColor: Color = key.isBlack ? .black : (isLower ? Color(red: 0.82, green: 0.93, blue: 0.97) : .white)
        let fill: Color = isActive ? .accentColor : restColor
        return RoundedRectangle(cornerRadius: 3)
            .fill(fill)
            .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color.black.opacity(0.5), lineWidth: 1))
            .overlay(alignment: .bottom) {
                if key.note % 12 == 0 {
                    Text(NoteName.name(for: UInt8(key.note)))
                        .font(.system(size: 9))
                        .foregroundColor(isActive ? .white : .gray)
                        .padding(.bottom, 4)
                }
            }
            .frame(width: key.frame.width, height: key.frame.height)
            .offset(x: key.frame.minX, y: key.frame.minY)
    }
}

struct KeyboardLayout {
    struct Key: Identifiable {
        let note: Int
        let isBlack: Bool
        let frame: CGRect
        var id: Int { note }
    }

    let whiteKeys: [Key]
    let blackKeys: [Key]

    init(lowestNote: Int, highestNote: Int, size: CGSize) {
        let whiteCount = (lowestNote...highestNote).filter { !Self.isBlack($0) }.count
        let whiteWidth = size.width / CGFloat(max(whiteCount, 1))
        let blackWidth = whiteWidth * 0.6
        let blackHeight = size.height * 0.62

        var whites: [Key] = []
        var blacks: [Key] = []
        var whiteIndex = 0
        for note in lowestNote...highestNote {
            if Self.isBlack(note) {
                guard whiteIndex > 0 else { continue }
                let x = CGFloat(whiteIndex) * whiteWidth - blackWidth / 2
                blacks.append(Key(note: note, isBlack: true,
                                  frame: CGRect(x: x, y: 0, width: blackWidth, height: blackHeight)))
            } else {
                whites.append(Key(note: note, isBlack: false,
                                  frame: CGRect(x: CGFloat(whiteIndex) * whiteWidth, y: 0,
                                                width: whiteWidth, height: size.height)))
                whiteIndex += 1
            }
        }
        whiteKeys = whites
        blackKeys = blacks
    }

    static func isBlack(_ note: Int) -> Bool {
        [1, 3, 6, 8, 10].contains(note % 12)
    }

    /// The x position of the left edge of `note`, if it is on this keyboard.
    func boundaryX(of note: Int) -> CGFloat? {
        (whiteKeys + blackKeys).first { $0.note == note }?.frame.minX
    }

    /// Black keys sit on top, so check them first.
    func note(at point: CGPoint) -> Int? {
        if let key = blackKeys.first(where: { $0.frame.contains(point) }) { return key.note }
        return whiteKeys.first(where: { $0.frame.contains(point) })?.note
    }
}
