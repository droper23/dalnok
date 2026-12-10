// Dalnok Delay's editor: the repeats laid out in time. The echo screen is computed from the processor's own
// topology (engine/src/fx/time_fx.cpp): two delay lines, either separate (each side repeats at its own time) or ping
// pong (the input, summed to mono, enters the left line; each side feeds the other). Every pass goes through the
// feedback gain and the loop's one-pole high cut and low cut, so each repeat's height is its level at 1 kHz, exactly.
// The tone screen shows that per-pass loop response across the spectrum (how each repeat darkens or thins), and the
// output screen is the measured left/right level of what the plug-in is playing now.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import DalnokEngine

/// The Delay's parameters and loop maths (engine/src/fx/time_fx.cpp). The self-test compares the mappings with the
/// engine's own text.
enum DelayParams {
    typealias Spec = CompressorParams.Spec
    static let timeL = Spec(id: 0, min: 1, max: 2000, scale: .log)
    static let timeR = Spec(id: 1, min: 1, max: 2000, scale: .log)
    static let feedback = Spec(id: 2, min: 0, max: 95, scale: .linear)
    static let pingPong: UInt32 = 3
    static let lowCut = Spec(id: 4, min: 20, max: 2000, scale: .log)
    static let highCut = Spec(id: 5, min: 500, max: 20000, scale: .log)
    static let mix = Spec(id: 6, min: 0, max: 100, scale: .linear)

    /// The engine's one-pole coefficient (onePole in time_fx.cpp).
    static func onePole(_ hz: Double, _ rate: Double) -> Double { 1 - exp(-2 * Double.pi * min(hz, rate * 0.49) / rate) }
    /// |H| of y += c(x − y) at `hz`.
    static func lowPassMagnitude(_ c: Double, _ hz: Double, _ rate: Double) -> Double {
        let w = 2 * Double.pi * hz / rate, a = 1 - c
        return c / sqrt(1 - 2 * a * cos(w) + a * a)
    }
    /// The loop's filters (high cut, then the input minus its own low-pass) at `hz`, as one complex gain's magnitude.
    static func loopMagnitude(highCutHz: Double, lowCutHz: Double, hz: Double, rate: Double) -> Double {
        let w = 2 * Double.pi * hz / rate
        func lp(_ c: Double) -> (Double, Double) { // c / (1 − (1−c) e^{−jw})
            let a = 1 - c, re = 1 - a * cos(w), im = a * sin(w), d = re * re + im * im
            return (c * re / d, -c * im / d)
        }
        let l = lp(onePole(highCutHz, rate)), hpl = lp(onePole(lowCutHz, rate))
        let hp = (1 - hpl.0, -hpl.1)
        let re = l.0 * hp.0 - l.1 * hp.1, im = l.0 * hp.1 + l.1 * hp.0
        return sqrt(re * re + im * im)
    }
    struct Echo: Equatable { var ms: Double; var right: Bool; var db: Double }
    /// The repeats down to −60 dB (at most 64): times, side and level at 1 kHz relative to the first echo.
    static func echoes(timeL: Double, timeR: Double, feedback: Double, pingPong: Bool, passGain: Double) -> [Echo] {
        let g = min(0.95, feedback / 100) * passGain
        var out: [Echo] = []
        func db(_ n: Int) -> Double { n == 0 ? 0 : g > 0 ? 20 * log10(pow(g, Double(n))) : -.infinity }
        if pingPong {
            var t = 0.0
            for n in 0..<64 {
                t += n % 2 == 0 ? timeL : timeR
                let level = db(n)
                if level < -60 { break }
                out.append(Echo(ms: t, right: n % 2 == 1, db: level))
            }
        } else {
            for (time, right) in [(timeL, false), (timeR, true)] {
                for n in 0..<32 {
                    let level = db(n)
                    if level < -60 { break }
                    out.append(Echo(ms: time * Double(n + 1), right: right, db: level))
                }
            }
        }
        return out
    }
}

