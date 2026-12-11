// Dalnok Filter's editor, in the white-plastic and black-glass kit. The engine's filter is a topology-preserving
// state-variable filter (g = tan(π·fc/rate), k = 1/resonance), so its response is known exactly: the analog prototype
// at Ω = tan(π·f/rate)/g. Three screens, all exact or measured:
//   • Response: that curve (with Mix), the cutoff handle (drag: left/right cutoff, up/down resonance), and dots where
//     the plug-in's response is measured from the signal (output over input, only where the input has energy).
//   • Z-plane: the filter's digital poles and zeros (the bilinear map of the prototype's), moving as you turn it.
//   • Phase: the exact phase response.
// Parameter edits go through the C API like every editor (plug-in parameter undo is engine work).
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import DalnokEngine

/// The Filter's parameters (engine/src/fx/mix_fx.cpp, filterParams) and its exact response.
enum FilterParams {
    typealias Spec = CompressorParams.Spec
    static let type: UInt32 = 0 // Low-pass, High-pass, Band-pass, Notch (choice 0…3)
    static let cutoff = Spec(id: 1, min: 20, max: 20000, scale: .log)
    static let resonance = Spec(id: 2, min: 0.5, max: 20, scale: .log)
    static let mix = Spec(id: 3, min: 0, max: 100, scale: .linear)
    static let typeNames = ["LOW-PASS", "HIGH-PASS", "BAND-PASS", "NOTCH"]

    struct Settings: Equatable {
        var type = 0, cutoff = 1000.0, resonance = 0.707, mix = 100.0, rate = 48000.0
        /// As Filter::changed clamps them.
        var fc: Double { min(max(cutoff, 20), rate * 0.45) }
        var k: Double { 1 / max(0.5, resonance) }
        var g: Double { tan(Double.pi * fc / rate) }
    }
    struct Complex { var re: Double, im: Double
        static func / (a: Complex, b: Complex) -> Complex {
            let d = b.re * b.re + b.im * b.im
            return Complex(re: (a.re * b.re + a.im * b.im) / d, im: (a.im * b.re - a.re * b.im) / d)
        }
        var magnitude: Double { (re * re + im * im).squareRoot() }
        var db: Double { 20 * log10(max(magnitude, 1e-12)) }
        var degrees: Double { atan2(im, re) * 180 / .pi }
    }
    /// The response at `hz`, including Mix (dry + mix·(filtered − dry)).
    static func response(_ hz: Double, _ s: Settings) -> Complex {
        let w = tan(Double.pi * min(hz, s.rate * 0.4999) / s.rate) / s.g, k = s.k
        let d = Complex(re: 1 - w * w, im: k * w)
        let n: Complex
        switch s.type {
        case 1: n = Complex(re: -w * w, im: 0)   // high-pass: s²
        case 2: n = Complex(re: 0, im: k * w)    // band-pass, unity at the centre: k·s
        case 3: n = Complex(re: 1 - w * w, im: 0) // notch: s² + 1
        default: n = Complex(re: 1, im: 0)       // low-pass
        }
        let h = n / d, m = min(max(s.mix / 100, 0), 1)
        return Complex(re: 1 + m * (h.re - 1), im: m * h.im)
    }
    /// The filtered path's poles and zeros in the z-plane (before Mix): the prototype's, through z = (1 + g·s)/(1 − g·s).
    static func polesAndZeros(_ s: Settings) -> (poles: [Complex], zeros: [Complex]) {
        let k = s.k, g = s.g
        func z(_ sr: Double, _ si: Double) -> Complex { Complex(re: 1 + g * sr, im: g * si) / Complex(re: 1 - g * sr, im: -g * si) }
        let disc = k * k - 4
        let poles = disc >= 0 ? [z((-k + disc.squareRoot()) / 2, 0), z((-k - disc.squareRoot()) / 2, 0)]
                              : [z(-k / 2, (-disc).squareRoot() / 2), z(-k / 2, -(-disc).squareRoot() / 2)]
        let one = Complex(re: 1, im: 0), minusOne = Complex(re: -1, im: 0)
        let zeros: [Complex]
        switch s.type {
        case 1: zeros = [one, one]                     // s² → z = 1 twice
        case 2: zeros = [one, minusOne]                // s → z = 1; the missing order → z = −1
        case 3: zeros = [z(0, 1), z(0, -1)]            // s = ±j → on the unit circle at the cutoff
        default: zeros = [minusOne, minusOne]          // none finite → z = −1 twice
        }
        return (poles, zeros)
    }
}

