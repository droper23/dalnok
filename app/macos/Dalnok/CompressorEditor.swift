// Dalnok Compressor's editor: dynamics you can see. Built from the same white-plastic and black-glass hardware as the
// guitar editors, with three screens that each show something real:
//   • Transfer: the static curve (input dB → output dB) computed exactly as the engine computes it (threshold, ratio,
//     soft knee, make-up and Auto Gain), with the measured input/output peaks of the last block as a moving point
//     and its recent trail. Drag on it: left/right sets the threshold, up/down the ratio.
//   • Gain reduction: the reduction the processor reports (its read-only meter), over the last four seconds.
//   • Step response: the processor's envelope (one-pole in dB, attack while reduction deepens, release otherwise)
//     for a steady signal 12 dB over the threshold for 60% of the window, then silence. It is a picture of the
//     settings, labelled as such, not a measurement.
// Parameter edits go through the C API like every editor (plug-in parameter undo is pending in the engine; see the
// plug-in integration contract). Polling runs only while the editor is active.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import DalnokEngine

/// The Compressor's parameters as the engine defines them (engine/src/fx/compressor.cpp). The self-test compares
/// these mappings with the engine's own display text, so a change on one side can't silently drift.
enum CompressorParams {
    enum Scale { case linear, log }
    struct Spec { let id: UInt32; let min: Double; let max: Double; let scale: Scale }
    static let threshold = Spec(id: 0, min: -60, max: 0, scale: .linear)
    static let ratio = Spec(id: 1, min: 1, max: 30, scale: .log)
    static let knee = Spec(id: 2, min: 0, max: 24, scale: .linear)
    static let attack = Spec(id: 3, min: 0.05, max: 200, scale: .log)
    static let release = Spec(id: 4, min: 5, max: 5000, scale: .log)
    static let makeup = Spec(id: 5, min: -20, max: 40, scale: .linear)
    static let autoGain: UInt32 = 6, detection: UInt32 = 7, keyFilter: UInt32 = 8
    static let keyFilterFreq = Spec(id: 9, min: 20, max: 2000, scale: .log)
    static let keyListen: UInt32 = 10
    static let mix = Spec(id: 11, min: 0, max: 100, scale: .linear)
    static let gainReduction = Spec(id: 12, min: 0, max: 60, scale: .linear)

    static func plain(_ s: Spec, _ n: Double) -> Double {
        let n = min(max(n, 0), 1)
        return s.scale == .log ? s.min * pow(s.max / s.min, n) : s.min + n * (s.max - s.min)
    }
    static func normalized(_ s: Spec, _ v: Double) -> Double {
        let v = min(max(v, s.min), s.max)
        return s.scale == .log ? log(v / s.min) / log(s.max / s.min) : (v - s.min) / (s.max - s.min)
    }
    /// The engine's static curve: gain change in dB for an input level `x` dB (compressorCurve).
    static func curve(_ x: Double, threshold: Double, ratio: Double, knee: Double) -> Double {
        let over = x - threshold, slope = 1 / max(1, ratio) - 1
        if knee > 0 && 2 * abs(over) <= knee { let d = over + knee / 2; return slope * d * d / (2 * knee) }
        return over > 0 ? slope * over : 0
    }
}

@MainActor
final class CompressorEditor: NSView, NativePluginEditor {
    static let preferredSize = CGSize(width: 900, height: 600)
    static let module = CGSize(width: 820, height: 520)
    let engine: Engine
    let slot: Int32
    private(set) var dials: [(id: UInt32, view: SpaceDial)] = []
    private(set) var switches: [(id: UInt32, view: SpaceSwitch)] = []
    let transfer = CompressorTransferView()
    let history = CompressorHistoryView()
    let envelope = CompressorEnvelopeView()
    private var timer: Timer?
    private var scale: CGFloat = 1
    private var origin = CGPoint.zero
    /// Reduction the processor reports now (dB, positive).
    private(set) var reduction: Double = 0

