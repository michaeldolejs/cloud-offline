// Cloud Offline — ukáže, co máš z Dropboxu a Google Drive stažené v Macu.
// Offline/online pozná podle příznaku SF_DATALESS (online-only soubor = dataless).
import SwiftUI
import AppKit
import UniformTypeIdentifiers

let DATALESS: UInt32 = 0x40000000
let cloudRoot = (NSHomeDirectory() as NSString).appendingPathComponent("Library/CloudStorage")

// MARK: - Model

struct Agg: Hashable {
    var local: Int64 = 0, total: Int64 = 0, localFiles = 0, files = 0
    mutating func add(_ o: Agg, sign: Int = 1) {
        local += Int64(sign) * o.local; total += Int64(sign) * o.total
        localFiles += sign * o.localFiles; files += sign * o.files
    }
}

struct Provider: Identifiable, Hashable {
    let path: String, label: String, icon: String
    var id: String { path }
}

struct Item: Identifiable, Hashable {
    let path: String, name: String, isDir: Bool, dataless: Bool, known: Bool
    var agg: Agg
    var id: String { path }
    var local: Int64 { agg.local }
    var total: Int64 { agg.total }
}

func listProviders() -> [Provider] {
    let names = (try? FileManager.default.contentsOfDirectory(atPath: cloudRoot)) ?? []
    return names.sorted().compactMap { n in
        if n.hasPrefix(".") { return nil }
        let p = (cloudRoot as NSString).appendingPathComponent(n)
        var isDir: ObjCBool = false
        guard FileManager.default.fileExists(atPath: p, isDirectory: &isDir), isDir.boolValue else { return nil }
        if n.hasPrefix("Dropbox") { return Provider(path: p, label: n, icon: "shippingbox") }
        if n.hasPrefix("GoogleDrive-") { return Provider(path: p, label: "Drive · " + n.dropFirst(12), icon: "externaldrive") }
        if n.hasPrefix("OneDrive") { return Provider(path: p, label: n, icon: "cloud") }
        return Provider(path: p, label: n, icon: "folder")
    }
}

func entryName(_ ent: UnsafeMutablePointer<dirent>) -> String {
    var t = ent.pointee.d_name
    let len = Int(ent.pointee.d_namlen)
    return withUnsafeBytes(of: &t) { String(decoding: $0.prefix(len), as: UTF8.self) }
}

/// Projde strom a spočítá agregace po složkách. Online-only složky nerozbaluje.
func walk(_ root: String, dirs: inout [String: Agg], top: inout [(Int64, String)], tick: (Int) -> Void) {
    var order: [String] = []
    var stack = [root]
    while let d = stack.popLast() {
        order.append(d)
        var agg = Agg()
        guard let dp = opendir(d) else { dirs[d] = agg; continue }
        let fd = dirfd(dp)
        var n = 0
        while let ent = readdir(dp) {
            let name = entryName(ent)
            if name == "." || name == ".." { continue }
            n += 1
            var st = stat()
            if fstatat(fd, name, &st, AT_SYMLINK_NOFOLLOW) != 0 { continue }
            let dataless = st.st_flags & DATALESS != 0
            if (st.st_mode & S_IFMT) == S_IFDIR {
                if !dataless { stack.append(d + "/" + name) }
                continue
            }
            agg.total += st.st_size; agg.files += 1
            if !dataless {
                let lb = Int64(st.st_blocks) * 512
                agg.local += lb; agg.localFiles += 1
                if lb >= 20_000_000 { top.append((lb, d + "/" + name)) }
            }
        }
        closedir(dp)
        dirs[d] = agg
        tick(n)
    }
    for d in order.reversed() where d != root {
        let parent = (d as NSString).deletingLastPathComponent
        if let c = dirs[d] { dirs[parent]?.add(c) }
    }
}

func statItem(_ path: String) -> (dataless: Bool, local: Int64, size: Int64, isDir: Bool)? {
    var st = stat()
    guard lstat(path, &st) == 0 else { return nil }
    let dl = st.st_flags & DATALESS != 0
    return (dl, dl ? 0 : Int64(st.st_blocks) * 512, st.st_size, (st.st_mode & S_IFMT) == S_IFDIR)
}

