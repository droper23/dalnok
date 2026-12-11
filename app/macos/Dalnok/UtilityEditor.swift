// Dalnok Utility's editor, in the white-plastic and black-glass kit. The engine's Utility is one 2×2 matrix per sample
// (polarity and balance per side, then mid/side width, Mono, and Gain), so its screens are:
//   • Matrix: that matrix, exact, as signal flow: each input's paths to each output with their gain in dB, orange
//     for in phase and blue for inverted, thickness by level.
//   • Image: the plug-in's measured stereo output as a goniometer with its correlation. Drag: left/right sets the
//     balance, up/down the width.
//   • Levels: the input (the tap's mono mix of both sides) and each output side, measured over the last window.
// Parameter edits go through the C API like every editor (plug-in parameter undo is engine work).
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import DalnokEngine

/// The Utility's parameters (engine/src/fx/mix_fx.cpp, utilityParams) and its matrix.
enum UtilityParams {
    typealias Spec = CompressorParams.Spec
    static let gain = Spec(id: 0, min: -60, max: 24, scale: .linear)
    static let width = Spec(id: 1, min: 0, max: 200, scale: .linear)
    static let mono: UInt32 = 2, invertL: UInt32 = 3, invertR: UInt32 = 4
    static let balance = Spec(id: 5, min: -1, max: 1, scale: .linear)

    struct Settings: Equatable { var gainDb = 0.0, width = 100.0, mono = false, invertL = false, invertR = false, balance = 0.0 }
    /// Output = matrix · (L, R): rows are (left out, right out), as Utility::process computes them.
    static func matrix(_ s: Settings) -> [[Double]] {
        let g = s.gainDb <= -60 ? 0 : pow(10, s.gainDb / 20), b = min(max(s.balance, -1), 1)
        let gl = (s.invertL ? -1.0 : 1) * (b > 0 ? 1 - b : 1), gr = (s.invertR ? -1.0 : 1) * (b < 0 ? 1 + b : 1)
        let w = s.mono ? 0 : min(max(s.width / 100, 0), 2)
        return [[g * gl * (1 + w) / 2, g * gr * (1 - w) / 2], [g * gl * (1 - w) / 2, g * gr * (1 + w) / 2]]
    }
}

@MainActor
final class UtilityEditor: NSView, NativePluginEditor {
    static let preferredSize = CGSize(width: 900, height: 560)
    static let module = CGSize(width: 820, height: 470)
    let engine: Engine
    let slot: Int32
    private(set) var dials: [(id: UInt32, view: SpaceDial)] = []
    private(set) var switches: [(id: UInt32, view: SpaceSwitch)] = []
    let matrix = UtilityMatrixView()
    let image = StereoImageView()
    let levels = UtilityLevelsView()
    private var timer: Timer?
    private var scale: CGFloat = 1
    private var origin = CGPoint.zero

