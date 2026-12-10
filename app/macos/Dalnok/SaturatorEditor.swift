// Dalnok Saturator's editor: what the curve does to a sound. The processor (engine/src/fx/mix_fx.cpp) drives the input
// into one of three shapers (soft: tanh; hard: clip at ±1; tube: tanh with the negative side squashed, which adds even
// harmonics), then a one-pole tone filter and the output gain.
//   • Curve: the shaper at the current drive and output, exactly; the dots are the last block's measured input and
//     output samples (after tone and mix, so they spread from the curve when those are in play).
//   • Harmonics: the first nine harmonics the curve makes from a sine at the measured input peak (−6 dBFS while nothing
//     plays), computed from the curve itself: even ones amber, odd ones blue, with the total harmonic distortion.
// Type is chosen with three keys. Same hardware family as the other native editors; polling only while active.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import DalnokEngine

enum SaturatorParams {
    typealias Spec = CompressorParams.Spec
    static let drive = Spec(id: 0, min: 0, max: 36, scale: .linear)
    static let type: UInt32 = 1
    static let tone = Spec(id: 2, min: 1000, max: 20000, scale: .log)
    static let output = Spec(id: 3, min: -36, max: 12, scale: .linear)
    static let mix = Spec(id: 4, min: 0, max: 100, scale: .linear)
    static let types = ["SOFT", "HARD", "TUBE"]

    /// The engine's shaper for `type` (0 soft, 1 hard, 2 tube) on an already-driven sample.
    static func shape(_ d: Double, type: Int) -> Double {
        switch type {
        case 1: return min(max(d, -1), 1)
        case 2: return d >= 0 ? tanh(d) : tanh(d * 0.7) / 0.7 * 0.9
        default: return tanh(d)
        }
    }
    /// Harmonic levels (dB relative to the fundamental, harmonics 2…n) and THD (%) for a sine of `amplitude`.
    static func harmonics(amplitude: Double, driveDb: Double, type: Int, count: Int = 9) -> (levels: [Double], thd: Double) {
        let n = 2048, g = pow(10, driveDb / 20)
        var mags = [Double](repeating: 0, count: count + 1)
        var y = [Double](repeating: 0, count: n)
        for i in 0..<n { y[i] = shape(amplitude * sin(2 * Double.pi * Double(i) / Double(n)) * g, type: type) }
        for k in 1...count {
            var re = 0.0, im = 0.0
            for i in 0..<n { let a = 2 * Double.pi * Double(k * i) / Double(n); re += y[i] * cos(a); im -= y[i] * sin(a) }
            mags[k] = 2 * sqrt(re * re + im * im) / Double(n)
        }
        let f = max(mags[1], 1e-12)
        let levels = (2...count).map { mags[$0] > 1e-9 ? 20 * log10(mags[$0] / f) : -120 }
        let thd = sqrt((2...count).reduce(0.0) { $0 + mags[$1] * mags[$1] }) / f * 100
        return (levels, thd)
    }
}

@MainActor
final class SaturatorEditor: NSView, NativePluginEditor {
    static let preferredSize = CGSize(width: 880, height: 600)
    static let module = CGSize(width: 800, height: 520)
    let engine: Engine
    let slot: Int32
    let curve = SaturatorCurveView()
    let harmonics = SaturatorHarmonicsView()
    private(set) var dials: [(id: UInt32, view: SpaceDial)] = []
    private(set) var typeKeys: [SpaceSwitch] = []
    private var timer: Timer?
    private var scale: CGFloat = 1
    private var origin = CGPoint.zero
    /// Measured input peak (linear), held briefly; nil while nothing plays.
    private var inputPeak: Double?

