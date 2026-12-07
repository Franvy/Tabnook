import SwiftUI
import AppKit

enum AppAppearance: String, CaseIterable, Identifiable {
    case system = "system"
    case light = "light"
    case dark = "dark"

    static let storageKey = "appAppearance"

    var id: String { rawValue }

    var displayName: LocalizedStringKey {
        switch self {
        case .system: return "System"
        case .light:  return "Light"
        case .dark:   return "Dark"
        }
    }

    var preferredColorScheme: ColorScheme? {
        switch self {
        case .system: return nil
        case .light:  return .light
        case .dark:   return .dark
        }
    }
}

enum AppLanguage: String, CaseIterable, Identifiable {
    case system = "system"
    case english = "en"
    case simplifiedChinese = "zh-Hans"
    case german = "de"

    static let appleLanguagesKey = "AppleLanguages"
    static let launched: AppLanguage = current()

    var id: String { rawValue }

    var displayName: LocalizedStringKey {
        switch self {
        case .system:            return "Follow System"
        case .english:           return "English"
        case .simplifiedChinese: return "简体中文"
        case .german:            return "Deutsch"
        }
    }

    static func current(
        in defaults: UserDefaults = .standard,
        domainName: String? = Bundle.main.bundleIdentifier
    ) -> AppLanguage {
        let languages: [String]?
        if let domainName {
            languages = defaults.persistentDomain(forName: domainName)?[appleLanguagesKey] as? [String]
        } else {
            languages = defaults.stringArray(forKey: appleLanguagesKey)
        }
        guard let first = languages?.first else {
            return .system
        }
        if first == "en" || first.hasPrefix("en-") {
            return .english
        }
        if first == "zh-Hans" || first.hasPrefix("zh-Hans") {
            return .simplifiedChinese
        }
        if first == "de" || first.hasPrefix("de-") {
            return .german
        }
        return .system
    }

    func apply(to defaults: UserDefaults = .standard) {
        switch self {
        case .system:
            defaults.removeObject(forKey: Self.appleLanguagesKey)
        case .english, .simplifiedChinese, .german:
            defaults.set([rawValue], forKey: Self.appleLanguagesKey)
        }
    }
}

struct BackupSettingsView: View {
    @Environment(SiteStore.self) private var store
    @State private var currentPath: String = ""
    @State private var selectedLanguage: AppLanguage = AppLanguage.current()
    @AppStorage(AppAppearance.storageKey) private var appearanceRaw: String = AppAppearance.system.rawValue
    @AppStorage(NewIconStylePreference.storageKey) private var newIconStyleRaw: Int = NewIconStylePreference.keepExistingValue

    private var appearanceBinding: Binding<AppAppearance> {
        Binding(
            get: { AppAppearance(rawValue: appearanceRaw) ?? .system },
            set: { appearanceRaw = $0.rawValue }
        )
    }

    var body: some View {
        Form {
            Section("Backup Folder") {
                VStack(alignment: .leading, spacing: 10) {
                    Text(currentPath.isEmpty ? "Loading…" : currentPath)
                        .font(.system(.callout, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .textSelection(.enabled)
                        .lineLimit(2)
                        .truncationMode(.middle)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    HStack(spacing: 8) {
                        Button("Choose Folder…") { chooseFolder() }
                        Button("Reveal in Finder") { store.revealBackupFolder() }
                        Spacer(minLength: 0)
                        Button("Reset to Default") { store.resetBackupRootToDefault() }
                    }
                }
                .padding(.vertical, 2)
            }

            Section("Appearance") {
                Picker("Theme", selection: appearanceBinding) {
                    ForEach(AppAppearance.allCases) { mode in
                        Text(mode.displayName).tag(mode)
                    }
                }
                .pickerStyle(.segmented)

                Picker("New Icon Style", selection: $newIconStyleRaw) {
                    Text("Keep Current").tag(NewIconStylePreference.keepExistingValue)
                    Divider()
                    ForEach(IconStyle.allCases) { style in
                        Text(style.localizedLabel).tag(style.rawValue)
                    }
                }
            }

            Section("Language") {
                Picker("Application Language", selection: $selectedLanguage) {
                    ForEach(AppLanguage.allCases) { language in
                        Text(language.displayName).tag(language)
                    }
                }
                .onChange(of: selectedLanguage) { _, newLanguage in
                    newLanguage.apply()
                }

                if selectedLanguage != AppLanguage.launched {
                    HStack {
                        Text("Restart required")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                        Spacer()
                        Button("Restart Now") {
                            relaunchApp()
                        }
                        .controlSize(.small)
                    }
                }
            }
        }
        .formStyle(.grouped)
        .scrollDisabled(true)
        .frame(width: 480)
        .fixedSize(horizontal: false, vertical: true)
        .task(id: store.transientInfo?.id) {
            await refreshPath()
        }
        .task {
            await refreshPath()
        }
    }

    private func refreshPath() async {
        let url = await store.currentBackupRootURL()
        currentPath = url.path
    }

    private func chooseFolder() {
        let panel = NSOpenPanel()
        panel.title = String(localized: "Choose Backup Folder")
        panel.prompt = String(localized: "Choose")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        if let iCloud = FileManager.default.url(forUbiquityContainerIdentifier: nil) {
            panel.directoryURL = iCloud
        }
        if panel.runModal() == .OK, let url = panel.url {
            store.setBackupRoot(url, migrateExisting: true)
        }
    }

    private func relaunchApp() {
        let appURL = Bundle.main.bundleURL
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: appURL, configuration: configuration) { _, error in
            guard error == nil else { return }
            DispatchQueue.main.async {
                NSApp.terminate(nil)
            }
        }
    }
}