    init(engine: Engine, slot: Int32) {
        self.engine = engine
        self.slot = slot
        super.init(frame: CGRect(origin: .zero, size: Self.preferredSize))
        identifier = NSUserInterfaceItemIdentifier("compressor-editor")
        appearance = NSAppearance(named: .aqua)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Compressor")
        typealias P = CompressorParams
        let row: [(P.Spec, String, DialPicture, NSColor)] = [
            (P.threshold, "Threshold", .arc, Space.orange), (P.ratio, "Ratio", .arc, Space.orange), (P.knee, "Knee", .arc, Space.amber),
            (P.attack, "Attack", .arc, Space.blue), (P.release, "Release", .arc, Space.blue), (P.makeup, "Make Up", .bipolar, Space.orange),
            (P.mix, "Mix", .blend, Space.orange), (P.keyFilterFreq, "SC Freq", .arc, Space.ice),
        ]
        for (spec, name, picture, accent) in row {
            let id = spec.id
            guard let p = parameter(id) else { continue }
            let d = SpaceDial(name: name, picture: picture)
            d.defaultValue = p.default_value
            d.value = p.value
            d.accent = accent
            d.identifier = NSUserInterfaceItemIdentifier("compressor-dial-\(id)")
            d.setAccessibilityLabel("Compressor \(fixedString(p.title))")
            d.toolTip = "\(fixedString(p.title)): drag up or down (⇧ for fine), double-click for the default"
            d.valueText = { [weak self] in self?.parameter(id).map { Self.display($0) } ?? "" }
            d.onChange = { [weak self] v in self?.set(id, v) }
            addSubview(d)
            dials.append((id, d))
        }
        for (id, title, help) in [(P.autoGain, "AUTO GAIN", "Auto Gain: adds back what the curve takes from a full-scale signal"),
                                  (P.detection, "RMS DETECT", "Detection: RMS (on) follows loudness; Peak (off) catches every transient"),
                                  (P.keyFilter, "SC FILTER", "Side-chain filter: high-pass the detector so bass doesn't pump the mix"),
                                  (P.keyListen, "LISTEN", "Listen to the detector signal (what the compressor hears)")] {
            let s = SpaceSwitch(title: title)
            s.toolTip = help
            s.identifier = NSUserInterfaceItemIdentifier("compressor-switch-\(id)")
            s.setAccessibilityLabel(help.components(separatedBy: ":").first ?? title)
            s.isOn = (parameter(id)?.value ?? 0) >= 0.5
            s.onPress = { [weak self, weak s] in
                guard let self, let s else { return }
                s.isOn.toggle()
                self.set(id, s.isOn ? 1 : 0)
            }
            addSubview(s)
            switches.append((id, s))
        }
        transfer.onDrag = { [weak self] dThreshold, dRatio in self?.dragCurve(dThreshold, dRatio) }
        for v in [transfer, history, envelope] { addSubview(v) }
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

    // MARK: Layout (the module at its design size, scaled to fit and centred)

    private func place(_ v: NSView, _ r: CGRect) {
        v.frame = CGRect(x: origin.x + r.minX * scale, y: origin.y + r.minY * scale, width: r.width * scale, height: r.height * scale)
        v.bounds = CGRect(origin: .zero, size: r.size)
    }
    static let transferRect = CGRect(x: 26, y: 62, width: 264, height: 264)
    static let historyRect = CGRect(x: 310, y: 62, width: 484, height: 156)
    static let envelopeRect = CGRect(x: 310, y: 230, width: 484, height: 96)
    override func layout() {
        super.layout()
        scale = min(1.3, min((bounds.width - 40) / Self.module.width, (bounds.height - 40) / Self.module.height))
        origin = CGPoint(x: (bounds.width - Self.module.width * scale) / 2, y: (bounds.height - Self.module.height * scale) / 2)
        place(transfer, Self.transferRect.insetBy(dx: 6, dy: 6))
        place(history, Self.historyRect.insetBy(dx: 6, dy: 6))
        place(envelope, Self.envelopeRect.insetBy(dx: 6, dy: 6))
        let size = SpaceDial.size, step = (Self.module.width - 32) / CGFloat(max(1, dials.count))
        for (i, (_, d)) in dials.enumerated() {
            place(d, CGRect(x: 16 + step * (CGFloat(i) + 0.5) - size.width / 2, y: 346, width: size.width, height: size.height))
        }
        let sw = SpaceSwitch.size, gap: CGFloat = 18
        let total = CGFloat(switches.count) * sw.width + CGFloat(switches.count - 1) * gap
        for (i, (_, s)) in switches.enumerated() {
            place(s, CGRect(x: (Self.module.width - total) / 2 + CGFloat(i) * (sw.width + gap), y: 468, width: sw.width, height: sw.height))
        }
    }

    // MARK: Engine

    private func parameter(_ id: UInt32) -> DalnokPluginParameter? {
        var p = DalnokPluginParameter()
        return dalnok_plugin_parameter(engine.handle, slot, Int32(id), &p) == DALNOK_OK ? p : nil
    }
    private static func display(_ p: DalnokPluginParameter) -> String {
        let d = fixedString(p.display), u = fixedString(p.units)
        if u == ":1" { return d.contains(":") ? d : "\(d):1" }
        return u.isEmpty || d.contains(u) ? d : "\(d) \(u)"
    }
    private func plain(_ s: CompressorParams.Spec) -> Double { CompressorParams.plain(s, parameter(s.id)?.value ?? 0) }
    private func on(_ id: UInt32) -> Bool { (parameter(id)?.value ?? 0) >= 0.5 }
    func set(_ id: UInt32, _ normalized: Double) {
        dalnok_plugin_set_parameter(engine.handle, slot, id, normalized)
        refresh()
    }

    /// Dragging on the transfer screen: threshold by dB, ratio in proportion (up: gentler).
    private func dragCurve(_ dThreshold: Double, _ dRatio: Double) {
        typealias P = CompressorParams
        if dThreshold != 0 { set(P.threshold.id, P.normalized(P.threshold, plain(P.threshold) + dThreshold)) }
        if dRatio != 0 { set(P.ratio.id, P.normalized(P.ratio, plain(P.ratio) * pow(2, dRatio))) }
    }

    /// The settings into the screens and controls (after any edit, and each tick).
    func refresh() {
        typealias P = CompressorParams
        let t = plain(P.threshold), r = plain(P.ratio), k = plain(P.knee), auto = on(P.autoGain)
        let makeup = plain(P.makeup) - (auto ? P.curve(0, threshold: t, ratio: r, knee: k) : 0)
        transfer.settings = .init(threshold: t, ratio: r, knee: k, makeup: makeup)
        envelope.settings = .init(attackMs: plain(P.attack), releaseMs: plain(P.release), depth: -P.curve(t + 12, threshold: t, ratio: r, knee: k))
        for (id, d) in dials where !d.dragging { d.value = parameter(id)?.value ?? d.value }
        for (id, s) in switches { s.isOn = on(id) }
        for (id, d) in dials where id == P.keyFilterFreq.id { d.alphaValue = on(P.keyFilter) ? 1 : 0.45 } // only matters while the filter is on
        transfer.setAccessibilityValue(String(format: "threshold %.1f dB, ratio %.1f to 1, knee %.0f dB", t, r, k))
        needsDisplay = true // the value readouts
    }

    func tick() {
        refresh()
        typealias P = CompressorParams
        reduction = P.plain(P.gainReduction, parameter(P.gainReduction.id)?.value ?? 0)
        var inBuf = [Float](repeating: 0, count: 1_024), outBuf = inBuf
        let n = Int(dalnok_plugin_tap(engine.handle, slot, &inBuf, &outBuf, 1_024))
        func peakDb(_ x: [Float]) -> Double {
            guard n > 0 else { return -.infinity }
            let p = x.prefix(n).reduce(Float(0)) { max($0, abs($1)) }
            return p > 0 ? 20 * log10(Double(p)) : -.infinity
        }
        push(inDb: peakDb(inBuf), outDb: peakDb(outBuf), reduction: reduction)
    }

    /// One reading into the screens (also used by the self-test to show a known state).
    func push(inDb: Double, outDb: Double, reduction: Double) {
        self.reduction = reduction
        transfer.push(inDb: inDb, outDb: outDb)
        history.push(reduction)
        let lit = CGFloat(min(1, reduction / 12))
        for (_, d) in dials { d.light = lit * 0.6 }
        needsDisplay = true
        setAccessibilityValue(String(format: "gain reduction %.1f dB", reduction))
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        Space.field(ctx, bounds)
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: scale, y: scale)
        let body = Space.rounded(CGRect(origin: .zero, size: Self.module), 26)
        Space.plastic(ctx, body)
        Space.text("COMPRESSOR", CGRect(x: 28, y: 22, width: 300, height: 22), font: Space.font(15, .regular), color: Space.ink, align: .left, kern: 4)
        let working = reduction >= 0.5
        Space.lamp(ctx, CGPoint(x: Self.module.width - 34, y: 33), Space.orange, lit: working, intensity: CGFloat(min(1, 0.4 + reduction / 10)))
        Space.text(working ? String(format: "GR −%.1f dB", reduction) : "BELOW THRESHOLD", CGRect(x: Self.module.width - 260, y: 24, width: 210, height: 18),
                   font: working ? Space.mono(13) : Space.font(9, .bold), color: working ? Space.ink : Space.inkDim, align: .right, kern: working ? 0 : 1.5)
        for (r, title) in [(Self.transferRect, "TRANSFER"), (Self.historyRect, "GAIN REDUCTION · 4 s"), (Self.envelopeRect, "STEP RESPONSE")] {
            Space.plinth(ctx, Space.rounded(r.insetBy(dx: -6, dy: -6), 16))
            let glass = Space.rounded(r, 10)
            Space.glass(ctx, glass) // no reflection or glow on data screens: nothing drawn there may look like data
            _ = title
        }
        // Each dial's value under its name (the dials themselves carry only a picture).
        for (_, d) in dials {
            let f = d.frame, x = (f.minX - origin.x) / scale, wide = f.width / scale
            Space.text(d.valueText(), CGRect(x: x - 10, y: 346 + SpaceDial.size.height - 1, width: wide + 20, height: 13), font: Space.mono(9.5),
                       color: d.dragging ? Space.orange : Space.ink, align: .center)
        }
        ctx.setFillColor(Space.hex(0x9a9ca3, 0.25).cgColor); ctx.fill(CGRect(x: 32, y: 336, width: Self.module.width - 64, height: 1))
        ctx.setFillColor(NSColor.white.cgColor); ctx.fill(CGRect(x: 32, y: 337, width: Self.module.width - 64, height: 1))
        ctx.restoreGState()
    }
}

