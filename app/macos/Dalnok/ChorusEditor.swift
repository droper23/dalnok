// Dalnok Chorus's editor, in the white-plastic and black-glass kit. The engine's chorus is two delay lines whose times
// swing in opposite directions on one sine LFO (delay ± depth), each mixed half dry and half wet at 100 %. Screens:
//   • Image: the plug-in's measured stereo output as a goniometer (vertical = mid, horizontal = side) with its
//     correlation, so you see a mono source being widened.
//   • Comb: dry + delayed is a comb filter whose notches sit at odd multiples of 1/(2·delay). The response is
//     exact for any fixed delay; drawn at the centre and at the sweep's two ends, it shows where the notches travel.
//   • Sweep: the left and right delay times over one LFO cycle, exact. (The LFO's live phase isn't reported, so no
//     moving marker is drawn.) Drag: up/down sets the depth, left/right the centre delay.
// Parameter edits go through the C API like every editor (plug-in parameter undo is engine work).
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import DalnokEngine

/// The Chorus's parameters (engine/src/fx/mix_fx.cpp, chorusParams) and its exact pictures.
enum ChorusParams {
    typealias Spec = CompressorParams.Spec
    static let rate = Spec(id: 0, min: 0.05, max: 5, scale: .log)
    static let depth = Spec(id: 1, min: 0, max: 10, scale: .linear)
    static let delay = Spec(id: 2, min: 1, max: 30, scale: .linear)
    static let mix = Spec(id: 3, min: 0, max: 100, scale: .linear)

    struct Settings: Equatable { var rateHz = 0.6, depthMs = 3.0, delayMs = 12.0, mix = 50.0, rate = 48000.0 }
    /// Delay (ms) of a side at LFO phase `phase` (0…1): the right side runs half a cycle behind, as Chorus::process
    /// does, clamped to the line like the engine (one sample to 50 ms).
    static func delayMs(phase: Double, right: Bool, _ s: Settings) -> Double {
        let d = s.delayMs + s.depthMs * sin(2 * .pi * (phase + (right ? 0.5 : 0)))
        return min(max(d, 1000 / s.rate), 50)
    }
    /// |H| at `hz` for a fixed delay: dry + mix·(½(dry + delayed) − dry) = (1 − m/2) + (m/2)·e^(−jωd).
    static func combDb(_ hz: Double, delayMs: Double, mix: Double) -> Double {
        let m = min(max(mix / 100, 0), 1), w = 2 * Double.pi * hz * delayMs / 1000
        let re = 1 - m / 2 + m / 2 * cos(w), im = -m / 2 * sin(w)
        return 10 * log10(max(re * re + im * im, 1e-12))
    }
}

@MainActor
final class ChorusEditor: NSView, NativePluginEditor {
    static let preferredSize = CGSize(width: 900, height: 560)
    static let module = CGSize(width: 820, height: 470)
    let engine: Engine
    let slot: Int32
    private(set) var dials: [(id: UInt32, view: SpaceDial)] = []
    let image = StereoImageView()
    let comb = ChorusCombView()
    let sweep = ChorusSweepView()
    private var timer: Timer?
    private var scale: CGFloat = 1
    private var origin = CGPoint.zero
    private var started = Date()

    init(engine: Engine, slot: Int32) {
        self.engine = engine
        self.slot = slot
        super.init(frame: CGRect(origin: .zero, size: Self.preferredSize))
        identifier = NSUserInterfaceItemIdentifier("chorus-editor")
        appearance = NSAppearance(named: .aqua)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Chorus")
        typealias P = ChorusParams
        for (spec, name, picture, accent) in [(P.rate, "Rate", DialPicture.orbit, Space.blue), (P.depth, "Depth", .rings, Space.ice),
                                              (P.delay, "Delay", .rings, Space.blue), (P.mix, "Mix", .blend, Space.orange)] {
            let id = spec.id
            guard let p = parameter(id) else { continue }
            let d = SpaceDial(name: name, picture: picture)
            d.defaultValue = p.default_value
            d.value = p.value
            d.accent = accent
            d.identifier = NSUserInterfaceItemIdentifier("chorus-dial-\(id)")
            d.setAccessibilityLabel("Chorus \(fixedString(p.title))")
            d.toolTip = "\(fixedString(p.title)): drag up or down (⇧ for fine), double-click for the default"
            d.valueText = { [weak self] in self?.parameter(id).map { Self.display($0) } ?? "" }
            d.onChange = { [weak self] v in self?.set(id, v) }
            addSubview(d)
            dials.append((id, d))
        }
        sweep.onDrag = { [weak self] dDelay, dDepth in self?.drag(dDelay, dDepth) }
        for v in [image, comb, sweep] { addSubview(v) }
        refresh()
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }

    private(set) var editorActive = false
    func setEditorActive(_ active: Bool) {
        guard active != editorActive else { return }
        editorActive = active
        timer?.invalidate()
        timer = nil
        guard active else { return }
        refresh()
        timer = Timer.scheduledTimer(withTimeInterval: 1.0 / 30, repeats: true) { [weak self] _ in MainActor.assumeIsolated { self?.tick() } }
    }

    // MARK: Layout

    private func place(_ v: NSView, _ r: CGRect) {
        v.frame = CGRect(x: origin.x + r.minX * scale, y: origin.y + r.minY * scale, width: r.width * scale, height: r.height * scale)
        v.bounds = CGRect(origin: .zero, size: r.size)
    }
    static let imageRect = CGRect(x: 26, y: 62, width: 264, height: 264)
    static let combRect = CGRect(x: 310, y: 62, width: 484, height: 156)
    static let sweepRect = CGRect(x: 310, y: 230, width: 484, height: 96)
    static let dialY: CGFloat = 352
    override func layout() {
        super.layout()
        scale = min(1.3, min((bounds.width - 40) / Self.module.width, (bounds.height - 40) / Self.module.height))
        origin = CGPoint(x: (bounds.width - Self.module.width * scale) / 2, y: (bounds.height - Self.module.height * scale) / 2)
        place(image, Self.imageRect.insetBy(dx: 6, dy: 6))
        place(comb, Self.combRect.insetBy(dx: 6, dy: 6))
        place(sweep, Self.sweepRect.insetBy(dx: 6, dy: 6))
        let size = SpaceDial.size, step = (Self.module.width - 32) / CGFloat(max(1, dials.count))
        for (i, (_, d)) in dials.enumerated() {
            place(d, CGRect(x: 16 + step * (CGFloat(i) + 0.5) - size.width / 2, y: Self.dialY, width: size.width, height: size.height))
        }
    }

    // MARK: Engine

    private func parameter(_ id: UInt32) -> DalnokPluginParameter? {
        var p = DalnokPluginParameter()
        return dalnok_plugin_parameter(engine.handle, slot, Int32(id), &p) == DALNOK_OK ? p : nil
    }
    private static func display(_ p: DalnokPluginParameter) -> String {
        let d = fixedString(p.display), u = fixedString(p.units)
        return u.isEmpty || d.contains(u) ? d : "\(d) \(u)"
    }
    func plain(_ s: ChorusParams.Spec) -> Double { CompressorParams.plain(s, parameter(s.id)?.value ?? 0) }
    func set(_ id: UInt32, _ normalized: Double) {
        dalnok_plugin_set_parameter(engine.handle, slot, id, normalized)
        refresh()
    }
    private func drag(_ dDelay: Double, _ dDepth: Double) {
        typealias P = ChorusParams
        if dDelay != 0 { set(P.delay.id, CompressorParams.normalized(P.delay, plain(P.delay) + dDelay)) }
        if dDepth != 0 { set(P.depth.id, CompressorParams.normalized(P.depth, plain(P.depth) + dDepth)) }
    }

    func refresh() {
        typealias P = ChorusParams
        let s = P.Settings(rateHz: plain(P.rate), depthMs: plain(P.depth), delayMs: plain(P.delay), mix: plain(P.mix),
                           rate: Double(dalnok_engine_sample_rate(engine.handle)))
        comb.settings = s
        sweep.settings = s
        for (id, d) in dials where !d.dragging { d.value = parameter(id)?.value ?? d.value }
        needsDisplay = true
    }

