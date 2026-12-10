// Dalnok Limiter's editor: gain staging you can follow left to right. The processor (engine/src/fx/mix_fx.cpp) adds
// Gain, then a look-ahead brickwall holds every peak at or under the Ceiling, recovering at the Release rate.
//   • Staircase: the measured input peak, the same plus Gain (what would come out without the limiter), the Ceiling
//     across everything, the measured output peak, and the reduction the processor reports.
//   • Reduction history: that reported reduction over the last four seconds.
//   • Mix loudness: the master output's live loudness and true peak (the engine's EBU R128 meter for the whole mix,
//     labelled as such: it is the master, not this plug-in, so it matters most with the Limiter last on the master).
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import DalnokEngine

enum LimiterParams {
    typealias Spec = CompressorParams.Spec
    static let gain = Spec(id: 0, min: 0, max: 24, scale: .linear)
    static let ceiling = Spec(id: 1, min: -12, max: 0, scale: .linear)
    static let release = Spec(id: 2, min: 10, max: 1000, scale: .log)
    static let reduction = Spec(id: 3, min: 0, max: 40, scale: .linear)
}

@MainActor
final class LimiterEditor: NSView, NativePluginEditor {
    static let preferredSize = CGSize(width: 860, height: 580)
    static let module = CGSize(width: 780, height: 500)
    let engine: Engine
    let slot: Int32
    let stairs = LimiterStairsView()
    let history = CompressorHistoryView()
    let loudness = LimiterLoudnessView()
    private(set) var dials: [(id: UInt32, view: SpaceDial)] = []
    private var timer: Timer?
    private var scale: CGFloat = 1
    private var origin = CGPoint.zero