// MARK: - Screens

/// Input dB → output dB: the static curve, unity diagonal, threshold and knee, and the measured point with its trail.
@MainActor
final class CompressorTransferView: NSView {
    struct Settings: Equatable { var threshold = -20.0, ratio = 4.0, knee = 6.0, makeup = 0.0 }
    var settings = Settings() { didSet { if settings != oldValue { needsDisplay = true } } }
    /// Measured (input, output) peaks, newest last.
    private(set) var trail: [(Double, Double)] = []
    var onDrag: ((Double, Double) -> Void)?
    private var last: CGPoint?
    static let range = (-60.0, 6.0)

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Transfer curve")
        toolTip = "Drag left or right to set the threshold, up or down to set the ratio"
    }
    required init?(coder: NSCoder) { fatalError() }

    func push(inDb: Double, outDb: Double) {
        if inDb.isFinite, inDb > Self.range.0 { trail.append((inDb, outDb.isFinite ? outDb : Self.range.0)) } else if !trail.isEmpty { trail.removeFirst() }
        if trail.count > 24 { trail.removeFirst(trail.count - 24) }
        needsDisplay = true
    }
    /// Output level (dB) on the static curve for an input level.
    func curveOut(_ x: Double) -> Double {
        x + CompressorParams.curve(x, threshold: settings.threshold, ratio: settings.ratio, knee: settings.knee) + settings.makeup
    }
    func point(_ inDb: Double, _ outDb: Double) -> CGPoint {
        let (lo, hi) = Self.range, w = bounds.width, h = bounds.height
        return CGPoint(x: CGFloat((inDb - lo) / (hi - lo)) * w, y: h - CGFloat((min(hi, max(lo, outDb)) - lo) / (hi - lo)) * h)
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let (lo, hi) = Self.range
        ctx.setLineWidth(0.5)
        for db in stride(from: -60.0, through: 0, by: 12) {
            let p = point(db, db)
            ctx.setStrokeColor(Space.hex(0xffffff, db == 0 ? 0.16 : 0.07).cgColor)
            ctx.move(to: CGPoint(x: p.x, y: 0)); ctx.addLine(to: CGPoint(x: p.x, y: bounds.height))
            ctx.move(to: CGPoint(x: 0, y: p.y)); ctx.addLine(to: CGPoint(x: bounds.width, y: p.y)); ctx.strokePath()
            if db > -60 {
                Space.text("\(Int(db))", CGRect(x: p.x + 2, y: bounds.height - 13, width: 26, height: 10), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.45), align: .left)
            }
        }
        // Unity (no compression), then the knee band and threshold.
        let unity = CGMutablePath(); unity.move(to: point(lo, lo)); unity.addLine(to: point(hi, hi))
        ctx.addPath(unity); ctx.setStrokeColor(Space.hex(0xffffff, 0.18).cgColor); ctx.setLineDash(phase: 0, lengths: [3, 3]); ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
        let s = settings
        if s.knee > 0 {
            let a = point(s.threshold - s.knee / 2, 0).x, b = point(s.threshold + s.knee / 2, 0).x
            ctx.setFillColor(Space.amber.withAlphaComponent(0.08).cgColor); ctx.fill(CGRect(x: a, y: 0, width: b - a, height: bounds.height))
        }
        let tx = point(s.threshold, 0).x
        ctx.setStrokeColor(Space.orange.withAlphaComponent(0.45).cgColor); ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: tx, y: 0)); ctx.addLine(to: CGPoint(x: tx, y: bounds.height)); ctx.strokePath()
        Space.text(String(format: "%.1f", s.threshold), CGRect(x: tx + 3, y: 4, width: 40, height: 10), font: Space.mono(8), color: Space.orange, align: .left)
        // The curve.
        let curve = CGMutablePath()
        var x = lo
        curve.move(to: point(x, curveOut(x)))
        while x < hi { x += 0.5; curve.addLine(to: point(x, curveOut(x))) }
        Space.glowStroke(ctx, curve, Space.orange, width: 2)
        Space.glowDot(ctx, point(s.threshold, curveOut(s.threshold)), 3.2, Space.orange)
        Space.text(String(format: "%.1f:1", s.ratio), CGRect(x: bounds.width - 52, y: 4, width: 46, height: 10), font: Space.mono(8), color: Space.hex(0xffffff, 0.7), align: .right)
        // The measured point: brightest now, its trail fading out.
        for (i, (inDb, outDb)) in trail.enumerated() {
            let age = CGFloat(i + 1) / CGFloat(trail.count)
            Space.glowDot(ctx, point(inDb, outDb), i == trail.count - 1 ? 3.6 : 1.6, Space.ice, intensity: age * age)
        }
    }

    override func mouseDown(with event: NSEvent) { last = convert(event.locationInWindow, from: nil) }
    override func mouseDragged(with event: NSEvent) {
        guard let p0 = last else { return }
        let p = convert(event.locationInWindow, from: nil)
        last = p
        let fine = event.modifierFlags.contains(.shift) ? 0.25 : 1
        let dbPerPoint = (Self.range.1 - Self.range.0) / Double(max(1, bounds.width))
        onDrag?(Double(p.x - p0.x) * dbPerPoint * fine, Double(p.y - p0.y) / 90 * fine) // flipped: down is a higher ratio
    }
    override func mouseUp(with event: NSEvent) { last = nil }
}