// MARK: - Store

@MainActor
final class Store: ObservableObject {
    @Published var providers: [Provider] = listProviders()
    @Published var dirs: [String: Agg] = [:]
    @Published var top: [(Int64, String)] = []
    @Published var scanning = false
    let counter = ScanCounter()
    @Published var lastScan: (date: Date, seconds: Double)?
    @Published var version = 0
    @Published var message: String?
    /// Úložiště, kam macOS appku nepustil (cesta → popis chyby).
    @Published var accessErrors: [String: String] = [:]

    func scan() {
        guard !scanning else { return }
        scanning = true; counter.value = 0
        providers = listProviders()
        let roots = providers.map(\.path)
        let start = Date()
        let activity = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .idleSystemSleepDisabled], reason: "Scanning cloud folders")
        Task.detached(priority: .userInitiated) {
            defer { ProcessInfo.processInfo.endActivity(activity) }
            var dirs: [String: Agg] = [:], top: [(Int64, String)] = []
            var pending = 0
            var errors: [String: String] = [:]
            let simulateDeny = ProcessInfo.processInfo.environment["CLOUDOFFLINE_SIMULATE_DENY"] != nil // jen pro test návodu
            for r in roots {
                if simulateDeny { errors[r] = "Operation not permitted (simulated)"; continue }
                guard let dp = opendir(r) else {
                    let e = errno
                    errors[r] = "\(String(cString: strerror(e))) (errno \(e))"
                    continue
                }
                closedir(dp)
                walk(r, dirs: &dirs, top: &top) { n in
                    pending += n
                    if pending > 5000 {
                        let p = pending; pending = 0
                        Task { @MainActor in self.counter.value += p }
                    }
                }
            }
            top.sort { $0.0 > $1.0 }
            let finalDirs = dirs, finalTop = Array(top.prefix(500)), finalErrors = errors
            await MainActor.run {
                self.dirs = finalDirs; self.top = finalTop
                self.accessErrors = finalErrors
                self.scanning = false
                self.lastScan = (Date(), Date().timeIntervalSince(start))
                self.version += 1
            }
        }
    }

    func items(in dir: String) -> [Item] {
        guard let dp = opendir(dir) else { return [] }
        defer { closedir(dp) }
        var out: [Item] = []
        while let ent = readdir(dp) {
            let name = entryName(ent)
            if name.hasPrefix(".") || name == "Icon\r" { continue }
            let p = dir + "/" + name
            guard let s = statItem(p) else { continue }
            if s.isDir {
                let a = dirs[p]
                out.append(Item(path: p, name: name, isDir: true, dataless: s.dataless, known: a != nil, agg: a ?? Agg()))
            } else {
                out.append(Item(path: p, name: name, isDir: false, dataless: s.dataless, known: true,
                                agg: Agg(local: s.local, total: s.size, localFiles: s.dataless ? 0 : 1, files: 1)))
            }
        }
        return out
    }

    /// Přepočítá jednu položku a rozdíl propíše do nadřazených složek.
    func refresh(_ path: String) async {
        guard let s = statItem(path) else { return }
        let old: Agg, new: Agg
        var sub: [String: Agg] = [:]
        if s.isDir {
            old = dirs[path] ?? Agg()
            sub = await Task.detached { var d: [String: Agg] = [:]; var t: [(Int64, String)] = []; walk(path, dirs: &d, top: &t) { _ in }; return d }.value
            new = sub[path] ?? Agg()
        } else {
            // u souboru: starý stav = to, co máme v rodiči nezapočítané nelze zjistit → spočítej rodiče znovu
            await refresh((path as NSString).deletingLastPathComponent)
            return
        }
        var delta = new; delta.add(old, sign: -1)
        for (k, v) in sub { dirs[k] = v }
        var p = (path as NSString).deletingLastPathComponent
        while dirs[p] != nil { dirs[p]!.add(delta); p = (p as NSString).deletingLastPathComponent }
        top.removeAll { statItem($0.1)?.dataless ?? true }
        version += 1
    }

    func evict(_ paths: [String]) {
        var errs: [String] = []
        for p in paths {
            do { try FileManager.default.evictUbiquitousItem(at: URL(fileURLWithPath: p)) }
            catch { errs.append((p as NSString).lastPathComponent + ": " + error.localizedDescription) }
        }
        message = errs.isEmpty ? (paths.count == 1 ? L("“\((paths[0] as NSString).lastPathComponent)” is now online-only", "„\((paths[0] as NSString).lastPathComponent)“ je teď jen online") : L("\(paths.count) items are now online-only", "\(paths.count) položek je teď jen online")) : errs.joined(separator: "\n")
        Task {
            try? await Task.sleep(for: .milliseconds(600))
            for p in Set(paths.map { (($0 as NSString).deletingLastPathComponent) }).union(paths.filter { statItem($0)?.isDir == true }) {
                await refresh(p)
            }
        }
    }

    func download(_ paths: [String]) {
        var errs: [String] = []
        for p in paths {
            do { try FileManager.default.startDownloadingUbiquitousItem(at: URL(fileURLWithPath: p)) }
            catch { errs.append((p as NSString).lastPathComponent + ": " + error.localizedDescription) }
        }
        message = errs.isEmpty ? L("Downloading – refresh with ⌘R", "Stahuji – stav obnovíš přes ⌘R") : errs.joined(separator: "\n")
    }

    func reveal(_ paths: [String]) {
        NSWorkspace.shared.activateFileViewerSelecting(paths.map { URL(fileURLWithPath: $0) })
    }
}

