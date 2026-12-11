// Dalnok Gate's editor, in the same white-plastic and black-glass kit as the other effect editors. Three screens:
//   • Hysteresis: the gate's static behaviour, exactly as the engine switches it. Closed (at Range) until the key
//     reaches the threshold, open (0 dB) until it falls below threshold − hysteresis. The measured point is the
//     last block's input peak against the gain it actually got (output − input). Drag: left/right sets the
//     threshold, up/down the range.
//   • Key: the input level over the last four seconds against the open and close lines, with the time the
//     processor reported the gate closing (its reduction meter) shaded underneath.
//   • Envelope model: the gain the processor's recursion produces when the key opens the gate for five attack
//     constants and then drops below the close level: attack, hold, then release toward the floor. A picture of the
//     settings, labelled as such. The self-test compares it with the engine's per-sample loop.
// With a sidechain key the tapped input isn't what the gate listens to, so the measured point is hidden and the key
// screen says so. Parameter edits go through the C API like every editor (plug-in parameter undo is engine work).
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import DalnokEngine

/// The Gate's parameters as the engine defines them (engine/src/fx/time_fx.cpp, gateParams).
enum GateParams {
    typealias Spec = CompressorParams.Spec
    static let threshold = Spec(id: 0, min: -80, max: 0, scale: .linear)
    static let range = Spec(id: 1, min: -100, max: 0, scale: .linear)
    static let attack = Spec(id: 2, min: 0.01, max: 100, scale: .log)
    static let hold = Spec(id: 3, min: 0, max: 500, scale: .linear)
    static let release = Spec(id: 4, min: 1, max: 2000, scale: .log)
    static let hysteresis = Spec(id: 5, min: 0, max: 12, scale: .linear)
    static let reduction = Spec(id: 6, min: 0, max: 100, scale: .linear)

    struct Settings: Equatable {
        var threshold = -40.0, range = -100.0, attackMs = 0.5, holdMs = 20.0, releaseMs = 100.0, hysteresis = 3.0
        /// The level the gate closes below (dB).
        var close: Double { threshold - max(0, hysteresis) }
        /// The closed gain (linear): Range, or silence at −100 dB as the engine treats it.
        var floor: Double { range <= -100 ? 0 : pow(10, range / 20) }
        /// The key is held over the threshold for five attack constants (99% open), then drops.
        var onMs: Double { max(0.01, attackMs) * 5 }
        var releaseSpanMs: Double { max(1, releaseMs) * 5 }
        var windowMs: Double { onMs + holdMs + releaseSpanMs }
    }

    /// Gain (linear) at `t` ms: the closed form of the engine's per-sample one-pole recursion (gain += coef·(target −
    /// gain), coef = 1 − e^(−1/(τ·rate))), starting closed. Open while the key is over the threshold and for Hold
    /// after it drops, then released toward the floor.
    static func gain(at t: Double, _ s: Settings) -> Double {
        let a = max(0.01, s.attackMs), r = max(1, s.releaseMs), f = s.floor
        func rising(_ t: Double) -> Double { 1 - (1 - f) * exp(-t / a) }
        if t <= s.onMs + s.holdMs { return rising(max(0, t)) }
        let g = rising(s.onMs + s.holdMs)
        return f + (g - f) * exp(-(t - s.onMs - s.holdMs) / r)
    }
}

@MainActor
final class GateEditor: NSView, NativePluginEditor {
    static let preferredSize = CGSize(width: 900, height: 560)
    static let module = CGSize(width: 820, height: 470)
    let engine: Engine
    let slot: Int32
    private(set) var dials: [(id: UInt32, view: SpaceDial)] = []
    let loop = GateLoopView()
    let key = GateKeyView()
    let envelope = GateEnvelopeView()
    private var timer: Timer?
    private var scale: CGFloat = 1
    private var origin = CGPoint.zero
    /// Reduction the processor reports now (dB, positive): the deepest gain in its last block.
    private(set) var reduction: Double = 0
    /// The name of the track keying the gate, nil when it listens to its own input.
    private(set) var keySource: String?

