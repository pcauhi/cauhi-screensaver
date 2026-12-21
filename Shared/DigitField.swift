// The hero background of cauhi.com, ported to Swift: a grid of binary digits lit by
// "worms" that crawl it like circuit traces and fade out behind them.
//
// The site's cursor push, springs and free particles are left out: a screen
// saver has no cursor, and without a pusher the springs never move.

import Foundation

struct DigitFieldConstants {
    /// Grid cell in CSS px on the site; points here.
    static let cellPoints: Double = 15
    /// One worm step every 55 ms.
    static let stepMs: Double = 55
    /// Brightness kept after one second (bright *= 0.42 ^ seconds).
    static let decayPerSecond: Double = 0.42
    /// Cells below this brightness are not drawn.
    static let litThreshold: Float = 0.03
    /// About one stream per 150 cells.
    static let cellsPerWorm: Double = 150
    /// The site primes the field with 60 steps before the first frame.
    static let primeSteps = 60
    /// The site caps a frame's dt at 64 ms.
    static let maxFrameMs: Double = 64
}

/// The six digit colours, left to right across the screen.
let fieldColors: [(UInt8, UInt8, UInt8)] = [
    (0x79, 0x59, 0xF8), // #7959f8
    (0xA7, 0x8B, 0xFA), // #a78bfa
    (0xC0, 0x84, 0xFC), // #c084fc
    (0xE8, 0x79, 0xF9), // #e879f9
    (0x60, 0xA5, 0xFA), // #60a5fa
    (0x5E, 0xEA, 0xD4), // #5eead4
]

/// One cell as the GPU reads it: 4 bytes.
struct PackedCell {
    var bright: Float16
    var glyph: UInt8
    var color: UInt8
}

final class DigitField {
    private struct Worm {
        var c: Int
        var r: Int
        var dc: Int
        var dr: Int
        var life: Int
        var color: Int
    }

    private(set) var cols = 0
    private(set) var rows = 0
    private var bright: [Float] = []
    private var glyph: [UInt8] = []
    private var color: [UInt8] = []
    private var worms: [Worm] = []
    private var clock: Double = 0
    private var rng = SystemRandomNumberGenerator()

    private func random() -> Double { Double.random(in: 0..<1, using: &rng) }

    func resize(cols: Int, rows: Int) {
        self.cols = max(1, cols)
        self.rows = max(1, rows)
        let n = self.cols * self.rows
        bright = [Float](repeating: 0, count: n)
        glyph = [UInt8](repeating: 0, count: n)
        color = [UInt8](repeating: 0, count: n)
        clock = 0
        let count = Int((Double(n) / DigitFieldConstants.cellsPerWorm).rounded())
        worms = (0..<count).map { _ in spawn() }
    }

    private func spawn() -> Worm {
        let c = Int(floor(random() * Double(cols)))
        let bands = fieldColors.count
        let band = min(bands - 1, max(0, Int(floor(Double(c) / Double(cols) * Double(bands) + (random() - 0.5) * 2))))
        let vertical = random() < 0.7
        return Worm(
            c: c,
            r: Int(floor(random() * Double(rows))),
            dc: vertical ? 0 : (random() < 0.5 ? -1 : 1),
            dr: vertical ? 1 : 0,
            life: 6 + Int(floor(random() * 26)),
            color: band
        )
    }

    private func step() {
        for i in worms.indices {
            var w = worms[i]
            let index = w.r * cols + w.c
            bright[index] = 1
            glyph[index] = random() < 0.5 ? 0 : 1
            color[index] = UInt8(w.color)
            if random() < 0.12 {
                // Turn a corner, like a trace on a circuit board.
                let vertical = w.dr != 0
                w.dr = vertical ? 0 : 1
                w.dc = vertical ? (random() < 0.5 ? -1 : 1) : 0
            }
            w.c += w.dc
            w.r += w.dr
            w.life -= 1
            if w.life <= 0 || w.c < 0 || w.c >= cols || w.r >= rows {
                w = spawn()
            }
            worms[i] = w
        }
    }

    private func decay(_ seconds: Double) {
        let keep = Float(pow(DigitFieldConstants.decayPerSecond, seconds))
        bright.withUnsafeMutableBufferPointer { b in
            for i in b.indices { b[i] *= keep }
        }
    }

    func prime(_ steps: Int) {
        for _ in 0..<steps {
            step()
            decay(DigitFieldConstants.stepMs / 1000)
        }
    }

    /// Advance by `ms` milliseconds of (already speed-scaled) time.
    func advance(ms: Double) {
        clock += ms
        while clock > DigitFieldConstants.stepMs {
            clock -= DigitFieldConstants.stepMs
            step()
        }
        decay(ms / 1000)
    }

    /// Write every cell into `out` (cols * rows entries) for the GPU.
    func pack(into out: UnsafeMutablePointer<PackedCell>) {
        let n = cols * rows
        bright.withUnsafeBufferPointer { b in
            glyph.withUnsafeBufferPointer { g in
                color.withUnsafeBufferPointer { c in
                    for i in 0..<n {
                        let v = b[i]
                        out[i] = PackedCell(
                            bright: Float16(v > DigitFieldConstants.litThreshold ? min(1, v) : 0),
                            glyph: g[i],
                            color: c[i]
                        )
                    }
                }
            }
        }
    }
}