    init(engine: Engine, slot: Int32) {
        self.engine = engine
        self.slot = slot
        super.init(frame: CGRect(origin: .zero, size: Self.preferredSize))
        identifier = NSUserInterfaceItemIdentifier("limiter-editor")
        appearance = NSAppearance(named: .aqua)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Limiter")
        typealias P = LimiterParams
        for (spec, name, picture, accent) in [(P.gain, "Gain", DialPicture.arc, Space.orange), (P.ceiling, "Ceiling", .arc, Space.ice),
                                              (P.release, "Release", .arc, Space.blue)] {
            let id = spec.id
            guard let p = parameter(id) else { continue }
            let d = SpaceDial(name: name, picture: picture)
            d.defaultValue = p.default_value
            d.value = p.value
            d.accent = accent
            d.identifier = NSUserInterfaceItemIdentifier("limiter-dial-\(id)")
            d.setAccessibilityLabel("Limiter \(fixedString(p.title))")
            d.toolTip = "\(fixedString(p.title)): drag up or down (⇧ for fine), double-click for the default"
            d.valueText = { [weak self] in self?.parameter(id).map { Self.display($0) } ?? "" }
            d.onChange = { [weak self] v in self?.set(id, v) }
            addSubview(d)
            dials.append((id, d))
        }
        stairs.onDragCeiling = { [weak self] dDb in
            guard let self else { return }
            self.set(P.ceiling.id, CompressorParams.normalized(P.ceiling, self.plain(P.ceiling) + dDb))
        }
        loudness.onReset = { [weak self] in self.map { dalnok_loudness_reset($0.engine.handle) } }
        for v in [stairs, history, loudness] as [NSView] { addSubview(v) }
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

    private func parameter(_ id: UInt32) -> DalnokPluginParameter? {
        var p = DalnokPluginParameter()
        return dalnok_plugin_parameter(engine.handle, slot, Int32(id), &p) == DALNOK_OK ? p : nil
    }
    private static func display(_ p: DalnokPluginParameter) -> String {
        let d = fixedString(p.display), u = fixedString(p.units)
        return u.isEmpty || d.contains(u) ? d : "\(d) \(u)"
    }
    func plain(_ s: LimiterParams.Spec) -> Double { CompressorParams.plain(s, parameter(s.id)?.value ?? 0) }
    func set(_ id: UInt32, _ normalized: Double) {
        dalnok_plugin_set_parameter(engine.handle, slot, id, min(max(normalized, 0), 1))
        refresh()
    }

    func refresh() {
        stairs.gainDb = plain(LimiterParams.gain)
        stairs.ceilingDb = plain(LimiterParams.ceiling)
        for (id, d) in dials where !d.dragging { d.value = parameter(id)?.value ?? d.value }
        needsDisplay = true
    }

    func tick() {
        refresh()
        var inBuf = [Float](repeating: 0, count: 1_024), outBuf = inBuf
        let n = Int(dalnok_plugin_tap(engine.handle, slot, &inBuf, &outBuf, 1_024))
        func peakDb(_ x: [Float]) -> Double {
            let p = x.prefix(max(0, n)).reduce(Float(0)) { max($0, abs($1)) }
            return p > 0 ? 20 * log10(Double(p)) : -90
        }
        let gr = plain(LimiterParams.reduction)
        stairs.push(inDb: n > 0 ? peakDb(inBuf) : -90, outDb: n > 0 ? peakDb(outBuf) : -90, reduction: gr)
        history.push(gr)
        var l = DalnokLoudness()
        dalnok_loudness_live(engine.handle, &l)
        loudness.reading = l
    }

    // MARK: Layout and drawing

    private func place(_ v: NSView, _ r: CGRect) {
        v.frame = CGRect(x: origin.x + r.minX * scale, y: origin.y + r.minY * scale, width: r.width * scale, height: r.height * scale)
        v.bounds = CGRect(origin: .zero, size: r.size)
    }
    static let stairsRect = CGRect(x: 26, y: 60, width: 380, height: 276)
    static let historyRect = CGRect(x: 422, y: 60, width: 332, height: 130)
    static let loudnessRect = CGRect(x: 422, y: 206, width: 332, height: 130)
    override func layout() {
        super.layout()
        scale = min(1.3, min((bounds.width - 40) / Self.module.width, (bounds.height - 40) / Self.module.height))
        origin = CGPoint(x: (bounds.width - Self.module.width * scale) / 2, y: (bounds.height - Self.module.height * scale) / 2)
        place(stairs, Self.stairsRect.insetBy(dx: 6, dy: 6))
        place(history, Self.historyRect.insetBy(dx: 6, dy: 6))
        place(loudness, Self.loudnessRect.insetBy(dx: 6, dy: 6))
        let size = SpaceDial.size
        for (i, (_, d)) in dials.enumerated() { place(d, CGRect(x: 150 + CGFloat(i) * 190, y: 366, width: size.width, height: size.height)) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        Space.field(ctx, bounds)
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: scale, y: scale)
        Space.plastic(ctx, Space.rounded(CGRect(origin: .zero, size: Self.module), 26))
        Space.text("LIMITER", CGRect(x: 28, y: 22, width: 300, height: 22), font: Space.font(15, .regular), color: Space.ink, align: .left, kern: 4)
        let gr = stairs.reduction
        Space.text(gr >= 0.1 ? String(format: "GR −%.1f dB", gr) : "NOT LIMITING", CGRect(x: Self.module.width - 300, y: 24, width: 250, height: 18),
                   font: gr >= 0.1 ? Space.mono(13) : Space.font(9, .bold), color: gr >= 0.1 ? Space.ink : Space.inkDim, align: .right, kern: gr >= 0.1 ? 0 : 1.5)
        Space.lamp(ctx, CGPoint(x: Self.module.width - 34, y: 33), Space.orange, lit: gr >= 0.1, intensity: CGFloat(min(1, 0.4 + gr / 6)))
        for r in [Self.stairsRect, Self.historyRect, Self.loudnessRect] {
            Space.plinth(ctx, Space.rounded(r.insetBy(dx: -6, dy: -6), 16))
            Space.glass(ctx, Space.rounded(r, 10))
        }
        for (_, d) in dials {
            let f = d.frame, x = (f.minX - origin.x) / scale, wide = f.width / scale
            Space.text(d.valueText(), CGRect(x: x - 12, y: 366 + SpaceDial.size.height - 1, width: wide + 24, height: 13), font: Space.mono(9.5),
                       color: d.dragging ? Space.orange : Space.ink, align: .center)
        }
        ctx.setFillColor(Space.hex(0x9a9ca3, 0.25).cgColor); ctx.fill(CGRect(x: 32, y: 352, width: Self.module.width - 64, height: 1))
        ctx.setFillColor(NSColor.white.cgColor); ctx.fill(CGRect(x: 32, y: 353, width: Self.module.width - 64, height: 1))
        ctx.restoreGState()
    }
}

/// Input → +Gain → Ceiling → Output: four columns on one dB scale (−30 to +12 dBFS) with the ceiling line across.
@MainActor
final class LimiterStairsView: NSView {
    var gainDb = 0.0 { didSet { if gainDb != oldValue { needsDisplay = true } } }
    var ceilingDb = -0.3 { didSet { if ceilingDb != oldValue { needsDisplay = true; describe() } } }
    private(set) var inDb = -90.0, outDb = -90.0, reduction = 0.0
    /// Peaks held for a second so they can be read.
    private var held: (input: Double, output: Double, reduction: Double, at: Date) = (-90, -90, 0, .distantPast)
    var onDragCeiling: ((Double) -> Void)?
    private var last: CGFloat?
    static let range = (-30.0, 12.0)
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Gain staging: input, plus gain, ceiling, output")
        toolTip = "Drag up or down to move the ceiling"
        describe()
    }
    required init?(coder: NSCoder) { fatalError() }
    private func describe() {
        setAccessibilityValue(String(format: "input %.1f, with gain %.1f, ceiling %.1f, output %.1f dBFS", inDb, inDb + gainDb, ceilingDb, outDb))
    }
    func push(inDb: Double, outDb: Double, reduction: Double) {
        self.inDb = inDb; self.outDb = outDb; self.reduction = reduction
        // One hold window for all three columns, so input + gain, the reduction and the output describe the same peaks.
        if Date().timeIntervalSince(held.at) > 1 { held = (inDb, outDb, reduction, Date()) } else {
            held = (max(held.input, inDb), max(held.output, outDb), max(held.reduction, reduction), held.at)
        }
        describe()
        needsDisplay = true
    }
    func y(_ db: Double) -> CGFloat {
        let (lo, hi) = Self.range
        return 10 + CGFloat(1 - (min(hi, max(lo, db)) - lo) / (hi - lo)) * (bounds.height - 34)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, base = y(Self.range.0)
        ctx.setLineWidth(0.5)
        for db in stride(from: -30.0, through: 12, by: 6) {
            ctx.setStrokeColor(Space.hex(0xffffff, db == 0 ? 0.18 : 0.06).cgColor)
            ctx.move(to: CGPoint(x: 30, y: y(db))); ctx.addLine(to: CGPoint(x: w, y: y(db))); ctx.strokePath()
            Space.text(db > 0 ? "+\(Int(db))" : "\(Int(db))", CGRect(x: 2, y: y(db) - 5, width: 26, height: 10), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.4), align: .right)
        }
        let columns: [(String, Double, NSColor)] = [("IN", held.input, Space.hex(0xffffff, 0.75)), ("IN + GAIN", held.input + gainDb, Space.amber),
                                                    ("OUT", held.output, Space.ice)]
        let slot = (w - 40) / 4
        for (i, (label, db, color)) in columns.enumerated() {
            let x = 40 + slot * (CGFloat(i == 2 ? 3 : i) + 0.5)
            let bar = CGRect(x: x - slot * 0.22, y: y(db), width: slot * 0.44, height: max(0, base - y(db)))
            if db > Self.range.0 {
                ctx.setFillColor(color.withAlphaComponent(0.35).cgColor); ctx.fill(bar)
                ctx.setFillColor(color.cgColor); ctx.fill(CGRect(x: bar.minX, y: bar.minY, width: bar.width, height: 2))
            }
            Space.text(label, CGRect(x: x - 40, y: bounds.height - 22, width: 80, height: 10), font: Space.font(7.5, .bold), color: color, align: .center, kern: 1)
            Space.text(db > -89 ? String(format: "%.1f", db) : "–", CGRect(x: x - 40, y: bounds.height - 11, width: 80, height: 10), font: Space.mono(8), color: Space.hex(0xffffff, 0.6), align: .center)
        }
        // The limiter's column: what it removes, hanging from the ceiling.
        let lx = 40 + slot * 2.5
        if held.reduction > 0.05 {
            let r = CGRect(x: lx - slot * 0.22, y: y(ceilingDb), width: slot * 0.44, height: y(ceilingDb - held.reduction) - y(ceilingDb))
            ctx.setFillColor(Space.orange.withAlphaComponent(0.45).cgColor); ctx.fill(r)
        }
        Space.text("LIMIT · 1 s PEAK", CGRect(x: lx - 40, y: bounds.height - 22, width: 80, height: 10), font: Space.font(7.5, .bold), color: Space.orange, align: .center, kern: 1)
        Space.text(held.reduction > 0.05 ? String(format: "−%.1f", held.reduction) : "0.0", CGRect(x: lx - 40, y: bounds.height - 11, width: 80, height: 10), font: Space.mono(8), color: Space.hex(0xffffff, 0.6), align: .center)
        let ceiling = CGMutablePath(); ceiling.move(to: CGPoint(x: 30, y: y(ceilingDb))); ceiling.addLine(to: CGPoint(x: w, y: y(ceilingDb)))
        Space.glowStroke(ctx, ceiling, Space.orange, width: 1.4, bloom: 0.6)
        Space.text(String(format: "CEILING %.1f", ceilingDb), CGRect(x: w - 120, y: y(ceilingDb) - 13, width: 116, height: 10), font: Space.mono(8), color: Space.orange, align: .right)
    }
    override func mouseDown(with event: NSEvent) { last = convert(event.locationInWindow, from: nil).y }
    override func mouseDragged(with event: NSEvent) {
        guard let l = last else { return }
        let yy = convert(event.locationInWindow, from: nil).y
        let dbPerPoint = (Self.range.1 - Self.range.0) / Double(max(1, bounds.height - 34))
        onDragCeiling?(Double(l - yy) * dbPerPoint * (event.modifierFlags.contains(.shift) ? 0.25 : 1)) // up: higher
        last = yy
    }
    override func mouseUp(with event: NSEvent) { last = nil }
}