    init(engine: Engine, slot: Int32) {
        self.engine = engine
        self.slot = slot
        super.init(frame: CGRect(origin: .zero, size: Self.preferredSize))
        identifier = NSUserInterfaceItemIdentifier("saturator-editor")
        appearance = NSAppearance(named: .aqua)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Saturator")
        typealias P = SaturatorParams
        for (spec, name, picture, accent) in [(P.drive, "Drive", DialPicture.arc, Space.orange), (P.tone, "Tone", .spectrum, Space.amber),
                                              (P.output, "Output", .bipolar, Space.orange), (P.mix, "Mix", .blend, Space.orange)] {
            let id = spec.id
            guard let p = parameter(id) else { continue }
            let d = SpaceDial(name: name, picture: picture)
            d.defaultValue = p.default_value
            d.value = p.value
            d.accent = accent
            d.identifier = NSUserInterfaceItemIdentifier("saturator-dial-\(id)")
            d.setAccessibilityLabel("Saturator \(fixedString(p.title))")
            d.toolTip = "\(fixedString(p.title)): drag up or down (⇧ for fine), double-click for the default"
            d.valueText = { [weak self] in self?.parameter(id).map { Self.display($0) } ?? "" }
            d.onChange = { [weak self] v in self?.set(id, v) }
            addSubview(d)
            dials.append((id, d))
        }
        for (i, title) in P.types.enumerated() {
            let key = SpaceSwitch(title: title)
            key.identifier = NSUserInterfaceItemIdentifier("saturator-type-\(i)")
            key.setAccessibilityLabel("\(title.capitalized) saturation")
            key.toolTip = ["Soft: a smooth curve, odd harmonics that grow gently",
                           "Hard: clips flat at full scale, bright and edgy",
                           "Tube: one side squashed more than the other, adding even harmonics"][i]
            key.onPress = { [weak self] in self?.set(P.type, Double(i) / 2) }
            addSubview(key)
            typeKeys.append(key)
        }
        curve.onDrag = { [weak self] dDb in
            guard let self else { return }
            self.set(P.drive.id, CompressorParams.normalized(P.drive, self.plain(P.drive) + dDb))
        }
        for v in [curve, harmonics] as [NSView] { addSubview(v) }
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
    func plain(_ s: SaturatorParams.Spec) -> Double { CompressorParams.plain(s, parameter(s.id)?.value ?? 0) }
    var type: Int { Int(((parameter(SaturatorParams.type)?.value ?? 0) * 2).rounded()) }
    func set(_ id: UInt32, _ normalized: Double) {
        dalnok_plugin_set_parameter(engine.handle, slot, id, min(max(normalized, 0), 1))
        refresh()
    }

    func refresh() {
        typealias P = SaturatorParams
        let drive = plain(P.drive), out = plain(P.output), t = type
        curve.settings = .init(driveDb: drive, outputDb: out, type: t)
        let amplitude = inputPeak ?? 0.5
        let h = P.harmonics(amplitude: amplitude, driveDb: drive, type: t)
        harmonics.settings = .init(levels: h.levels, thd: h.thd, referenceDb: 20 * log10(amplitude), measured: inputPeak != nil)
        for (i, k) in typeKeys.enumerated() { k.isSelected = i == t; k.isOn = i == t }
        for (id, d) in dials where !d.dragging { d.value = parameter(id)?.value ?? d.value }
        needsDisplay = true
    }

    func tick() {
        var inBuf = [Float](repeating: 0, count: 512), outBuf = inBuf
        let n = Int(dalnok_plugin_tap(engine.handle, slot, &inBuf, &outBuf, 512))
        let peak = n > 0 ? Double(inBuf.prefix(n).reduce(Float(0)) { max($0, abs($1)) }) : 0
        inputPeak = peak > 0.001 ? min(1, peak) : nil
        curve.samples = n > 0 && inputPeak != nil ? Array(zip(inBuf.prefix(n), outBuf.prefix(n)).enumerated().filter { $0.offset % 4 == 0 }.map { (Double($0.element.0), Double($0.element.1)) }) : []
        refresh()
    }

    // MARK: Layout and drawing

    private func place(_ v: NSView, _ r: CGRect) {
        v.frame = CGRect(x: origin.x + r.minX * scale, y: origin.y + r.minY * scale, width: r.width * scale, height: r.height * scale)
        v.bounds = CGRect(origin: .zero, size: r.size)
    }
    static let curveRect = CGRect(x: 26, y: 60, width: 274, height: 274)
    static let harmonicsRect = CGRect(x: 316, y: 60, width: 458, height: 274)
    override func layout() {
        super.layout()
        scale = min(1.3, min((bounds.width - 40) / Self.module.width, (bounds.height - 40) / Self.module.height))
        origin = CGPoint(x: (bounds.width - Self.module.width * scale) / 2, y: (bounds.height - Self.module.height * scale) / 2)
        place(curve, Self.curveRect.insetBy(dx: 6, dy: 6))
        place(harmonics, Self.harmonicsRect.insetBy(dx: 6, dy: 6))
        let kw = SpaceSwitch.size.width - 20
        for (i, k) in typeKeys.enumerated() { place(k, CGRect(x: 36, y: 368 + CGFloat(i) * 40, width: kw, height: SpaceSwitch.size.height)) }
        let size = SpaceDial.size, step: CGFloat = 140
        for (i, (_, d)) in dials.enumerated() { place(d, CGRect(x: 190 + step * CGFloat(i), y: 366, width: size.width, height: size.height)) }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        Space.field(ctx, bounds)
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: scale, y: scale)
        Space.plastic(ctx, Space.rounded(CGRect(origin: .zero, size: Self.module), 26))
        Space.text("SATURATOR", CGRect(x: 28, y: 22, width: 300, height: 22), font: Space.font(15, .regular), color: Space.ink, align: .left, kern: 4)
        Space.text(String(format: "%@  ·  THD %.1f %%", SaturatorParams.types[min(2, max(0, curve.settings.type))], harmonics.settings.thd),
                   CGRect(x: Self.module.width - 420, y: 26, width: 370, height: 16), font: Space.font(9, .bold), color: Space.inkDim, align: .right, kern: 1.4)
        Space.lamp(ctx, CGPoint(x: Self.module.width - 34, y: 33), Space.orange, lit: !curve.samples.isEmpty, intensity: CGFloat(min(1, harmonics.settings.thd / 20 + 0.3)))
        for r in [Self.curveRect, Self.harmonicsRect] {
            Space.plinth(ctx, Space.rounded(r.insetBy(dx: -6, dy: -6), 16))
            Space.glass(ctx, Space.rounded(r, 10))
        }
        for (_, d) in dials {
            let f = d.frame, x = (f.minX - origin.x) / scale, wide = f.width / scale
            Space.text(d.valueText(), CGRect(x: x - 12, y: 366 + SpaceDial.size.height - 1, width: wide + 24, height: 13), font: Space.mono(9.5),
                       color: d.dragging ? Space.orange : Space.ink, align: .center)
        }
        ctx.setFillColor(Space.hex(0x9a9ca3, 0.25).cgColor); ctx.fill(CGRect(x: 32, y: 350, width: Self.module.width - 64, height: 1))
        ctx.setFillColor(NSColor.white.cgColor); ctx.fill(CGRect(x: 32, y: 351, width: Self.module.width - 64, height: 1))
        ctx.restoreGState()
    }
}

