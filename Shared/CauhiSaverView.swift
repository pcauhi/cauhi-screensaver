import AppKit
import QuartzCore
import ScreenSaver

/// The screen saver. macOS makes one of these per display (and a small one
/// for the System Settings thumbnail); each runs its own field.
/// No fixed Objective-C name: the class is known by its module
/// ("Cauhi.CauhiSaverView"), as the Info.plist names it.
public final class CauhiSaverView: ScreenSaverView {
    private var metalLayer: CAMetalLayer { layer as! CAMetalLayer }
    private var renderer: Renderer?
    private var link: CADisplayLink?
    private var lastTimestamp: CFTimeInterval = 0
    private var lastLinkTick: CFTimeInterval = 0
    private var lastFallbackTick: CFTimeInterval = 0
    private var stopObserver: NSObjectProtocol?
    private var settingsObserver: NSObjectProtocol?
    private var appearanceObserver: NSObjectProtocol?
    private var lastAppearanceCheck: CFTimeInterval = 0
    private var lastDark: Bool?
    private lazy var sheetController = ConfigureSheetController()

    /// Width the site is designed around; the thumbnail shows a scaled-down
    /// version of a screen this wide so it reads like the real thing.
    private static let previewReferenceWidth: CGFloat = 1440

    public override init?(frame: NSRect, isPreview: Bool) {
        super.init(frame: frame, isPreview: isPreview)
        setUp()
    }

    public required init?(coder: NSCoder) {
        super.init(coder: coder)
        setUp()
    }

    private func setUp() {
        wantsLayer = true
        layerContentsRedrawPolicy = .never
        // Fallback clock if the display link never fires (legacyScreenSaver
        // has had bugs here); see animateOneFrame.
        animationTimeInterval = 1.0 / 60.0
        renderer = Renderer(layer: metalLayer)
        applySettings(animated: false)

        // Since macOS 14 the saver process can keep running after the saver
        // is dismissed; stop drawing as soon as the system says it is ending.
        stopObserver = DistributedNotificationCenter.default().addObserver(
            forName: NSNotification.Name("com.apple.screensaver.willstop"), object: nil, queue: .main
        ) { [weak self] _ in
            self?.stopAnimation()
        }
        // Options saved in any copy of the saver apply here straight away.
        settingsObserver = DistributedNotificationCenter.default().addObserver(
            forName: Settings.changedNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.applySettings(animated: true)
        }
        // macOS switching Light / Dark (by hand or by Auto appearance).
        appearanceObserver = DistributedNotificationCenter.default().addObserver(
            forName: SystemAppearance.changedNotification, object: nil, queue: .main
        ) { [weak self] _ in
            self?.applySettings(animated: true)
        }
    }

    /// Load the Options and show the look they ask for, resolving Automatic
    /// against macOS appearance right now.
    private func applySettings(animated: Bool) {
        guard let renderer else { return }
        let settings = Settings.load()
        renderer.settings = settings
        let dark = SystemAppearance.isDark()
        let look = settings.look.resolve(dark: dark)
        if dark != lastDark || look != renderer.look {
            saverLog.notice("look \(look.title, privacy: .public) (choice \(settings.look.title, privacy: .public), macOS \(dark ? "Dark" : "Light", privacy: .public))")
        }
        lastDark = dark
        renderer.setLook(look, animated: animated)
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applySettings(animated: true)
    }

    deinit {
        if let stopObserver { DistributedNotificationCenter.default().removeObserver(stopObserver) }
        if let settingsObserver { DistributedNotificationCenter.default().removeObserver(settingsObserver) }
        if let appearanceObserver { DistributedNotificationCenter.default().removeObserver(appearanceObserver) }
        link?.invalidate()
    }

    public override func makeBackingLayer() -> CALayer {
        let layer = CAMetalLayer()
        layer.needsDisplayOnBoundsChange = false
        return layer
    }

    public override var isOpaque: Bool { true }

    // MARK: Size

    private var backingScale: CGFloat {
        window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
    }

    private func layoutDrawable() {
        let scale = backingScale
        metalLayer.contentsScale = scale
        let size = CGSize(width: bounds.width * scale, height: bounds.height * scale)
        metalLayer.drawableSize = size
        var cellPoints = DigitFieldConstants.cellPoints
        if isPreview {
            cellPoints *= max(0.2, Double(bounds.width / Self.previewReferenceWidth))
        }
        renderer?.resize(drawableSize: size, cellPixels: Int((cellPoints * Double(scale)).rounded()))
    }

    public override func setFrameSize(_ newSize: NSSize) {
        super.setFrameSize(newSize)
        layoutDrawable()
    }

    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        layoutDrawable()
    }

    public override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        layoutDrawable()
    }

    // MARK: Animation

    public override func startAnimation() {
        super.startAnimation()
        applySettings(animated: false)
        layoutDrawable()
        lastTimestamp = 0
        if link == nil {
            let link = displayLink(target: self, selector: #selector(tick(_:)))
            // 60 fps is smooth for this effect and halves the work on 120 Hz screens.
            link.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
            link.add(to: .main, forMode: .common)
            self.link = link
        }
        link?.isPaused = false
    }

    public override func stopAnimation() {
        super.stopAnimation()
        link?.isPaused = true
        link?.invalidate()
        link = nil
    }

    @objc private func tick(_ link: CADisplayLink) {
        let now = link.timestamp
        lastLinkTick = CACurrentMediaTime()
        drawFrame(now: now)
    }

    private func drawFrame(now: CFTimeInterval) {
        guard let renderer else { return }
        let dtMs = lastTimestamp == 0 ? 16.7 : (now - lastTimestamp) * 1000
        lastTimestamp = now
        // Backup for a missed appearance notification (the host is sandboxed):
        // look again every 2 seconds; reading one preference is cheap.
        let wall = CACurrentMediaTime()
        if wall - lastAppearanceCheck > 2 {
            lastAppearanceCheck = wall
            if SystemAppearance.isDark() != lastDark { applySettings(animated: true) }
        }
        renderer.render(layer: metalLayer, dtMs: dtMs)
    }

    public override func animateOneFrame() {
        // Only used when the display link is not delivering frames.
        let now = CACurrentMediaTime()
        guard now - lastLinkTick > 0.25 else { return }
        lastFallbackTick = now
        drawFrame(now: now)
    }

    public override func draw(_ rect: NSRect) {
        // Everything is drawn by Metal; nothing to do here.
    }

    // MARK: Options

    public override var hasConfigureSheet: Bool { true }

    public override var configureSheet: NSWindow? {
        sheetController.onSave = { [weak self] in
            self?.applySettings(animated: true)
        }
        return sheetController.makeWindow()
    }
}
