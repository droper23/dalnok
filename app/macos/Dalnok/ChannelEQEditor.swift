// Dalnok Channel EQ's editor: one large screen where the curve is the sound. The white curve is the processor's own
// frequency response (dalnok_plugin_response, the same filters that run on audio), never a separate drawing model.
// Behind it the measured output spectrum moves while audio plays (relative level, third-octave smoothing). Eight
// numbered handles sit at each band's frequency and gain: drag to move a band, ⌥-drag or scroll to change its Q,
// double-click to switch it off or on. Below, eight band keys (lit while the band is on) choose which band the dials
// edit. Same plastic-and-glass hardware as the other native editors; polling only while active.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import DalnokEngine

/// The Channel EQ's bands and parameters (engine/src/fx/channel_eq.cpp). Ids are stable; the self-test compares
/// these mappings with the engine's own text.
enum ChannelEQParams {
    struct Band { let name: String; let short: String; let base: UInt32; let cut: Bool; let color: NSColor }
    static let bands: [Band] = [
        Band(name: "Low Cut", short: "LOW CUT", base: 0, cut: true, color: Space.hex(0xff5f5f)),
        Band(name: "Low Shelf", short: "LOW SHELF", base: 4, cut: false, color: Space.hex(0xff9a3c)),
        Band(name: "Peak 1", short: "PEAK 1", base: 8, cut: false, color: Space.hex(0xffd23f)),
        Band(name: "Peak 2", short: "PEAK 2", base: 12, cut: false, color: Space.hex(0x7ee081)),
        Band(name: "Peak 3", short: "PEAK 3", base: 16, cut: false, color: Space.hex(0x3fd6c6)),
        Band(name: "Peak 4", short: "PEAK 4", base: 20, cut: false, color: Space.hex(0x3d8bff)),
        Band(name: "High Shelf", short: "HIGH SHELF", base: 24, cut: false, color: Space.hex(0x8f7bff)),
        Band(name: "High Cut", short: "HIGH CUT", base: 28, cut: true, color: Space.hex(0xe46cff)),
    ]
    static let masterGain: UInt32 = 32
    static let freqRange = (20.0, 20000.0), gainRange = (-24.0, 24.0), qRange = (0.1, 100.0), slopeSteps = 8.0

    static func freq(_ n: Double) -> Double { freqRange.0 * pow(freqRange.1 / freqRange.0, min(max(n, 0), 1)) }
    static func freqNorm(_ hz: Double) -> Double { log(min(max(hz, freqRange.0), freqRange.1) / freqRange.0) / log(freqRange.1 / freqRange.0) }
    static func gain(_ n: Double) -> Double { gainRange.0 + min(max(n, 0), 1) * (gainRange.1 - gainRange.0) }
    static func gainNorm(_ db: Double) -> Double { (min(max(db, gainRange.0), gainRange.1) - gainRange.0) / (gainRange.1 - gainRange.0) }
    static func q(_ n: Double) -> Double { qRange.0 * pow(qRange.1 / qRange.0, min(max(n, 0), 1)) }
    static func qNorm(_ q: Double) -> Double { log(min(max(q, qRange.0), qRange.1) / qRange.0) / log(qRange.1 / qRange.0) }
}

@MainActor
final class ChannelEQEditor: NSView, NativePluginEditor {
    static let preferredSize = CGSize(width: 940, height: 620)
    static let module = CGSize(width: 860, height: 540)
    let engine: Engine
    let slot: Int32
    let screen = EQScreen()
    private(set) var keys: [SpaceSwitch] = []
    let onSwitch = SpaceSwitch(title: "BAND ON")
    private(set) var dials: [SpaceDial] = [] // frequency, gain or slope, Q, master gain
    private var dialIds: [UInt32] = []
    private(set) var selected = 3 { didSet { if selected != oldValue { rebuildDials(); refresh() } } }
    private var indexById: [UInt32: Int32] = [:]
    private var timer: Timer?
    private var scale: CGFloat = 1
    private var origin = CGPoint.zero
    private var analyzer: SpectrumAnalyzer?