@MainActor
final class FilterEditor: NSView, NativePluginEditor {
    static let preferredSize = CGSize(width: 940, height: 600)
    static let module = CGSize(width: 860, height: 520)
    let engine: Engine
    let slot: Int32
    private(set) var dials: [(id: UInt32, view: SpaceDial)] = []
    private(set) var typeKeys: [SpaceSwitch] = []
    let response = FilterResponseView()
    let zPlane = FilterZPlaneView()
    let phase = FilterPhaseView()
    private var analyzer: SpectrumAnalyzer?
    private var timer: Timer?
    private var scale: CGFloat = 1
    private var origin = CGPoint.zero

    init(engine: Engine, slot: Int32) {
        self.engine = engine
        self.slot = slot
        super.init(frame: CGRect(origin: .zero, size: Self.preferredSize))
        identifier = NSUserInterfaceItemIdentifier("filter-editor")
        appearance = NSAppearance(named: .aqua)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Filter")
        typealias P = FilterParams
        for (spec, name, picture, accent) in [(P.cutoff, "Cutoff", DialPicture.spectrum, Space.orange), (P.resonance, "Resonance", .arc, Space.amber),
                                              (P.mix, "Mix", .blend, Space.orange)] {
            let id = spec.id
            guard let p = parameter(id) else { continue }
            let d = SpaceDial(name: name, picture: picture)
            d.defaultValue = p.default_value
            d.value = p.value
            d.accent = accent
            d.identifier = NSUserInterfaceItemIdentifier("filter-dial-\(id)")
            d.setAccessibilityLabel("Filter \(fixedString(p.title))")
            d.toolTip = "\(fixedString(p.title)): drag up or down (⇧ for fine), double-click for the default"
            d.valueText = { [weak self] in self?.parameter(id).map { Self.display($0) } ?? "" }
            d.onChange = { [weak self] v in self?.set(id, v) }
            addSubview(d)
            dials.append((id, d))
        }
        for (i, title) in ["LOW-PASS", "HIGH-PASS", "BAND-PASS", "NOTCH"].enumerated() {
            let key = SpaceSwitch(title: title)
            key.identifier = NSUserInterfaceItemIdentifier("filter-type-\(i)")
            key.setAccessibilityLabel(title.capitalized)
            key.toolTip = ["Low-pass: keeps what's below the cutoff, 12 dB per octave", "High-pass: keeps what's above the cutoff, 12 dB per octave",
                           "Band-pass: keeps a band around the cutoff; resonance narrows it", "Notch: removes a band around the cutoff; resonance narrows it"][i]
            key.onPress = { [weak self] in self?.set(P.type, Double(i) / 3) }
            addSubview(key)
            typeKeys.append(key)
        }
        response.onDrag = { [weak self] ratio, dResonance in self?.drag(ratio, dResonance) }
        for v in [response, zPlane, phase] { addSubview(v) }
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
    static let responseRect = CGRect(x: 26, y: 60, width: 808, height: 232)
    static let zRect = CGRect(x: 26, y: 312, width: 184, height: 184)
    static let phaseRect = CGRect(x: 230, y: 312, width: 290, height: 184)
    override func layout() {
        super.layout()
        scale = min(1.3, min((bounds.width - 40) / Self.module.width, (bounds.height - 40) / Self.module.height))
        origin = CGPoint(x: (bounds.width - Self.module.width * scale) / 2, y: (bounds.height - Self.module.height * scale) / 2)
        place(response, Self.responseRect.insetBy(dx: 6, dy: 6))
        place(zPlane, Self.zRect.insetBy(dx: 6, dy: 6))
        place(phase, Self.phaseRect.insetBy(dx: 6, dy: 6))
        let size = SpaceDial.size, x0: CGFloat = 540, span = Self.module.width - 26 - x0, step = span / CGFloat(max(1, dials.count))
        for (i, (_, d)) in dials.enumerated() {
            place(d, CGRect(x: x0 + step * (CGFloat(i) + 0.5) - size.width / 2, y: 310, width: size.width, height: size.height))
        }
        let sw = CGSize(width: (span - 12) / 2, height: SpaceSwitch.size.height)
        for (i, key) in typeKeys.enumerated() {
            place(key, CGRect(x: x0 + CGFloat(i % 2) * (sw.width + 12), y: 422 + CGFloat(i / 2) * (sw.height + 10), width: sw.width, height: sw.height))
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
    func plain(_ s: FilterParams.Spec) -> Double { CompressorParams.plain(s, parameter(s.id)?.value ?? 0) }
    var typeIndex: Int { Int(((parameter(FilterParams.type)?.value ?? 0) * 3).rounded()) }
    func set(_ id: UInt32, _ normalized: Double) {
        dalnok_plugin_set_parameter(engine.handle, slot, id, normalized)
        refresh()
    }

    /// Dragging on the response: cutoff by a frequency ratio, resonance in proportion (up: more).
    private func drag(_ ratio: Double, _ dResonance: Double) {
        typealias P = FilterParams
        if ratio != 1 { set(P.cutoff.id, CompressorParams.normalized(P.cutoff, plain(P.cutoff) * ratio)) }
        if dResonance != 0 { set(P.resonance.id, CompressorParams.normalized(P.resonance, plain(P.resonance) * pow(2, dResonance))) }
    }

    func refresh() {
        typealias P = FilterParams
        let s = P.Settings(type: typeIndex, cutoff: plain(P.cutoff), resonance: plain(P.resonance), mix: plain(P.mix),
                           rate: Double(dalnok_engine_sample_rate(engine.handle)))
        response.settings = s
        zPlane.settings = s
        phase.settings = s
        for (id, d) in dials where !d.dragging { d.value = parameter(id)?.value ?? d.value }
        for (i, key) in typeKeys.enumerated() { key.isSelected = i == s.type; key.isOn = i == s.type }
        response.setAccessibilityValue(String(format: "%@ at %.0f Hz, resonance %.2f, mix %.0f%%", P.typeNames[s.type].lowercased(), s.fc, s.resonance, s.mix))
        needsDisplay = true
    }

    func tick() {
        refresh()
        var inBuf = [Float](repeating: 0, count: SpectrumAnalyzer.n), outBuf = inBuf
        guard dalnok_plugin_tap(engine.handle, slot, &inBuf, &outBuf, Int32(SpectrumAnalyzer.n)) == Int32(SpectrumAnalyzer.n) else { return }
        let a = analyzer ?? SpectrumAnalyzer()
        analyzer = a
        a.push(input: inBuf, output: outBuf)
        guard a.frames > 3 else { return }
        response.measured = Self.measuredPoints(a, rate: response.settings.rate)
    }

    /// Measured (Hz, dB) at the input spectrum's local peaks within 30 dB of its loudest, each placed at the band's
    /// power-weighted frequency. Bands beside a tone hold that tone's leakage, so their ratio is the tone's gain, not
    /// theirs: only the peaks say something true about a frequency.
    static func measuredPoints(_ a: SpectrumAnalyzer, rate: Double) -> [(Double, Double)] {
        let grid = FilterResponseView.measureAt, octaves = log2(grid[1] / grid[0])
        let bands = grid.map { a.inputBand(at: $0, rate: rate, octaves: octaves) }
        let floor = a.inputPeak * 1e-3 // 30 dB under the loudest bin (a tone spread over a wide band still clears it)
        var points: [(Double, Double)] = []
        for i in grid.indices {
            guard let b = bands[i], b.power > floor else { continue }
            let left = i > 0 ? bands[i - 1]?.power ?? 0 : 0, right = i + 1 < grid.count ? bands[i + 1]?.power ?? 0 : 0
            guard b.power >= left && b.power > right, let db = a.responseDb(at: b.centre, rate: rate, floor: 0) else { continue }
            points.append((b.centre, Double(db)))
        }
        return points
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        Space.field(ctx, bounds)
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: scale, y: scale)
        Space.plastic(ctx, Space.rounded(CGRect(origin: .zero, size: Self.module), 26))
        Space.text("FILTER", CGRect(x: 28, y: 22, width: 300, height: 22), font: Space.font(15, .regular), color: Space.ink, align: .left, kern: 4)
        let s = response.settings
        Space.text(FilterParams.typeNames[s.type] + "  ·  12 dB/OCT", CGRect(x: Self.module.width - 330, y: 26, width: 300, height: 14),
                   font: Space.font(9, .bold), color: Space.inkDim, align: .right, kern: 1.5)
        for r in [Self.responseRect, Self.zRect, Self.phaseRect] {
            Space.plinth(ctx, Space.rounded(r.insetBy(dx: -6, dy: -6), 16))
            Space.glass(ctx, Space.rounded(r, 10))
        }
        for (_, d) in dials {
            let f = d.frame, x = (f.minX - origin.x) / scale, wide = f.width / scale
            Space.text(d.valueText(), CGRect(x: x - 14, y: 310 + SpaceDial.size.height - 1, width: wide + 28, height: 13), font: Space.mono(9.5),
                       color: d.dragging ? Space.orange : Space.ink, align: .center)
        }
        ctx.restoreGState()
    }
}

// MARK: - Screens

/// The exact magnitude response on a log-frequency axis, with the cutoff handle and the measured dots.
@MainActor
final class FilterResponseView: NSView {
    var settings = FilterParams.Settings() { didSet { if settings != oldValue { needsDisplay = true } } }
    /// Measured (Hz, dB) where the input had energy.
    var measured: [(Double, Double)] = [] { didSet { needsDisplay = true } }
    static let measureAt: [Double] = (0..<72).map { 20 * pow(1000, Double($0) / 71) }
    static let dbRange = (-36.0, 24.0)
    var onDrag: ((Double, Double) -> Void)?
    private var last: CGPoint?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Filter response")
        toolTip = "Drag left or right to set the cutoff, up or down to set the resonance"
    }
    required init?(coder: NSCoder) { fatalError() }
    func x(_ hz: Double) -> CGFloat { CGFloat(log(max(hz, 20) / 20) / log(1000)) * bounds.width }
    func hz(_ x: CGFloat) -> Double { 20 * pow(1000, Double(x / max(1, bounds.width))) }
    func y(_ db: Double) -> CGFloat {
        let (lo, hi) = Self.dbRange
        return 8 + CGFloat((hi - min(hi, max(lo, db))) / (hi - lo)) * (bounds.height - 24)
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, h = bounds.height, s = settings
        ctx.setLineWidth(0.5)
        for f in [50.0, 100, 200, 500, 1000, 2000, 5000, 10000] {
            ctx.setStrokeColor(Space.hex(0xffffff, 0.07).cgColor)
            ctx.move(to: CGPoint(x: x(f), y: 0)); ctx.addLine(to: CGPoint(x: x(f), y: h - 14)); ctx.strokePath()
            Space.text(f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))", CGRect(x: x(f) - 15, y: h - 12, width: 30, height: 10), font: Space.mono(7.5),
                       color: Space.hex(0xffffff, 0.45), align: .center)
        }
        for db in [-24.0, -12, 0, 12] {
            ctx.setStrokeColor(Space.hex(0xffffff, db == 0 ? 0.16 : 0.07).cgColor)
            ctx.move(to: CGPoint(x: 0, y: y(db))); ctx.addLine(to: CGPoint(x: w, y: y(db))); ctx.strokePath()
            Space.text(db > 0 ? "+\(Int(db))" : "\(Int(db))", CGRect(x: 4, y: y(db) - 11, width: 30, height: 10), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.4), align: .left)
        }
        // The curve, filled toward 0 dB.
        let curve = CGMutablePath(), area = CGMutablePath()
        area.move(to: CGPoint(x: 0, y: y(0)))
        for i in 0...300 {
            let f = 20 * pow(1000, Double(i) / 300), p = CGPoint(x: x(f), y: y(FilterParams.response(f, s).db))
            if i == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
            area.addLine(to: p)
        }
        area.addLine(to: CGPoint(x: w, y: y(0))); area.closeSubpath()
        ctx.saveGState(); ctx.addPath(area); ctx.setFillColor(Space.orange.withAlphaComponent(0.07).cgColor); ctx.fillPath(); ctx.restoreGState()
        Space.glowStroke(ctx, curve, Space.orange, width: 2)
        // The cutoff handle on the curve, with its numbers.
        let hp = CGPoint(x: x(s.fc), y: y(FilterParams.response(s.fc, s).db))
        ctx.setStrokeColor(Space.orange.withAlphaComponent(0.35).cgColor); ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: hp.x, y: 0)); ctx.addLine(to: CGPoint(x: hp.x, y: h - 14)); ctx.strokePath()
        Space.glowDot(ctx, hp, 5, Space.orange)
        let label = (s.fc >= 1000 ? String(format: "%.2f kHz", s.fc / 1000) : String(format: "%.0f Hz", s.fc)) + String(format: "  Q %.2f", s.resonance)
        Space.text(label, CGRect(x: min(max(4, hp.x + 8), w - 330), y: 6, width: 124, height: 11), font: Space.mono(8.5), color: Space.orange, align: .left)
        // The loudest point of the curve when resonance makes a peak (low- and high-pass only).
        if s.type <= 1, s.resonance > 0.72 {
            let peak = stride(from: 0, through: 300, by: 1).map { 20 * pow(1000, Double($0) / 300) }.map { ($0, FilterParams.response($0, s).db) }.max { $0.1 < $1.1 }
            if let peak, peak.1 > 0.1 {
                Space.text(String(format: "PEAK +%.1f dB", peak.1), CGRect(x: w - 120, y: 21, width: 114, height: 11), font: Space.mono(8.5), color: Space.amber, align: .right)
            }
        }
        // Measured: what the plug-in actually did to the signal, where the signal had energy.
        for (f, db) in measured { Space.glowDot(ctx, CGPoint(x: x(f), y: y(db)), 2.4, Space.ice) }
        Space.text(measured.isEmpty ? "RESPONSE · EXACT" : "RESPONSE · EXACT  ·  ● MEASURED", CGRect(x: 0, y: 6, width: w - 6, height: 11),
                   font: Space.font(8, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1.2)
    }
    override func mouseDown(with event: NSEvent) { last = convert(event.locationInWindow, from: nil) }
    override func mouseDragged(with event: NSEvent) {
        guard let p0 = last else { return }
        let p = convert(event.locationInWindow, from: nil)
        last = p
        let fine = event.modifierFlags.contains(.shift) ? 0.25 : 1
        onDrag?(pow(hz(p.x) / hz(p0.x), fine), -Double(p.y - p0.y) / 90 * fine) // flipped: up is more resonance
    }
    override func mouseUp(with event: NSEvent) { last = nil }
}