// Počítadlo skenu zvlášť, ať jeho změny nepřekreslují tabulky.
@MainActor final class ScanCounter: ObservableObject { @Published var value = 0 }
struct CounterText: View {
    @ObservedObject var counter: ScanCounter
    var body: some View { Text(L("Scanning… ", "Skenuji… ") + num(counter.value)).font(.caption) }
}

// Ikony podle typu souboru (nesahá na cloudové soubory, cache podle přípony).
@MainActor var iconCache: [String: NSImage] = [:]
@MainActor func fileIcon(_ path: String, isDir: Bool) -> NSImage {
    let ext = isDir ? "/dir" : (path as NSString).pathExtension.lowercased()
    if let i = iconCache[ext] { return i }
    let t: UTType = isDir ? .folder : (UTType(filenameExtension: ext) ?? .data)
    let i = NSWorkspace.shared.icon(for: t)
    iconCache[ext] = i
    return i
}

// MARK: - Jazyk: řídí se jazykem systému (první preferovaný jazyk), výchozí angličtina.
let systemIsCzech = Locale.preferredLanguages.first?.hasPrefix("cs") ?? false
func L(_ en: String, _ cs: String) -> String { systemIsCzech ? cs : en }

// MARK: - Formátování

func fmt(_ b: Int64) -> String {
    b == 0 ? "—" : ByteCountFormatter.string(fromByteCount: b, countStyle: .file)
}
func num(_ n: Int) -> String { n.formatted(.number) }

struct Meter: View {
    let value: Double
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(.quaternary)
                Capsule().fill(.green).frame(width: max(value > 0 ? 3 : 0, g.size.width * min(1, value)))
            }
        }.frame(height: 6)
    }
}

// MARK: - Views

enum SideItem: Hashable { case provider(String), top }

@main
struct CloudOfflineApp: App {
    @StateObject private var store = Store()
    init() { SelfUpdate.check(sharedBuild: "Cloud-Offline/app/build") }
    var body: some Scene {
        WindowGroup("Cloud Offline") {
            ContentView().environmentObject(store).frame(minWidth: 860, minHeight: 500)
        }
        .commands {
            CommandGroup(after: .toolbar) {
                Button(L("Rescan All", "Přeskenovat vše")) { store.scan() }.keyboardShortcut("r", modifiers: [.command, .shift])
            }
        }
    }
}

struct ContentView: View {
    @EnvironmentObject var store: Store
    @State private var section: SideItem?

