// Dalnok Reverb's editor: the space and how it rings. Built from the processor's own design (engine/src/fx/time_fx.cpp):
// eight delay lines in a lossless feedback network, each line's length set by Size, each pass losing exactly what
// makes the network fall 60 dB in the Decay time, and a one-pole high cut (damping) on every line.
//   • Space: the eight lines as rings (radius = length), brightness = what a line keeps per pass, the predelay as the
//     quiet centre. These are the real lengths and gains at the current settings.
//   • Decay by frequency: Decay at the bottom of the spectrum, shortened where damping takes more each pass (loss per
//     pass ÷ the lines' mean length). A model of the network, labelled as such; the input low cut is shaded.
//   • Tail: the plug-in's measured input and output, so the ring-out is visible after the input stops.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import DalnokEngine

enum ReverbParams {
    typealias Spec = CompressorParams.Spec
    static let predelay = Spec(id: 0, min: 0, max: 200, scale: .linear)
    static let decay = Spec(id: 1, min: 0.1, max: 20, scale: .log)
    static let size = Spec(id: 2, min: 0, max: 100, scale: .linear)
    static let damping = Spec(id: 3, min: 1000, max: 20000, scale: .log)
    static let lowCut = Spec(id: 4, min: 20, max: 1000, scale: .log)
    static let width = Spec(id: 5, min: 0, max: 100, scale: .linear)
    static let mix = Spec(id: 6, min: 0, max: 100, scale: .linear)
    /// The network's base line lengths (kReverbMs) and how Size scales them.
    static let baseMs: [Double] = [29.7, 37.1, 41.1, 43.7, 53.3, 59.9, 67.7, 73.1]
    static func lineMs(size: Double) -> [Double] { let k = 0.4 + 1.2 * min(max(size / 100, 0), 1); return baseMs.map { $0 * k } }
    /// What a line keeps per pass (gain_ in the engine): −60 dB over `t60` seconds.
    static func passGain(lineMs: Double, t60: Double) -> Double { pow(10, -3 * (lineMs / 1000) / max(0.1, t60)) }
    /// Decay time (s) at `hz`: the broadband loss plus the damping filter's loss per pass, spread over the mean line.
    static func decay(at hz: Double, t60: Double, dampingHz: Double, size: Double, rate: Double) -> Double {
        let mean = lineMs(size: size).reduce(0, +) / 8 / 1000
        let c = DelayParams.onePole(dampingHz, rate)
        let lossPerPass = -20 * log10(DelayParams.lowPassMagnitude(c, hz, rate))
        return 60 / (60 / max(0.1, t60) + lossPerPass / mean)
    }
}

@MainActor
final class ReverbEditor: NSView, NativePluginEditor {
    static let preferredSize = CGSize(width: 900, height: 600)
    static let module = CGSize(width: 820, height: 520)
    let engine: Engine
    let slot: Int32
    let space = ReverbSpaceView()
    let decay = ReverbDecayView()
    let tail = ReverbTailView()
    private(set) var dials: [(id: UInt32, view: SpaceDial)] = []
    private var timer: Timer?
    private var scale: CGFloat = 1
    private var origin = CGPoint.zero