    init(engine: Engine, slot: Int32) {
        self.engine = engine
        self.slot = slot
        super.init(frame: CGRect(origin: .zero, size: Self.preferredSize))
        identifier = NSUserInterfaceItemIdentifier("channel-eq-editor")
        appearance = NSAppearance(named: .aqua)
        setAccessibilityElement(true)
        setAccessibilityRole(.group)
        setAccessibilityLabel("Channel EQ")
        for i in 0..<Int(dalnok_plugin_parameter_count(engine.handle, slot)) {
            var p = DalnokPluginParameter()
            if dalnok_plugin_parameter(engine.handle, slot, Int32(i), &p) == DALNOK_OK { indexById[p.id] = Int32(i) }
        }
        for (i, band) in ChannelEQParams.bands.enumerated() {
            let key = SpaceSwitch(title: "\(i + 1) \(band.short)")
            key.lampColor = band.color
            key.identifier = NSUserInterfaceItemIdentifier("eq-band-\(i)")
            key.setAccessibilityLabel("Edit \(band.name)")
            key.toolTip = "Edit \(band.name) with the dials (the lamp shows whether it's on)"
            key.onPress = { [weak self] in self?.selected = i }
            addSubview(key)
            keys.append(key)
        }
        onSwitch.toolTip = "Switch the selected band on or off (or double-click its handle)"
        onSwitch.setAccessibilityLabel("Band on")
        onSwitch.onPress = { [weak self] in self?.toggleBand(self?.selected ?? 0) }
        addSubview(onSwitch)
        screen.onMove = { [weak self] i, hz, db in self?.move(band: i, hz: hz, db: db) }
        screen.onQ = { [weak self] i, factor in self?.scaleQ(band: i, by: factor) }
        screen.onToggle = { [weak self] i in self?.toggleBand(i) }
        screen.onSelect = { [weak self] i in self?.selected = i }
        addSubview(screen)
        rebuildDials()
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

    // MARK: Engine

    func parameter(_ id: UInt32) -> DalnokPluginParameter? {
        guard let index = indexById[id] else { return nil }
        var p = DalnokPluginParameter()
        return dalnok_plugin_parameter(engine.handle, slot, index, &p) == DALNOK_OK ? p : nil
    }
    func value(_ id: UInt32) -> Double { parameter(id)?.value ?? 0 }
    func set(_ id: UInt32, _ normalized: Double) {
        dalnok_plugin_set_parameter(engine.handle, slot, id, min(max(normalized, 0), 1))
        refresh()
    }
    private func move(band i: Int, hz: Double, db: Double?) {
        let b = ChannelEQParams.bands[i]
        set(b.base + 1, ChannelEQParams.freqNorm(hz))
        if let db, !b.cut { set(b.base + 2, ChannelEQParams.gainNorm(db)) }
        selected = i
    }
    private func scaleQ(band i: Int, by factor: Double) {
        let b = ChannelEQParams.bands[i]
        set(b.base + 3, ChannelEQParams.qNorm(ChannelEQParams.q(value(b.base + 3)) * factor))
        selected = i
    }
    func toggleBand(_ i: Int) {
        let b = ChannelEQParams.bands[i]
        set(b.base, value(b.base) >= 0.5 ? 0 : 1)
        selected = i
    }

    /// The selected band's dials (frequency, gain or slope, Q) and the master gain.
    private func rebuildDials() {
        dials.forEach { $0.removeFromSuperview() }
        dials = []; dialIds = []
        let b = ChannelEQParams.bands[selected]
        let specs: [(UInt32, String, DialPicture)] = [
            (b.base + 1, "Frequency", .spectrum), (b.base + 2, b.cut ? "Slope" : "Gain", b.cut ? .steps(9) : .bipolar),
            (b.base + 3, "Q", .arc), (ChannelEQParams.masterGain, "Master", .bipolar),
        ]
        for (id, name, picture) in specs {
            guard let p = parameter(id) else { continue }
            let d = SpaceDial(name: name, picture: picture)
            d.steps = Int(p.step_count)
            d.defaultValue = p.default_value
            d.value = p.value
            d.accent = id == ChannelEQParams.masterGain ? Space.orange : b.color
            d.identifier = NSUserInterfaceItemIdentifier("eq-dial-\(id)")
            d.setAccessibilityLabel(fixedString(p.title))
            d.toolTip = "\(fixedString(p.title)): drag up or down (⇧ for fine), double-click for the default"
            d.valueText = { [weak self] in self?.parameter(id).map { Self.display($0) } ?? "" }
            d.onChange = { [weak self] v in self?.set(id, v) }
            addSubview(d)
            dials.append(d); dialIds.append(id)
        }
        needsLayout = true
    }
    private static func display(_ p: DalnokPluginParameter) -> String {
        let d = fixedString(p.display), u = fixedString(p.units)
        return u.isEmpty || d.contains(u) ? d : "\(d) \(u)"
    }

    /// Settings into the screen, keys and dials (after an edit and each tick).
    func refresh() {
        var handles: [EQScreen.Handle] = []
        for (i, b) in ChannelEQParams.bands.enumerated() {
            let on = value(b.base) >= 0.5
            keys[i].isOn = on
            keys[i].isSelected = i == selected
            handles.append(.init(index: i, hz: ChannelEQParams.freq(value(b.base + 1)), db: b.cut ? 0 : ChannelEQParams.gain(value(b.base + 2)),
                                 on: on, cut: b.cut, color: b.color, label: "\(i + 1)"))
        }
        screen.handles = handles
        screen.selected = selected
        onSwitch.isOn = handles[selected].on
        onSwitch.lampColor = ChannelEQParams.bands[selected].color
        let freqs = EQScreen.frequencies
        var db = [Double](repeating: 0, count: freqs.count)
        if dalnok_plugin_response(engine.handle, slot, freqs, Int32(freqs.count), &db) == DALNOK_OK { screen.response = db }
        for (d, id) in zip(dials, dialIds) where !d.dragging { d.value = value(id) }
        let b = ChannelEQParams.bands[selected], h = handles[selected]
        screen.setAccessibilityValue(String(format: "%@ %@, %.0f Hz%@", b.name, h.on ? "on" : "off", h.hz, b.cut ? "" : String(format: ", %+.1f dB", h.db)))
        needsDisplay = true
    }

    func tick() {
        refresh()
        var inBuf = [Float](repeating: 0, count: SpectrumAnalyzer.n), outBuf = inBuf
        guard dalnok_plugin_tap(engine.handle, slot, &inBuf, &outBuf, Int32(SpectrumAnalyzer.n)) == Int32(SpectrumAnalyzer.n) else { return }
        let a = analyzer ?? SpectrumAnalyzer()
        analyzer = a
        a.push(input: inBuf, output: outBuf)
        let rate = Double(dalnok_engine_sample_rate(engine.handle))
        let levels = EQScreen.frequencies.map { Double(a.outputDb(at: $0, rate: rate)) }
        screen.spectrum = (levels.max() ?? -200) > -150 ? levels : nil
    }

    // MARK: Layout and drawing

    private func place(_ v: NSView, _ r: CGRect) {
        v.frame = CGRect(x: origin.x + r.minX * scale, y: origin.y + r.minY * scale, width: r.width * scale, height: r.height * scale)
        v.bounds = CGRect(origin: .zero, size: r.size)
    }
    static let screenRect = CGRect(x: 26, y: 60, width: 808, height: 266)
    override func layout() {
        super.layout()
        scale = min(1.3, min((bounds.width - 40) / Self.module.width, (bounds.height - 40) / Self.module.height))
        origin = CGPoint(x: (bounds.width - Self.module.width * scale) / 2, y: (bounds.height - Self.module.height * scale) / 2)
        place(screen, Self.screenRect.insetBy(dx: 6, dy: 6))
        let kw: CGFloat = 98, kgap: CGFloat = 4, kx = (Self.module.width - (kw * 8 + kgap * 7)) / 2
        for (i, k) in keys.enumerated() { place(k, CGRect(x: kx + CGFloat(i) * (kw + kgap), y: 344, width: kw, height: SpaceSwitch.size.height)) }
        place(onSwitch, CGRect(x: 110, y: 428, width: SpaceSwitch.size.width, height: SpaceSwitch.size.height))
        let size = SpaceDial.size
        for (i, d) in dials.enumerated() {
            let x: CGFloat = i == 3 ? Self.module.width - 90 - size.width : 250 + CGFloat(i) * 110
            place(d, CGRect(x: x, y: 394, width: size.width, height: size.height))
        }
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        Space.field(ctx, bounds)
        ctx.saveGState()
        ctx.translateBy(x: origin.x, y: origin.y)
        ctx.scaleBy(x: scale, y: scale)
        Space.plastic(ctx, Space.rounded(CGRect(origin: .zero, size: Self.module), 26))
        Space.text("CHANNEL EQ", CGRect(x: 28, y: 22, width: 300, height: 22), font: Space.font(15, .regular), color: Space.ink, align: .left, kern: 4)
        let b = ChannelEQParams.bands[selected]
        if screen.handles.indices.contains(selected) {
            let hd = screen.handles[selected]
            let q = ChannelEQParams.q(value(b.base + 3))
            let hz = hd.hz >= 1000 ? String(format: "%.2f kHz", hd.hz / 1000) : String(format: "%.0f Hz", hd.hz)
            let text = "\(selected + 1) \(b.name.uppercased())  ·  \(hz)" + (b.cut ? "" : String(format: "  ·  %+.1f dB", hd.db)) + String(format: "  ·  Q %.2f", q)
            Space.text(text, CGRect(x: Self.module.width - 470, y: 24, width: 420, height: 18), font: Space.mono(11), color: hd.on ? Space.ink : Space.inkDim, align: .right)
        }
        Space.lamp(ctx, CGPoint(x: Self.module.width - 34, y: 33), b.color, lit: screen.handles.indices.contains(selected) && screen.handles[selected].on)
        Space.plinth(ctx, Space.rounded(Self.screenRect.insetBy(dx: -6, dy: -6), 16))
        let glass = Space.rounded(Self.screenRect, 10)
        Space.glass(ctx, glass) // no reflection on the data screen
        for (d, _) in zip(dials, dialIds) {
            let f = d.frame, x = (f.minX - origin.x) / scale, wide = f.width / scale
            Space.text(d.valueText(), CGRect(x: x - 14, y: 394 + SpaceDial.size.height - 1, width: wide + 28, height: 13), font: Space.mono(9.5),
                       color: d.dragging ? Space.orange : Space.ink, align: .center)
        }
        ctx.setFillColor(Space.hex(0x9a9ca3, 0.25).cgColor); ctx.fill(CGRect(x: 32, y: 386, width: Self.module.width - 64, height: 1))
        ctx.setFillColor(NSColor.white.cgColor); ctx.fill(CGRect(x: 32, y: 387, width: Self.module.width - 64, height: 1))
        ctx.restoreGState()
    }
}

/// The EQ's screen: grid, the measured output spectrum, the processor's response curve and the band handles.
@MainActor
final class EQScreen: NSView {
    struct Handle: Equatable { var index: Int; var hz: Double; var db: Double; var on: Bool; var cut: Bool; var color: NSColor; var label: String }
    static let frequencies: [Double] = (0..<240).map { 20 * pow(1000, Double($0) / 239) }
    static let dbRange = 24.0
    var handles: [Handle] = [] { didSet { if handles != oldValue { needsDisplay = true } } }
    var response: [Double] = [] { didSet { if response != oldValue { needsDisplay = true } } }
    /// Output spectrum (relative dB at `frequencies`), nil while nothing plays.
    var spectrum: [Double]? { didSet { needsDisplay = true } }
    var selected = 0 { didSet { if selected != oldValue { needsDisplay = true } } }
    var onMove: ((Int, Double, Double?) -> Void)?
    var onQ: ((Int, Double) -> Void)?
    var onToggle: ((Int) -> Void)?
    var onSelect: ((Int) -> Void)?
    private var dragging: (index: Int, last: CGPoint, q: Bool)?

