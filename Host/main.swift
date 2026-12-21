// Cauhi Saver Preview: runs the screen saver view in an ordinary window so
// it can be watched and recorded without installing anything.
//
//   CauhiSaverPreview.app/Contents/MacOS/CauhiSaverPreview [options]
//     --fullscreen            borderless window over the whole main screen
//     --frame X,Y,W,H         window at this position and size (points)
//     --thumbnail             run the view in preview (thumbnail) mode
//     --export DIR --size WxH --scale S --seconds N [--fps 60]
//                             render frames offscreen to DIR/frame-00001.png;
//                             DIR "-" writes raw BGRA frames to stdout (for ffmpeg)
//     --switch-at S           (with --export) flip Light / Dark S seconds in
//   Environment: CAUHI_LOOK=0 Night|1 Night softer|2 Light|3 Automatic,
//                CAUHI_APPEARANCE=dark|light (pretend macOS is in that mode),
//                CAUHI_SPEED=0|1|2

import AppKit
import Metal
import ScreenSaver
import UniformTypeIdentifiers

let args = CommandLine.arguments

func argValue(_ flag: String) -> String? {
    guard let i = args.firstIndex(of: flag), i + 1 < args.count else { return nil }
    return args[i + 1]
}

func exportFrames(to dir: String) -> Int32 {
    let parts = (argValue("--size") ?? "1920x1080").split(separator: "x").compactMap { Int($0) }
    let width = parts.count == 2 ? parts[0] : 1920
    let height = parts.count == 2 ? parts[1] : 1080
    let scale = Double(argValue("--scale") ?? "1") ?? 1
    let seconds = Double(argValue("--seconds") ?? "10") ?? 10
    let fps = Double(argValue("--fps") ?? "60") ?? 60

    guard let renderer = Renderer(layer: nil) else {
        FileHandle.standardError.write("no Metal renderer\n".data(using: .utf8)!)
        return 1
    }
    renderer.settings = Settings.load()
    var dark = SystemAppearance.isDark()
    renderer.setLook(renderer.settings.look.resolve(dark: dark), animated: false)
    // --switch-at S: flip Light / Dark S seconds in, to record the fade.
    let switchFrame = argValue("--switch-at").flatMap(Double.init).map { Int($0 * (Double(argValue("--fps") ?? "60") ?? 60)) }
    renderer.resize(
        drawableSize: CGSize(width: width, height: height),
        cellPixels: Int((DigitFieldConstants.cellPoints * scale).rounded())
    )
    let desc = MTLTextureDescriptor.texture2DDescriptor(
        pixelFormat: .bgra8Unorm, width: width, height: height, mipmapped: false
    )
    desc.usage = [.renderTarget, .shaderRead]
    desc.storageMode = .shared
    guard let texture = renderer.device.makeTexture(descriptor: desc) else { return 1 }
    let raw = dir == "-"
    if !raw { try? FileManager.default.createDirectory(atPath: dir, withIntermediateDirectories: true) }

    let frames = Int(seconds * fps)
    var bytes = [UInt8](repeating: 0, count: width * height * 4)
    let space = CGColorSpace(name: CGColorSpace.sRGB)!
    for f in 0..<frames {
        if f == switchFrame {
            dark.toggle()
            renderer.setLook(renderer.settings.look.resolve(dark: dark), animated: true)
        }
        renderer.renderOffscreen(into: texture, dtMs: 1000 / fps)
        texture.getBytes(&bytes, bytesPerRow: width * 4, from: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0)
        if raw {
            bytes.withUnsafeBytes { FileHandle.standardOutput.write(Data($0)) }
            continue
        }
        let image: CGImage? = bytes.withUnsafeMutableBytes { raw in
            let ctx = CGContext(
                data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8,
                bytesPerRow: width * 4, space: space,
                bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue
            )
            return ctx?.makeImage()
        }
        guard let image else { return 1 }
        let url = URL(fileURLWithPath: dir).appendingPathComponent(String(format: "frame-%05d.png", f + 1))
        guard let dest = CGImageDestinationCreateWithURL(url as CFURL, UTType.png.identifier as CFString, 1, nil) else { return 1 }
        CGImageDestinationAddImage(dest, image, nil)
        CGImageDestinationFinalize(dest)
    }
    if !raw { print("wrote \(frames) frames to \(dir)") }
    return 0
}

// Draw the Options sheet into a PNG (works with the screen locked).
if let path = argValue("--options-png") {
    NSApplication.shared.appearance = NSAppearance(named: .aqua)
    let window = ConfigureSheetController().makeWindow()
    guard let view = window.contentView else { exit(1) }
    view.appearance = NSAppearance(named: .aqua)
    view.layoutSubtreeIfNeeded()
    let scale: CGFloat = 2
    let size = view.bounds.size
    let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(size.width * scale), pixelsHigh: Int(size.height * scale), bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0)!
    rep.size = size
    NSGraphicsContext.saveGraphicsState()
    NSGraphicsContext.current = NSGraphicsContext(bitmapImageRep: rep)
    NSColor(white: 0.93, alpha: 1).setFill()
    NSRect(origin: .zero, size: size).fill()
    NSGraphicsContext.restoreGraphicsState()
    view.cacheDisplay(in: view.bounds, to: rep)
    try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    exit(0)
}

if let dir = argValue("--export") {
    exit(exportFrames(to: dir))
}

final class AppDelegate: NSObject, NSApplicationDelegate {
    var window: NSWindow!
    var saver: CauhiSaverView?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let screen = NSScreen.main!
        var rect = NSRect(x: 200, y: 200, width: 1280, height: 720)
        var style: NSWindow.StyleMask = [.titled, .closable, .resizable, .miniaturizable]
        if args.contains("--fullscreen") {
            rect = screen.frame
            style = [.borderless]
        } else if let f = argValue("--frame")?.split(separator: ",").compactMap({ Double($0) }), f.count == 4 {
            rect = NSRect(x: f[0], y: f[1], width: f[2], height: f[3])
        }
        window = NSWindow(contentRect: rect, styleMask: style, backing: .buffered, defer: false)
        window.title = "Cauhi Saver Preview"
        if args.contains("--fullscreen") {
            window.level = .screenSaver
            window.setFrame(screen.frame, display: true)
            NSCursor.hide()
        }
        let saver = CauhiSaverView(frame: NSRect(origin: .zero, size: rect.size), isPreview: args.contains("--thumbnail"))!
        saver.autoresizingMask = [.width, .height]
        window.contentView = saver
        window.makeKeyAndOrderFront(nil)
        NSApp.activate(ignoringOtherApps: true)
        saver.startAnimation()
        self.saver = saver
    }

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
}

let app = NSApplication.shared
let delegate = AppDelegate()
app.delegate = delegate
app.setActivationPolicy(.regular)
app.run()
