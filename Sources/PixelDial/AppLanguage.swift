import AppKit

enum AppLanguage: String, CaseIterable {
    case chinese = "zh-Hans", english = "en", system
    static let key = "PixelDialLanguage"
    static let launchPreference = AppLanguage(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .chinese
    static let current = resolve(launchPreference, preferred: Locale.preferredLanguages)

    static func resolve(_ setting: Self, preferred: [String]) -> Self {
        guard setting == .system else { return setting }
        for tag in preferred {
            switch tag.split(separator: "-").first {
            case "zh": return .chinese
            case "en": return .english
            default: continue
            }
        }
        return .english
    }

    static let englishBundle: Bundle = {
        let url = Bundle.main.url(forResource: "en", withExtension: "lproj")
        if let url, let bundle = Bundle(url: url),
           FileManager.default.fileExists(atPath:url.appendingPathComponent("Localizable.strings").path) { return bundle }
        return Bundle(url: Bundle.module.url(forResource:"en",withExtension:"lproj")!)!
    }()

    static func text(_ key: String, language: Self, values: [Any] = []) -> String {
        let template = language == .english ? englishBundle.localizedString(forKey:key,value:key,table:nil) : key
        guard !values.isEmpty else { return template }
        return String(format:template, arguments: values.map { String(describing:$0) as NSString })
    }

    @MainActor static func relaunch() throws {
        // Wait for the old instance to undo provisional display settings before
        // the new instance restores the user's saved settings.
        let launcher = Process()
        launcher.executableURL = URL(fileURLWithPath: "/bin/sh")
        launcher.arguments = ["-c", #"while /bin/kill -0 "$1" 2>/dev/null; do /bin/sleep 0.1; done; exec /usr/bin/open "$2""#,
                              "PixelDial", String(ProcessInfo.processInfo.processIdentifier), Bundle.main.bundleURL.path]
        try launcher.run()
        NSApp.terminate(nil)
    }
}

func L(_ key: String, _ values: Any...) -> String {
    AppLanguage.text(key, language: AppLanguage.current, values:values)
}