    var body: some View {
        NavigationSplitView {
            List(selection: $section) {
                SwiftUI.Section(L("Storage", "Úložiště")) {
                    ForEach(store.providers) { p in
                        let a = store.dirs[p.path]
                        VStack(alignment: .leading, spacing: 2) {
                            Label(p.label, systemImage: p.icon).lineLimit(1)
                            if store.accessErrors[p.path] != nil {
                                Label(L("No access", "Bez přístupu"), systemImage: "lock.fill")
                                    .font(.callout.weight(.semibold)).foregroundStyle(.orange)
                            } else {
                                Text(a.map { fmt($0.local) } ?? "…")
                                    .font(.title3.weight(.semibold)).foregroundStyle(.green)
                            }
                            if let a, store.accessErrors[p.path] == nil { Text(L("\(num(a.localFiles)) of \(num(a.files)) files", "\(num(a.localFiles)) z \(num(a.files)) souborů")).font(.caption).foregroundStyle(.secondary) }
                        }
                        .padding(.vertical, 3)
                        .tag(SideItem.provider(p.path))
                    }
                }
                SwiftUI.Section(L("Overview", "Přehled")) {
                    Label(L("Largest Offline Files", "Největší offline soubory"), systemImage: "arrow.down.circle").tag(SideItem.top)
                }
                SwiftUI.Section(L("Disk", "Disk")) { DiskChart() }
            }
            .safeAreaInset(edge: .bottom) {
                HStack {
                    if store.scanning {
                        ProgressView().controlSize(.small)
                        CounterText(counter: store.counter)
                    } else if let l = store.lastScan {
                        Text(L("Scanned in \(Int(l.seconds)) s · ", "Sken za \(Int(l.seconds)) s · ") + l.date.formatted(date: .omitted, time: .shortened)).font(.caption)
                    }
                    Spacer()
                    Button { store.scan() } label: { Image(systemName: "arrow.clockwise") }
                        .buttonStyle(.borderless).disabled(store.scanning).help(L("Rescan all (⇧⌘R)", "Přeskenovat vše (⇧⌘R)"))
                }
                .foregroundStyle(.secondary).padding(10)
            }
            .navigationSplitViewColumnWidth(min: 220, ideal: 260)
        } detail: {
            switch section {
            case .provider(let root):
                if let err = store.accessErrors[root] {
                    AccessHelp(root: root, error: err)
                } else {
                    FolderView(root: root).id(root)
                }
            case .top: TopView()
            case nil: Text(L("Select a storage", "Vyber úložiště")).foregroundStyle(.secondary)
            }
        }
        .onAppear {
            if section == nil, let f = store.providers.first { section = .provider(f.path) }
            if store.lastScan == nil { store.scan() }
        }
        .overlay(alignment: .bottom) {
            if let m = store.message {
                Text(m).font(.callout).padding(.horizontal, 14).padding(.vertical, 8)
                    .background(.regularMaterial, in: Capsule()).padding(16)
                    .task(id: m) { try? await Task.sleep(for: .seconds(3)); if store.message == m { store.message = nil } }
            }
        }
    }
}

/// Návod, když macOS appce nepovolil číst úložiště (typicky chybí Plný přístup k disku).
struct AccessHelp: View {
    @EnvironmentObject var store: Store
    let root: String
    let error: String