/// Input sample → output sample: the shaper at the current drive and output gain; the measured samples as dots.
@MainActor
final class SaturatorCurveView: NSView {
    struct Settings: Equatable { var driveDb = 6.0, outputDb = 0.0, type = 0 }
    var settings = Settings() { didSet { if settings != oldValue { needsDisplay = true; describe() } } }
    var samples: [(Double, Double)] = [] { didSet { needsDisplay = true } }
    var onDrag: ((Double) -> Void)?
    private var last: CGFloat?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Saturation curve")
        toolTip = "Drag up or down to change the drive"
    }
    required init?(coder: NSCoder) { fatalError() }
    private func describe() { setAccessibilityValue(String(format: "%@, drive %.1f dB", SaturatorParams.types[min(2, max(0, settings.type))].lowercased(), settings.driveDb)) }
    /// Output for an input sample, as the processor computes it before tone and mix.
    func output(_ x: Double) -> Double { SaturatorParams.shape(x * pow(10, settings.driveDb / 20), type: settings.type) * pow(10, settings.outputDb / 20) }
    func point(_ x: Double, _ y: Double) -> CGPoint {
        let r = 1.5, w = bounds.width, h = bounds.height
        return CGPoint(x: CGFloat((x + 1) / 2) * w, y: h / 2 - CGFloat(max(-r, min(r, y)) / r) * (h / 2 - 8))
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        ctx.setLineWidth(0.5)
        for v in [-1.0, -0.5, 0, 0.5, 1] {
            ctx.setStrokeColor(Space.hex(0xffffff, v == 0 ? 0.16 : 0.06).cgColor)
            let px = point(v, 0).x, py = point(0, v).y
            ctx.move(to: CGPoint(x: px, y: 0)); ctx.addLine(to: CGPoint(x: px, y: bounds.height)); ctx.strokePath()
            ctx.move(to: CGPoint(x: 0, y: py)); ctx.addLine(to: CGPoint(x: bounds.width, y: py)); ctx.strokePath()
        }
        let unity = CGMutablePath(); unity.move(to: point(-1, -1)); unity.addLine(to: point(1, 1))
        ctx.addPath(unity); ctx.setStrokeColor(Space.hex(0xffffff, 0.18).cgColor); ctx.setLineDash(phase: 0, lengths: [3, 3]); ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
        for (x, y) in samples { Space.glowDot(ctx, point(x, y), 1.2, Space.ice, intensity: 0.5) }
        let path = CGMutablePath()
        for i in 0...200 { let x = -1 + 2 * Double(i) / 200; let p = point(x, output(x)); if i == 0 { path.move(to: p) } else { path.addLine(to: p) } }
        Space.glowStroke(ctx, path, Space.orange, width: 2, bloom: 0.8)
        Space.text("CURVE", CGRect(x: 0, y: 4, width: bounds.width - 6, height: 10), font: Space.font(7.5, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1)
        Space.text("IN", CGRect(x: bounds.width - 20, y: bounds.height / 2 + 2, width: 16, height: 10), font: Space.font(7.5, .bold), color: Space.hex(0xffffff, 0.4), align: .right)
        Space.text("OUT", CGRect(x: bounds.width / 2 + 3, y: 4, width: 30, height: 10), font: Space.font(7.5, .bold), color: Space.hex(0xffffff, 0.4), align: .left)
    }
    override func mouseDown(with event: NSEvent) { last = convert(event.locationInWindow, from: nil).y }
    override func mouseDragged(with event: NSEvent) {
        guard let l = last else { return }
        let y = convert(event.locationInWindow, from: nil).y
        onDrag?(Double(l - y) * (event.modifierFlags.contains(.shift) ? 0.03 : 0.12)) // up: more drive
        last = y
    }
    override func mouseUp(with event: NSEvent) { last = nil }
}