    init(engine: Engine, slot: Int32) {
        self.engine = engine
        self.slot = slot
        super.init(frame: CGRect(origin: .zero, size: Self.preferredSize))
        identifier = NSUserInterfaceItemIdentifier("reverb-editor")
        appearance = NSAppearance(named: .aqua)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Reverb")
        typealias P = ReverbParams
        for (spec, name, picture, accent) in [(P.predelay, "Predelay", DialPicture.arc, Space.ice), (P.decay, "Decay", .rings, Space.blue),
                                              (P.size, "Size", .arc, Space.blue), (P.damping, "High Cut", .arc, Space.amber),
                                              (P.lowCut, "Low Cut", .arc, Space.amber), (P.width, "Width", .arc, Space.ice),
                                              (P.mix, "Mix", .blend, Space.orange)] {
            let id = spec.id
            guard let p = parameter(id) else { continue }
            let d = SpaceDial(name: name, picture: picture)
            d.defaultValue = p.default_value
            d.value = p.value
            d.accent = accent
            d.identifier = NSUserInterfaceItemIdentifier("reverb-dial-\(id)")
            d.setAccessibilityLabel("Reverb \(fixedString(p.title))")
            d.toolTip = "\(fixedString(p.title)): drag up or down (⇧ for fine), double-click for the default"
            d.valueText = { [weak self] in self?.parameter(id).map { Self.display($0) } ?? "" }
            d.onChange = { [weak self] v in self?.set(id, v) }
            addSubview(d)
            dials.append((id, d))
        }
        space.onDrag = { [weak self] factor in self?.scaleSize(by: factor) }
        decay.onDrag = { [weak self] factor in self?.scaleDecay(by: factor) }
        for v in [space, decay, tail] as [NSView] { addSubview(v) }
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
    func plain(_ s: ReverbParams.Spec) -> Double { CompressorParams.plain(s, parameter(s.id)?.value ?? 0) }
    func set(_ id: UInt32, _ normalized: Double) {
        dalnok_plugin_set_parameter(engine.handle, slot, id, min(max(normalized, 0), 1))
        refresh()
    }
    private func scaleSize(by delta: Double) { set(ReverbParams.size.id, CompressorParams.normalized(ReverbParams.size, plain(ReverbParams.size) + delta)) }
    private func scaleDecay(by factor: Double) { set(ReverbParams.decay.id, CompressorParams.normalized(ReverbParams.decay, plain(ReverbParams.decay) * factor)) }

    func refresh() {
        typealias P = ReverbParams
        let rate = Double(dalnok_engine_sample_rate(engine.handle))
        let t60 = plain(P.decay), size = plain(P.size), damp = plain(P.damping)
        let lines = P.lineMs(size: size)
        space.settings = .init(predelayMs: plain(P.predelay), lines: lines, gains: lines.map { P.passGain(lineMs: $0, t60: t60) })
        decay.settings = .init(t60: t60, lowCutHz: plain(P.lowCut),
                               curve: ReverbDecayView.frequencies.map { P.decay(at: $0, t60: t60, dampingHz: damp, size: size, rate: rate) })
        for (id, d) in dials where !d.dragging { d.value = parameter(id)?.value ?? d.value }
        needsDisplay = true
    }

    func tick() {
        refresh()
        var inBuf = [Float](repeating: 0, count: 1_024), outBuf = inBuf
        let n = Int(dalnok_plugin_tap(engine.handle, slot, &inBuf, &outBuf, 1_024))
        func rmsDb(_ x: [Float]) -> Double {
            guard n > 0 else { return -90 }
            let ms = x.prefix(n).reduce(0.0) { $0 + Double($1) * Double($1) } / Double(n)
            return ms > 0 ? max(-90, 10 * log10(ms)) : -90
        }
        tail.push(input: rmsDb(inBuf), output: rmsDb(outBuf))
        space.energy = CGFloat(max(0, min(1, ((tail.output.last ?? -90) + 60) / 60)))
    }

    // MARK: Layout and drawing

    private func place(_ v: NSView, _ r: CGRect) {
        v.frame = CGRect(x: origin.x + r.minX * scale, y: origin.y + r.minY * scale, width: r.width * scale, height: r.height * scale)
        v.bounds = CGRect(origin: .zero, size: r.size)
    }
    static let spaceRect = CGRect(x: 26, y: 60, width: 274, height: 274)
    static let decayRect = CGRect(x: 316, y: 60, width: 478, height: 156)
    static let tailRect = CGRect(x: 316, y: 230, width: 478, height: 104)
    override func layout() {
        super.layout()
        scale = min(1.3, min((bounds.width - 40) / Self.module.width, (bounds.height - 40) / Self.module.height))
        origin = CGPoint(x: (bounds.width - Self.module.width * scale) / 2, y: (bounds.height - Self.module.height * scale) / 2)
        place(space, Self.spaceRect.insetBy(dx: 6, dy: 6))
        place(decay, Self.decayRect.insetBy(dx: 6, dy: 6))
        place(tail, Self.tailRect.insetBy(dx: 6, dy: 6))
        let size = SpaceDial.size, step = (Self.module.width - 32) / CGFloat(max(1, dials.count))
        for (i, (_, d)) in dials.enumerated() {
            place(d, CGRect(x: 16 + step * (CGFloat(i) + 0.5) - size.width / 2, y: 362, width: size.width, height: size.height))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        Space.field(ctx, bounds)
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: scale, y: scale)
        Space.plastic(ctx, Space.rounded(CGRect(origin: .zero, size: Self.module), 26))
        Space.text("REVERB", CGRect(x: 28, y: 22, width: 300, height: 22), font: Space.font(15, .regular), color: Space.ink, align: .left, kern: 4)
        let t60 = decay.settings.t60
        Space.text(String(format: "DECAY %.2f s  ·  PREDELAY %.0f ms", t60, space.settings.predelayMs), CGRect(x: Self.module.width - 420, y: 26, width: 370, height: 16),
                   font: Space.font(9, .bold), color: Space.inkDim, align: .right, kern: 1.4)
        Space.lamp(ctx, CGPoint(x: Self.module.width - 34, y: 33), Space.blue, lit: (tail.output.last ?? -90) > -55)
        for r in [Self.spaceRect, Self.decayRect, Self.tailRect] {
            Space.plinth(ctx, Space.rounded(r.insetBy(dx: -6, dy: -6), 16))
            Space.glass(ctx, Space.rounded(r, 10))
        }
        for (_, d) in dials {
            let f = d.frame, x = (f.minX - origin.x) / scale, wide = f.width / scale
            Space.text(d.valueText(), CGRect(x: x - 12, y: 362 + SpaceDial.size.height - 1, width: wide + 24, height: 13), font: Space.mono(9.5),
                       color: d.dragging ? Space.orange : Space.ink, align: .center)
        }
        ctx.setFillColor(Space.hex(0x9a9ca3, 0.25).cgColor); ctx.fill(CGRect(x: 32, y: 350, width: Self.module.width - 64, height: 1))
        ctx.setFillColor(NSColor.white.cgColor); ctx.fill(CGRect(x: 32, y: 351, width: Self.module.width - 64, height: 1))
        ctx.restoreGState()
    }
}

/// The network as rings: radius = each line's length (ms, on one scale with the predelay), brightness = its gain per
/// pass. While audio plays the rings light with the measured output level.
@MainActor
final class ReverbSpaceView: NSView {
    struct Settings: Equatable { var predelayMs = 10.0, lines: [Double] = [], gains: [Double] = [] }
    var settings = Settings() { didSet { if settings != oldValue { needsDisplay = true; describe() } } }
    var energy: CGFloat = 0 { didSet { if abs(energy - oldValue) > 0.02 { needsDisplay = true } } }
    var onDrag: ((Double) -> Void)?
    private var last: CGFloat?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Reverb space: the delay network's lines")
        toolTip = "Drag up or down to change the size"
    }
    required init?(coder: NSCoder) { fatalError() }
    private func describe() {
        let lo = settings.lines.min() ?? 0, hi = settings.lines.max() ?? 0
        setAccessibilityValue(String(format: "lines from %.0f to %.0f ms after %.0f ms predelay", lo, hi, settings.predelayMs))
    }
    /// Two linear scales: the predelay (0–200 ms) fills the inner 30% of the radius, the lines (0 to the longest at
    /// full size) the outer 70%, so both read at any setting.
    var maxRadius: CGFloat { min(bounds.width, bounds.height) / 2 - 18 }
    func preRadius(_ ms: Double) -> CGFloat { CGFloat(ms / 200) * maxRadius * 0.3 }
    func lineRadius(_ ms: Double) -> CGFloat { maxRadius * 0.3 + CGFloat(ms / (73.1 * 1.6)) * maxRadius * 0.7 }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let c = CGPoint(x: bounds.midX, y: bounds.midY - 4)
        let pre = preRadius(settings.predelayMs)
        ctx.setFillColor(Space.hex(0xffffff, 0.035).cgColor); ctx.fillEllipse(in: CGRect(x: c.x - pre, y: c.y - pre, width: 2 * pre, height: 2 * pre))
        ctx.setStrokeColor(Space.hex(0xffffff, 0.12).cgColor); ctx.setLineDash(phase: 0, lengths: [2, 3]); ctx.setLineWidth(0.6)
        ctx.strokeEllipse(in: CGRect(x: c.x - pre, y: c.y - pre, width: 2 * pre, height: 2 * pre)); ctx.setLineDash(phase: 0, lengths: [])
        for (ms, g) in zip(settings.lines, settings.gains) {
            let r = lineRadius(ms)
            let ring = CGPath(ellipseIn: CGRect(x: c.x - r, y: c.y - r, width: 2 * r, height: 2 * r), transform: nil)
            Space.glowStroke(ctx, ring, Space.blue.withAlphaComponent(CGFloat(0.25 + 0.75 * g) * (0.55 + 0.45 * energy)), width: 1.1, bloom: 0.4 + energy)
        }
        Space.glowDot(ctx, c, 2.5, .white, intensity: 0.6)
        Space.text("SPACE · 8 LINES", CGRect(x: 0, y: 4, width: bounds.width - 6, height: 10), font: Space.font(7.5, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1)
        if let lo = settings.lines.min(), let hi = settings.lines.max() {
            Space.text(String(format: "%.0f–%.0f ms", lo, hi), CGRect(x: 6, y: bounds.height - 14, width: 120, height: 10), font: Space.mono(8), color: Space.ice, align: .left)
        }
    }
    override func mouseDown(with event: NSEvent) { last = convert(event.locationInWindow, from: nil).y }
    override func mouseDragged(with event: NSEvent) {
        guard let l = last else { return }
        let y = convert(event.locationInWindow, from: nil).y
        onDrag?(Double(l - y) * (event.modifierFlags.contains(.shift) ? 0.1 : 0.4)) // up: larger (flipped)
        last = y
    }
    override func mouseUp(with event: NSEvent) { last = nil }
}