/// Reduction over the last four seconds (30 readings a second), newest on the right, deeper downward.
@MainActor
final class CompressorHistoryView: NSView {
    private(set) var readings: [Double] = []
    static let capacity = 120, floorDb = 24.0
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Gain reduction history")
    }
    required init?(coder: NSCoder) { fatalError() }
    func push(_ db: Double) {
        readings.append(max(0, db))
        if readings.count > Self.capacity { readings.removeFirst(readings.count - Self.capacity) }
        setAccessibilityValue(String(format: "now %.1f dB, deepest %.1f dB", readings.last ?? 0, readings.max() ?? 0))
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, h = bounds.height - 14
        func y(_ db: Double) -> CGFloat { CGFloat(min(db, Self.floorDb) / Self.floorDb) * h }
        ctx.setLineWidth(0.5)
        for db in [3.0, 6, 12, 24] {
            ctx.setStrokeColor(Space.hex(0xffffff, 0.07).cgColor)
            ctx.move(to: CGPoint(x: 0, y: y(db))); ctx.addLine(to: CGPoint(x: w, y: y(db))); ctx.strokePath()
            Space.text("−\(Int(db))", CGRect(x: 4, y: y(db) - 11, width: 30, height: 10), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.4), align: .left)
        }
        Space.text("GAIN REDUCTION · 4 s", CGRect(x: 0, y: h + 2, width: w - 4, height: 11), font: Space.font(8, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1.2)
        guard readings.count > 1 else { return }
        let dx = w / CGFloat(Self.capacity - 1), x0 = w - CGFloat(readings.count - 1) * dx
        let area = CGMutablePath(); area.move(to: CGPoint(x: x0, y: 0))
        let line = CGMutablePath()
        for (i, db) in readings.enumerated() {
            let p = CGPoint(x: x0 + CGFloat(i) * dx, y: y(db))
            area.addLine(to: p)
            if i == 0 { line.move(to: p) } else { line.addLine(to: p) }
        }
        area.addLine(to: CGPoint(x: w, y: 0)); area.closeSubpath()
        ctx.saveGState(); ctx.addPath(area); ctx.clip()
        ctx.drawLinearGradient(Space.gradient([Space.orange.withAlphaComponent(0.05), Space.orange.withAlphaComponent(0.4)]),
                               start: .zero, end: CGPoint(x: 0, y: y(Self.floorDb)), options: [])
        ctx.restoreGState()
        Space.glowStroke(ctx, line, Space.orange, width: 1.4, bloom: 0.6)
    }
}