/// The unit circle with the filter's poles (×) and zeros (○); a tick marks the cutoff's angle.
@MainActor
final class FilterZPlaneView: NSView {
    var settings = FilterParams.Settings() { didSet { if settings != oldValue { needsDisplay = true; describe() } } }
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Poles and zeros")
        describe()
    }
    required init?(coder: NSCoder) { fatalError() }
    private func describe() {
        let p = FilterParams.polesAndZeros(settings).poles.first ?? .init(re: 0, im: 0)
        setAccessibilityValue(String(format: "poles at radius %.3f", p.magnitude))
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, h = bounds.height - 14, r = min(w, h) / 2 - 12, c = CGPoint(x: w / 2, y: h / 2 + 4)
        func pt(_ z: FilterParams.Complex) -> CGPoint { CGPoint(x: c.x + CGFloat(z.re) * r, y: c.y - CGFloat(z.im) * r) }
        ctx.setStrokeColor(Space.hex(0xffffff, 0.1).cgColor); ctx.setLineWidth(0.5)
        ctx.move(to: CGPoint(x: c.x - r - 6, y: c.y)); ctx.addLine(to: CGPoint(x: c.x + r + 6, y: c.y))
        ctx.move(to: CGPoint(x: c.x, y: c.y - r - 6)); ctx.addLine(to: CGPoint(x: c.x, y: c.y + r + 6)); ctx.strokePath()
        ctx.setStrokeColor(Space.hex(0xffffff, 0.3).cgColor); ctx.setLineWidth(1)
        ctx.addEllipse(in: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r)); ctx.strokePath()
        // The cutoff's angle on the circle (2π·fc/rate), mirrored.
        let a = 2 * Double.pi * settings.fc / settings.rate
        for sign in [1.0, -1.0] {
            let u = FilterParams.Complex(re: cos(a), im: sign * sin(a)), p = pt(u)
            ctx.setStrokeColor(Space.orange.withAlphaComponent(0.5).cgColor)
            ctx.move(to: CGPoint(x: c.x + (p.x - c.x) * 0.9, y: c.y + (p.y - c.y) * 0.9)); ctx.addLine(to: CGPoint(x: c.x + (p.x - c.x) * 1.1, y: c.y + (p.y - c.y) * 1.1)); ctx.strokePath()
        }
        let (poles, zeros) = FilterParams.polesAndZeros(settings)
        // Zeros as rings (a double zero gets a second ring), poles as crosses.
        var seen: [CGPoint] = []
        for z in zeros {
            let p = pt(z), again = seen.contains { hypot($0.x - p.x, $0.y - p.y) < 1 }
            seen.append(p)
            ctx.setStrokeColor(Space.ice.cgColor); ctx.setLineWidth(1.4)
            let rr: CGFloat = again ? 7.5 : 4.5
            ctx.addEllipse(in: CGRect(x: p.x - rr, y: p.y - rr, width: 2 * rr, height: 2 * rr)); ctx.strokePath()
        }
        for z in poles {
            let p = pt(z), d: CGFloat = 4.5, path = CGMutablePath()
            path.move(to: CGPoint(x: p.x - d, y: p.y - d)); path.addLine(to: CGPoint(x: p.x + d, y: p.y + d))
            path.move(to: CGPoint(x: p.x - d, y: p.y + d)); path.addLine(to: CGPoint(x: p.x + d, y: p.y - d))
            Space.glowStroke(ctx, path, Space.orange, width: 1.6, bloom: 0.6)
        }
        Space.text("Z-PLANE", CGRect(x: 0, y: h + 2, width: w - 4, height: 11), font: Space.font(8, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1.2)
        Space.text("× POLE  ○ ZERO", CGRect(x: 4, y: h + 2, width: 90, height: 11), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.45), align: .left)
    }
}