    init(engine: Engine, slot: Int32) {
        self.engine = engine
        self.slot = slot
        super.init(frame: CGRect(origin: .zero, size: Self.preferredSize))
        identifier = NSUserInterfaceItemIdentifier("gate-editor")
        appearance = NSAppearance(named: .aqua)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Gate")
        typealias P = GateParams
        let row: [(P.Spec, String, DialPicture, NSColor)] = [
            (P.threshold, "Threshold", .arc, Space.orange), (P.hysteresis, "Hysteresis", .arc, Space.amber), (P.range, "Range", .arc, Space.orange),
            (P.attack, "Attack", .rings, Space.blue), (P.hold, "Hold", .rings, Space.ice), (P.release, "Release", .rings, Space.blue),
        ]
        for (spec, name, picture, accent) in row {
            let id = spec.id
            guard let p = parameter(id) else { continue }
            let d = SpaceDial(name: name, picture: picture)
            d.defaultValue = p.default_value
            d.value = p.value
            d.accent = accent
            d.identifier = NSUserInterfaceItemIdentifier("gate-dial-\(id)")
            d.setAccessibilityLabel("Gate \(fixedString(p.title))")
            d.toolTip = "\(fixedString(p.title)): drag up or down (⇧ for fine), double-click for the default"
            d.valueText = { [weak self] in self?.parameter(id).map { Self.display($0) } ?? "" }
            d.onChange = { [weak self] v in self?.set(id, v) }
            addSubview(d)
            dials.append((id, d))
        }
        loop.onDrag = { [weak self] dThreshold, dRange in self?.dragLoop(dThreshold, dRange) }
        for v in [loop, key, envelope] { addSubview(v) }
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
    static let loopRect = CGRect(x: 26, y: 62, width: 264, height: 264)
    static let keyRect = CGRect(x: 310, y: 62, width: 484, height: 156)
    static let envelopeRect = CGRect(x: 310, y: 230, width: 484, height: 96)
    static let dialY: CGFloat = 352
    override func layout() {
        super.layout()
        scale = min(1.3, min((bounds.width - 40) / Self.module.width, (bounds.height - 40) / Self.module.height))
        origin = CGPoint(x: (bounds.width - Self.module.width * scale) / 2, y: (bounds.height - Self.module.height * scale) / 2)
        place(loop, Self.loopRect.insetBy(dx: 6, dy: 6))
        place(key, Self.keyRect.insetBy(dx: 6, dy: 6))
        place(envelope, Self.envelopeRect.insetBy(dx: 6, dy: 6))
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
    func plain(_ s: GateParams.Spec) -> Double { CompressorParams.plain(s, parameter(s.id)?.value ?? 0) }
    func set(_ id: UInt32, _ normalized: Double) {
        dalnok_plugin_set_parameter(engine.handle, slot, id, normalized)
        refresh()
    }

    /// Dragging on the hysteresis screen: threshold and range, both in dB.
    private func dragLoop(_ dThreshold: Double, _ dRange: Double) {
        typealias P = GateParams
        if dThreshold != 0 { set(P.threshold.id, CompressorParams.normalized(P.threshold, plain(P.threshold) + dThreshold)) }
        if dRange != 0 { set(P.range.id, CompressorParams.normalized(P.range, plain(P.range) + dRange)) }
    }

    /// The track whose signal keys this gate, if any (the slot's own track is found by scanning; the editor only has the slot).
    private func sidechainSource() -> String? {
        let h = engine.handle
        for i in 0..<dalnok_track_count(h) {
            let t = dalnok_track_at(h, i)
            for j in 0..<dalnok_track_plugin_count(h, t) {
                var p = DalnokPluginSlotInfo()
                guard dalnok_track_plugin_info(h, t, j, &p) == DALNOK_OK, p.id == slot else { continue }
                let source = dalnok_plugin_sidechain(h, t, slot)
                guard source != 0 else { return nil }
                var info = DalnokTrackInfo()
                return dalnok_track_info(h, source, &info) == DALNOK_OK ? fixedString(info.name) : "another track"
            }
        }
        return nil
    }

    func refresh() {
        typealias P = GateParams
        let s = GateParams.Settings(threshold: plain(P.threshold), range: plain(P.range), attackMs: plain(P.attack), holdMs: plain(P.hold),
                                    releaseMs: plain(P.release), hysteresis: plain(P.hysteresis))
        loop.settings = s
        key.settings = s
        envelope.settings = s
        let source = sidechainSource()
        if source != keySource { keySource = source; loop.keyed = source != nil; key.keySource = source }
        for (id, d) in dials where !d.dragging { d.value = parameter(id)?.value ?? d.value }
        loop.setAccessibilityValue(String(format: "opens at %.1f dB, closes below %.1f dB, range %@", s.threshold, s.close,
                                          s.range <= -100 ? "silence" : String(format: "%.0f dB", s.range)))
        needsDisplay = true
    }

    func tick() {
        refresh()
        typealias P = GateParams
        let r = CompressorParams.plain(P.reduction, parameter(P.reduction.id)?.value ?? 0)
        var inBuf = [Float](repeating: 0, count: 1_024), outBuf = inBuf
        let n = Int(dalnok_plugin_tap(engine.handle, slot, &inBuf, &outBuf, 1_024))
        func peakDb(_ x: [Float]) -> Double {
            guard n > 0 else { return -.infinity }
            let p = x.prefix(n).reduce(Float(0)) { max($0, abs($1)) }
            return p > 0 ? 20 * log10(Double(p)) : -.infinity
        }
        push(inDb: peakDb(inBuf), outDb: peakDb(outBuf), reduction: r)
    }

    /// One reading into the screens (also used by the self-test).
    func push(inDb: Double, outDb: Double, reduction: Double) {
        self.reduction = reduction
        loop.push(inDb: inDb, gainDb: inDb.isFinite ? (outDb.isFinite ? outDb - inDb : -120) : .nan)
        key.push(levelDb: inDb, reduction: reduction)
        needsDisplay = true
        setAccessibilityValue(reduction < 1 ? "open" : String(format: "closing, %.0f dB of reduction", reduction))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        Space.field(ctx, bounds)
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: scale, y: scale)
        Space.plastic(ctx, Space.rounded(CGRect(origin: .zero, size: Self.module), 26))
        Space.text("GATE", CGRect(x: 28, y: 22, width: 300, height: 22), font: Space.font(15, .regular), color: Space.ink, align: .left, kern: 4)
        let open = reduction < 1
        Space.lamp(ctx, CGPoint(x: Self.module.width - 34, y: 33), open ? Space.ice : Space.orange, lit: true, intensity: open ? 0.7 : 1)
        Space.text(open ? "OPEN" : String(format: "CLOSED  −%.0f dB", min(reduction, 99)), CGRect(x: Self.module.width - 260, y: 25, width: 210, height: 18),
                   font: open ? Space.font(9, .bold) : Space.mono(13), color: open ? Space.inkDim : Space.ink, align: .right, kern: open ? 1.5 : 0)
        for r in [Self.loopRect, Self.keyRect, Self.envelopeRect] {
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

/// The gain axis of the gate screens: 0 dB at the top down to the floor (Range, or "−∞" for silence).
private func gateAxisFloor(_ s: GateParams.Settings) -> Double { s.range <= -100 ? -84 : min(-12, s.range - 6) }

/// Input level → gain: the two branches and the two switching levels, with the measured point and its trail.
@MainActor
final class GateLoopView: NSView {
    var settings = GateParams.Settings() { didSet { if settings != oldValue { needsDisplay = true } } }
    /// A sidechain keys the gate: the tapped input isn't the key, so no measured point is drawn.
    var keyed = false { didSet { if keyed != oldValue { trail.removeAll(); needsDisplay = true } } }
    /// Measured (input dB, gain dB), newest last.
    private(set) var trail: [(Double, Double)] = []
    var onDrag: ((Double, Double) -> Void)?
    private var last: CGPoint?
    static let range = (-80.0, 0.0)

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Gate hysteresis")
        toolTip = "Drag left or right to set the threshold, up or down to set the range"
    }
    required init?(coder: NSCoder) { fatalError() }

    func push(inDb: Double, gainDb: Double) {
        if !keyed, inDb.isFinite, inDb > Self.range.0, gainDb.isFinite { trail.append((inDb, gainDb)) } else if !trail.isEmpty { trail.removeFirst() }
        if trail.count > 24 { trail.removeFirst(trail.count - 24) }
        needsDisplay = true
    }
    func x(_ db: Double) -> CGFloat { CGFloat((min(Self.range.1, max(Self.range.0, db)) - Self.range.0) / (Self.range.1 - Self.range.0)) * bounds.width }
    func y(_ gainDb: Double) -> CGFloat {
        let lo = gateAxisFloor(settings), top: CGFloat = 16, h = bounds.height - 16 - top
        return top + CGFloat((0 - max(lo, min(0, gainDb))) / (0 - lo)) * h
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let s = settings, w = bounds.width, h = bounds.height
        ctx.setLineWidth(0.5)
        for db in stride(from: -72.0, through: 0, by: 12) {
            ctx.setStrokeColor(Space.hex(0xffffff, 0.07).cgColor)
            ctx.move(to: CGPoint(x: x(db), y: 0)); ctx.addLine(to: CGPoint(x: x(db), y: h)); ctx.strokePath()
            Space.text("\(Int(db))", CGRect(x: x(db) + 2, y: h - 13, width: 26, height: 10), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.45), align: .left)
        }
        // The hysteresis band: between the close and open levels the gate keeps whatever state it's in.
        let a = x(s.close), b = x(s.threshold)
        ctx.setFillColor(Space.amber.withAlphaComponent(0.1).cgColor); ctx.fill(CGRect(x: a, y: 0, width: max(1, b - a), height: h - 14))
        let top = y(0), bottom = y(s.range <= -100 ? -200 : s.range)
        // Closed branch (rising key): floor until the threshold, then up. Open branch (falling key): 0 dB until the close level, then down.
        let closed = CGMutablePath(); closed.move(to: CGPoint(x: 0, y: bottom)); closed.addLine(to: CGPoint(x: b, y: bottom)); closed.addLine(to: CGPoint(x: b, y: top))
        let opened = CGMutablePath(); opened.move(to: CGPoint(x: w, y: top)); opened.addLine(to: CGPoint(x: a, y: top)); opened.addLine(to: CGPoint(x: a, y: bottom))
        Space.glowStroke(ctx, opened, Space.ice, width: 1.6, bloom: 0.6)
        Space.glowStroke(ctx, closed, Space.orange, width: 2)
        func arrow(_ p: CGPoint, up: Bool, _ c: NSColor) {
            let d: CGFloat = up ? -1 : 1, path = CGMutablePath()
            path.move(to: CGPoint(x: p.x - 4, y: p.y - 4 * d)); path.addLine(to: p); path.addLine(to: CGPoint(x: p.x + 4, y: p.y - 4 * d))
            ctx.addPath(path); ctx.setStrokeColor(c.cgColor); ctx.setLineWidth(1.4); ctx.strokePath()
        }
        arrow(CGPoint(x: b, y: (top + bottom) / 2 - 6), up: true, Space.orange)
        if b - a > 6 { arrow(CGPoint(x: a, y: (top + bottom) / 2 + 6), up: false, Space.ice) }
        Space.text(String(format: "OPEN %.1f", s.threshold), CGRect(x: min(b + 3, w - 66), y: 3, width: 64, height: 10), font: Space.mono(8), color: Space.orange, align: .left)
        if s.hysteresis > 0 {
            Space.text(String(format: "CLOSE %.1f", s.close), CGRect(x: max(2, a - 70), y: bottom - 14, width: 67, height: 10), font: Space.mono(8), color: Space.ice, align: .right)
        }
        Space.text(s.range <= -100 ? "RANGE −∞" : String(format: "RANGE %.0f", s.range), CGRect(x: 4, y: bottom + 3, width: 80, height: 10),
                   font: Space.mono(8), color: Space.hex(0xffffff, 0.6), align: .left)
        if keyed {
            Space.text("KEYED BY SIDECHAIN", CGRect(x: 0, y: h / 2 - 5, width: w, height: 11), font: Space.font(8, .bold), color: Space.hex(0xffffff, 0.45), align: .center, kern: 1.2)
        }
        for (i, (inDb, gainDb)) in trail.enumerated() {
            let age = CGFloat(i + 1) / CGFloat(trail.count)
            Space.glowDot(ctx, CGPoint(x: x(inDb), y: y(gainDb)), i == trail.count - 1 ? 3.6 : 1.6, Space.ice, intensity: age * age)
        }
    }

    override func mouseDown(with event: NSEvent) { last = convert(event.locationInWindow, from: nil) }
    override func mouseDragged(with event: NSEvent) {
        guard let p0 = last else { return }
        let p = convert(event.locationInWindow, from: nil)
        last = p
        let fine = event.modifierFlags.contains(.shift) ? 0.25 : 1
        let dbPerX = (Self.range.1 - Self.range.0) / Double(max(1, bounds.width))
        let dbPerY = -gateAxisFloor(settings) / Double(max(1, bounds.height - 32))
        onDrag?(Double(p.x - p0.x) * dbPerX * fine, -Double(p.y - p0.y) * dbPerY * fine) // flipped: down lowers the range
    }
    override func mouseUp(with event: NSEvent) { last = nil }
}

/// The input level over four seconds (30 readings a second) against the open and close levels, with the processor's
/// reported closing shaded along the bottom.
@MainActor
final class GateKeyView: NSView {
    var settings = GateParams.Settings() { didSet { if settings != oldValue { needsDisplay = true } } }
    var keySource: String? { didSet { needsDisplay = true } }
    private(set) var levels: [Double] = []
    private(set) var reductions: [Double] = []
    static let capacity = 120, floorDb = -80.0
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Input level and gate state")
    }
    required init?(coder: NSCoder) { fatalError() }
    func push(levelDb: Double, reduction: Double) {
        levels.append(levelDb.isFinite ? max(Self.floorDb, levelDb) : Self.floorDb)
        reductions.append(max(0, reduction))
        if levels.count > Self.capacity { levels.removeFirst(levels.count - Self.capacity); reductions.removeFirst(reductions.count - Self.capacity) }
        let closed = reductions.filter { $0 >= 1 }.count
        setAccessibilityValue(String(format: "input %.0f dB, closed %d of the last %d readings", levels.last ?? Self.floorDb, closed, reductions.count))
        needsDisplay = true
    }
    func y(_ db: Double) -> CGFloat { 4 + CGFloat((0 - max(Self.floorDb, min(0, db))) / -Self.floorDb) * (bounds.height - 34) }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, h = bounds.height, s = settings
        ctx.setLineWidth(0.5)
        for db in [-60.0, -40, -20] {
            ctx.setStrokeColor(Space.hex(0xffffff, 0.07).cgColor)
            ctx.move(to: CGPoint(x: 0, y: y(db))); ctx.addLine(to: CGPoint(x: w, y: y(db))); ctx.strokePath()
            Space.text("\(Int(db))", CGRect(x: 4, y: y(db) - 11, width: 30, height: 10), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.4), align: .left)
        }
        // Open and close levels.
        ctx.setStrokeColor(Space.orange.withAlphaComponent(0.7).cgColor); ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: 0, y: y(s.threshold))); ctx.addLine(to: CGPoint(x: w, y: y(s.threshold))); ctx.strokePath()
        if s.hysteresis > 0 {
            ctx.setStrokeColor(Space.ice.withAlphaComponent(0.6).cgColor); ctx.setLineDash(phase: 0, lengths: [3, 3])
            ctx.move(to: CGPoint(x: 0, y: y(s.close))); ctx.addLine(to: CGPoint(x: w, y: y(s.close))); ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
        }
        let laneY = h - 26, laneH: CGFloat = 8
        let caption = keySource.map { "INPUT · THE KEY IS \($0.uppercased())'S SIDECHAIN" } ?? "INPUT LEVEL · 4 s"
        Space.text(caption, CGRect(x: 0, y: h - 13, width: w - 4, height: 11), font: Space.font(8, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1.2)
        // Legend for the lane: a swatch, then what it marks.
        ctx.setFillColor(Space.orange.withAlphaComponent(0.6).cgColor); ctx.fill(CGRect(x: 4, y: h - 10, width: 12, height: 6))
        Space.text("GATE CLOSED", CGRect(x: 20, y: h - 13, width: 90, height: 11), font: Space.font(8, .bold), color: Space.hex(0xffffff, 0.45), align: .left, kern: 1.2)
        guard levels.count > 1 else { return }
        let dx = w / CGFloat(Self.capacity - 1), x0 = w - CGFloat(levels.count - 1) * dx
        // The reported state: a lane lit where the processor took 1 dB or more.
        for (i, r) in reductions.enumerated() where r >= 1 {
            ctx.setFillColor(Space.orange.withAlphaComponent(0.25 + 0.5 * CGFloat(min(1, r / 40))).cgColor)
            ctx.fill(CGRect(x: x0 + CGFloat(i) * dx - dx / 2, y: laneY, width: dx, height: laneH))
        }
        let line = CGMutablePath()
        for (i, db) in levels.enumerated() {
            let p = CGPoint(x: x0 + CGFloat(i) * dx, y: y(db))
            if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
        }
        Space.glowStroke(ctx, line, Space.ice, width: 1.4, bloom: 0.6)
    }
}

