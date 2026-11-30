import SwiftUI
import AppKit
import UniformTypeIdentifiers

// MARK: - App

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }

    // Build check only: `822.MOD --snapshot <dir>` renders every screen of the real app to PNG, then quits.
    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = CommandLine.arguments
        if let i = args.firstIndex(of: "--snapshot"), i + 1 < args.count {
            Snapshot.run(to: URL(fileURLWithPath: args[i + 1], isDirectory: true))
            exit(0)
        }
    }
}

@main
struct MODApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) private var delegate
    @StateObject private var converter = Converter()

    var body: some Scene {
        WindowGroup {
            ContentView()
                .environmentObject(converter)
                .frame(width: 500, height: 500)
        }
        .windowResizability(.contentSize)
    }
}

// MARK: - Model

enum AspectChoice: String, CaseIterable, Identifiable {
    case auto = "Auto", standard = "4:3", wide = "16:9"
    var id: String { rawValue }
}

enum OutputMode: String, CaseIterable, Identifiable {
    case watch = ".MP4 (désentrelacé)"
    case raw = ".MOV (entrelacé)"
    var id: String { rawValue }
    var fileExtension: String { self == .watch ? "mp4" : "mov" }
}

enum Phase: Equatable {
    case idle
    case empty
    case working
    case finished(ok: Int, total: Int)
}

@MainActor
final class Converter: ObservableObject {
    @Published var phase: Phase = .idle
    @Published var aspect: AspectChoice = .auto
    @Published var index = 0
    @Published var total = 0
    @Published var clipProgress: Double = 0
    @Published var currentName = ""
    @Published var outputFolder: URL?
    @Published var destination: URL = Converter.savedDestination()
    @Published var mode: OutputMode = OutputMode(rawValue: UserDefaults.standard.string(forKey: "outputMode") ?? "") ?? .watch {
        didSet { UserDefaults.standard.set(mode.rawValue, forKey: "outputMode") }
    }

    static let extensions: Set<String> = ["mod", "tod", "mpg", "mpeg"]
    nonisolated static let destinationKey = "destinationPath"

    // Default destination: Desktop › Vidéos converties
    nonisolated static var defaultDestination: URL {
        let fm = FileManager.default
        let base = fm.urls(for: .desktopDirectory, in: .userDomainMask).first ?? fm.homeDirectoryForCurrentUser
        return base.appendingPathComponent("Vidéos converties", isDirectory: true)
    }

    nonisolated static func savedDestination() -> URL {
        if let path = UserDefaults.standard.string(forKey: destinationKey) {
            var isDir: ObjCBool = false
            if FileManager.default.fileExists(atPath: path, isDirectory: &isDir), isDir.boolValue {
                return URL(fileURLWithPath: path, isDirectory: true)
            }
        }
        return defaultDestination
    }

    var isDefaultDestination: Bool { destination.standardizedFileURL == Self.defaultDestination.standardizedFileURL }

    func setDestination(_ url: URL) {
        destination = url
        UserDefaults.standard.set(url.path, forKey: Self.destinationKey)
    }

    func resetDestination() {
        destination = Self.defaultDestination
        UserDefaults.standard.removeObject(forKey: Self.destinationKey)
    }

    // Short readable name for the UI, e.g. "Bureau › Vidéos converties".
    var destinationLabel: String {
        let fm = FileManager.default
        let parts = fm.componentsToDisplay(forPath: destination.path) ?? [destination.lastPathComponent]
        return parts.suffix(2).joined(separator: " › ")
    }

    func start(with urls: [URL]) {
        guard phase != .working else { return }
        let clips = Self.findClips(in: urls)
        guard !clips.isEmpty else { phase = .empty; return }
        Task { await convertAll(clips) }
    }

    private func convertAll(_ clips: [URL]) async {
        phase = .working
        total = clips.count
        guard let folder = Self.makeOutputFolder(destination) else {
            phase = .finished(ok: 0, total: clips.count)
            return
        }
        outputFolder = folder
        var ok = 0
        for (i, clip) in clips.enumerated() {
            index = i + 1
            clipProgress = 0
            currentName = clip.lastPathComponent

            let info = MOI.read(for: clip)
            let wide: Bool?
            switch aspect {
            case .auto: wide = info?.wide
            case .standard: wide = false
            case .wide: wide = true
            }
            let out = Self.outputURL(for: clip, date: info?.date, in: folder, ext: mode.fileExtension)
            let success = await FFmpeg.convert(input: clip, output: out, wide: wide, mode: mode) { [weak self] p in
                Task { @MainActor in self?.clipProgress = p }
            }
            if success { ok += 1 }
        }
        clipProgress = 1
        phase = .finished(ok: ok, total: clips.count)
        NSSound(named: "Glass")?.play()
    }

