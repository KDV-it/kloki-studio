import AppKit
import SwiftUI

@main
struct KLokiStudioApp: App {
    init() {
        Self.migrateSettings()
    }

    @NSApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var studio = Studio()
    @StateObject private var browser = SoundBrowser()

    var body: some Scene {
        WindowGroup(AppInfo.name) {
            ContentView()
                .environmentObject(studio)
                .environmentObject(studio.midi)
                .environmentObject(browser)
                .frame(minWidth: 1180, minHeight: 800)
                .preferredColorScheme(.dark)
        }
    }

    /// Settings were saved under the app's old name (MidiStudio): copy them
    /// over once so the sounds, parts and favorites are kept after the rename.
    private static func migrateSettings() {
        let defaults = UserDefaults.standard
        guard !defaults.bool(forKey: "migratedFromMidiStudio") else { return }
        defaults.set(true, forKey: "migratedFromMidiStudio")
        guard let old = defaults.persistentDomain(forName: "MidiStudio") else { return }
        for (key, value) in old where defaults.object(forKey: key) == nil {
            defaults.set(value, forKey: key)
        }
    }
}

/// Launched from `swift run`, the process is not a regular app yet,
/// so make it one so the window shows up in front and gets keyboard focus.
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.setActivationPolicy(.regular)
        NSApp.activate(ignoringOtherApps: true)
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        true
    }
}