    init(engine: Engine, slot: Int32) {
        self.engine = engine
        self.slot = slot
        super.init(frame: CGRect(origin: .zero, size: Self.preferredSize))
        identifier = NSUserInterfaceItemIdentifier("utility-editor")
        appearance = NSAppearance(named: .aqua)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Utility")
        typealias P = UtilityParams
        for (spec, name, picture, accent) in [(P.gain, "Gain", DialPicture.bipolar, Space.orange), (P.width, "Width", .arc, Space.ice),
                                              (P.balance, "Balance", .bipolar, Space.amber)] {
            let id = spec.id
            guard let p = parameter(id) else { continue }
            let d = SpaceDial(name: name, picture: picture)
            d.defaultValue = p.default_value
            d.value = p.value
            d.accent = accent
            d.identifier = NSUserInterfaceItemIdentifier("utility-dial-\(id)")
            d.setAccessibilityLabel("Utility \(fixedString(p.title))")
            d.toolTip = "\(fixedString(p.title)): drag up or down (⇧ for fine), double-click for the default"
            d.valueText = { [weak self] in self?.parameter(id).map { Self.display($0) } ?? "" }
            d.onChange = { [weak self] v in self?.set(id, v) }
            addSubview(d)
            dials.append((id, d))
        }
        for (id, title, help) in [(P.mono, "MONO", "Mono: both outputs carry the mid (L + R) / 2"),
                                  (P.invertL, "Ø LEFT", "Invert the left channel's polarity"),
                                  (P.invertR, "Ø RIGHT", "Invert the right channel's polarity")] {
            let s = SpaceSwitch(title: title)
            s.toolTip = help
            s.identifier = NSUserInterfaceItemIdentifier("utility-switch-\(id)")
            s.setAccessibilityLabel(help.components(separatedBy: ":").first ?? title)
            s.onPress = { [weak self, weak s] in
                guard let self, let s else { return }
                s.isOn.toggle()
                self.set(id, s.isOn ? 1 : 0)
            }
            addSubview(s)
            switches.append((id, s))
        }
        image.onDrag = { [weak self] dBalance, dWidth in self?.drag(dBalance, dWidth) }
        image.toolTip = "Drag left or right to set the balance, up or down to set the width"
        for v in [matrix, image, levels] { addSubview(v) }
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
    static let matrixRect = CGRect(x: 26, y: 62, width: 300, height: 264)
    static let imageRect = CGRect(x: 346, y: 62, width: 264, height: 264)
    static let levelsRect = CGRect(x: 630, y: 62, width: 164, height: 264)
    static let dialY: CGFloat = 352
    override func layout() {
        super.layout()
        scale = min(1.3, min((bounds.width - 40) / Self.module.width, (bounds.height - 40) / Self.module.height))
        origin = CGPoint(x: (bounds.width - Self.module.width * scale) / 2, y: (bounds.height - Self.module.height * scale) / 2)
        place(matrix, Self.matrixRect.insetBy(dx: 6, dy: 6))
        place(image, Self.imageRect.insetBy(dx: 6, dy: 6))
        place(levels, Self.levelsRect.insetBy(dx: 6, dy: 6))
        let size = SpaceDial.size, half = Self.module.width / 2, step = (half - 32) / CGFloat(max(1, dials.count))
        for (i, (_, d)) in dials.enumerated() {
            place(d, CGRect(x: 16 + step * (CGFloat(i) + 0.5) - size.width / 2, y: Self.dialY, width: size.width, height: size.height))
        }
        let sw = SpaceSwitch.size, gap: CGFloat = 14
        let total = CGFloat(switches.count) * sw.width + CGFloat(switches.count - 1) * gap
        for (i, (_, s)) in switches.enumerated() {
            place(s, CGRect(x: half + (half - total) / 2 + CGFloat(i) * (sw.width + gap), y: Self.dialY + 24, width: sw.width, height: sw.height))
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
    func plain(_ s: UtilityParams.Spec) -> Double { CompressorParams.plain(s, parameter(s.id)?.value ?? 0) }
    func on(_ id: UInt32) -> Bool { (parameter(id)?.value ?? 0) >= 0.5 }
    func set(_ id: UInt32, _ normalized: Double) {
        dalnok_plugin_set_parameter(engine.handle, slot, id, normalized)
        refresh()
    }
    private func drag(_ dBalance: Double, _ dWidth: Double) {
        typealias P = UtilityParams
        if dBalance != 0 { set(P.balance.id, CompressorParams.normalized(P.balance, plain(P.balance) + dBalance)) }
        if dWidth != 0 { set(P.width.id, CompressorParams.normalized(P.width, plain(P.width) + dWidth)) }
    }

    func refresh() {
        typealias P = UtilityParams
        let s = P.Settings(gainDb: plain(P.gain), width: plain(P.width), mono: on(P.mono), invertL: on(P.invertL), invertR: on(P.invertR), balance: plain(P.balance))
        matrix.settings = s
        for (id, d) in dials where !d.dragging { d.value = parameter(id)?.value ?? d.value }
        for (id, sw) in switches { sw.isOn = on(id) }
        needsDisplay = true
    }

    func tick() {
        refresh()
        var l = [Float](repeating: 0, count: 1_024), r = l, mono = l
        let n = Int(dalnok_plugin_tap_stereo(engine.handle, slot, &l, &r, 1_024))
        let m = Int(dalnok_plugin_tap(engine.handle, slot, &mono, nil, 1_024))
        if n > 0 { image.push(Array(l.prefix(n)), Array(r.prefix(n))) }
        func peak(_ x: ArraySlice<Float>) -> Double { let p = x.reduce(Float(0)) { max($0, abs($1)) }; return p > 0 ? 20 * log10(Double(p)) : -120 }
        levels.push(input: m > 0 ? peak(mono.prefix(m)) : -120, left: n > 0 ? peak(l.prefix(n)) : -120, right: n > 0 ? peak(r.prefix(n)) : -120)
    }

    // MARK: Drawing

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        Space.field(ctx, bounds)
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: scale, y: scale)
        Space.plastic(ctx, Space.rounded(CGRect(origin: .zero, size: Self.module), 26))
        Space.text("UTILITY", CGRect(x: 28, y: 22, width: 300, height: 22), font: Space.font(15, .regular), color: Space.ink, align: .left, kern: 4)
        if let c = image.correlation {
            Space.text(String(format: "CORRELATION %+.2f", c), CGRect(x: Self.module.width - 260, y: 25, width: 226, height: 16), font: Space.mono(12),
                       color: Space.ink, align: .right)
        }
        for r in [Self.matrixRect, Self.imageRect, Self.levelsRect] {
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

/// The matrix as signal flow: L and R in on the left, L and R out on the right, a path for each coefficient.
@MainActor
final class UtilityMatrixView: NSView {
    var settings = UtilityParams.Settings() { didSet { if settings != oldValue { needsDisplay = true; describe() } } }
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Channel matrix")
        describe()
    }
    required init?(coder: NSCoder) { fatalError() }
    static func label(_ c: Double) -> String {
        guard abs(c) > 1e-6 else { return "—" }
        return (c < 0 ? "Ø " : "") + String(format: "%+.1f dB", 20 * log10(abs(c)))
    }
    private func describe() {
        let m = UtilityParams.matrix(settings)
        setAccessibilityValue("left out: \(Self.label(m[0][0])) of left, \(Self.label(m[0][1])) of right; right out: \(Self.label(m[1][0])) of left, \(Self.label(m[1][1])) of right")
    }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, h = bounds.height - 14, m = UtilityParams.matrix(settings)
        let ins = [CGPoint(x: 34, y: h * 0.28), CGPoint(x: 34, y: h * 0.72)], outs = [CGPoint(x: w - 34, y: h * 0.28), CGPoint(x: w - 34, y: h * 0.72)]
        // Paths: output row, input column. Thickness by level (0 dB = 6 pt), colour by polarity.
        for o in 0..<2 {
            for i in 0..<2 {
                let c = m[o][i]
                guard abs(c) > 1e-6 else { continue }
                let a = ins[i], b = outs[o], path = CGMutablePath()
                path.move(to: a); path.addCurve(to: b, control1: CGPoint(x: w * 0.45, y: a.y), control2: CGPoint(x: w * 0.55, y: b.y))
                let width = CGFloat(max(0.8, min(8, 6 * abs(c))))
                Space.glowStroke(ctx, path, c < 0 ? Space.blue : Space.orange, width: width, bloom: 0.5)
                let mid = CGPoint(x: (a.x + b.x) / 2, y: (a.y + b.y) / 2 + (i == o ? (o == 0 ? -12 : 12) : (i == 0 ? -10 : 10)))
                Space.text(Self.label(c), CGRect(x: mid.x - 46, y: mid.y - 5, width: 92, height: 11), font: Space.mono(8.5),
                           color: c < 0 ? Space.ice : Space.amber, align: .center)
            }
        }
        for (p, t) in [(ins[0], "L"), (ins[1], "R")] {
            Space.glowDot(ctx, p, 4, Space.hex(0xffffff, 0.9))
            Space.text(t, CGRect(x: p.x - 28, y: p.y - 6, width: 18, height: 12), font: Space.mono(10), color: Space.hex(0xffffff, 0.7), align: .right)
        }
        for (p, t) in [(outs[0], "L"), (outs[1], "R")] {
            Space.glowDot(ctx, p, 4, Space.hex(0xffffff, 0.9))
            Space.text(t, CGRect(x: p.x + 10, y: p.y - 6, width: 18, height: 12), font: Space.mono(10), color: Space.hex(0xffffff, 0.7), align: .left)
        }
        Space.text("IN", CGRect(x: 8, y: 4, width: 40, height: 11), font: Space.font(8, .bold), color: Space.hex(0xffffff, 0.45), align: .left, kern: 1.2)
        Space.text("OUT", CGRect(x: w - 48, y: 4, width: 40, height: 11), font: Space.font(8, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1.2)
        Space.text("MATRIX · EXACT", CGRect(x: 0, y: h + 2, width: w - 4, height: 11), font: Space.font(8, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1.2)
    }
}

/// Peak levels of the last window: input (mono mix) and each output side, with peak markers that fall back slowly.
@MainActor
final class UtilityLevelsView: NSView {
    private(set) var input = -120.0, left = -120.0, right = -120.0
    private var holds = [-120.0, -120.0, -120.0]
    override var isFlipped: Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("Levels")
    }
    required init?(coder: NSCoder) { fatalError() }
    func push(input: Double, left: Double, right: Double) {
        self.input = input; self.left = left; self.right = right
        for (i, v) in [input, left, right].enumerated() { holds[i] = max(v, holds[i] - 0.5) }
        setAccessibilityValue(String(format: "in %.0f dB, out left %.0f dB, right %.0f dB", input, left, right))
        needsDisplay = true
    }
    func y(_ db: Double) -> CGFloat { 10 + CGFloat(-max(-60, min(0, db)) / 60) * (bounds.height - 40) }
    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, h = bounds.height
        ctx.setLineWidth(0.5)
        for db in [0.0, -12, -24, -48] {
            ctx.setStrokeColor(Space.hex(0xffffff, db == 0 ? 0.16 : 0.07).cgColor)
            ctx.move(to: CGPoint(x: 26, y: y(db))); ctx.addLine(to: CGPoint(x: w - 6, y: y(db))); ctx.strokePath()
            Space.text("\(Int(db))", CGRect(x: 2, y: y(db) - 5, width: 22, height: 10), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.4), align: .right)
        }
        let cols: [(String, Double, NSColor)] = [("IN", input, Space.hex(0xffffff, 0.75)), ("L", left, Space.orange), ("R", right, Space.ice)]
        let barW: CGFloat = 22, span = (w - 34) / 3
        for (i, (t, v, color)) in cols.enumerated() {
            let x = 30 + span * (CGFloat(i) + 0.5) - barW / 2, bottom = y(-60)
            ctx.setFillColor(Space.hex(0xffffff, 0.05).cgColor); ctx.fill(CGRect(x: x, y: y(0), width: barW, height: bottom - y(0)))
            if v > -60 { ctx.setFillColor(color.withAlphaComponent(0.8).cgColor); ctx.fill(CGRect(x: x, y: y(v), width: barW, height: bottom - y(v))) }
            if holds[i] > -60 { ctx.setFillColor(color.cgColor); ctx.fill(CGRect(x: x, y: y(holds[i]) - 1, width: barW, height: 2)) }
            Space.text(t, CGRect(x: x - 8, y: bottom + 4, width: barW + 16, height: 11), font: Space.font(8, .bold), color: Space.hex(0xffffff, 0.6), align: .center, kern: 1)
        }
        Space.text("PEAK · MEASURED", CGRect(x: 0, y: h - 13, width: w - 4, height: 11), font: Space.font(8, .bold), color: Space.hex(0xffffff, 0.45), align: .right, kern: 1.2)
    }
}
