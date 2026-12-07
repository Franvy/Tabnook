import AppKit
import Sparkle
import SwiftUI

@main
struct TabnookApp: App {
    @State private var store = SiteStore()
    @AppStorage(AppAppearance.storageKey) private var appearanceRaw: String = AppAppearance.system.rawValue
    private let updaterController = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )

    private var preferredColorScheme: ColorScheme? {
        (AppAppearance(rawValue: appearanceRaw) ?? .system).preferredColorScheme
    }

    var body: some Scene {
        Window("Tabnook", id: "main") {
            ContentView()
                .environment(store)
                .preferredColorScheme(preferredColorScheme)
                .onAppear {
                    store.load()
                    store.loadFavorites()
                    store.startWatching()
                }
        }
        .windowStyle(.titleBar)
        .windowToolbarStyle(.unified(showsTitle: false))
        .windowResizability(.contentMinSize)
        .commands {
            CommandGroup(replacing: .newItem) { }

            CommandGroup(after: .appInfo) {
                CheckForUpdatesMenuItem(updater: updaterController.updater)
            }

            CommandMenu("Icons") {
                Button("Restart Safari to Apply Changes") {
                    store.restartSafari()
                }
                .keyboardShortcut("r", modifiers: .command)

                Button("Reset to Default Icons") {
                    confirmResetDefaults()
                }
                .keyboardShortcut("d", modifiers: [.command, .option])

                Button("Inspect Style Codes for Current List") {
                    store.showIconStyleDiagnostics()
                }
                .keyboardShortcut("i", modifiers: [.command, .shift])

                Divider()

                Button("Lock Icons Folder") {
                    store.setImagesLocked(true)
                }
                .keyboardShortcut("l", modifiers: [.command, .shift])

                Button("Unlock Icons Folder") {
                    store.setImagesLocked(false)
                }
                .keyboardShortcut("u", modifiers: [.command, .shift])

                Divider()

                Button("Reveal Backup Folder in Finder") {
                    store.revealBackupFolder()
                }
                .keyboardShortcut("b", modifiers: [.command, .shift])
            }
        }

        Settings {
            BackupSettingsView()
                .environment(store)
                .preferredColorScheme(preferredColorScheme)
        }
        .windowResizability(.contentSize)
    }

    @MainActor
    private func confirmResetDefaults() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = String(localized: "Reset to Default Icons?")
        alert.informativeText = String(
            localized: "This will clear Safari's Touch Icons Cache, delete all backed-up custom icons, and restart Safari."
        )
        alert.addButton(withTitle: String(localized: "Reset"))
        alert.addButton(withTitle: String(localized: "Cancel"))
        if alert.runModal() == .alertFirstButtonReturn {
            store.resetDefaults()
            store.restartSafari()
        }
    }
}