/// The envelope's response to a steady signal `depth` dB over the curve for the first 60% of the window, then
/// silence: the attack falls toward the target and the release recovers, at the processor's own time constants.
@MainActor
final class CompressorEnvelopeView: NSView {
    struct Settings: Equatable { var attackMs = 10.0, releaseMs = 100.0, depth = 9.0 }
    var settings = Settings() { didSet { if settings != oldValue { needsDisplay = true; describe() } } }
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Step response of attack and release")
        describe()
    }
    required init?(coder: NSCoder) { fatalError() }
    private func describe() {
        setAccessibilityValue(String(format: "attack %.1f ms, release %.0f ms", settings.attackMs, settings.releaseMs))
    }
    /// The signal is held for five attack time constants (99% of the way), then stops for five release constants.
    var onMs: Double { settings.attackMs * 5 }
    var windowMs: Double { onMs + settings.releaseMs * 5 }
    /// Reduction (dB, positive) at time `t` ms, as the processor's one-pole envelope produces it.
    func reduction(at t: Double) -> Double {
        let d = settings.depth
        if t <= onMs { return d * (1 - exp(-t / settings.attackMs)) }
        return d * (1 - exp(-onMs / settings.attackMs)) * exp(-(t - onMs) / settings.releaseMs)
    }
    /// Two time scales side by side (attack on the left half, release on the right) so a 1 ms attack and a 2 s
    /// release are both readable; each half is labelled with its own span.
    func xPos(_ t: Double, _ w: CGFloat) -> CGFloat {
        t <= onMs ? CGFloat(t / onMs) * w / 2 : w / 2 + CGFloat((t - onMs) / (windowMs - onMs)) * w / 2
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, h = bounds.height - 14, top: CGFloat = 18
        ctx.setFillColor(Space.hex(0xffffff, 0.04).cgColor); ctx.fill(CGRect(x: 0, y: 0, width: w / 2, height: h))
        ctx.setStrokeColor(Space.hex(0xffffff, 0.12).cgColor); ctx.setLineWidth(0.5)
        ctx.move(to: CGPoint(x: w / 2, y: 0)); ctx.addLine(to: CGPoint(x: w / 2, y: h)); ctx.strokePath()
        let depth = max(settings.depth, 1)
        func y(_ r: Double) -> CGFloat { top + CGFloat(r / depth) * (h - top - 4) }
        let path = CGMutablePath()
        for i in 0...200 {
            let t = i <= 100 ? onMs * Double(i) / 100 : onMs + (windowMs - onMs) * Double(i - 100) / 100
            let p = CGPoint(x: xPos(t, w), y: y(reduction(at: t)))
            if i == 0 { path.move(to: p) } else { path.addLine(to: p) }
        }
        Space.glowStroke(ctx, path, Space.blue, width: 1.6, bloom: 0.7)
        // One time constant into each stage: 63% of the way.
        for t in [settings.attackMs, onMs + settings.releaseMs] {
            let p = CGPoint(x: xPos(t, w), y: y(reduction(at: t)))
            ctx.setStrokeColor(Space.ice.withAlphaComponent(0.6).cgColor); ctx.setLineWidth(1)
            ctx.move(to: CGPoint(x: p.x, y: p.y - 5)); ctx.addLine(to: CGPoint(x: p.x, y: p.y + 5)); ctx.strokePath()
        }
        let font = Space.mono(8)
        Space.text("ATTACK " + Self.ms(settings.attackMs) + "  ·  0–" + Self.ms(onMs), CGRect(x: 6, y: h + 2, width: w / 2 - 8, height: 11), font: font, color: Space.ice, align: .left)
        Space.text("RELEASE " + Self.ms(settings.releaseMs) + "  ·  " + Self.ms(windowMs - onMs), CGRect(x: w / 2 + 6, y: h + 2, width: w / 2 - 8, height: 11), font: font, color: Space.ice, align: .left)
        Space.text(String(format: "ENVELOPE MODEL · %.0f dB OVER THRESHOLD", 12.0), CGRect(x: 0, y: 2, width: w - 4, height: 11), font: Space.font(8, .bold),
                   color: Space.hex(0xffffff, 0.45), align: .right, kern: 1.2)
    }
    static func ms(_ v: Double) -> String { v >= 1000 ? String(format: "%.2f s", v / 1000) : v >= 10 ? String(format: "%.0f ms", v) : String(format: "%.1f ms", v) }
}

