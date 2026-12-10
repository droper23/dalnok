// Self-test: native editors for the core effects (Compressor so far). Each editor's parameter mapping is compared
// with the engine's own text, its displays are checked against values computed independently, it is driven with
// real mouse events, and its live readings come from the engine while a generated session plays.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import DalnokEngine

extension SelfTest {
    func nativeEffectEditors() async {
        await compressorEditor()
    }

    /// Writes a view to the run folder at 2× (editor snapshots for review).
    func saveView(_ v: NSView, _ name: String) {
        v.layoutSubtreeIfNeeded()
        let scale: CGFloat = 2
        guard let rep = NSBitmapImageRep(bitmapDataPlanes: nil, pixelsWide: Int(v.bounds.width * scale), pixelsHigh: Int(v.bounds.height * scale),
                                         bitsPerSample: 8, samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB,
                                         bytesPerRow: 0, bitsPerPixel: 0) else { return }
        rep.size = v.bounds.size
        v.cacheDisplay(in: v.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: workdir.appendingPathComponent(name))
    }

    private func compressorEditor() async {
        typealias P = CompressorParams
        let e = s.engine, h = e.handle
        guard let track = s.tracks.first(where: { !$0.isInstrument && !$0.isBus })?.id else { return check(false, "compressor editor: an audio track") }
        w.headers.select(track)
        let slot = (try? s.addPlugin(track, path: "dalnok:compressor")) ?? 0
        guard slot != 0 else { return check(false, "Dalnok Compressor inserts") }
        defer { s.removePlugin(track, slot) }
        // The editor's mapping is the engine's: compare plain values with the plug-in's own text at several positions.
        var mismatches: [String] = []
        for spec in [P.threshold, P.ratio, P.knee, P.attack, P.release, P.makeup, P.keyFilterFreq, P.mix] {
            for n in [0.0, 0.37, 0.81, 1.0] {
                var buf = [CChar](repeating: 0, count: 64)
                guard dalnok_plugin_parameter_text(h, slot, spec.id, n, &buf, 64) == DALNOK_OK else { mismatches.append("\(spec.id): no text"); continue }
                let text = String(cString: buf).replacingOccurrences(of: "−", with: "-")
                let number = text.split(whereSeparator: { !"0123456789.-".contains($0) }).first.flatMap { Double($0) }
                let expected = P.plain(spec, n)
                let k = text.contains("kHz") ? 1000.0 : text.contains(" s") && !text.contains("ms") ? 1000 : 1
                if let number, abs(number * k - expected) <= max(0.011, abs(expected) * 0.006) { continue }
                mismatches.append("\(spec.id)@\(n): \(text) vs \(expected)")
            }
        }
        check(mismatches.isEmpty, "the Compressor editor maps every parameter as the engine does (\(mismatches.prefix(3)))")
        // The curve as the engine defines it (hard knee: 4:1 takes 9 dB from 12 dB over; soft knee at the threshold).
        check(abs(P.curve(-8, threshold: -20, ratio: 4, knee: 0) + 9) < 1e-9 && abs(P.curve(-20, threshold: -20, ratio: 4, knee: 6) + 0.5625) < 1e-9
              && P.curve(-30, threshold: -20, ratio: 4, knee: 6) == 0, "the transfer curve matches the processor's static curve")

        w.openPluginWindow(track: track, slot: slot)
        guard let pw = w.pluginWindows[slot], let editor = pw.builtinEditor as? CompressorEditor else {
            return check(false, "the Compressor's window shows its own editor")
        }
        defer { pw.window?.close() }
        editor.layoutSubtreeIfNeeded()
        check(editor.dials.count == 8 && editor.switches.count == 4, "the editor has eight dials and four switches (\(editor.dials.count), \(editor.switches.count))")
        check(editor.dials.allSatisfy { editor.bounds.contains($0.view.frame) } && editor.switches.allSatisfy { editor.bounds.contains($0.view.frame) },
              "every control fits the preferred size")
        pw.window?.setContentSize(CGSize(width: 640, height: 420))
        editor.layoutSubtreeIfNeeded()
        check(editor.dials.allSatisfy { editor.bounds.contains($0.view.frame) } && editor.transfer.frame.width > 150,
              "and the minimum size (\(Int(editor.transfer.frame.width)) pt transfer screen)")
        pw.window?.setContentSize(CompressorEditor.preferredSize)
        editor.layoutSubtreeIfNeeded()

        func plain(_ spec: P.Spec) -> Double {
            var p = DalnokPluginParameter(); dalnok_plugin_parameter(h, slot, Int32(spec.id), &p); return P.plain(spec, p.value)
        }
        // Dragging on the transfer screen: right raises the threshold, down raises the ratio.
        let t0 = plain(P.threshold), r0 = plain(P.ratio)
        let screen = editor.transfer
        func at(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: screen.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: screen.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let c = CGPoint(x: screen.bounds.midX, y: screen.bounds.midY), dx = screen.bounds.width * 6 / 66 // 6 dB across a 66 dB screen
        screen.mouseDown(with: at(.leftMouseDown, c))
        for k in 1...6 { screen.mouseDragged(with: at(.leftMouseDragged, CGPoint(x: c.x + dx * CGFloat(k) / 6, y: c.y))) }
        screen.mouseUp(with: at(.leftMouseUp, CGPoint(x: c.x + dx, y: c.y)))
        check(abs(plain(P.threshold) - (t0 + 6)) < 0.6 && abs(plain(P.ratio) - r0) < 0.01,
              String(format: "dragging the curve right raises the threshold (%.1f → %.1f dB), ratio unchanged", t0, plain(P.threshold)))
        screen.mouseDown(with: at(.leftMouseDown, c))
        for k in 1...6 { screen.mouseDragged(with: at(.leftMouseDragged, CGPoint(x: c.x, y: c.y + 90 * CGFloat(k) / 6))) }
        screen.mouseUp(with: at(.leftMouseUp, CGPoint(x: c.x, y: c.y + 90)))
        check(abs(plain(P.ratio) - r0 * 2) < 0.1 * r0, String(format: "dragging down doubles the ratio (%.2f → %.2f)", r0, plain(P.ratio)))
        check(abs(screen.settings.threshold - plain(P.threshold)) < 1e-6 && abs(screen.settings.ratio - plain(P.ratio)) < 1e-6,
              "the screen redraws with the new settings")
        // Auto Gain: the switch sets the parameter and the curve rises by what it takes from 0 dB.
        if let auto = editor.switches.first(where: { $0.id == P.autoGain })?.view {
            let wasOn = auto.isOn
            _ = auto.accessibilityPerformPress()
            var p = DalnokPluginParameter(); dalnok_plugin_parameter(h, slot, Int32(P.autoGain), &p)
            let s0 = screen.settings
            let expected = plain(P.makeup) - P.curve(0, threshold: s0.threshold, ratio: s0.ratio, knee: s0.knee)
            check(auto.isOn != wasOn && (p.value >= 0.5) == auto.isOn && abs(s0.makeup - expected) < 1e-6 && abs(screen.curveOut(0)) < 1e-6,
                  "Auto Gain switches on and lifts the curve back to 0 dB at full scale (make-up \(String(format: "%.2f", s0.makeup)) dB)")
            _ = auto.accessibilityPerformPress()
        } else { check(false, "the editor has an Auto Gain switch") }
        // The step response follows the processor's time constants: after one attack time constant, 63% of the depth.
        let env = editor.envelope
        let tau = env.settings.attackMs, depth = env.settings.depth
        check(abs(env.reduction(at: tau) - depth * (1 - exp(-1))) < 1e-9 && env.reduction(at: env.windowMs) < env.reduction(at: env.windowMs * 0.6),
              "the step response falls with the attack and recovers with the release")
        // Live: compress the playing session hard and read the processor's own reduction into the screens.
        dalnok_plugin_set_parameter(h, slot, P.threshold.id, P.normalized(P.threshold, -50))
        dalnok_plugin_set_parameter(h, slot, P.ratio.id, P.normalized(P.ratio, 10))
        editor.setEditorActive(true)
        e.seek(0); e.play()
        let compressed = await waitUntil(timeout: 4) { editor.reduction > 1 && editor.history.readings.count > 3 && !editor.transfer.trail.isEmpty }
        e.pause()
        check(compressed, String(format: "playing, the editor shows the processor's gain reduction (%.1f dB, %d readings, %d points)",
                                 editor.reduction, editor.history.readings.count, editor.transfer.trail.count))
        let last = editor.transfer.trail.last ?? (0, 0)
        check(last.0 > -60 && last.1 < last.0 + 1, String(format: "the measured point sits at or below unity while compressing (in %.1f, out %.1f dB)", last.0, last.1))
        saveView(editor, "compressor-editor.png")
        check(editor.dials.allSatisfy { ($0.view.accessibilityLabel() ?? "").hasPrefix("Compressor") }
              && editor.switches.allSatisfy { $0.view.accessibilityRole() == .checkBox }
              && editor.transfer.accessibilityValue() as? String != nil, "the editor's controls and screens are named for VoiceOver")
        pw.window?.close()
        check(!editor.editorActive, "closing the window stops the editor polling")
    }
}
