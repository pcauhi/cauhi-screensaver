import Metal
import OSLog
import QuartzCore

/// Read with: log show --last 10m --predicate 'subsystem == "com.cauhi.screensaver"'
let saverLog = Logger(subsystem: "com.cauhi.screensaver", category: "renderer")

/// Must match `Uniforms` in Shaders.metal.
private struct Uniforms {
    var size: SIMD2<Float>
    var cell: Float
    var fieldAlpha: Float
    var cols: UInt32
    var rows: UInt32
    var tile: UInt32
    var glow: UInt32
    var background: SIMD4<Float>
    var glowColor: SIMD4<Float>
    var frame: Float
}

/// Owns the GPU side: one pipeline, the glyph tiles and a small ring of cell
/// buffers so the CPU never writes a buffer the GPU is still reading.
final class Renderer {
    let device: MTLDevice
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    private let field = DigitField()
    private var glyphs: MTLTexture?
    private var cellBuffers: [MTLBuffer] = []
    private var bufferIndex = 0
    private let inFlight = DispatchSemaphore(value: 3)
    private var cellPixels = 15
    private var drawableSize = CGSize.zero
    private var frameCount: Float = 0

    var settings = Settings()

    /// What a look puts on screen; blended while one look fades into another.
    private struct LookParams {
        var background: SIMD4<Float>
        var glowAlpha: Float
        var fieldAlpha: Float

        init(_ look: Look) {
            background = look.background
            glowAlpha = look.glow ? 0.3 : 0 // rgb(121 89 248 / 0.3)
            fieldAlpha = look.fieldAlpha
        }

        static func mix(_ a: LookParams, _ b: LookParams, _ t: Float) -> LookParams {
            var r = a
            r.background = a.background + (b.background - a.background) * t
            r.glowAlpha = a.glowAlpha + (b.glowAlpha - a.glowAlpha) * t
            r.fieldAlpha = a.fieldAlpha + (b.fieldAlpha - a.fieldAlpha) * t
            return r
        }
    }

    private(set) var look: Look = .night
    private var fromParams = LookParams(.night)
    private var toParams = LookParams(.night)
    /// 0 at the start of a fade, 1 when it is done.
    private var fade: Double = 1
    private static let fadeMs: Double = 1200

    /// Show `look`; with `animated`, fade to it from what is on screen now.
    func setLook(_ next: Look, animated: Bool) {
        guard next != look || !animated else { return }
        if animated {
            fromParams = currentParams()
            fade = 0
        } else {
            fade = 1
        }
        look = next
        toParams = LookParams(next)
        if !animated { fromParams = toParams }
    }

    private func currentParams() -> LookParams {
        guard fade < 1 else { return toParams }
        let t = Float(fade * fade * (3 - 2 * fade)) // smoothstep
        return LookParams.mix(fromParams, toParams, t)
    }

    init?(layer: CAMetalLayer?) {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue()
        else {
            saverLog.error("no Metal device or command queue")
            return nil
        }
        self.device = device
        self.queue = queue

        let bundle = Bundle(for: Renderer.self)
        let process = ProcessInfo.processInfo.processName
        // The shader ships as source and is compiled here (a few ms), so the
        // project builds without Xcode's optional Metal toolchain.
        guard let url = bundle.url(forResource: "FieldShader", withExtension: "metalsrc"),
              let source = try? String(contentsOf: url, encoding: .utf8)
        else {
            saverLog.error("shader source missing in \(bundle.bundlePath, privacy: .public)")
            return nil
        }
        let started = Date()
        let library: MTLLibrary
        do {
            library = try device.makeLibrary(source: source, options: nil)
        } catch {
            saverLog.error("shader compile failed in \(process, privacy: .public): \(String(describing: error), privacy: .public)")
            return nil
        }
        guard let vertex = library.makeFunction(name: "fullscreen"),
              let fragment = library.makeFunction(name: "field")
        else {
            saverLog.error("shader functions missing")
            return nil
        }
        let desc = MTLRenderPipelineDescriptor()
        desc.vertexFunction = vertex
        desc.fragmentFunction = fragment
        desc.colorAttachments[0].pixelFormat = .bgra8Unorm
        let pipeline: MTLRenderPipelineState
        do {
            pipeline = try device.makeRenderPipelineState(descriptor: desc)
        } catch {
            saverLog.error("pipeline failed: \(String(describing: error), privacy: .public)")
            return nil
        }
        self.pipeline = pipeline
        let ms = Int(Date().timeIntervalSince(started) * 1000)
        saverLog.notice("renderer ready in \(process, privacy: .public) (\(bundle.bundleIdentifier ?? "?", privacy: .public) \(bundle.infoDictionary?["CFBundleShortVersionString"] as? String ?? "?", privacy: .public)), shader compiled in \(ms) ms on \(device.name, privacy: .public)")

        if let layer {
            layer.device = device
            layer.pixelFormat = .bgra8Unorm
            // The site's colours are sRGB; let the system map them to the display.
            layer.colorspace = CGColorSpace(name: CGColorSpace.sRGB)
            layer.framebufferOnly = true
            layer.isOpaque = true
            layer.maximumDrawableCount = 3
        }
    }