/// Harmonics 2–9 relative to the fundamental (0 to −90 dB): even amber, odd blue.
@MainActor
final class SaturatorHarmonicsView: NSView {
    struct Settings: Equatable { var levels: [Double] = [], thd = 0.0, referenceDb = -6.0, measured = false }
    var settings = Settings() { didSet { if settings != oldValue { needsDisplay = true; describe() } } }
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Harmonics")
    }
    required init?(coder: NSCoder) { fatalError() }
    private func describe() {
        let l = settings.levels
        setAccessibilityValue(String(format: "THD %.1f%%; 2nd %.0f dB, 3rd %.0f dB", settings.thd, l.first ?? -120, l.dropFirst().first ?? -120))
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, h = bounds.height - 44, top: CGFloat = 24
        func y(_ db: Double) -> CGFloat { top + CGFloat(min(90, max(0, -db)) / 90) * h }
        ctx.setLineWidth(0.5)
        for db in [0.0, -30, -60, -90] {
            ctx.setStrokeColor(Space.hex(0xffffff, 0.07).cgColor); ctx.move(to: CGPoint(x: 30, y: y(db))); ctx.addLine(to: CGPoint(x: w, y: y(db))); ctx.strokePath()
            Space.text("\(Int(db))", CGRect(x: 4, y: y(db) - 5, width: 24, height: 10), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.4), align: .left)
        }
        let slots = CGFloat(settings.levels.count + 1), slotW = (w - 40) / max(1, slots)
        // The fundamental for reference, then the harmonics.
        let all = [0.0] + settings.levels
        for (i, db) in all.enumerated() {
            let x = 40 + slotW * (CGFloat(i) + 0.5), n = i + 1
            let color = n == 1 ? Space.hex(0xffffff, 0.7) : n % 2 == 0 ? Space.amber : Space.blue
            let bar = CGMutablePath(); bar.move(to: CGPoint(x: x, y: y(-90))); bar.addLine(to: CGPoint(x: x, y: y(db)))
            if db > -90 { Space.glowStroke(ctx, bar, color, width: min(14, slotW * 0.16), bloom: 0.4) }
            Space.text(n == 1 ? "F" : "\(n)", CGRect(x: x - 10, y: y(-90) + 10, width: 20, height: 10), font: Space.mono(8), color: color, align: .center)
        }
        let ref = settings.measured ? String(format: "SINE AT INPUT PEAK %.0f dBFS", settings.referenceDb) : "SINE AT −6 dBFS"
        Space.text("HARMONICS OF THE CURVE · " + ref, CGRect(x: 0, y: 2, width: w - 6, height: 10), font: Space.font(7.5, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1)
        Space.text("EVEN", CGRect(x: 36, y: 2, width: 40, height: 10), font: Space.font(7.5, .bold), color: Space.amber, align: .left)
        Space.text("ODD", CGRect(x: 76, y: 2, width: 40, height: 10), font: Space.font(7.5, .bold), color: Space.blue, align: .left)
    }
}
