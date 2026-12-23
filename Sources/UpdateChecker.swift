import AppKit

/// Looks for a newer build in the GitHub Releases of the project (the build workflow publishes one per build).
enum UpdateChecker {
    private static let repo = "khaldoonw/CmdCCTranslate"

    static var currentBuild: Int {
        Int(Bundle.main.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    }

    /// `manual` = the user chose the menu item (always answers); otherwise silent unless an update exists.
    @MainActor
    static func check(manual: Bool) async {
        if !manual {
            guard Settings.autoUpdateCheck else { return }
            if Date().timeIntervalSince1970 - Settings.lastUpdateCheck < 20 * 3600 { return }
        }
        Settings.lastUpdateCheck = Date().timeIntervalSince1970

        var req = URLRequest(url: URL(string: "https://api.github.com/repos/\(repo)/releases/latest")!)
        req.timeoutInterval = 10
        req.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        req.setValue("CmdCCTranslate", forHTTPHeaderField: "User-Agent")

        guard let (data, resp) = try? await URLSession.shared.data(for: req),
              (resp as? HTTPURLResponse)?.statusCode == 200,
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tag = json["tag_name"] as? String,
              let page = json["html_url"] as? String else {
            if manual { info("Could not check for updates", "Check your internet connection and try again.") }
            return
        }
        let latest = Int(tag.filter { $0.isNumber }) ?? 0
        if latest > currentBuild {
            let a = NSAlert()
            a.messageText = "A new version is available (build \(latest))"
            a.informativeText = "You have build \(currentBuild). Download the zip from the page, unzip it, and replace the app in Applications."
            a.addButton(withTitle: "Open download page")
            a.addButton(withTitle: "Later")
            NSApp.activate(ignoringOtherApps: true)
            if a.runModal() == .alertFirstButtonReturn, let url = URL(string: page) {
                NSWorkspace.shared.open(url)
            }
        } else if manual {
            info("You are up to date", "This is build \(currentBuild), the newest one.")
        }
    }

    @MainActor
    private static func info(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        NSApp.activate(ignoringOtherApps: true)
        a.runModal()
    }
}
