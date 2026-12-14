import AppKit

/// Keeps every Mac on the newest build. The finished app lives in Dropbox
/// (…/___CODING-PROJECTS/<project>/build), so a build made on one Mac arrives on the other.
/// At launch the installed copy compares build numbers (CFBundleVersion, a build timestamp);
/// when the shared build is newer, it runs the Nainstalovat.command next to it, which
/// reinstalls and reopens the app, and quits.
enum SelfUpdate {
    static func check(sharedBuild relativePath: String) {
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 2) {
            let me = Bundle.main.bundleURL
            guard me.pathExtension == "app", let dir = sharedFolder(relativePath),
                  // started straight from Dropbox: nothing to update
                  me.deletingLastPathComponent().resolvingSymlinksInPath().path != dir.resolvingSymlinksInPath().path
            else { return }
            let shared = dir.appendingPathComponent(me.lastPathComponent)
            let installer = dir.appendingPathComponent("Nainstalovat.command")
            guard FileManager.default.fileExists(atPath: installer.path),
                  let sharedBundle = Bundle(url: shared),
                  buildNumber(sharedBundle) > buildNumber(Bundle.main),
                  settled(sharedBundle)
            else { return }
            DispatchQueue.main.async {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/bin/zsh")
                // detached, so the installer outlives this process
                p.arguments = ["-c", "nohup /bin/zsh \(quoted(installer.path)) \(quoted(me.deletingPathExtension().lastPathComponent)) >/dev/null 2>&1 &"]
                try? p.run()
                p.waitUntilExit()
                NSApp.terminate(nil)
            }
        }
    }

    /// …/Dropbox/___CODING-PROJECTS/<relativePath>, wherever Dropbox lives on this Mac.
    private static func sharedFolder(_ relativePath: String) -> URL? {
        let fm = FileManager.default
        let home = fm.homeDirectoryForCurrentUser
        let cloud = home.appendingPathComponent("Library/CloudStorage")
        var roots = ((try? fm.contentsOfDirectory(atPath: cloud.path)) ?? [])
            .filter { $0.hasPrefix("Dropbox") }.sorted()
            .map { cloud.appendingPathComponent($0) }
        roots.append(home.appendingPathComponent("Dropbox"))
        return roots.map { $0.appendingPathComponent("___CODING-PROJECTS/" + relativePath) }
            .first { fm.fileExists(atPath: $0.path) }
    }

    private static func buildNumber(_ b: Bundle) -> Int64 {
        Int64(b.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "") ?? 0
    }

    /// Dropbox writes files one by one: only take a build that has been quiet for a minute.
    private static func settled(_ b: Bundle) -> Bool {
        guard let exe = b.executableURL,
              let date = (try? exe.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        else { return false }
        return Date().timeIntervalSince(date) > 60
    }

    private static func quoted(_ s: String) -> String { "'" + s.replacingOccurrences(of: "'", with: "'\\''") + "'" }
}