@MainActor
final class DelayEditor: NSView, NativePluginEditor {
    static let preferredSize = CGSize(width: 900, height: 600)
    static let module = CGSize(width: 820, height: 520)
    let engine: Engine
    let slot: Int32
    let echoes = DelayEchoView()
    let tone = DelayToneView()
    let output = DelayOutputView()
    private(set) var dials: [(id: UInt32, view: SpaceDial)] = []
    let pingPong = SpaceSwitch(title: "PING PONG")
    private var timer: Timer?
    private var scale: CGFloat = 1
    private var origin = CGPoint.zero

    init(engine: Engine, slot: Int32) {
        self.engine = engine
        self.slot = slot
        super.init(frame: CGRect(origin: .zero, size: Self.preferredSize))
        identifier = NSUserInterfaceItemIdentifier("delay-editor")
        appearance = NSAppearance(named: .aqua)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Delay")
        typealias P = DelayParams
        for (spec, name, picture, accent) in [(P.timeL, "Left", DialPicture.arc, Space.orange), (P.timeR, "Right", .arc, Space.blue),
                                              (P.feedback, "Feedback", .rings, Space.amber), (P.lowCut, "Low Cut", .arc, Space.ice),
                                              (P.highCut, "High Cut", .arc, Space.ice), (P.mix, "Mix", .blend, Space.orange)] {
            let id = spec.id
            guard let p = parameter(id) else { continue }
            let d = SpaceDial(name: name, picture: picture)
            d.defaultValue = p.default_value
            d.value = p.value
            d.accent = accent
            d.identifier = NSUserInterfaceItemIdentifier("delay-dial-\(id)")
            d.setAccessibilityLabel("Delay \(fixedString(p.title))")
            d.toolTip = "\(fixedString(p.title)): drag up or down (⇧ for fine), double-click for the default"
            d.valueText = { [weak self] in self?.parameter(id).map { Self.display($0) } ?? "" }
            d.onChange = { [weak self] v in self?.set(id, v) }
            addSubview(d)
            dials.append((id, d))
        }
        pingPong.toolTip = "Ping pong: the input enters on the left and each repeat crosses to the other side"
        pingPong.setAccessibilityLabel("Ping pong")
        pingPong.onPress = { [weak self] in guard let self else { return }; self.set(P.pingPong, self.pingPong.isOn ? 0 : 1) }
        addSubview(pingPong)
        echoes.onDragTime = { [weak self] right, factor in self?.scaleTime(right: right, by: factor) }
        for v in [echoes, tone, output] as [NSView] { addSubview(v) }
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
    private func plain(_ s: DelayParams.Spec) -> Double { CompressorParams.plain(s, parameter(s.id)?.value ?? 0) }
    func set(_ id: UInt32, _ normalized: Double) {
        dalnok_plugin_set_parameter(engine.handle, slot, id, min(max(normalized, 0), 1))
        refresh()
    }
    /// Dragging a lane on the echo screen stretches that side's time (both sides with ⌥).
    private func scaleTime(right: Bool, by factor: Double) {
        typealias P = DelayParams
        for spec in NSEvent.modifierFlags.contains(.option) ? [P.timeL, P.timeR] : [right ? P.timeR : P.timeL] {
            set(spec.id, CompressorParams.normalized(spec, plain(spec) * factor))
        }
    }

    func refresh() {
        typealias P = DelayParams
        let rate = Double(dalnok_engine_sample_rate(engine.handle))
        let hc = plain(P.highCut), lc = plain(P.lowCut)
        let pass = P.loopMagnitude(highCutHz: hc, lowCutHz: lc, hz: 1000, rate: rate)
        let ping = (parameter(P.pingPong)?.value ?? 0) >= 0.5
        echoes.settings = .init(timeL: plain(P.timeL), timeR: plain(P.timeR), pingPong: ping,
                                list: P.echoes(timeL: plain(P.timeL), timeR: plain(P.timeR), feedback: plain(P.feedback), pingPong: ping, passGain: pass))
        tone.curve = DelayToneView.frequencies.map { f in
            let g = min(0.95, plain(P.feedback) / 100) * P.loopMagnitude(highCutHz: hc, lowCutHz: lc, hz: f, rate: rate)
            return g > 0 ? 20 * log10(g) : -60
        }
        pingPong.isOn = ping
        for (id, d) in dials where !d.dragging { d.value = parameter(id)?.value ?? d.value }
        needsDisplay = true
    }

    func tick() {
        refresh()
        var l = [Float](repeating: 0, count: 1_024), r = l
        let n = Int(dalnok_plugin_tap_stereo(engine.handle, slot, &l, &r, 1_024))
        func peak(_ x: [Float]) -> Double {
            let p = x.prefix(max(0, n)).reduce(Float(0)) { max($0, abs($1)) }
            return p > 0 ? 20 * log10(Double(p)) : -90
        }
        output.push(left: n > 0 ? peak(l) : -90, right: n > 0 ? peak(r) : -90)
    }

    // MARK: Layout and drawing

    private func place(_ v: NSView, _ r: CGRect) {
        v.frame = CGRect(x: origin.x + r.minX * scale, y: origin.y + r.minY * scale, width: r.width * scale, height: r.height * scale)
        v.bounds = CGRect(origin: .zero, size: r.size)
    }
    static let echoRect = CGRect(x: 26, y: 60, width: 768, height: 168)
    static let toneRect = CGRect(x: 26, y: 242, width: 376, height: 92)
    static let outputRect = CGRect(x: 418, y: 242, width: 376, height: 92)
    override func layout() {
        super.layout()
        scale = min(1.3, min((bounds.width - 40) / Self.module.width, (bounds.height - 40) / Self.module.height))
        origin = CGPoint(x: (bounds.width - Self.module.width * scale) / 2, y: (bounds.height - Self.module.height * scale) / 2)
        place(echoes, Self.echoRect.insetBy(dx: 6, dy: 6))
        place(tone, Self.toneRect.insetBy(dx: 6, dy: 6))
        place(output, Self.outputRect.insetBy(dx: 6, dy: 6))
        let size = SpaceDial.size, step = (Self.module.width - 180) / CGFloat(max(1, dials.count))
        for (i, (_, d)) in dials.enumerated() {
            place(d, CGRect(x: 20 + step * (CGFloat(i) + 0.5) - size.width / 2, y: 362, width: size.width, height: size.height))
        }
        place(pingPong, CGRect(x: Self.module.width - 150, y: 384, width: SpaceSwitch.size.width + 16, height: SpaceSwitch.size.height))
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        Space.field(ctx, bounds)
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: scale, y: scale)
        Space.plastic(ctx, Space.rounded(CGRect(origin: .zero, size: Self.module), 26))
        Space.text("DELAY", CGRect(x: 28, y: 22, width: 300, height: 22), font: Space.font(15, .regular), color: Space.ink, align: .left, kern: 4)
        let s = echoes.settings
        let summary = (s.pingPong ? "PING PONG" : "STEREO") + "  ·  \(s.list.count) REPEATS TO −60 dB"
        Space.text(summary, CGRect(x: Self.module.width - 420, y: 26, width: 370, height: 16), font: Space.font(9, .bold), color: Space.inkDim, align: .right, kern: 1.4)
        Space.lamp(ctx, CGPoint(x: Self.module.width - 34, y: 33), Space.orange, lit: output.recentPeak > -50)
        for r in [Self.echoRect, Self.toneRect, Self.outputRect] {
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

/// The repeats on a time axis: left above the centre line, right below; heights are levels at 1 kHz (0 to −60 dB).
@MainActor
final class DelayEchoView: NSView {
    struct Settings: Equatable { var timeL = 375.0, timeR = 500.0, pingPong = false, list: [DelayParams.Echo] = [] }
    var settings = Settings() { didSet { if settings != oldValue { needsDisplay = true; describe() } } }
    var onDragTime: ((Bool, Double) -> Void)?
    private var drag: (right: Bool, x: CGFloat)?
    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Echo pattern")
        toolTip = "Drag the upper lane to change the left time, the lower lane for the right (⌥ both)"
    }
    required init?(coder: NSCoder) { fatalError() }
    private func describe() {
        let first = settings.list.prefix(4).map { String(format: "%@ %.0f ms", $0.right ? "R" : "L", $0.ms) }.joined(separator: ", ")
        setAccessibilityValue("\(settings.list.count) repeats: \(first)")
    }
    /// The time shown: the last repeat plus a little, at least 1 s.
    var spanMs: Double { max(1000, (settings.list.map(\.ms).max() ?? 0) * 1.08) }
    func x(_ ms: Double) -> CGFloat { 16 + CGFloat(ms / spanMs) * (bounds.width - 24) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, mid = bounds.height / 2, lane = mid - 16
        // Time grid: a nice step for the span.
        let step = [50.0, 100, 250, 500, 1000, 2000, 5000].first { spanMs / $0 <= 10 } ?? 5000
        ctx.setLineWidth(0.5)
        var t = 0.0
        while t <= spanMs {
            ctx.setStrokeColor(Space.hex(0xffffff, 0.06).cgColor)
            ctx.move(to: CGPoint(x: x(t), y: 6)); ctx.addLine(to: CGPoint(x: x(t), y: bounds.height - 14)); ctx.strokePath()
            Space.text(t >= 1000 ? String(format: "%.1f s", t / 1000) : "\(Int(t))", CGRect(x: x(t) + 2, y: bounds.height - 13, width: 50, height: 10),
                       font: Space.mono(7.5), color: Space.hex(0xffffff, 0.4), align: .left)
            t += step
        }
        ctx.setStrokeColor(Space.hex(0xffffff, 0.18).cgColor); ctx.move(to: CGPoint(x: 0, y: mid)); ctx.addLine(to: CGPoint(x: w, y: mid)); ctx.strokePath()
        Space.text("L", CGRect(x: 4, y: 6, width: 12, height: 10), font: Space.font(8, .bold), color: Space.orange, align: .left)
        Space.text("R", CGRect(x: 4, y: bounds.height - 30, width: 12, height: 10), font: Space.font(8, .bold), color: Space.blue, align: .left)
        // The dry hit at zero (mono into the left line when ping pong).
        Space.glowDot(ctx, CGPoint(x: x(0), y: mid), 3, .white, intensity: 0.8)
        for e in settings.list {
            let height = CGFloat(max(0, (e.db + 60) / 60)) * lane
            let px = x(e.ms), color = e.right ? Space.blue : Space.orange
            let bar = CGMutablePath()
            bar.move(to: CGPoint(x: px, y: mid)); bar.addLine(to: CGPoint(x: px, y: e.right ? mid + height : mid - height))
            Space.glowStroke(ctx, bar, color, width: 2.2, bloom: 0.5)
        }
        if let l = settings.list.first(where: { !$0.right }) {
            Space.text(String(format: "%.0f ms", l.ms), CGRect(x: x(l.ms) + 4, y: 6, width: 80, height: 10), font: Space.mono(8), color: Space.orange, align: .left)
        }
        if let r = settings.list.first(where: { $0.right }) {
            Space.text(String(format: "%.0f ms", r.ms), CGRect(x: x(r.ms) + 4, y: bounds.height - 30, width: 80, height: 10), font: Space.mono(8), color: Space.blue, align: .left)
        }
        Space.text("REPEATS · LEVEL AT 1 kHz", CGRect(x: 0, y: 4, width: w - 6, height: 10), font: Space.font(7.5, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1)
    }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        drag = (p.y > bounds.height / 2, p.x)
    }
    override func mouseDragged(with event: NSEvent) {
        guard let d = drag else { return }
        let p = convert(event.locationInWindow, from: nil)
        let fine = event.modifierFlags.contains(.shift) ? 0.25 : 1.0
        onDragTime?(d.right, pow(2, Double(p.x - d.x) / 200 * fine))
        drag?.x = p.x
    }
    override func mouseUp(with event: NSEvent) { drag = nil }
}

/// Each pass through the loop across the spectrum: feedback × the high-cut and low-cut filters, in dB.
@MainActor
final class DelayToneView: NSView {
    static let frequencies: [Double] = (0..<120).map { 20 * pow(1000, Double($0) / 119) }
    var curve: [Double] = [] { didSet { if curve != oldValue { needsDisplay = true } } }
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Repeat tone: level change per repeat across the spectrum")
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, h = bounds.height - 12
        func x(_ i: Int) -> CGFloat { CGFloat(i) / CGFloat(Self.frequencies.count - 1) * w }
        func y(_ db: Double) -> CGFloat { 10 + CGFloat(min(0, max(-24, db)) / -24) * (h - 12) }
        ctx.setLineWidth(0.5)
        for db in [0.0, -6, -12, -24] {
            ctx.setStrokeColor(Space.hex(0xffffff, 0.06).cgColor); ctx.move(to: CGPoint(x: 0, y: y(db))); ctx.addLine(to: CGPoint(x: w, y: y(db))); ctx.strokePath()
            Space.text(db == 0 ? "0" : "\(Int(db))", CGRect(x: 3, y: y(db) - 10, width: 26, height: 9), font: Space.mono(7), color: Space.hex(0xffffff, 0.38), align: .left)
        }
        for (f, label) in [(100.0, "100"), (1000, "1k"), (10000, "10k")] {
            let px = CGFloat(log(f / 20) / log(1000)) * w
            Space.text(label, CGRect(x: px + 2, y: h, width: 30, height: 10), font: Space.mono(7), color: Space.hex(0xffffff, 0.38), align: .left)
        }
        guard curve.count == Self.frequencies.count else { return }
        let path = CGMutablePath()
        for (i, db) in curve.enumerated() { let p = CGPoint(x: x(i), y: y(db)); if i == 0 { path.move(to: p) } else { path.addLine(to: p) } }
        Space.glowStroke(ctx, path, Space.ice, width: 1.4, bloom: 0.6)
        Space.text("EACH REPEAT · dB", CGRect(x: 0, y: 1, width: w - 6, height: 10), font: Space.font(7.5, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1)
    }
}

/// The plug-in's measured output, left and right peaks over the last three seconds.
@MainActor
final class DelayOutputView: NSView {
    private(set) var left: [Double] = [], right: [Double] = []
    static let capacity = 90
    var recentPeak: Double { max(left.suffix(5).max() ?? -90, right.suffix(5).max() ?? -90) }
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Output level, left and right")
    }
    required init?(coder: NSCoder) { fatalError() }
    func push(left l: Double, right r: Double) {
        left.append(l); right.append(r)
        if left.count > Self.capacity { left.removeFirst(left.count - Self.capacity); right.removeFirst(right.count - Self.capacity) }
        setAccessibilityValue(String(format: "left %.0f dB, right %.0f dB", l, r))
        needsDisplay = true
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, mid = (bounds.height - 4) / 2 + 6
        func height(_ db: Double) -> CGFloat { CGFloat(max(0, (db + 60) / 60)) * (mid - 12) }
        Space.text("OUTPUT · 3 s", CGRect(x: 0, y: 1, width: w - 6, height: 10), font: Space.font(7.5, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1)
        guard left.count > 1 else { return }
        let dx = w / CGFloat(Self.capacity - 1), x0 = w - CGFloat(left.count - 1) * dx
        for (values, up, color) in [(left, true, Space.orange), (right, false, Space.blue)] {
            let area = CGMutablePath(); area.move(to: CGPoint(x: x0, y: mid))
            for (i, v) in values.enumerated() { area.addLine(to: CGPoint(x: x0 + CGFloat(i) * dx, y: up ? mid - height(v) : mid + height(v))) }
            area.addLine(to: CGPoint(x: w, y: mid)); area.closeSubpath()
            ctx.addPath(area); ctx.setFillColor(color.withAlphaComponent(0.45).cgColor); ctx.fillPath()
        }
        ctx.setStrokeColor(Space.hex(0xffffff, 0.2).cgColor); ctx.setLineWidth(0.5)
        ctx.move(to: CGPoint(x: 0, y: mid)); ctx.addLine(to: CGPoint(x: w, y: mid)); ctx.strokePath()
    }
}