    // Finds every video clip in the dropped files and folders (subfolders included).
    nonisolated static func findClips(in urls: [URL]) -> [URL] {
        let fm = FileManager.default
        var found: [URL] = []
        func isClip(_ u: URL) -> Bool {
            !u.lastPathComponent.hasPrefix(".") && extensions.contains(u.pathExtension.lowercased())
        }
        for url in urls {
            var isDir: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isDir) else { continue }
            if isDir.boolValue {
                let e = fm.enumerator(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
                while let f = e?.nextObject() as? URL {
                    if isClip(f) { found.append(f) }
                }
            } else if isClip(url) {
                found.append(url)
            }
        }
        return found.sorted { $0.path.localizedStandardCompare($1.path) == .orderedAscending }
    }

    nonisolated static func makeOutputFolder(_ folder: URL) -> URL? {
        let fm = FileManager.default
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            return folder
        } catch {
            return nil
        }
    }

    // Names the file after the recording date, e.g. "2026-11-29 18h42m10.mp4".
    nonisolated static func outputURL(for clip: URL, date: Date?, in folder: URL, ext: String) -> URL {
        let fm = FileManager.default
        let name: String
        let stamp = date ?? (try? clip.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
        if let stamp {
            let f = DateFormatter()
            f.locale = Locale(identifier: "fr_FR")
            f.dateFormat = "yyyy-MM-dd HH'h'mm'm'ss"
            name = f.string(from: stamp)
        } else {
            name = clip.deletingPathExtension().lastPathComponent
        }
        var candidate = folder.appendingPathComponent(name).appendingPathExtension(ext)
        var n = 2
        while fm.fileExists(atPath: candidate.path) {
            candidate = folder.appendingPathComponent("\(name) (\(n))").appendingPathExtension(ext)
            n += 1
        }
        return candidate
    }
}

// MARK: - MOI metadata (JVC / Panasonic / Canon SD-Video)

struct MOIInfo {
    var date: Date?
    var wide: Bool?
}

enum MOI {
    static func read(for clip: URL) -> MOIInfo? {
        let fm = FileManager.default
        let base = clip.deletingPathExtension()
        guard let url = ["MOI", "moi"].map({ base.appendingPathExtension($0) })
                .first(where: { fm.fileExists(atPath: $0.path) }),
              let data = try? Data(contentsOf: url), data.count > 0x86 else { return nil }
        let b = [UInt8](data)
        var info = MOIInfo()

        // Recording date: year (2 bytes) at 0x06, then month, day, hour, minute, milliseconds (2 bytes).
        let year = Int(b[6]) << 8 | Int(b[7])
        let month = Int(b[8]), day = Int(b[9]), hour = Int(b[10]), minute = Int(b[11])
        let ms = Int(b[12]) << 8 | Int(b[13])
        if (1995...2100).contains(year), (1...12).contains(month), (1...31).contains(day),
           hour < 24, minute < 60 {
            var c = DateComponents()
            c.year = year; c.month = month; c.day = day
            c.hour = hour; c.minute = minute; c.second = min(ms / 1000, 59)
            info.date = Calendar.current.date(from: c)
        }

        // Aspect ratio: not read from the MOI yet (needs a 16:9 sample to calibrate).
        // Auto mode falls back to the aspect flag of the video stream itself.
        // Reference 4:3 PAL clip (JVC GZ-MG20): 0x80 = 0x51, 0x85 = 0xC1.
        info.wide = nil
        return info
    }
}

// MARK: - ffmpeg