/// A small latching key in the module's plastic: its label engraved, a lamp that lights orange while on.
@MainActor
final class SpaceSwitch: NSView {
    static let size = CGSize(width: 104, height: 34)
    let title: String
    var isOn = false { didSet { if isOn != oldValue { needsDisplay = true; setAccessibilityValue(isOn ? 1 : 0) } } }
    /// A selector key (the EQ's bands): the chosen one sits pressed in, ringed in its lamp colour.
    var isSelected = false { didSet { if isSelected != oldValue { needsDisplay = true; setAccessibilitySelected(isSelected) } } }
    var lampColor = Space.orange { didSet { needsDisplay = true } }
    var onPress: (() -> Void)?
    private var down = false
    init(title: String) {
        self.title = title
        super.init(frame: CGRect(origin: .zero, size: Self.size))
        setAccessibilityElement(true)
        setAccessibilityRole(.checkBox)
        setAccessibilityValue(0)
    }
    required init?(coder: NSCoder) { fatalError() }
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let sunk = down || isSelected
        let key = Space.rounded(bounds.insetBy(dx: 3, dy: 3).offsetBy(dx: sunk ? 0.5 : 0, dy: sunk ? 1 : 0), 9)
        Space.plastic(ctx, key, lift: sunk ? 0.15 : 0.35)
        if isSelected { ctx.addPath(key); ctx.setStrokeColor(lampColor.withAlphaComponent(0.9).cgColor); ctx.setLineWidth(1.6); ctx.strokePath() }
        Space.lamp(ctx, CGPoint(x: 18, y: bounds.midY + (sunk ? 1 : 0)), lampColor, lit: isOn)
        Space.text(title, CGRect(x: 28, y: bounds.midY - 6 + (sunk ? 1 : 0), width: bounds.width - 32, height: 12), font: Space.font(8.5, .bold),
                   color: isOn || isSelected ? Space.ink : Space.inkDim, align: .left, kern: 1)
    }
    override func mouseDown(with event: NSEvent) { down = true; needsDisplay = true }
    override func mouseUp(with event: NSEvent) {
        down = false; needsDisplay = true
        if bounds.contains(convert(event.locationInWindow, from: nil)) { onPress?() }
    }
    override func accessibilityPerformPress() -> Bool { onPress?(); return true }
}