/// Attack, hold and release from the engine's own recursion, each stage on its own time scale.
@MainActor
final class GateEnvelopeView: NSView {
    var settings = GateParams.Settings() { didSet { if settings != oldValue { needsDisplay = true; describe() } } }
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Gate envelope: attack, hold and release")
        describe()
    }
    required init?(coder: NSCoder) { fatalError() }
    private func describe() {
        let s = settings
        setAccessibilityValue(String(format: "attack %.2f ms, hold %.0f ms, release %.0f ms", s.attackMs, s.holdMs, s.releaseMs))
    }
    /// Stage widths: attack 30%, hold 20% (none without Hold), release the rest.
    func stages(_ w: CGFloat) -> (attack: CGFloat, hold: CGFloat) {
        settings.holdMs > 0 ? (w * 0.3, w * 0.2) : (w * 0.35, 0)
    }
    func xPos(_ t: Double, _ w: CGFloat) -> CGFloat {
        let s = settings, (a, hd) = stages(w)
        if t <= s.onMs { return CGFloat(t / s.onMs) * a }
        if t <= s.onMs + s.holdMs { return a + CGFloat((t - s.onMs) / max(1e-9, s.holdMs)) * hd }
        return a + hd + CGFloat((t - s.onMs - s.holdMs) / s.releaseSpanMs) * (w - a - hd)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let s = settings, w = bounds.width, h = bounds.height - 14, top: CGFloat = 16
        let (a, hd) = stages(w), lo = gateAxisFloor(s)
        if hd > 0 { ctx.setFillColor(Space.hex(0xffffff, 0.05).cgColor); ctx.fill(CGRect(x: a, y: 0, width: hd, height: h)) }
        ctx.setStrokeColor(Space.hex(0xffffff, 0.12).cgColor); ctx.setLineWidth(0.5)
        for x in [a, a + hd] where x > 0 { ctx.move(to: CGPoint(x: x, y: 0)); ctx.addLine(to: CGPoint(x: x, y: h)); ctx.strokePath() }
        func y(_ g: Double) -> CGFloat {
            let db = g > 0 ? 20 * log10(g) : -200
            return top + CGFloat((0 - max(lo, min(0, db))) / (0 - lo)) * (h - top - 3)
        }
        let path = CGMutablePath()
        let spans: [(Double, Double)] = [(0, s.onMs), (s.onMs, s.onMs + s.holdMs), (s.onMs + s.holdMs, s.windowMs)]
        var first = true
        for (t0, t1) in spans where t1 > t0 {
            for i in 0...80 {
                let t = t0 + (t1 - t0) * Double(i) / 80, p = CGPoint(x: xPos(t, w), y: y(GateParams.gain(at: t, s)))
                if first { path.move(to: p); first = false } else { path.addLine(to: p) }
            }
        }
        Space.glowStroke(ctx, path, Space.blue, width: 1.6, bloom: 0.7)
        let font = Space.mono(8), ms = CompressorEnvelopeView.ms
        Space.text("ATTACK " + ms(s.attackMs), CGRect(x: 6, y: h + 2, width: a - 8, height: 11), font: font, color: Space.ice, align: .left)
        if hd > 0 { Space.text("HOLD " + ms(s.holdMs), CGRect(x: a + 6, y: h + 2, width: hd - 8, height: 11), font: font, color: Space.ice, align: .left) }
        Space.text("RELEASE " + ms(s.releaseMs) + "  ·  " + ms(s.releaseSpanMs), CGRect(x: a + hd + 6, y: h + 2, width: w - a - hd - 8, height: 11),
                   font: font, color: Space.ice, align: .left)
        Space.text("ENVELOPE MODEL · KEY OPENS, THEN DROPS", CGRect(x: 0, y: 2, width: w - 4, height: 11), font: Space.font(8, .bold),
                   color: Space.hex(0xffffff, 0.45), align: .right, kern: 1.2)
    }
}
