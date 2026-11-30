import SwiftUI
import AppKit

/// Hides the blue keyboard-focus ring around the segmented controls (macOS 14+).
struct NoFocusRing: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 14.0, *) {
            content.focusEffectDisabled()
        } else {
            content
        }
    }
}

/// Renders every screen of the app, in dark and light mode, to PNG files.
/// Used by the build to check the interface before publishing.
/// Captures one of our own windows as it is drawn on screen (looked up at runtime,
/// so the build does not depend on the deprecated API being present in the SDK headers).
private func captureWindow(_ number: Int) -> CGImage? {
    typealias Fn = @convention(c) (CGRect, UInt32, UInt32, UInt32) -> Unmanaged<CGImage>?
    guard let lib = dlopen("/System/Library/Frameworks/CoreGraphics.framework/CoreGraphics", RTLD_NOW),
          let sym = dlsym(lib, "CGWindowListCreateImage") else { return nil }
    let fn = unsafeBitCast(sym, to: Fn.self)
    // optionIncludingWindow = 8, boundsIgnoreFraming | bestResolution = 1 | 8
    return fn(CGRect.null, 8, UInt32(number), 9)?.takeRetainedValue()
}

@MainActor
enum Snapshot {
    static func run(to dir: URL) {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)

        let states: [(String, Bool, (Converter) -> Void)] = [
            ("1_accueil", false, { $0.phase = .idle }),
            ("2_survol", true, { $0.phase = .idle }),
            ("3_conversion", false, {
                $0.phase = .working; $0.index = 74; $0.total = 99
                $0.clipProgress = 0.3; $0.currentName = "MOV166.MOD"
            }),
            ("4_termine", false, { $0.phase = .finished(ok: 99, total: 99) }),
            ("5_erreurs", false, { $0.phase = .finished(ok: 97, total: 99) }),
            ("6_aucune_video", false, { $0.phase = .empty }),
        ]
        let looks: [(String, NSAppearance.Name)] = [("sombre", .darkAqua), ("clair", .aqua)]

        for (lookName, look) in looks {
            for (name, targeted, setup) in states {
                let conv = Converter()
                setup(conv)
                let root = ContentView(previewTargeted: targeted)
                    .environmentObject(conv)
                    .frame(width: 500, height: 500)
                    .background(Color(nsColor: .windowBackgroundColor))
                let host = NSHostingView(rootView: root)
                host.frame = NSRect(x: 0, y: 0, width: 500, height: 500)
                let win = NSWindow(contentRect: host.frame, styleMask: [.titled],
                                   backing: .buffered, defer: false)
                win.appearance = NSAppearance(named: look)
                win.contentView = host
                host.layoutSubtreeIfNeeded()
                RunLoop.main.run(until: Date().addingTimeInterval(0.5))
                host.layoutSubtreeIfNeeded()
                if let rep = host.bitmapImageRepForCachingDisplay(in: host.bounds) {
                    host.cacheDisplay(in: host.bounds, to: rep)
                    if let data = rep.representation(using: .png, properties: [:]) {
                        try? data.write(to: dir.appendingPathComponent("\(lookName)_\(name).png"))
                    }
                }
                // Real on-screen capture of the window (includes blur and every effect).
                win.center()
                NSApp.activate(ignoringOtherApps: true)
                win.makeKeyAndOrderFront(nil)
                win.orderFrontRegardless()
                RunLoop.main.run(until: Date().addingTimeInterval(0.8))
                if let cg = captureWindow(win.windowNumber) {
                    let rep = NSBitmapImageRep(cgImage: cg)
                    if let data = rep.representation(using: .png, properties: [:]) {
                        try? data.write(to: dir.appendingPathComponent("ecran_\(lookName)_\(name).png"))
                    }
                }
                win.close()
            }
        }
    }
}
