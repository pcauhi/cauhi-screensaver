// The site pre-renders "0" and "1" as tiles:
// 500-weight JetBrains Mono at 0.8 x the tile, centred, baseline "middle".
// Here they are drawn once into an 8-bit coverage texture; the shader
// colours them. The font is the site's own file, bundled with the saver.

import CoreText
import Foundation
import Metal

enum GlyphAtlas {
    private static var cachedDescriptor: CTFontDescriptor?

    private static func fontDescriptor() -> CTFontDescriptor? {
        if let d = cachedDescriptor { return d }
        let bundle = Bundle(for: BundleToken.self)
        guard let url = bundle.url(forResource: "JetBrainsMono-latin", withExtension: "woff2"),
              let data = try? Data(contentsOf: url),
              let list = CTFontManagerCreateFontDescriptorsFromData(data as CFData) as? [CTFontDescriptor],
              let first = list.first
        else { return nil }
        // wght axis = 500, as on the site.
        let wght = 0x7767_6874 // 'wght'
        let d = CTFontDescriptorCreateCopyWithAttributes(
            first,
            [kCTFontVariationAttribute: [wght: 500]] as CFDictionary
        )
        cachedDescriptor = d
        return d
    }

    static func makeFont(size: CGFloat) -> CTFont {
        if let d = fontDescriptor() {
            return CTFontCreateWithFontDescriptor(d, size, nil)
        }
        // Fallback the site would use: ui-monospace.
        return CTFontCreateUIFontForLanguage(.userFixedPitch, size, nil)
            ?? CTFontCreateWithName("Menlo" as CFString, size, nil)
    }

    /// Two tiles side by side ("0" then "1"), `tile` pixels square.
    ///
    /// Drawn the way Chrome draws canvas text on a Mac, checked pixel by
    /// pixel against the live site: macOS font smoothing on (it thickens the
    /// strokes), the glyph origin snapped to whole pixels, and the baseline
    /// one fifteenth of the tile higher than the plain em-box middle.
    static func make(device: MTLDevice, tile: Int) -> MTLTexture? {
        let width = tile * 2
        let height = tile
        guard let space = CGColorSpace(name: CGColorSpace.sRGB),
              let ctx = CGContext(
                  data: nil, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                  space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
              )
        else { return nil }
        ctx.setFillColor(red: 0, green: 0, blue: 0, alpha: 1)
        ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
        ctx.setAllowsAntialiasing(true)
        ctx.setShouldAntialias(true)
        ctx.setAllowsFontSmoothing(true)
        ctx.setShouldSmoothFonts(true)

        let font = makeFont(size: CGFloat(tile) * 0.8)
        let ascent = CTFontGetAscent(font)
        let descent = CTFontGetDescent(font)
        let white = CGColor(red: 1, green: 1, blue: 1, alpha: 1)
        for (i, char) in ["0", "1"].enumerated() {
            let attr = NSAttributedString(string: char, attributes: [
                kCTFontAttributeName as NSAttributedString.Key: font,
                kCTForegroundColorAttributeName as NSAttributedString.Key: white,
            ])
            let line = CTLineCreateWithAttributedString(attr)
            let advance = CTLineGetTypographicBounds(line, nil, nil, nil)
            // textAlign center on the advance; textBaseline middle.
            let x = CGFloat(i * tile) + (CGFloat(tile) - CGFloat(advance)) / 2
            let baseline = CGFloat(tile) / 2 - (ascent - descent) / 2 + CGFloat(tile) / 15
            ctx.textPosition = CGPoint(x: x.rounded(), y: baseline.rounded())
            CTLineDraw(line, ctx)
        }

        guard let data = ctx.data else { return nil }
        // White text on black: any channel is the coverage. A bitmap context
        // keeps the top row first, which is what the shader reads.
        let rgba = data.assumingMemoryBound(to: UInt8.self)
        var coverage = [UInt8](repeating: 0, count: width * height)
        for y in 0..<height {
            for x in 0..<width {
                coverage[y * width + x] = rgba[y * ctx.bytesPerRow + x * 4]
            }
        }
        let desc = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: .r8Unorm, width: width, height: height, mipmapped: false
        )
        desc.usage = .shaderRead
        desc.storageMode = .shared
        guard let texture = device.makeTexture(descriptor: desc) else { return nil }
        texture.replace(
            region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0,
            withBytes: coverage, bytesPerRow: width
        )
        return texture
    }
}

private final class BundleToken {}