/// Decay time across the spectrum (model of the network), the input low cut shaded.
@MainActor
final class ReverbDecayView: NSView {
    struct Settings: Equatable { var t60 = 2.0, lowCutHz = 100.0, curve: [Double] = [] }
    static let frequencies: [Double] = (0..<120).map { 20 * pow(1000, Double($0) / 119) }
    var settings = Settings() { didSet { if settings != oldValue { needsDisplay = true; describe() } } }
    var onDrag: ((Double) -> Void)?
    private var last: CGFloat?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Decay time by frequency")
        toolTip = "Drag up or down to change the decay"
    }
    required init?(coder: NSCoder) { fatalError() }
    private func describe() {
        let at = { (hz: Double) -> Double in self.settings.curve.isEmpty ? 0 : self.settings.curve[min(119, Int((log(hz / 20) / log(1000) * 119).rounded()))] }
        setAccessibilityValue(String(format: "%.2f s at 200 Hz, %.2f s at 8 kHz", at(200), at(8000)))
    }
    func x(_ hz: Double) -> CGFloat { CGFloat(log(hz / 20) / log(1000)) * bounds.width }
    /// Vertical scale: up to the next whole second above Decay (at least 1 s).
    var topSeconds: Double { max(1, ceil(settings.t60 * 1.15)) }
    func y(_ s: Double) -> CGFloat { 14 + CGFloat(1 - min(s, topSeconds) / topSeconds) * (bounds.height - 30) }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, h = bounds.height
        ctx.setFillColor(Space.amber.withAlphaComponent(0.07).cgColor); ctx.fill(CGRect(x: 0, y: 0, width: x(settings.lowCutHz), height: h - 14))
        ctx.setLineWidth(0.5)
        for f in [100.0, 1000, 10000] {
            ctx.setStrokeColor(Space.hex(0xffffff, 0.08).cgColor); ctx.move(to: CGPoint(x: x(f), y: 0)); ctx.addLine(to: CGPoint(x: x(f), y: h - 14)); ctx.strokePath()
            Space.text(f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))", CGRect(x: x(f) + 2, y: h - 13, width: 30, height: 10), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.4), align: .left)
        }
        let step = topSeconds > 8 ? 4.0 : topSeconds > 3 ? 2 : 1
        var s = step
        while s <= topSeconds {
            ctx.setStrokeColor(Space.hex(0xffffff, 0.06).cgColor); ctx.move(to: CGPoint(x: 0, y: y(s))); ctx.addLine(to: CGPoint(x: w, y: y(s))); ctx.strokePath()
            Space.text("\(Int(s)) s", CGRect(x: 4, y: y(s) - 11, width: 30, height: 10), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.4), align: .left)
            s += step
        }
        guard settings.curve.count == Self.frequencies.count else { return }
        let line = CGMutablePath(), area = CGMutablePath()
        area.move(to: CGPoint(x: 0, y: y(0)))
        for (f, t) in zip(Self.frequencies, settings.curve) {
            let p = CGPoint(x: x(f), y: y(t))
            if line.isEmpty { line.move(to: p) } else { line.addLine(to: p) }
            area.addLine(to: p)
        }
        area.addLine(to: CGPoint(x: w, y: y(0))); area.closeSubpath()
        ctx.addPath(area); ctx.setFillColor(Space.blue.withAlphaComponent(0.12).cgColor); ctx.fillPath()
        Space.glowStroke(ctx, line, Space.blue, width: 1.6, bloom: 0.7)
        Space.text("DECAY TIME BY FREQUENCY · MODEL", CGRect(x: 0, y: 2, width: w - 6, height: 10), font: Space.font(7.5, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1)
    }
    override func mouseDown(with event: NSEvent) { last = convert(event.locationInWindow, from: nil).y }
    override func mouseDragged(with event: NSEvent) {
        guard let l = last else { return }
        let y = convert(event.locationInWindow, from: nil).y
        onDrag?(pow(2, Double(l - y) / (event.modifierFlags.contains(.shift) ? 400 : 100))) // up: longer
        last = y
    }
    override func mouseUp(with event: NSEvent) { last = nil }
}

