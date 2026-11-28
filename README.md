# KLoki Studio

Version 1.0.0. A macOS app from the KLoki brand, the first step toward a music production studio: it plays MIDI keyboards like an arranger keyboard.

What it does today:

- Lists every MIDI input (USB controllers, Bluetooth MIDI, IAC buses) and updates the list when a device is plugged in or removed.
- Listens to all inputs and shows each message in a live monitor (notes, velocity, CC, pitch bend, program change).
- Plays incoming notes through a built-in General MIDI instrument (Apple's sampler and the sound bank that ships with macOS). Sustain pedal, mod wheel and pitch bend are forwarded.
- Loads your own sounds (see below): SoundFont (.sf2) and DLS (.dls) banks with a preset picker, or a multi-sample instrument built from a folder of audio files.
- Shows an on-screen piano that lights up the keys you play, and can be played with the mouse.

## Requirements

- macOS 13 or later
- Swift toolchain from the Command Line Tools (no Xcode needed): `xcode-select --install`

## Run

```sh
swift run KLokiStudio
```

(`swift run` alone works too.) For a faster, optimized build:

```sh
swift run -c release KLokiStudio
```

Settings saved under the app's old name (MidiStudio) are copied over on the first launch, so sounds, parts and favorites are kept.

## Sounds

The **Sounds** page works like the sound selection of an arranger keyboard.

**Parts** — the dark panel at the top shows the parts that play together: **Upper 1–5**, **Lower 1–3** and **Accent**. Each tile shows the part's sound and category, a power button, its volume and its octave (−2 … +2). Click a tile to choose the part whose sound you want to change; its color shows on the sound grid. The sliders button on a tile sets the part's **velocity range** (e.g. only hard hits, 110–127) and **key range**.

**Accent** — plays one drum note (Crash Cymbal 1 by default, chosen in the tile) once when you hit keys at least as hard as its velocity threshold (110 by default). A hard chord fires it only once (hits within 60 ms count as one). "Any key / Right hand / Left hand" chooses which keys can fire it. Pick another drum kit in Drum Kits for it, or any other sound to play the keys you hit hard.

**Roll** — in a part's settings, Play mode "Roll" strikes the note again and again while the key is held (8–24 strikes per second, 14 by default), with small timing and velocity changes so it sounds played. With the sustain pedal down the roll goes on after the key is up. The mod wheel or aftertouch makes the roll louder (crescendo) and bringing it back makes it softer. "Timpani Roll" in the Percussion category is Timpani in Roll mode; Roll works on any sound, e.g. a cymbal or snare on a drum kit.

**Split** — with Split on, the Lower parts play the keys below the split point and the Upper parts play from it up. Change the split point with the arrows, or click "Set by Key" and play a key. The on-screen keyboard shows the split point and tints the Lower keys. With Split off, the Lower parts are silent and the Upper parts cover the whole keyboard.

**Choosing a sound** — click a category button (Piano, E.Piano, Mallet & Bell, Organ, Accordion, Guitar, Bass, Strings, Ensemble & Choir, Brass, Sax & Reed, Woodwind, Synth Lead, Synth Pad, Synth FX, Ethnic, Percussion, SFX, Drum Kits, User, Favorites), then click a sound in the grid: it plays on the selected part at once. The grid shows 24 sounds per page; use the arrows next to the page number for more. With macOS 14 or later, the arrow keys move through the grid and Return picks the sound.

- **Search** looks through every category (name, category and bank), e.g. "str", "orchestra hit", "brass".
- **Favorites**: click the star on a sound. Right-click a sound to assign it to any part.
- Categories come from the General MIDI program families for the built-in bank and for GM SoundFonts; for other banks they come from the preset names (unknown names go to User).

**Performances** — one-click setups of all parts from General MIDI programs. They use the open bank when it is a GM bank (so a better GM SoundFont gives a better result), otherwise the macOS bank. Their levels are trimmed so a normal 5-note chord peaks around −3 dBFS at the default Boost:

| Performance | Split | Parts |
| --- | --- | --- |
| Orchestra Tutti | off | Strings, Brass Section, Timpani (keys below middle C), Orchestra Hit (hard hits only), crash accent |
| Symphonic Tutti | C3 | Upper: String Ensemble 1, Slow Strings, Choir Aahs, French Horns, Brass Section. Lower: Contrabass, Cello, Timpani. Crash accent from velocity 110 |
| Symphonic Tutti (Roll) | C3 | Same as Symphonic Tutti, with Timpani Roll on Lower 3 |
| Orchestra & Choir | off | String Ensemble 1, Choir Aahs, French Horns (softer) |
| Symphonic Choir | C3 | Upper: Choir Aahs, Slow Strings, Voice Oohs. Lower: Contrabass |
| Strings + Choir | off | String Ensemble 1, Slow Strings, Choir Aahs, Contrabass an octave down |
| Brass Section | off | Brass Section, Trumpet, Trombone an octave down, French Horns |

"Upper 1 Only" turns the other parts off.

**Your own sounds** — in the **User** category: "Open SF2/DLS…" adds a SoundFont or DLS file next to the built-in sounds (sorted into the categories when it is a GM bank, its first preset goes to Upper 1), "Close Bank" removes it, and "Sample Folder for …" plays a folder of samples on the selected part. Recently used sample folders have a button there too.

**Loudness** — the header has the master volume and **Boost** (0 to +18 dB, default +6 dB). A peak limiter at the end of the audio chain keeps loud layered chords from distorting, so Boost can be turned up safely. Both are remembered.

The **MIDI** page lists the MIDI inputs and shows the MIDI monitor. Sustain pedal, pitch bend and other controllers go to every part, and a Program Change changes the sound of Upper 1. The app remembers the open bank, the parts, the split and the favorites.

**Samples** — a sample folder is a folder of audio files (WAV, AIFF, CAF, FLAC, MP3, M4A). Each file name must contain its note:

| File name | Meaning |
| --- | --- |
| `C4.wav`, `Piano_F#3.wav`, `Bb2.aif`, `Cs5.wav` | Note name, middle C = C4 = 60 |
| `060.wav` | MIDI note number |
| `Piano_C4_v64.wav`, `Piano_C4_v127.wav` | Velocity layers: each covers the velocities up to its value |
| `Piano_C4_pp.wav`, `Piano_C4_mf.wav`, `Piano_C4_ff.wav` | Velocity layers from dynamics (ppp … fff) |

Each sample covers the keys halfway to its neighbours and is pitched up or down to fill them. Attack and Release (in the User category, when a part plays samples) set the fade in and fade out. Loop keeps a held note sounding: it uses the loop points stored in the WAV file (`smpl` chunk) when there are any, otherwise it loops the whole sample. Pitch bend is ±2 semitones, and the sustain pedal works. Files without a note in their name are skipped and listed in red.

Sounds from other instruments' own formats (for example Korg `.SET`, `.PCG` or `.KMP`) cannot be opened directly: export or convert them to WAV or SF2 first.

## Develop in VS Code

Install the "Swift" extension (swiftlang.vscode-swift). It reads `Package.swift` and gives code completion, build tasks and debugging.

## Layout

| File | Role |
| --- | --- |
| `KLokiStudioApp.swift`, `AppInfo.swift` | App entry point, window, name and version |
| `MIDIManager.swift` | CoreMIDI client, device list, receiving and parsing |
| `MIDIMessage.swift` | MIDI message model and note names |
| `RollScheduler.swift` | Rolls: repeated strikes on a timer, with crescendo from mod wheel/aftertouch |
| `Synth.swift` | Audio engine: one layer per part (sound bank sampler or sample player) with key/velocity routing, fixed-note accents, output boost and limiter |
| `SoundBank.swift` | Reads the preset list of SoundFont and DLS files |
| `SampleInstrument.swift` | Builds a key/velocity map from a folder of audio files |
| `SamplePlayer.swift` | Polyphonic sample playback (pitch, envelope, loop, sustain, pitch bend) |
| `RIFF.swift` | Minimal RIFF reader used for SF2, DLS and WAV loop points |
| `Studio.swift` | Routes MIDI to the synth, holds the layer setup and UI state, combinations |
| `ContentView.swift`, `PianoKeyboardView.swift` | User interface: parts, split, category buttons, sound grid, MIDI page |
| `SoundLibrary.swift` | Sound categories, search and paging |
| `SoundBrowser.swift` | State of the sound selection screen and favorites |
| `Parts.swift` | Upper 1–5, Lower 1–3 and Accent parts, the split and the accent keys |
