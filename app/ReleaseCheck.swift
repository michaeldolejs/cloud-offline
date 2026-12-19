import AppKit

/// Update notice for copies downloaded from GitHub Releases.
/// The release workflow writes the repository into Info.plist (key `GitHubRepo`). Such a copy
/// asks GitHub for the latest release at most once a day and, when it is newer, offers to download it.
/// Builds made on Michael's Macs have no key: they update through Dropbox instead.
enum ReleaseCheck {
    private static let lastKey = "ReleaseCheck.lastCheck"
    private static let skipKey = "ReleaseCheck.skippedVersion"

    static var repo: String? {
        (Bundle.main.object(forInfoDictionaryKey: "GitHubRepo") as? String).flatMap { $0.isEmpty ? nil : $0 }
    }

    static func start() {
        guard repo != nil else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 5) { check() }
        Timer.scheduledTimer(withTimeInterval: 6 * 3600, repeats: true) { _ in check() }
    }

    private static func check() {
        guard let repo, let url = URL(string: "https://api.github.com/repos/\(repo)/releases/latest") else { return }
        let defaults = UserDefaults.standard
        if let last = defaults.object(forKey: lastKey) as? Date, Date().timeIntervalSince(last) < 20 * 3600 { return }
        var request = URLRequest(url: url)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        URLSession.shared.dataTask(with: request) { data, response, _ in
            guard (response as? HTTPURLResponse)?.statusCode == 200, let data,
                  let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let tag = json["tag_name"] as? String,
                  let page = (json["html_url"] as? String).flatMap(URL.init(string:))
            else { return }
            DispatchQueue.main.async {
                defaults.set(Date(), forKey: lastKey)
                let latest = tag.trimmingCharacters(in: CharacterSet(charactersIn: "vV"))
                let current = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
                guard isNewer(latest, than: current), defaults.string(forKey: skipKey) != latest else { return }
                offer(latest, current: current, page: page)
            }
        }.resume()
    }

    private static func offer(_ latest: String, current: String, page: URL) {
        let name = Bundle.main.object(forInfoDictionaryKey: "CFBundleName") as? String ?? "The app"
        let alert = NSAlert()
        alert.messageText = "\(name) \(latest) is available"
        alert.informativeText = "You have version \(current). Download the new version, quit \(name) and replace the copy in Applications."
        alert.addButton(withTitle: "Download")
        alert.addButton(withTitle: "Later")
        alert.addButton(withTitle: "Skip This Version")
        NSApp.activate(ignoringOtherApps: true)
        switch alert.runModal() {
        case .alertFirstButtonReturn: NSWorkspace.shared.open(page)
        case .alertThirdButtonReturn: UserDefaults.standard.set(latest, forKey: skipKey)
        default: break
        }
    }

    /// Compares dotted versions numerically: 1.10 is newer than 1.9.
    static func isNewer(_ a: String, than b: String) -> Bool {
        let x = a.split(separator: ".").map { Int($0) ?? 0 }, y = b.split(separator: ".").map { Int($0) ?? 0 }
        for i in 0..<max(x.count, y.count) {
            let l = i < x.count ? x[i] : 0, r = i < y.count ? y[i] : 0
            if l != r { return l > r }
        }
        return false
    }
}