    /// Re-lay the grid for a new drawable size, like the site does on resize.
    /// `cellPixels` is the 15-point cell in device pixels.
    func resize(drawableSize size: CGSize, cellPixels: Int) {
        guard size.width >= 1, size.height >= 1 else { return }
        if size == drawableSize, cellPixels == self.cellPixels, glyphs != nil { return }
        drawableSize = size
        self.cellPixels = max(3, cellPixels)
        let cols = Int((size.width / CGFloat(self.cellPixels)).rounded(.up))
        let rows = Int((size.height / CGFloat(self.cellPixels)).rounded(.up))
        field.resize(cols: cols, rows: rows)
        field.prime(DigitFieldConstants.primeSteps)
        glyphs = GlyphAtlas.make(device: device, tile: self.cellPixels)
        let length = max(1, cols * rows) * MemoryLayout<PackedCell>.stride
        cellBuffers = (0..<3).compactMap { _ in device.makeBuffer(length: length, options: .storageModeShared) }
    }

    /// Advance the field by `dtMs` of wall time and draw one frame.
    func render(layer: CAMetalLayer, dtMs: Double) {
        guard glyphs != nil, cellBuffers.count == 3 else { return }
        advance(dtMs: dtMs)
        inFlight.wait()
        guard let drawable = layer.nextDrawable(),
              let commands = queue.makeCommandBuffer()
        else {
            inFlight.signal()
            return
        }
        encode(into: drawable.texture, commands: commands)
        let semaphore = inFlight
        commands.addCompletedHandler { _ in semaphore.signal() }
        commands.present(drawable)
        commands.commit()
    }

    /// Same frame into an offscreen texture (used by the preview app to
    /// export a recording frame by frame). Waits for the GPU.
    func renderOffscreen(into texture: MTLTexture, dtMs: Double) {
        guard glyphs != nil, cellBuffers.count == 3,
              let commands = queue.makeCommandBuffer() else { return }
        advance(dtMs: dtMs)
        inFlight.wait()
        encode(into: texture, commands: commands)
        let semaphore = inFlight
        commands.addCompletedHandler { _ in semaphore.signal() }
        commands.commit()
        commands.waitUntilCompleted()
    }

    private func advance(dtMs: Double) {
        let dt = min(DigitFieldConstants.maxFrameMs, max(0, dtMs))
        field.advance(ms: dt * settings.speed.factor)
        if fade < 1 { fade = min(1, fade + dt / Renderer.fadeMs) }
    }

    private func encode(into target: MTLTexture, commands: MTLCommandBuffer) {
        guard let glyphs else { return }
        let buffer = cellBuffers[bufferIndex]
        bufferIndex = (bufferIndex + 1) % cellBuffers.count
        field.pack(into: buffer.contents().bindMemory(to: PackedCell.self, capacity: field.cols * field.rows))

        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .dontCare
        pass.colorAttachments[0].storeAction = .store

        frameCount = (frameCount + 1).truncatingRemainder(dividingBy: 1024)
        let p = currentParams()
        var u = Uniforms(
            size: SIMD2(Float(target.width), Float(target.height)),
            cell: Float(cellPixels),
            fieldAlpha: p.fieldAlpha,
            cols: UInt32(field.cols),
            rows: UInt32(field.rows),
            tile: UInt32(cellPixels),
            glow: p.glowAlpha > 0.001 ? 1 : 0,
            background: p.background,
            // rgb(121 89 248) at the look's glow opacity
            glowColor: SIMD4(121.0 / 255, 89.0 / 255, 248.0 / 255, p.glowAlpha),
            frame: frameCount
        )

        guard let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentBytes(&u, length: MemoryLayout<Uniforms>.stride, index: 0)
        encoder.setFragmentBuffer(buffer, offset: 0, index: 1)
        encoder.setFragmentTexture(glyphs, index: 0)
        encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
        encoder.endEncoding()
    }
}