/// The master's live loudness: integrated, short-term and momentary LUFS and true peak. Click to start over.
@MainActor
final class LimiterLoudnessView: NSView {
    var reading = DalnokLoudness(momentary: -.infinity, short_term: -.infinity, integrated: -.infinity, true_peak: -.infinity,
                                 max_momentary: -.infinity, max_short_term: -.infinity) { didSet { needsDisplay = true; describe() } }
    var onReset: (() -> Void)?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.button)
        setAccessibilityLabel("Mix loudness, master output. Press to start over")
        toolTip = "The whole mix at the master output (EBU R128). Click to start a new measurement"
    }
    required init?(coder: NSCoder) { fatalError() }
    private static func v(_ x: Float) -> String { x.isFinite ? String(format: "%.1f", x).replacingOccurrences(of: "-", with: "−") : "–" }
    private func describe() {
        setAccessibilityValue("integrated \(Self.v(reading.integrated)) LUFS, short term \(Self.v(reading.short_term)), true peak \(Self.v(reading.true_peak)) dBTP")
    }
    override func draw(_ dirtyRect: NSRect) {
        let w = bounds.width
        Space.text("MIX LOUDNESS · MASTER OUTPUT", CGRect(x: 0, y: 2, width: w - 6, height: 10), font: Space.font(7.5, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1)
        Space.text(Self.v(reading.integrated), CGRect(x: 8, y: 22, width: w / 2, height: 40), font: Space.mono(30), color: Space.ice, align: .left)
        Space.text("LUFS INTEGRATED", CGRect(x: 10, y: 64, width: w / 2, height: 10), font: Space.font(7.5, .bold), color: Space.hex(0xffffff, 0.5), align: .left, kern: 1)
        let tp = reading.true_peak
        let rows: [(String, String, NSColor)] = [("SHORT TERM", Self.v(reading.short_term), Space.hex(0xffffff, 0.8)),
                                                 ("MOMENTARY", Self.v(reading.momentary), Space.hex(0xffffff, 0.8)),
                                                 ("TRUE PEAK dBTP", Self.v(tp), tp.isFinite && tp > -1 ? Space.orange : Space.hex(0xffffff, 0.8))]
        for (i, (label, value, color)) in rows.enumerated() {
            let y = 24 + CGFloat(i) * 22
            Space.text(label, CGRect(x: w / 2, y: y + 3, width: w / 2 - 70, height: 10), font: Space.font(7.5, .bold), color: Space.hex(0xffffff, 0.5), align: .left, kern: 1)
            Space.text(value, CGRect(x: w - 70, y: y, width: 62, height: 14), font: Space.mono(12), color: color, align: .right)
        }
        Space.text("CLICK TO RESET", CGRect(x: 10, y: bounds.height - 13, width: 120, height: 10), font: Space.font(7, .bold), color: Space.hex(0xffffff, 0.3), align: .left, kern: 1)
    }
    override func mouseDown(with event: NSEvent) { onReset?() }
    override func accessibilityPerformPress() -> Bool { onReset?(); return true }
}