final class ProgressParser: @unchecked Sendable {
    private var duration: Double = 0
    private var buffer = ""
    private let onProgress: @Sendable (Double) -> Void
    private let durationRx = try! NSRegularExpression(pattern: #"Duration: (\d+):(\d+):(\d+(?:\.\d+)?)"#)
    private let timeRx = try! NSRegularExpression(pattern: #"time=(\d+):(\d+):(\d+(?:\.\d+)?)"#)

    init(_ onProgress: @escaping @Sendable (Double) -> Void) { self.onProgress = onProgress }

    func feed(_ text: String) {
        buffer += text
        if buffer.count > 4000 { buffer = String(buffer.suffix(2000)) }
        if duration == 0, let d = last(durationRx, in: buffer) { duration = d }
        if duration > 0, let t = last(timeRx, in: buffer) {
            onProgress(min(max(t / duration, 0), 1))
        }
    }

    private func last(_ rx: NSRegularExpression, in s: String) -> Double? {
        let ns = s as NSString
        guard let m = rx.matches(in: s, range: NSRange(location: 0, length: ns.length)).last else { return nil }
        let h = Double(ns.substring(with: m.range(at: 1))) ?? 0
        let mi = Double(ns.substring(with: m.range(at: 2))) ?? 0
        let se = Double(ns.substring(with: m.range(at: 3))) ?? 0
        return h * 3600 + mi * 60 + se
    }
}

enum FFmpeg {
    static var binary: URL? { Bundle.main.url(forResource: "ffmpeg", withExtension: nil) }

    /// watch: deinterlaces (50p/60p), square pixels, H.264 + AAC in MP4 — plays everywhere.
    /// raw: video copied bit for bit (still interlaced MPEG-2), sound to PCM, in MOV — for editing / 822.DV.
    static func convert(input: URL, output: URL, wide: Bool?, mode: OutputMode,
                        progress: @escaping @Sendable (Double) -> Void) async -> Bool {
        guard let bin = binary else { return false }
        var args = ["-hide_banner", "-nostdin", "-y", "-i", input.path,
                    "-map", "0:v:0", "-map", "0:a:0?"]
        switch mode {
        case .watch:
            let dar = wide.map { $0 ? "16/9" : "4/3" } ?? "dar"
            args += ["-vf", "yadif=1,scale='trunc(ih*\(dar)/2)*2':ih,setsar=1",
                     "-c:v", "libx264", "-preset", "medium", "-crf", "18", "-pix_fmt", "yuv420p",
                     "-c:a", "aac", "-b:a", "192k", "-movflags", "+faststart"]
        case .raw:
            args += ["-c:v", "copy", "-c:a", "pcm_s16le"]
            if let wide { args += ["-aspect", wide ? "16:9" : "4:3"] }
        }
        args.append(output.path)
        let ok: Bool = await withCheckedContinuation { cont in
            let p = Process()
            p.executableURL = bin
            p.arguments = args
            let pipe = Pipe()
            p.standardError = pipe
            p.standardOutput = FileHandle.nullDevice
            let parser = ProgressParser(progress)
            pipe.fileHandleForReading.readabilityHandler = { h in
                let d = h.availableData
                guard !d.isEmpty else { return }
                parser.feed(String(decoding: d, as: UTF8.self))
            }
            p.terminationHandler = { proc in
                pipe.fileHandleForReading.readabilityHandler = nil
                cont.resume(returning: proc.terminationStatus == 0)
            }
            do { try p.run() } catch { cont.resume(returning: false) }
        }
        if !ok { try? FileManager.default.removeItem(at: output) }
        return ok
    }
}

// MARK: - UI

final class URLBox: @unchecked Sendable {
    private let lock = NSLock()
    private var items: [URL] = []
    func add(_ u: URL) { lock.lock(); items.append(u); lock.unlock() }
    var all: [URL] { lock.lock(); defer { lock.unlock() }; return items }
}

struct ContentView: View {
    @EnvironmentObject var c: Converter
    @State private var targeted: Bool

    init(previewTargeted: Bool = false) {
        _targeted = State(initialValue: previewTargeted)
    }

    var body: some View {
        VStack(spacing: 16) {
            dropZone
            HStack(spacing: 12) {
                Text("Sortie").foregroundStyle(.secondary)
                Picker("", selection: $c.mode) {
                    ForEach(OutputMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .focusable(false)
                .modifier(NoFocusRing())
                .labelsHidden()
                .frame(width: 320)
                .disabled(c.phase == .working)
                .help("MP4 pratique : désentrelacé, lisible partout (iPhone, Mac, TV).\nMOV brut : vidéo d'origine intacte, entrelacée, au bon format.")
            }
            HStack(spacing: 12) {
                Text("Format de l'image").foregroundStyle(.secondary)
                Picker("", selection: $c.aspect) {
                    ForEach(AspectChoice.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .focusable(false)
                .modifier(NoFocusRing())
                .labelsHidden()
                .frame(width: 200)
                .disabled(c.phase == .working)
            }
            HStack(spacing: 8) {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text("Destination :").foregroundStyle(.secondary)
                Text(c.destinationLabel)
                    .lineLimit(1).truncationMode(.middle)
                    .help(c.destination.path)
                Button("Changer…") { chooseDestination() }
                if !c.isDefaultDestination {
                    Button("Bureau") { c.resetDestination() }
                        .help("Revenir à Bureau › Vidéos converties")
                }
            }
            .disabled(c.phase == .working)
        }
        .padding(20)
    }

    @MainActor private func chooseDestination() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.canCreateDirectories = true
        panel.allowsMultipleSelection = false
        panel.prompt = "Choisir"
        panel.message = "Où ranger les vidéos converties ?"
        panel.directoryURL = c.destination.deletingLastPathComponent()
        if panel.runModal() == .OK, let url = panel.url { c.setDestination(url) }
    }

    // The 822 crow, placed as on Lucas's mockup (validated): black at 51 % opacity in both
    // light and dark mode, drawn over the dashed border and cropped by the drop zone.
    // Measured on the mockup: crow width = 1.2065 × zone width, origin (-0.2174, +0.0598) × zone width.
    private static let crowImage: NSImage? = Bundle.main.url(forResource: "crow", withExtension: "png")
        .flatMap { NSImage(contentsOf: $0) }

    @ViewBuilder private var crowBackground: some View {
        if let img = Self.crowImage {
            GeometryReader { g in
                let zw = g.size.width
                let cw = zw * 1.2065
                let ch = cw * img.size.height / max(img.size.width, 1)
                Image(nsImage: img)
                    .renderingMode(.template)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: cw, height: ch)
                    .foregroundStyle(Color.black.opacity(0.51))
                    .offset(x: -zw * 0.2174, y: zw * 0.0598)
                    .frame(width: zw, height: g.size.height, alignment: .topLeading)
            }
            .clipShape(RoundedRectangle(cornerRadius: 18))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }

    // Silhouette of the texts and icons in the window colour; blurred and stacked behind them.
    private var halo: some View {
        Color(nsColor: .windowBackgroundColor)
            .mask(content.padding(24))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }

    private var dropZone: some View {
        ZStack {
            RoundedRectangle(cornerRadius: 18)
                .fill(targeted ? Color.accentColor.opacity(0.08) : Color.clear)
            RoundedRectangle(cornerRadius: 18)
                .strokeBorder(style: StrokeStyle(lineWidth: 2, dash: [8, 6]))
                .foregroundStyle(targeted ? Color.accentColor : Color.secondary.opacity(0.5))
            crowBackground
            // Soft halo in the window colour behind the texts so they stay readable over the crow.
            ZStack {
                ForEach(0..<3, id: \.self) { _ in halo.blur(radius: 2) }
                ForEach(0..<3, id: \.self) { _ in halo.blur(radius: 6) }
                content.padding(24)
            }
        }
        .contentShape(Rectangle())
        .onTapGesture { if c.phase != .working { choose() } }
        .onDrop(of: [UTType.fileURL], isTargeted: $targeted) { providers in
            load(providers)
            return true
        }
    }

    @ViewBuilder private var content: some View {
        switch c.phase {
        case .idle:
            prompt(icon: "arrow.down.doc", title: "Glisse ici la caméra, la carte SD\nou le dossier des vidéos")
        case .empty:
            prompt(icon: "questionmark.folder", title: "Aucune vidéo trouvée\nRéessaie avec le dossier de la caméra")
        case .working:
            VStack(spacing: 14) {
                Text("Conversion \(c.index) sur \(c.total)").font(.title3.weight(.semibold))
                ProgressView(value: min(Double(max(c.index - 1, 0)) + c.clipProgress, Double(c.total)),
                             total: Double(max(c.total, 1)))
                    .frame(width: 300)
                Text(c.currentName).foregroundStyle(.secondary)
                Text("Laisse l'app ouverte jusqu'à la fin").font(.callout).foregroundStyle(.secondary)
            }
        case .finished(let ok, let total):
            VStack(spacing: 14) {
                Image(systemName: ok == total ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .font(.system(size: 44))
                    .foregroundStyle(ok == total ? Color.green : Color.orange)
                Text(ok == total ? "Terminé ! \(ok) vidéo\(ok > 1 ? "s" : "") prête\(ok > 1 ? "s" : "")"
                                 : "\(ok) vidéo\(ok > 1 ? "s" : "") sur \(total) convertie\(ok > 1 ? "s" : "")")
                    .font(.title3.weight(.semibold))
                Button("Ouvrir le dossier") {
                    if let f = c.outputFolder { NSWorkspace.shared.open(f) }
                }
                .controlSize(.large)
                .keyboardShortcut(.defaultAction)
                Text("Glisse d'autres vidéos pour recommencer").font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    private func prompt(icon: String, title: String) -> some View {
        VStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 44)).foregroundStyle(.secondary)
            Text(title).font(.title3).multilineTextAlignment(.center)
            Text("ou clique pour choisir").foregroundStyle(.secondary)
        }
    }

    @MainActor private func load(_ providers: [NSItemProvider]) {
        let box = URLBox()
        let group = DispatchGroup()
        for p in providers {
            group.enter()
            _ = p.loadObject(ofClass: URL.self) { url, _ in
                if let url { box.add(url) }
                group.leave()
            }
        }
        let conv = c
        group.notify(queue: .main) {
            let urls = box.all
            Task { @MainActor in conv.start(with: urls) }
        }
    }

    @MainActor private func choose() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowsMultipleSelection = true
        panel.prompt = "Convertir"
        if panel.runModal() == .OK { c.start(with: panel.urls) }
    }
}