    func tick() {
        refresh()
        for (id, d) in dials where id == ChorusParams.rate.id { d.time = Date().timeIntervalSince(started) } // the Rate dial's moon orbits
        var l = [Float](repeating: 0, count: 1_024), r = l
        let n = Int(dalnok_plugin_tap_stereo(engine.handle, slot, &l, &r, 1_024))
        if n > 0 { image.push(Array(l.prefix(n)), Array(r.prefix(n))) }
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        Space.field(ctx, bounds)
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: scale, y: scale)
        Space.plastic(ctx, Space.rounded(CGRect(origin: .zero, size: Self.module), 26))
        Space.text("CHORUS", CGRect(x: 28, y: 22, width: 300, height: 22), font: Space.font(15, .regular), color: Space.ink, align: .left, kern: 4)
        if let c = image.correlation {
            Space.text(String(format: "CORRELATION %+.2f", c), CGRect(x: Self.module.width - 260, y: 25, width: 226, height: 16), font: Space.mono(12),
                       color: Space.ink, align: .right)
        }
        for r in [Self.imageRect, Self.combRect, Self.sweepRect] {
            Space.plinth(ctx, Space.rounded(r.insetBy(dx: -6, dy: -6), 16))
            Space.glass(ctx, Space.rounded(r, 10))
        }
        for (_, d) in dials {
            let f = d.frame, x = (f.minX - origin.x) / scale, wide = f.width / scale
            Space.text(d.valueText(), CGRect(x: x - 10, y: Self.dialY + SpaceDial.size.height - 1, width: wide + 20, height: 13), font: Space.mono(9.5),
                       color: d.dragging ? Space.orange : Space.ink, align: .center)
        }
        ctx.setFillColor(Space.hex(0x9a9ca3, 0.25).cgColor); ctx.fill(CGRect(x: 32, y: 340, width: Self.module.width - 64, height: 1))
        ctx.setFillColor(NSColor.white.cgColor); ctx.fill(CGRect(x: 32, y: 341, width: Self.module.width - 64, height: 1))
        ctx.restoreGState()
    }
}

// MARK: - Screens

/// The measured output as mid (up) against side (across), scaled to its own extent, and its correlation (Chorus, Utility).
@MainActor
final class StereoImageView: NSView {
    private(set) var left: [Float] = [], right: [Float] = []
    /// Correlation of the last window (+1 mono, 0 unrelated, −1 opposite); nil in silence.
    private(set) var correlation: Double?
    /// Optional direct manipulation (Utility: balance by x, width by y); horizontal in −1…1 per width, vertical in % per point.
    var onDrag: ((Double, Double) -> Void)?
    private var last: CGPoint?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { onDrag != nil }
    override func mouseDown(with event: NSEvent) { last = convert(event.locationInWindow, from: nil) }
    override func mouseDragged(with event: NSEvent) {
        guard let p0 = last, let onDrag else { return }
        let p = convert(event.locationInWindow, from: nil)
        last = p
        let fine = event.modifierFlags.contains(.shift) ? 0.25 : 1
        onDrag(Double(p.x - p0.x) / Double(max(1, bounds.width)) * 2 * fine, -Double(p.y - p0.y) * 0.5 * fine)
    }
    override func mouseUp(with event: NSEvent) { last = nil }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Stereo image of the output")
    }
    required init?(coder: NSCoder) { fatalError() }
    func push(_ l: [Float], _ r: [Float]) {
        left = l; right = r
        var ll = 0.0, rr = 0.0, lr = 0.0
        for i in 0..<min(l.count, r.count) { ll += Double(l[i] * l[i]); rr += Double(r[i] * r[i]); lr += Double(l[i] * r[i]) }
        correlation = ll > 1e-9 && rr > 1e-9 ? lr / (ll * rr).squareRoot() : nil
        setAccessibilityValue(correlation.map { String(format: "correlation %+.2f", $0) } ?? "silent")
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, h = bounds.height - 14, c = CGPoint(x: w / 2, y: h / 2), r = min(w, h) / 2 - 10
        ctx.setStrokeColor(Space.hex(0xffffff, 0.1).cgColor); ctx.setLineWidth(0.5)
        ctx.move(to: CGPoint(x: c.x, y: c.y - r)); ctx.addLine(to: CGPoint(x: c.x, y: c.y + r))
        ctx.move(to: CGPoint(x: c.x - r, y: c.y)); ctx.addLine(to: CGPoint(x: c.x + r, y: c.y))
        ctx.move(to: CGPoint(x: c.x - r * 0.7, y: c.y - r * 0.7)); ctx.addLine(to: CGPoint(x: c.x + r * 0.7, y: c.y + r * 0.7))
        ctx.move(to: CGPoint(x: c.x + r * 0.7, y: c.y - r * 0.7)); ctx.addLine(to: CGPoint(x: c.x - r * 0.7, y: c.y + r * 0.7)); ctx.strokePath()
        Space.text("M", CGRect(x: c.x + 3, y: c.y - r - 2, width: 12, height: 10), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.4), align: .left)
        Space.text("L", CGRect(x: c.x - r * 0.7 - 12, y: c.y - r * 0.7 - 4, width: 10, height: 10), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.4), align: .right)
        Space.text("R", CGRect(x: c.x + r * 0.7 + 2, y: c.y - r * 0.7 - 4, width: 10, height: 10), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.4), align: .left)
        let extent = zip(left, right).reduce(Float(0)) { max($0, abs($1.0 + $1.1), abs($1.1 - $1.0)) }
        ctx.saveGState(); ctx.clip(to: CGRect(x: 0, y: 0, width: w, height: h)); defer { ctx.restoreGState() }
        if extent > 1e-5 {
            let k = r / CGFloat(extent)
            for (l, rv) in zip(left, right) {
                let p = CGPoint(x: c.x + CGFloat(rv - l) * k, y: c.y - CGFloat(l + rv) * k)
                ctx.setFillColor(Space.ice.withAlphaComponent(0.55).cgColor)
                ctx.fill(CGRect(x: p.x - 0.7, y: p.y - 0.7, width: 1.4, height: 1.4))
            }
        }
        ctx.restoreGState(); ctx.saveGState()
        Space.text("OUTPUT IMAGE · MEASURED", CGRect(x: 0, y: h + 2, width: w - 4, height: 11), font: Space.font(8, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1.2)
    }
}