    override var isFlipped: Bool { true }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override init(frame: NSRect) {
        super.init(frame: frame)
        setAccessibilityElement(true)
        setAccessibilityRole(.image)
        setAccessibilityLabel("EQ curve")
        toolTip = "Drag a numbered handle to move its band; ⌥-drag or scroll on it for Q; double-click to switch it off or on"
    }
    required init?(coder: NSCoder) { fatalError() }

    func x(_ hz: Double) -> CGFloat { CGFloat(ChannelEQParams.freqNorm(hz)) * bounds.width }
    func hz(_ x: CGFloat) -> Double { ChannelEQParams.freq(Double(x / max(1, bounds.width))) }
    func y(_ db: Double) -> CGFloat { bounds.height / 2 - CGFloat(db / Self.dbRange) * (bounds.height / 2 - 10) }
    func db(_ y: CGFloat) -> Double { Double((bounds.height / 2 - y) / (bounds.height / 2 - 10)) * Self.dbRange }
    func point(of h: Handle) -> CGPoint { CGPoint(x: x(h.hz), y: y(h.cut ? 0 : h.db)) }

    override func draw(_ dirtyRect: NSRect) {
        guard let ctx = NSGraphicsContext.current?.cgContext else { return }
        let w = bounds.width, h = bounds.height
        ctx.setLineWidth(0.5)
        for f in [20.0, 50, 100, 200, 500, 1000, 2000, 5000, 10000, 20000] {
            ctx.setStrokeColor(Space.hex(0xffffff, [100.0, 1000, 10000].contains(f) ? 0.12 : 0.05).cgColor)
            ctx.move(to: CGPoint(x: x(f), y: 0)); ctx.addLine(to: CGPoint(x: x(f), y: h)); ctx.strokePath()
            let t = f >= 1000 ? "\(Int(f / 1000))k" : "\(Int(f))"
            if f > 20 && f < 20000 { Space.text(t, CGRect(x: x(f) + 3, y: h - 13, width: 30, height: 10), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.42), align: .left) }
        }
        for d in stride(from: -18.0, through: 18, by: 6) {
            ctx.setStrokeColor(Space.hex(0xffffff, d == 0 ? 0.16 : 0.05).cgColor)
            ctx.move(to: CGPoint(x: 0, y: y(d))); ctx.addLine(to: CGPoint(x: w, y: y(d))); ctx.strokePath()
            if d != 0 { Space.text(String(format: "%+.0f", d), CGRect(x: 4, y: y(d) - 11, width: 30, height: 10), font: Space.mono(7.5), color: Space.hex(0xffffff, 0.42), align: .left) }
        }
        // The measured output spectrum: relative level, its loudest band at the top of the screen, 60 dB shown.
        if let spectrum, let top = spectrum.max() {
            let area = CGMutablePath(); area.move(to: CGPoint(x: 0, y: h))
            for (f, l) in zip(Self.frequencies, spectrum) { area.addLine(to: CGPoint(x: x(f), y: h - CGFloat(max(0, 1 + (l - top) / 60)) * (h * 0.7))) }
            area.addLine(to: CGPoint(x: w, y: h)); area.closeSubpath()
            ctx.saveGState(); ctx.addPath(area); ctx.clip()
            ctx.drawLinearGradient(Space.gradient([Space.ice.withAlphaComponent(0.16), Space.ice.withAlphaComponent(0.02)]), start: .zero, end: CGPoint(x: 0, y: h), options: [])
            ctx.restoreGState()
            Space.text("OUTPUT SPECTRUM · RELATIVE", CGRect(x: 0, y: 4, width: w - 6, height: 10), font: Space.font(7.5, .bold), color: Space.ice.withAlphaComponent(0.6), align: .right, kern: 1)
        }
        // The processor's response.
        if response.count == Self.frequencies.count {
            let curve = CGMutablePath(), fill = CGMutablePath()
            fill.move(to: CGPoint(x: 0, y: y(0)))
            for (i, (f, d)) in zip(Self.frequencies, response).enumerated() {
                let p = CGPoint(x: x(f), y: y(max(-Self.dbRange - 6, min(Self.dbRange + 6, d))))
                if i == 0 { curve.move(to: p) } else { curve.addLine(to: p) }
                fill.addLine(to: p)
            }
            fill.addLine(to: CGPoint(x: w, y: y(0))); fill.closeSubpath()
            ctx.addPath(fill); ctx.setFillColor(Space.orange.withAlphaComponent(0.08).cgColor); ctx.fillPath()
            Space.glowStroke(ctx, curve, Space.hex(0xfff3e6), width: 1.8, bloom: 0.8)
        }
        // Handles: numbered, the band's colour; dim when the band is off; the selected one ringed.
        for hd in handles {
            let p = point(of: hd), r: CGFloat = hd.index == selected ? 9 : 7.5
            if hd.on { Space.glowDot(ctx, p, r * 0.55, hd.color, intensity: hd.index == selected ? 1 : 0.6) }
            let disc = CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r)
            ctx.setFillColor((hd.on ? hd.color : Space.hex(0x55575c)).withAlphaComponent(hd.on ? 0.9 : 0.6).cgColor); ctx.fillEllipse(in: disc)
            if hd.index == selected { ctx.setStrokeColor(NSColor.white.cgColor); ctx.setLineWidth(1.4); ctx.strokeEllipse(in: disc.insetBy(dx: -2.5, dy: -2.5)) }
            Space.text(hd.label, CGRect(x: p.x - r, y: p.y - 6, width: 2 * r, height: 12), font: Space.font(9, .bold), color: hd.on ? Space.ink : Space.hex(0xbbbbbb))
        }
    }

    private func handle(at p: CGPoint) -> Int? {
        let near = handles.min { hypot(point(of: $0).x - p.x, point(of: $0).y - p.y) < hypot(point(of: $1).x - p.x, point(of: $1).y - p.y) }
        guard let near, hypot(point(of: near).x - p.x, point(of: near).y - p.y) < 16 else { return nil }
        return near.index
    }
    override func mouseDown(with event: NSEvent) {
        let p = convert(event.locationInWindow, from: nil)
        guard let i = handle(at: p) else { return }
        if event.clickCount == 2 { onToggle?(i); return }
        onSelect?(i)
        dragging = (i, p, event.modifierFlags.contains(.option))
    }
    override func mouseDragged(with event: NSEvent) {
        guard let d = dragging, let hd = handles.first(where: { $0.index == d.index }) else { return }
        let p = convert(event.locationInWindow, from: nil)
        if d.q {
            onQ?(d.index, pow(2, Double(d.last.y - p.y) / 60)) // up: narrower
        } else {
            let fine: CGFloat = event.modifierFlags.contains(.shift) ? 0.25 : 1
            let at = point(of: hd)
            let nx = at.x + (p.x - d.last.x) * fine, ny = at.y + (p.y - d.last.y) * fine
            onMove?(d.index, hz(min(max(nx, 0), bounds.width)), hd.cut ? nil : db(ny))
        }
        dragging?.last = p
    }
    override func mouseUp(with event: NSEvent) { dragging = nil }
    override func scrollWheel(with event: NSEvent) {
        guard let i = handle(at: convert(event.locationInWindow, from: nil)) else { return }
        let d = Double(event.scrollingDeltaY) * (event.hasPreciseScrollingDeltas ? 0.01 : 0.1)
        if abs(d) > 0.0001 { onQ?(i, pow(2, d)) }
    }
}