    var body: some View {
        let name = store.providers.first { $0.path == root }?.label ?? (root as NSString).lastPathComponent
        VStack(spacing: 14) {
            Image(systemName: "lock.trianglebadge.exclamationmark").font(.system(size: 44)).foregroundStyle(.orange)
            Text(L("Cloud Offline can’t read \(name)", "Cloud Offline nemůže číst \(name)")).font(.title2.weight(.semibold))
            Text(L("macOS blocked access to this folder. Allow it in System Settings → Privacy & Security → Full Disk Access: turn on Cloud Offline (add it with + if it’s missing), then quit and reopen the app.",
                   "macOS appce zablokoval přístup k této složce. Povol ho v Nastavení systému → Soukromí a zabezpečení → Plný přístup k disku: zapni Cloud Offline (když tam chybí, přidej ho přes +). Pak appku ukonči a znovu otevři."))
                .multilineTextAlignment(.center).frame(maxWidth: 480).foregroundStyle(.secondary)
            Text(error).font(.caption.monospaced()).foregroundStyle(.tertiary)
            HStack {
                Button(L("Open Privacy Settings", "Otevřít nastavení soukromí")) {
                    NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.settings.PrivacySecurity.extension?Privacy_AllFiles")!)
                }.buttonStyle(.borderedProminent)
                Button(L("Show App in Finder", "Ukázat appku ve Finderu")) {
                    NSWorkspace.shared.activateFileViewerSelecting([Bundle.main.bundleURL])
                }
                Button(L("Quit & Reopen", "Ukončit a znovu otevřít")) { relaunch() }
                Button(L("Try Again", "Zkusit znovu")) { store.scan() }
            }
            Text(L("Still nothing? “Ask Again” resets this app’s privacy decisions so macOS asks once more.",
                   "Pořád nic? „Zeptat se znovu“ smaže rozhodnutí o soukromí pro tuhle appku a macOS se zeptá znovu."))
                .font(.caption).foregroundStyle(.secondary).padding(.top, 8)
            Button(L("Ask Again", "Zeptat se znovu")) {
                let p = Process()
                p.executableURL = URL(fileURLWithPath: "/usr/bin/tccutil")
                p.arguments = ["reset", "All", Bundle.main.bundleIdentifier ?? "local.michael.cloudoffline"]
                try? p.run(); p.waitUntilExit()
                relaunch()
            }.controlSize(.small)
        }
        .padding(40).frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    func relaunch() {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/bin/zsh")
        p.arguments = ["-c", "nohup /bin/zsh -c 'sleep 1; open \"$0\"' \"\(Bundle.main.bundlePath)\" >/dev/null 2>&1 &"]
        try? p.run(); p.waitUntilExit()
        NSApp.terminate(nil)
    }
}

struct FolderView: View {
    @EnvironmentObject var store: Store
    let root: String
    @State private var path: String = ""
    @State private var items: [Item] = []
    @State private var selection = Set<String>()
    @State private var onlyOffline = true
    @State private var sort = [KeyPathComparator(\Item.local, order: .reverse)]