/// The comb at the centre delay on a linear axis (about eight notches wide), with the combs at the sweep's ends
/// (delay − depth and delay + depth) between which every notch moves: notch k sits at (k + ½)/delay.
@MainActor
final class ChorusCombView: NSView {
    var settings = ChorusParams.Settings() { didSet { if settings != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Comb response and notch sweep")
    }
    required init?(coder: NSCoder) { fatalError() }
    /// The axis: 0 Hz to eight notch spacings of the centre delay, 500 Hz to 20 kHz.
    var maxHz: Double { min(20_000, max(500, 8000 / max(0.05, settings.delayMs))) }
    func x(_ hz: Double) -> CGFloat { CGFloat(hz / maxHz) * bounds.width }
    func y(_ db: Double) -> CGFloat { 18 + CGFloat(-max(-30, min(0, db)) / 30) * (bounds.height - 36) }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, h = bounds.height, s = settings, top = max(18, h - 18)
        let step = [50.0, 100, 200, 250, 500, 1000, 2000, 2500, 5000].first { maxHz / $0 <= 8 } ?? 5000
        ctx.setLineWidth(0.5)
        for f in stride(from: step, to: maxHz, by: step) {
            ctx.setStrokeColor(Space.hex(0xffffff, 0.07).cgColor)
            ctx.move(to: CGPoint(x: x(f), y: 16)); ctx.addLine(to: CGPoint(x: x(f), y: top)); ctx.strokePath()
            Space.text(f >= 1000 ? String(format: "%gk", f / 1000) : "\(Int(f))", CGRect(x: x(f) - 18, y: h - 12, width: 36, height: 10), font: Space.mono(7.5),
                       color: Space.hex(0xffffff, 0.45), align: .center)
        }
        for db in [-24.0, -12, 0] {
            ctx.setStrokeColor(Space.hex(0xffffff, db == 0 ? 0.14 : 0.07).cgColor)
            ctx.move(to: CGPoint(x: 0, y: y(db))); ctx.addLine(to: CGPoint(x: w, y: y(db))); ctx.strokePath()
            Space.text("\(Int(db))", CGRect(x: 4, y: y(db) + 1, width: 30, height: 10), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.4), align: .left)
        }
        // The comb at the sweep's two ends (shortest and longest delay): every notch moves between them each cycle.
        let short = ChorusParams.delayMs(phase: 0.75, right: false, s), long = ChorusParams.delayMs(phase: 0.25, right: false, s)
        for d in [short, long] where abs(d - s.delayMs) > 1e-6 {
            let end = CGMutablePath()
            for j in 0...600 {
                let f = maxHz * Double(j) / 600, p = CGPoint(x: x(f), y: y(ChorusParams.combDb(max(f, 0.01), delayMs: d, mix: s.mix)))
                if j == 0 { end.move(to: p) } else { end.addLine(to: p) }
            }
            ctx.addPath(end); ctx.setStrokeColor(Space.blue.withAlphaComponent(0.55).cgColor); ctx.setLineWidth(1); ctx.strokePath()
        }
        let path = CGMutablePath()
        for j in 0...600 {
            let f = maxHz * Double(j) / 600, p = CGPoint(x: x(f), y: y(ChorusParams.combDb(max(f, 0.01), delayMs: s.delayMs, mix: s.mix)))
            if j == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        Space.glowStroke(ctx, path, Space.orange, width: 1.6, bloom: 0.6)
        Space.text(String(format: "NOTCHES EVERY %.0f Hz AT %.1f ms", 1000 / s.delayMs, s.delayMs), CGRect(x: 36, y: 3, width: 260, height: 11), font: Space.mono(8),
                   color: Space.orange, align: .left)
        Space.text("COMB · CENTRE AND SWEEP ENDS", CGRect(x: 0, y: 3, width: w - 6, height: 11), font: Space.font(8, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1.2)
    }
}

/// One LFO cycle of the two delay times, exact.
@MainActor
final class ChorusSweepView: NSView {
    var settings = ChorusParams.Settings() { didSet { if settings != oldValue { needsDisplay = true; describe() } } }
    var onDrag: ((Double, Double) -> Void)?
    private var last: CGPoint?
    static let msRange = (0.0, 42.0)
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Delay sweep, left and right")
        toolTip = "Drag up or down to set the depth, left or right to set the delay"
        describe()
    }
    required init?(coder: NSCoder) { fatalError() }
    private func describe() {
        let s = settings
        setAccessibilityValue(String(format: "%.1f to %.1f ms every %.2f s", s.delayMs - s.depthMs, s.delayMs + s.depthMs, 1 / max(0.01, s.rateHz)))
    }
    func y(_ ms: Double) -> CGFloat { 4 + CGFloat((Self.msRange.1 - min(Self.msRange.1, max(0, ms))) / Self.msRange.1) * (bounds.height - 22) }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, h = bounds.height, s = settings
        ctx.setLineWidth(0.5)
        for ms in [10.0, 20, 30, 40] {
            ctx.setStrokeColor(Space.hex(0xffffff, 0.07).cgColor)
            ctx.move(to: CGPoint(x: 0, y: y(ms))); ctx.addLine(to: CGPoint(x: w, y: y(ms))); ctx.strokePath()
            Space.text("\(Int(ms))", CGRect(x: 4, y: y(ms) - 10, width: 30, height: 10), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.4), align: .left)
        }
        for (right, color) in [(false, Space.orange), (true, Space.ice)] {
            let path = CGMutablePath()
            for i in 0...200 {
                let p = CGPoint(x: CGFloat(i) / 200 * w, y: y(ChorusParams.delayMs(phase: Double(i) / 200, right: right, s)))
                if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
            }
            Space.glowStroke(ctx, path, color, width: 1.5, bloom: 0.6)
        }
        let period = 1 / max(0.01, s.rateHz)
        Space.text("ONE CYCLE " + (period >= 1 ? String(format: "%.2f s", period) : String(format: "%.0f ms", period * 1000)) + " · DELAY ms",
                   CGRect(x: 0, y: h - 13, width: w - 6, height: 11), font: Space.font(8, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1.2)
        Space.text("LEFT", CGRect(x: 34, y: h - 13, width: 40, height: 11), font: Space.font(8, .bold), color: Space.orange, align: .left, kern: 1.2)
        Space.text("RIGHT", CGRect(x: 72, y: h - 13, width: 50, height: 11), font: Space.font(8, .bold), color: Space.ice, align: .left, kern: 1.2)
    }
    override func mouseDown(with event: NSEvent) { last = convert(event.locationInWindow, from: nil) }
    override func mouseDragged(with event: NSEvent) {
        guard let p0 = last else { return }
        let p = convert(event.locationInWindow, from: nil)
        last = p
        let fine = event.modifierFlags.contains(.shift) ? 0.25 : 1, msPerY = Self.msRange.1 / Double(max(1, bounds.height - 22))
        onDrag?(Double(p.x - p0.x) / Double(max(1, bounds.width)) * 30 * fine, -Double(p.y - p0.y) * msPerY * fine)
    }
    override func mouseUp(with event: NSEvent) { last = nil }
}