/// The exact phase response (degrees) on the same log-frequency axis.
@MainActor
final class FilterPhaseView: NSView {
    var settings = FilterParams.Settings() { didSet { if settings != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Phase response")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, h = bounds.height - 14
        func x(_ f: Double) -> CGFloat { CGFloat(log(f / 20) / log(1000)) * w }
        func y(_ deg: Double) -> CGFloat { 6 + CGFloat((180 - deg) / 360) * (h - 12) }
        ctx.setLineWidth(0.5)
        for deg in [-180.0, -90, 0, 90, 180] {
            ctx.setStrokeColor(Space.hex(0xffffff, deg == 0 ? 0.16 : 0.07).cgColor)
            ctx.move(to: CGPoint(x: 0, y: y(deg))); ctx.addLine(to: CGPoint(x: w, y: y(deg))); ctx.strokePath()
            if abs(deg) < 180 { Space.text("\(Int(deg))°", CGRect(x: 4, y: y(deg) - 11, width: 34, height: 10), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.4), align: .left) }
        }
        let fc = x(settings.fc)
        ctx.setStrokeColor(Space.orange.withAlphaComponent(0.35).cgColor); ctx.setLineWidth(1)
        ctx.move(to: CGPoint(x: fc, y: 0)); ctx.addLine(to: CGPoint(x: fc, y: h)); ctx.strokePath()
        // Wrapped at ±180°; the path breaks where it wraps rather than drawing a vertical jump.
        let path = CGMutablePath()
        var previous: Double?
        for i in 0...240 {
            let f = 20 * pow(1000, Double(i) / 240), deg = FilterParams.response(f, settings).degrees, p = CGPoint(x: x(f), y: y(deg))
            if let prev = previous, abs(deg - prev) < 180 { path.addLine(to: p) } else { path.move(to: p) }
            previous = deg
        }
        Space.glowStroke(ctx, path, Space.ice, width: 1.4, bloom: 0.6)
        Space.text("PHASE · EXACT", CGRect(x: 0, y: h + 2, width: w - 4, height: 11), font: Space.font(8, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1.2)
    }
}