    var shown: [Item] {
        (onlyOffline ? items.filter { $0.local > 0 } : items).sorted(using: sort)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                Button { path = (path as NSString).deletingLastPathComponent } label: { Image(systemName: "chevron.left") }
                    .disabled(path == root).buttonStyle(.borderless).keyboardShortcut("[", modifiers: .command)
                breadcrumbs
                Spacer()
                Toggle(L("Offline only", "Jen offline"), isOn: $onlyOffline).toggleStyle(.switch).controlSize(.small)
                if onlyOffline, items.count - shown.count > 0 {
                    Text(L("\(items.count - shown.count) hidden", "skryto \(items.count - shown.count)")).font(.caption).foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            Divider()
            Table(shown, selection: $selection, sortOrder: $sort) {
                TableColumn(L("Name", "Název"), value: \.name) { it in
                    HStack(spacing: 6) {
                        Image(nsImage: fileIcon(it.path, isDir: it.isDir)).resizable().frame(width: 16, height: 16)
                        Text(it.name).lineLimit(1).truncationMode(.middle)
                            .foregroundStyle(it.local > 0 ? .primary : .secondary)
                    }
                }.width(min: 220, ideal: 380)
                TableColumn("Offline", value: \.local) { it in
                    Text(fmt(it.local)).fontWeight(.semibold).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                }.width(min: 70, ideal: 80)
                TableColumn("") { it in
                    Meter(value: it.total > 0 ? Double(it.local) / Double(it.total) : (it.local > 0 ? 1 : 0))
                }.width(min: 60, ideal: 90)
                TableColumn(L("Total", "Celkem"), value: \.total) { it in
                    Text(fmt(it.total)).foregroundStyle(.secondary).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
                }.width(min: 70, ideal: 80)
                TableColumn(L("Status", "Stav")) { it in
                    if it.isDir {
                        Text(it.known ? "\(num(it.agg.localFiles)) / \(num(it.agg.files))" : (it.dataless ? "online" : "…"))
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                    } else {
                        Text(it.dataless ? "online" : "offline").font(.caption)
                            .padding(.horizontal, 6).padding(.vertical, 1)
                            .background(it.dataless ? Color.secondary.opacity(0.15) : Color.green.opacity(0.18), in: Capsule())
                            .foregroundStyle(it.dataless ? Color.secondary : Color.green)
                    }
                }.width(min: 80, ideal: 100)
            }
            .contextMenu(forSelectionType: String.self) { ids in
                actions(Array(ids))
            } primaryAction: { ids in
                if ids.count == 1, let it = items.first(where: { $0.id == ids.first }) {
                    if it.isDir { path = it.path } else { NSWorkspace.shared.open(URL(fileURLWithPath: it.path)) }
                }
            }
        }
        .toolbar {
            ToolbarItemGroup {
                let sel = Array(selection)
                Button { store.evict(sel) } label: { Label(L("Online Only", "Jen online"), systemImage: "icloud") }
                    .disabled(sel.isEmpty).help(L("Free up space – keep only in the cloud", "Uvolnit místo – nechat jen v cloudu"))
                Button { store.download(sel) } label: { Label(L("Download", "Stáhnout"), systemImage: "icloud.and.arrow.down") }
                    .disabled(sel.isEmpty).help(L("Download to this Mac", "Stáhnout do Macu"))
                Button { store.reveal(sel.isEmpty ? [path] : sel) } label: { Label("Finder", systemImage: "folder") }
                    .help(L("Show in Finder", "Ukázat ve Finderu"))
                Button { Task { await store.refresh(path) } } label: { Label(L("Refresh", "Obnovit"), systemImage: "arrow.clockwise") }
                    .keyboardShortcut("r").help(L("Refresh this folder (⌘R)", "Obnovit tuto složku (⌘R)"))
            }
        }
        .navigationTitle((path as NSString).lastPathComponent)
        .onAppear { if path.isEmpty { path = root } }
        .task(id: "\(path)|\(store.version)") {
            guard !path.isEmpty else { return }
            let p = path
            items = store.items(in: p)
        }
        .onChange(of: path) { selection = [] }
    }

    @ViewBuilder func actions(_ ids: [String]) -> some View {
        if !ids.isEmpty {
            Button(L("Make Online-Only", "Nechat jen online")) { store.evict(ids) }
            Button(L("Make Available Offline", "Stáhnout offline")) { store.download(ids) }
            Divider()
            Button(L("Show in Finder", "Ukázat ve Finderu")) { store.reveal(ids) }
        }
    }

    var breadcrumbs: some View {
        let label = store.providers.first { $0.path == root }?.label ?? "Root"
        let rel = path.count > root.count ? String(path.dropFirst(root.count + 1)).split(separator: "/").map(String.init) : []
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                Button(label) { path = root }.buttonStyle(.link)
                ForEach(rel.indices, id: \.self) { i in
                    Image(systemName: "chevron.right").font(.caption2).foregroundStyle(.tertiary)
                    Button(rel[i]) { path = root + "/" + rel[0...i].joined(separator: "/") }
                        .buttonStyle(.link).lineLimit(1)
                }
            }
        }
    }
}

// MARK: - Disk

struct DiskChart: View {
    @EnvironmentObject var store: Store
    @State private var total: Int64 = 0
    @State private var free: Int64 = 0

    static let colors: [Color] = [.blue, .green, .orange, .purple, .pink, .teal]