/// Measured input (grey) and output (blue) RMS over the last four seconds: the tail is what outlasts the input.
@MainActor
final class ReverbTailView: NSView {
    private(set) var input: [Double] = [], output: [Double] = []
    static let capacity = 120
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Measured input and reverb output")
    }
    required init?(coder: NSCoder) { fatalError() }
    func push(input i: Double, output o: Double) {
        input.append(i); output.append(o)
        if input.count > Self.capacity { input.removeFirst(input.count - Self.capacity); output.removeFirst(output.count - Self.capacity) }
        setAccessibilityValue(String(format: "input %.0f dB, output %.0f dB", i, o))
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, h = bounds.height - 12
        func y(_ db: Double) -> CGFloat { 12 + CGFloat(1 - max(0, (db + 72) / 72)) * (h - 14) }
        Space.text("TAIL · MEASURED · 4 s", CGRect(x: 0, y: 1, width: w - 6, height: 10), font: Space.font(7.5, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1)
        Space.text("IN", CGRect(x: 6, y: 1, width: 30, height: 10), font: Space.font(7.5, .bold), color: Space.hex(0xffffff, 0.5), align: .left)
        Space.text("OUT", CGRect(x: 26, y: 1, width: 30, height: 10), font: Space.font(7.5, .bold), color: Space.blue, align: .left)
        guard input.count > 1 else { return }
        let dx = w / CGFloat(Self.capacity - 1), x0 = w - CGFloat(input.count - 1) * dx
        for (values, color, width) in [(input, Space.hex(0xffffff, 0.45), 1.0), (output, Space.blue, 1.6)] as [([Double], NSColor, CGFloat)] {
            let path = CGMutablePath()
            for (i, v) in values.enumerated() { let p = CGPoint(x: x0 + CGFloat(i) * dx, y: y(v)); if i == 0 { path.move(to: p) } else { path.addLine(to: p) } }
            Space.glowStroke(ctx, path, color, width: width, bloom: 0.5)
        }
    }
}