    var body: some View {
        let clouds: [(String, Int64, Color)] = store.providers.enumerated().compactMap { i, p in
            guard let a = store.dirs[p.path], a.local > 0 else { return nil }
            return (p.label, a.local, Self.colors[i % Self.colors.count])
        }
        let cloudSum = clouds.reduce(Int64(0)) { $0 + $1.1 }
        let other = max(0, total - free - cloudSum)
        VStack(alignment: .leading, spacing: 8) {
            GeometryReader { g in
                HStack(spacing: 1) {
                    ForEach(clouds, id: \.0) { c in
                        Rectangle().fill(c.2).frame(width: w(c.1, g.size.width))
                    }
                    Rectangle().fill(Color.gray.opacity(0.55)).frame(width: w(other, g.size.width))
                    Rectangle().fill(Color.gray.opacity(0.15))
                }
                .clipShape(RoundedRectangle(cornerRadius: 4))
            }
            .frame(height: 14)
            ForEach(clouds, id: \.0) { c in legend(c.2, c.0, c.1) }
            legend(Color.gray.opacity(0.55), L("Other data", "Ostatní data"), other)
            legend(Color.gray.opacity(0.15), L("Available", "Volné"), free)
            if total > 0 {
                Text(L("Offline cloud files use \(Int((Double(cloudSum) / Double(total) * 100).rounded())) % of the disk", "Cloud offline zabírá \(Int((Double(cloudSum) / Double(total) * 100).rounded())) % disku"))
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .padding(.vertical, 4)
        .task(id: store.version) { readDisk() }
    }

    func w(_ v: Int64, _ width: CGFloat) -> CGFloat {
        total > 0 ? max(0, width * CGFloat(Double(v) / Double(total))) : 0
    }

    func legend(_ c: Color, _ t: String, _ v: Int64) -> some View {
        HStack(spacing: 6) {
            RoundedRectangle(cornerRadius: 2).fill(c).frame(width: 9, height: 9)
            Text(t).font(.caption).lineLimit(1)
            Spacer()
            Text(fmt(v)).font(.caption).monospacedDigit().foregroundStyle(.secondary)
        }
    }

    func readDisk() {
        let keys: Set<URLResourceKey> = [.volumeTotalCapacityKey, .volumeAvailableCapacityForImportantUsageKey]
        if let v = try? URL(fileURLWithPath: NSHomeDirectory()).resourceValues(forKeys: keys) {
            total = Int64(v.volumeTotalCapacity ?? 0)
            free = v.volumeAvailableCapacityForImportantUsage ?? 0
        }
    }
}

struct TopRow: Identifiable, Hashable { let path: String, size: Int64; var id: String { path } }

struct TopView: View {
    @EnvironmentObject var store: Store
    @State private var selection = Set<String>()
    var rows: [TopRow] { store.top.map { TopRow(path: $0.1, size: $0.0) } }

    var body: some View {
        Table(rows, selection: $selection) {
            TableColumn(L("File", "Soubor")) { r in
                HStack(spacing: 8) {
                    Image(nsImage: fileIcon(r.path, isDir: false)).resizable().frame(width: 18, height: 18)
                    VStack(alignment: .leading, spacing: 1) {
                        Text((r.path as NSString).lastPathComponent).lineLimit(1)
                        Text(r.path.replacingOccurrences(of: cloudRoot + "/", with: "")).font(.caption)
                            .foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
                    }
                }
            }.width(min: 300, ideal: 600)
            TableColumn("Offline") { r in
                Text(fmt(r.size)).fontWeight(.semibold).monospacedDigit().frame(maxWidth: .infinity, alignment: .trailing)
            }.width(min: 70, ideal: 90)
        }
        .contextMenu(forSelectionType: String.self) { ids in
            if !ids.isEmpty {
                Button(L("Make Online-Only", "Nechat jen online")) { store.evict(Array(ids)) }
                Button(L("Show in Finder", "Ukázat ve Finderu")) { store.reveal(Array(ids)) }
            }
        } primaryAction: { ids in store.reveal(Array(ids)) }
        .toolbar {
            ToolbarItemGroup {
                Button { store.evict(Array(selection)) } label: { Label(L("Online Only", "Jen online"), systemImage: "icloud") }
                    .disabled(selection.isEmpty)
                Button { store.reveal(Array(selection)) } label: { Label("Finder", systemImage: "folder") }
                    .disabled(selection.isEmpty)
            }
        }
        .navigationTitle(L("Largest Offline Files", "Největší offline soubory"))
        .overlay { if store.top.isEmpty { Text(store.scanning ? L("Scanning…", "Skenuji…") : L("Nothing here", "Nic")).foregroundStyle(.secondary) } }
    }
}
