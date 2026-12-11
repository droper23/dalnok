// Self-test: native editors for the core effects (Compressor so far). Each editor's parameter mapping is compared
// with the engine's own text, its displays are checked against values computed independently, it is driven with
// real mouse events, and its live readings come from the engine while a generated session plays.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import AVFoundation
import DalnokEngine

extension SelfTest {
    func nativeEffectEditors() async {
        // A track of its own with a known signal (earlier steps of the full run edit the session's clips): 220 Hz
        // bursts at −12 dBFS, 300 ms on and 300 ms off, for eight seconds (room for slow, loaded machines), so dynamics, repeats and tails all show.
        let url = workdir.appendingPathComponent("Editor Bursts.wav")
        let rate = s.engine.sampleRate
        if let format = AVAudioFormat(standardFormatWithSampleRate: rate, channels: 2),
           let file = try? AVAudioFile(forWriting: url, settings: format.settings),
           let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(rate * 8)) {
            buffer.frameLength = buffer.frameCapacity
            for i in 0..<Int(buffer.frameLength) {
                let t = Double(i) / rate, on = t.truncatingRemainder(dividingBy: 0.6) < 0.3
                let v = Float(on ? 0.25 * sin(2 * Double.pi * 220 * t) : 0)
                buffer.floatChannelData![0][i] = v; buffer.floatChannelData![1][i] = v
            }
            try? file.write(from: buffer)
        }
        let before = Set(s.tracks.map(\.id))
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in s.importFiles([url]) { done.resume() } }
        _ = await waitUntil { self.s.tracks.contains { !before.contains($0.id) } }
        guard let track = s.tracks.first(where: { !before.contains($0.id) && !$0.isInstrument })?.id else { return check(false, "editor tests: a track with a known signal") }
        defer { s.removeTrack(track) }
        for t in s.tracks where t.id != track && t.solo { s.setSolo(t.id, false) }
        await compressorEditor(track)
        await channelEQEditor(track)
        await delayEditor(track)
        await reverbEditor(track)
        await saturatorEditor(track)
        await limiterEditor(track)
        await gateEditor(track)
        await filterEditor(track)
        await chorusEditor(track)
        await utilityEditor(track)
    }

    /// Waits for live data in an editor. An editor polls only while Dalnok is the active app and its window is visible
    /// (PluginWindow); when another app is in front (a batch run on a machine in use), the test reads the engine on
    /// the editor's 30 Hz schedule itself, so the checks still measure the engine rather than the desktop.
    func waitLive(_ editor: some LiveEditor, timeout: Double = 8, _ condition: () -> Bool) async -> Bool {
        let end = Date().addingTimeInterval(timeout)
        while !condition() {
            if Date() > end { return false }
            if !editor.editorActive { editor.tick() }
            try? await Task.sleep(for: .milliseconds(33))
        }
        return true
    }

    /// Plays from the start of `track`'s first clip (earlier steps of the full run move clips, so 0 can be silence).
    func playFromFirstClip(_ track: DalnokTrackId) {
        let start = s.track(track)?.clips.map(\.start).min() ?? 0
        s.engine.seek(start)
        s.engine.play()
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

    private func compressorEditor(_ track: DalnokTrackId) async {
        typealias P = CompressorParams
        let e = s.engine, h = e.handle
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
        check(abs(env.reduction(at: tau) - depth * (1 - exp(-1))) < 1e-9 && env.reduction(at: env.windowMs) < 0.01 * env.reduction(at: env.onMs),
              "the step response falls with the attack and recovers with the release")
        // Live: compress the playing session hard and read the processor's own reduction into the screens.
        dalnok_plugin_set_parameter(h, slot, P.threshold.id, P.normalized(P.threshold, -50))
        dalnok_plugin_set_parameter(h, slot, P.ratio.id, P.normalized(P.ratio, 10))
        editor.setEditorActive(true)
        playFromFirstClip(track)
        let compressed = await waitLive(editor) { editor.reduction > 1 && editor.history.readings.count > 3 && !editor.transfer.trail.isEmpty }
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

    private func channelEQEditor(_ track: DalnokTrackId) async {
        typealias P = ChannelEQParams
        let e = s.engine, h = e.handle
        w.headers.select(track)
        let slot = (try? s.addPlugin(track, path: "dalnok:channel-eq")) ?? 0
        guard slot != 0 else { return check(false, "Dalnok Channel EQ inserts") }
        defer { s.removePlugin(track, slot) }
        w.openPluginWindow(track: track, slot: slot)
        guard let pw = w.pluginWindows[slot], let editor = pw.builtinEditor as? ChannelEQEditor else {
            return check(false, "the Channel EQ's window shows its own editor")
        }
        defer { pw.window?.close() }
        editor.layoutSubtreeIfNeeded()
        // Mapping against the engine's own text (frequency, gain, Q of a peak band).
        var bad: [String] = []
        let peak = P.bands[3]
        for (id, f) in [(peak.base + 1, P.freq), (peak.base + 2, P.gain), (peak.base + 3, P.q)] as [(UInt32, (Double) -> Double)] {
            for n in [0.0, 0.42, 1.0] {
                var buf = [CChar](repeating: 0, count: 64)
                guard dalnok_plugin_parameter_text(h, slot, id, n, &buf, 64) == DALNOK_OK else { bad.append("\(id) no text"); continue }
                let text = String(cString: buf).replacingOccurrences(of: "−", with: "-")
                let k = text.contains("kHz") ? 1000.0 : 1
                let v = text.split(whereSeparator: { !"0123456789.-".contains($0) }).first.flatMap { Double($0) }.map { $0 * k }
                if let v, abs(v - f(n)) <= max(0.011, abs(f(n)) * 0.006) { continue }
                bad.append("\(id)@\(n): \(text) vs \(f(n))")
            }
        }
        check(bad.isEmpty, "the EQ editor maps frequency, gain and Q as the engine does (\(bad.prefix(3)))")
        check(editor.keys.count == 8 && editor.dials.count == 4 && editor.screen.handles.count == 8, "eight band keys, four dials and eight handles")
        check(editor.keys.allSatisfy { editor.bounds.contains($0.frame) } && editor.dials.allSatisfy { editor.bounds.contains($0.frame) }, "controls fit the preferred size")
        pw.window?.setContentSize(CGSize(width: 660, height: 440))
        editor.layoutSubtreeIfNeeded()
        check(editor.keys.allSatisfy { editor.bounds.contains($0.frame) } && editor.screen.frame.width > 500, "and the minimum size")
        pw.window?.setContentSize(ChannelEQEditor.preferredSize)
        editor.layoutSubtreeIfNeeded()
        // Drag Peak 2's handle to 1 kHz, +6 dB: the engine's response peaks there.
        let screen = editor.screen
        func at(_ type: NSEvent.EventType, _ p: CGPoint, clicks: Int = 1, mods: NSEvent.ModifierFlags = []) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: screen.convert(p, to: nil), modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: screen.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
        }
        guard let handle = screen.handles.first(where: { $0.index == 3 }) else { return check(false, "Peak 2 has a handle") }
        let from = screen.point(of: handle), to = CGPoint(x: screen.x(1000), y: screen.y(6))
        screen.mouseDown(with: at(.leftMouseDown, from))
        for k in 1...8 { screen.mouseDragged(with: at(.leftMouseDragged, CGPoint(x: from.x + (to.x - from.x) * CGFloat(k) / 8, y: from.y + (to.y - from.y) * CGFloat(k) / 8))) }
        screen.mouseUp(with: at(.leftMouseUp, to))
        let moved = screen.handles[3]
        check(abs(log2(moved.hz / 1000)) < 0.03 && abs(moved.db - 6) < 0.3 && editor.selected == 3,
              String(format: "dragging handle 4 moves Peak 2 to %.0f Hz, %+.1f dB and selects it", moved.hz, moved.db))
        var hz = [1000.0, 100.0], db = [0.0, 0.0]
        dalnok_plugin_response(h, slot, &hz, 2, &db)
        let i1k = ChannelEQ.nearest(EQScreen.frequencies, 1000)
        check(abs(db[0] - 6) < 1 && abs(editor.screen.response[i1k] - db[0]) < 0.5,
              String(format: "the engine's response is +%.1f dB at 1 kHz and the screen draws that curve", db[0]))
        // Q: ⌥-drag up narrows; scroll works too.
        let q0 = P.q(editor.value(P.bands[3].base + 3))
        screen.mouseDown(with: at(.leftMouseDown, to, mods: .option))
        screen.mouseDragged(with: at(.leftMouseDragged, CGPoint(x: to.x, y: to.y - 60), mods: .option))
        screen.mouseUp(with: at(.leftMouseUp, CGPoint(x: to.x, y: to.y - 60), mods: .option))
        let q1 = P.q(editor.value(P.bands[3].base + 3))
        check(abs(q1 / q0 - 2) < 0.1, String(format: "⌥-dragging a handle up doubles its Q (%.2f → %.2f)", q0, q1))
        // Double-click switches the band off: the response is flat again at 1 kHz.
        screen.mouseDown(with: at(.leftMouseDown, screen.point(of: screen.handles[3]), clicks: 2))
        screen.mouseUp(with: at(.leftMouseUp, screen.point(of: screen.handles[3]), clicks: 2))
        dalnok_plugin_response(h, slot, &hz, 2, &db)
        check(!screen.handles[3].on && !editor.keys[3].isOn && abs(db[0]) < 0.5, String(format: "double-clicking the handle switches the band off (%.2f dB at 1 kHz)", db[0]))
        _ = editor.onSwitch.accessibilityPerformPress()
        check(screen.handles[3].on, "the BAND ON key switches it back on")
        // Band keys choose what the dials edit.
        _ = editor.keys[7].accessibilityPerformPress()
        check(editor.selected == 7 && editor.keys[7].isSelected && editor.dials.first?.accessibilityLabel() == "High Cut Frequency" && editor.dials[1].steps > 0,
              "the High Cut key puts its frequency and slope on the dials")
        _ = editor.keys[3].accessibilityPerformPress()
        // Live spectrum while playing.
        editor.setEditorActive(true)
        playFromFirstClip(track)
        let measured = await waitLive(editor) { editor.screen.spectrum != nil }
        e.pause()
        check(measured, "playing, the screen shows the measured output spectrum")
        saveView(editor, "channel-eq-editor.png")
        check(editor.keys.allSatisfy { ($0.accessibilityLabel() ?? "").hasPrefix("Edit ") } && (screen.accessibilityValue() as? String)?.contains("Peak 2") == true,
              "band keys and the curve are described for VoiceOver")
        pw.window?.close()
        check(!editor.editorActive, "closing the window stops the EQ polling")
    }
}

extension SelfTest {
    /// Plain-value mapping of `specs` against the engine's own text at a few positions (mismatches, empty when equal).
    func mappingMismatches(_ slot: Int32, _ specs: [CompressorParams.Spec]) -> [String] {
        var bad: [String] = []
        for spec in specs {
            for n in [0.0, 0.37, 0.81, 1.0] {
                var buf = [CChar](repeating: 0, count: 64)
                guard dalnok_plugin_parameter_text(s.engine.handle, slot, spec.id, n, &buf, 64) == DALNOK_OK else { bad.append("\(spec.id): no text"); continue }
                let text = String(cString: buf).replacingOccurrences(of: "−", with: "-")
                let k = text.contains("kHz") ? 1000.0 : text.hasSuffix(" s") ? 1000 : 1
                let v = text.split(whereSeparator: { !"0123456789.-".contains($0) }).first.flatMap { Double($0) }.map { $0 * k }
                let expected = CompressorParams.plain(spec, n)
                if let v, abs(v - expected) <= max(0.011, abs(expected) * 0.006) { continue }
                bad.append("\(spec.id)@\(n): \(text) vs \(expected)")
            }
        }
        return bad
    }

    func delayEditor(_ track: DalnokTrackId) async {
        typealias P = DelayParams
        let e = s.engine, h = e.handle
        w.headers.select(track)
        let slot = (try? s.addPlugin(track, path: "dalnok:delay")) ?? 0
        guard slot != 0 else { return check(false, "Dalnok Delay inserts") }
        defer { s.removePlugin(track, slot) }
        let bad = mappingMismatches(slot, [P.timeL, P.timeR, P.feedback, P.lowCut, P.highCut, P.mix])
        check(bad.isEmpty, "the Delay editor maps every parameter as the engine does (\(bad.prefix(3)))")
        // The loop filters' magnitude: the closed form against running the engine's own recursion on a 1 kHz sine.
        let rate = 48_000.0, hc = 4_000.0, lc = 300.0
        let cl = P.onePole(hc, rate), ch = P.onePole(lc, rate)
        var lp = 0.0, hpIn = 0.0, peak = 0.0
        for i in 0..<48_000 {
            let x = sin(2 * Double.pi * 1000 * Double(i) / rate)
            lp += cl * (x - lp); hpIn += ch * (lp - hpIn)
            if i > 24_000 { peak = max(peak, abs(lp - hpIn)) }
        }
        let closed = P.loopMagnitude(highCutHz: hc, lowCutHz: lc, hz: 1000, rate: rate)
        check(abs(peak - closed) < 0.01, String(format: "the repeat tone formula matches the loop's recursion at 1 kHz (%.3f vs %.3f)", closed, peak))
        let plain = P.echoes(timeL: 300, timeR: 450, feedback: 50, pingPong: false, passGain: 1)
        let left = plain.filter { !$0.right }
        check(left.count > 3 && abs(left[1].ms - 600) < 1e-9 && abs(left[1].db + 6.0206) < 0.001 && plain.contains { $0.right && abs($0.ms - 450) < 1e-9 },
              "stereo repeats fall every time on each side, 6 dB a pass at 50% feedback")
        let ping = P.echoes(timeL: 300, timeR: 450, feedback: 50, pingPong: true, passGain: 1)
        check(ping.count > 3 && !ping[0].right && ping[1].right && abs(ping[1].ms - 750) < 1e-9 && abs(ping[2].ms - 1050) < 1e-9,
              "ping pong starts left and alternates, each crossing adding the other side's time")

        w.openPluginWindow(track: track, slot: slot)
        guard let pw = w.pluginWindows[slot], let editor = pw.builtinEditor as? DelayEditor else { return check(false, "the Delay's window shows its own editor") }
        defer { pw.window?.close() }
        editor.layoutSubtreeIfNeeded()
        check(editor.dials.count == 6 && editor.dials.allSatisfy { editor.bounds.contains($0.view.frame) } && editor.bounds.contains(editor.pingPong.frame),
              "six dials and the ping pong key fit the editor")
        pw.window?.setContentSize(CGSize(width: 640, height: 420)); editor.layoutSubtreeIfNeeded()
        check(editor.dials.allSatisfy { editor.bounds.contains($0.view.frame) }, "and the minimum size")
        pw.window?.setContentSize(DelayEditor.preferredSize); editor.layoutSubtreeIfNeeded()
        func timeL() -> Double { var p = DalnokPluginParameter(); dalnok_plugin_parameter(h, slot, Int32(P.timeL.id), &p); return CompressorParams.plain(P.timeL, p.value) }
        // Drag the upper lane 200 pt right: the left time doubles.
        let before = timeL(), view = editor.echoes
        func at(_ type: NSEvent.EventType, _ p: CGPoint) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(p, to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        let start = CGPoint(x: 100, y: 20)
        view.mouseDown(with: at(.leftMouseDown, start))
        for k in 1...5 { view.mouseDragged(with: at(.leftMouseDragged, CGPoint(x: start.x + 40 * CGFloat(k), y: start.y))) }
        view.mouseUp(with: at(.leftMouseUp, CGPoint(x: start.x + 200, y: start.y)))
        check(abs(timeL() / before - 2) < 0.02 && abs((view.settings.list.first { !$0.right }?.ms ?? 0) - timeL()) < 0.01,
              String(format: "dragging the left lane doubles the left time (%.0f → %.0f ms) and the first left repeat follows", before, timeL()))
        _ = editor.pingPong.accessibilityPerformPress()
        check(editor.pingPong.isOn && view.settings.pingPong && view.settings.list.dropFirst().first?.right == true, "the ping pong key switches the pattern to alternate")
        _ = editor.pingPong.accessibilityPerformPress()
        editor.setEditorActive(true)
        playFromFirstClip(track)
        let heard = await waitLive(editor) { editor.output.recentPeak > -60 }
        e.pause()
        check(heard, String(format: "playing, the output screen shows the plug-in's measured level (%.0f dB)", editor.output.recentPeak))
        saveView(editor, "delay-editor.png")
        pw.window?.close()
        check(!editor.editorActive, "closing the window stops the Delay polling")
    }
}

extension SelfTest {
    func reverbEditor(_ track: DalnokTrackId) async {
        typealias P = ReverbParams
        let e = s.engine, h = e.handle
        w.headers.select(track)
        let slot = (try? s.addPlugin(track, path: "dalnok:reverb")) ?? 0
        guard slot != 0 else { return check(false, "Dalnok Reverb inserts") }
        defer { s.removePlugin(track, slot) }
        let bad = mappingMismatches(slot, [P.predelay, P.decay, P.size, P.damping, P.lowCut, P.width, P.mix])
        check(bad.isEmpty, "the Reverb editor maps every parameter as the engine does (\(bad.prefix(3)))")
        // The network's arithmetic: a line keeps exactly what makes −60 dB in the decay time; lows ring for Decay,
        // damped highs for less.
        let line = 50.0, t60 = 2.0, passes = t60 * 1000 / line
        check(abs(20 * log10(pow(P.passGain(lineMs: line, t60: t60), passes)) + 60) < 1e-6, "each line's gain gives −60 dB over the decay time")
        let low = P.decay(at: 30, t60: 2, dampingHz: 6000, size: 60, rate: 48_000), high = P.decay(at: 12_000, t60: 2, dampingHz: 6000, size: 60, rate: 48_000)
        check(abs(low - 2) < 0.02 && high < 1.5, String(format: "decay is %.2f s in the lows and %.2f s at 12 kHz with 6 kHz damping", low, high))
        check(abs(P.lineMs(size: 100)[7] - 73.1 * 1.6) < 1e-9 && abs(P.lineMs(size: 0)[0] - 29.7 * 0.4) < 1e-9, "Size scales the line lengths 0.4× to 1.6×")

        w.openPluginWindow(track: track, slot: slot)
        guard let pw = w.pluginWindows[slot], let editor = pw.builtinEditor as? ReverbEditor else { return check(false, "the Reverb's window shows its own editor") }
        defer { pw.window?.close() }
        editor.layoutSubtreeIfNeeded()
        check(editor.dials.count == 7 && editor.dials.allSatisfy { editor.bounds.contains($0.view.frame) } && editor.space.settings.lines.count == 8,
              "seven dials fit and the space shows eight lines")
        pw.window?.setContentSize(CGSize(width: 640, height: 420)); editor.layoutSubtreeIfNeeded()
        check(editor.dials.allSatisfy { editor.bounds.contains($0.view.frame) }, "and the minimum size")
        pw.window?.setContentSize(ReverbEditor.preferredSize); editor.layoutSubtreeIfNeeded()
        // Dragging the decay screen up lengthens the decay; the space up makes it larger.
        let d0 = editor.plain(P.decay), s0 = editor.plain(P.size)
        for (view, dy) in [(editor.decay as NSView, -100.0), (editor.space as NSView, -50.0)] as [(NSView, CGFloat)] {
            func at(_ type: NSEvent.EventType, _ y: CGFloat) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: view.bounds.midX, y: y), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
            }
            let y0 = view.bounds.midY
            view.mouseDown(with: at(.leftMouseDown, y0))
            for k in 1...5 { view.mouseDragged(with: at(.leftMouseDragged, y0 + dy * CGFloat(k) / 5)) }
            view.mouseUp(with: at(.leftMouseUp, y0 + dy))
        }
        check(abs(editor.plain(P.decay) / d0 - 2) < 0.05 && editor.plain(P.size) > s0 + 15,
              String(format: "dragging up doubles the decay (%.2f → %.2f s) and enlarges the space (%.0f → %.0f%%)", d0, editor.plain(P.decay), s0, editor.plain(P.size)))
        editor.setEditorActive(true)
        playFromFirstClip(track)
        let rang = await waitLive(editor) { (editor.tail.output.last ?? -90) > -70 && editor.tail.output.count > 5 }
        e.pause()
        check(rang, String(format: "playing, the tail screen shows the measured output (%.0f dB)", editor.tail.output.last ?? -90))
        saveView(editor, "reverb-editor.png")
        pw.window?.close()
        check(!editor.editorActive, "closing the window stops the Reverb polling")
    }
}

extension SelfTest {
    func saturatorEditor(_ track: DalnokTrackId) async {
        typealias P = SaturatorParams
        let e = s.engine, h = e.handle
        w.headers.select(track)
        let slot = (try? s.addPlugin(track, path: "dalnok:saturator")) ?? 0
        guard slot != 0 else { return check(false, "Dalnok Saturator inserts") }
        defer { s.removePlugin(track, slot) }
        let bad = mappingMismatches(slot, [P.drive, P.tone, P.output, P.mix])
        check(bad.isEmpty, "the Saturator editor maps every parameter as the engine does (\(bad.prefix(3)))")
        // The curve's harmonics: a symmetric curve makes only odd ones, the tube's asymmetry adds even ones, and a
        // hard clip below full scale adds nothing.
        let soft = P.harmonics(amplitude: 0.5, driveDb: 12, type: 0), tube = P.harmonics(amplitude: 0.5, driveDb: 12, type: 2)
        let clean = P.harmonics(amplitude: 0.5, driveDb: 0, type: 1)
        check(soft.levels[0] < -80 && soft.levels[1] > -30 && tube.levels[0] > -40 && clean.thd < 0.01,
              String(format: "soft: 2nd %.0f dB, 3rd %.0f dB; tube 2nd %.0f dB; clean hard clip THD %.3f%%", soft.levels[0], soft.levels[1], tube.levels[0], clean.thd))

        w.openPluginWindow(track: track, slot: slot)
        guard let pw = w.pluginWindows[slot], let editor = pw.builtinEditor as? SaturatorEditor else { return check(false, "the Saturator's window shows its own editor") }
        defer { pw.window?.close() }
        editor.layoutSubtreeIfNeeded()
        check(editor.dials.count == 4 && editor.typeKeys.count == 3 && (editor.dials.map(\.view) + editor.typeKeys).allSatisfy { editor.bounds.contains($0.frame) },
              "four dials and three type keys fit the editor")
        pw.window?.setContentSize(CGSize(width: 620, height: 420)); editor.layoutSubtreeIfNeeded()
        check((editor.dials.map(\.view) + editor.typeKeys).allSatisfy { editor.bounds.contains($0.frame) }, "and the minimum size")
        pw.window?.setContentSize(SaturatorEditor.preferredSize); editor.layoutSubtreeIfNeeded()
        _ = editor.typeKeys[2].accessibilityPerformPress()
        var p = DalnokPluginParameter(); dalnok_plugin_parameter(h, slot, Int32(P.type), &p)
        check(editor.type == 2 && fixedString(p.display).lowercased().contains("tube") && editor.typeKeys[2].isSelected && !editor.typeKeys[0].isSelected,
              "the Tube key sets the type (\(fixedString(p.display)))")
        check(abs(editor.curve.output(-0.5) - P.shape(-0.5 * pow(10, editor.plain(P.drive) / 20), type: 2) * pow(10, editor.plain(P.output) / 20)) < 1e-12,
              "the curve draws the engine's tube shaper at the current drive and output")
        let d0 = editor.plain(P.drive), view = editor.curve
        func at(_ type: NSEvent.EventType, _ y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: view.bounds.midX, y: y), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: at(.leftMouseDown, 150))
        for k in 1...5 { view.mouseDragged(with: at(.leftMouseDragged, 150 - 10 * CGFloat(k))) }
        view.mouseUp(with: at(.leftMouseUp, 100))
        check(abs(editor.plain(P.drive) - (d0 + 6)) < 0.2, String(format: "dragging the curve up adds drive (%.1f → %.1f dB)", d0, editor.plain(P.drive)))
        editor.setEditorActive(true)
        playFromFirstClip(track)
        let heard = await waitLive(editor) { !editor.curve.samples.isEmpty && editor.harmonics.settings.measured }
        e.pause()
        check(heard, "playing, measured samples sit on the curve and the harmonics follow the input level")
        saveView(editor, "saturator-editor.png")
        pw.window?.close()
        check(!editor.editorActive, "closing the window stops the Saturator polling")
    }
}

extension SelfTest {
    func limiterEditor(_ track: DalnokTrackId) async {
        typealias P = LimiterParams
        let e = s.engine, h = e.handle
        w.headers.select(track)
        let slot = (try? s.addPlugin(track, path: "dalnok:limiter")) ?? 0
        guard slot != 0 else { return check(false, "Dalnok Limiter inserts") }
        defer { s.removePlugin(track, slot) }
        let bad = mappingMismatches(slot, [P.gain, P.ceiling, P.release])
        check(bad.isEmpty, "the Limiter editor maps every parameter as the engine does (\(bad.prefix(3)))")
        w.openPluginWindow(track: track, slot: slot)
        guard let pw = w.pluginWindows[slot], let editor = pw.builtinEditor as? LimiterEditor else { return check(false, "the Limiter's window shows its own editor") }
        defer { pw.window?.close() }
        editor.layoutSubtreeIfNeeded()
        check(editor.dials.count == 3 && editor.dials.allSatisfy { editor.bounds.contains($0.view.frame) }, "three dials fit the editor")
        pw.window?.setContentSize(CGSize(width: 600, height: 400)); editor.layoutSubtreeIfNeeded()
        check(editor.dials.allSatisfy { editor.bounds.contains($0.view.frame) }, "and the minimum size")
        pw.window?.setContentSize(LimiterEditor.preferredSize); editor.layoutSubtreeIfNeeded()
        // Drag the ceiling down 3 dB on the staircase.
        let view = editor.stairs, c0 = editor.plain(P.ceiling)
        let pts = view.y(-3) - view.y(0)
        func at(_ type: NSEvent.EventType, _ y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: view.bounds.midX, y: y), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: at(.leftMouseDown, 100))
        for k in 1...4 { view.mouseDragged(with: at(.leftMouseDragged, 100 + pts * CGFloat(k) / 4)) }
        view.mouseUp(with: at(.leftMouseUp, 100 + pts))
        check(abs(editor.plain(P.ceiling) - (c0 - 3)) < 0.15 && abs(view.ceilingDb - editor.plain(P.ceiling)) < 1e-9,
              String(format: "dragging the staircase down lowers the ceiling 3 dB (%.1f → %.1f)", c0, editor.plain(P.ceiling)))
        // Push the session into the ceiling: output peaks stay at or under it while the limiter reports reduction.
        dalnok_plugin_set_parameter(h, slot, P.gain.id, CompressorParams.normalized(P.gain, 18))
        dalnok_plugin_set_parameter(h, slot, P.ceiling.id, CompressorParams.normalized(P.ceiling, -6))
        editor.setEditorActive(true)
        playFromFirstClip(track)
        let limiting = await waitLive(editor) { editor.stairs.reduction > 1 && editor.stairs.outDb > -40 }
        var worst = -90.0
        for _ in 0..<10 { editor.tick(); worst = max(worst, editor.stairs.outDb); try? await Task.sleep(for: .milliseconds(30)) }
        e.pause()
        check(limiting && worst <= -6 + 0.1, String(format: "playing +18 dB into a −6 dB ceiling: −%.1f dB reduction, output peaks %.2f dBFS", editor.stairs.reduction, worst))
        check(editor.history.readings.contains { $0 > 1 }, "the history shows the reduction the processor reported")
        check(editor.loudness.reading.momentary.isFinite || editor.loudness.reading.short_term.isFinite, "the mix loudness reads the master's live meter")
        saveView(editor, "limiter-editor.png")
        pw.window?.close()
        check(!editor.editorActive, "closing the window stops the Limiter polling")
    }

    func gateEditor(_ track: DalnokTrackId) async {
        typealias P = GateParams
        let e = s.engine, h = e.handle
        w.headers.select(track)
        let slot = (try? s.addPlugin(track, path: "dalnok:gate")) ?? 0
        guard slot != 0 else { return check(false, "Dalnok Gate inserts") }
        defer { s.removePlugin(track, slot) }
        let bad = mappingMismatches(slot, [P.threshold, P.range, P.attack, P.hold, P.release, P.hysteresis])
        check(bad.isEmpty, "the Gate editor maps every parameter as the engine does (\(bad.prefix(3)))")
        // The envelope model against the engine's per-sample loop (Gate::process), run here at 48 kHz.
        let st = GateParams.Settings(threshold: -30, range: -40, attackMs: 2, holdMs: 30, releaseMs: 50, hysteresis: 6)
        do {
            let rate = 48_000.0, open = pow(10, st.threshold / 20), close = pow(10, st.close / 20), floor = st.floor
            let ac = 1 - exp(-1 / (st.attackMs * 1e-3 * rate)), rc = 1 - exp(-1 / (st.releaseMs * 1e-3 * rate))
            let holdFrames = Int(st.holdMs * 1e-3 * rate), onFrames = Int(st.onMs * 1e-3 * rate)
            var isOpen = false, holdLeft = 0, gain = floor, worst = 0.0
            for n in 0..<Int(st.windowMs * 1e-3 * rate) {
                let level = n < onFrames ? 0.1 : 0.001
                if level >= open { isOpen = true; holdLeft = holdFrames } else if isOpen && level < close { if holdLeft > 0 { holdLeft -= 1 } else { isOpen = false } }
                gain += ((isOpen ? 1 : floor) > gain ? ac : rc) * ((isOpen ? 1 : floor) - gain)
                worst = max(worst, abs(gain - GateParams.gain(at: Double(n + 1) / rate * 1000, st)))
            }
            check(worst < 0.01, String(format: "the envelope model follows the engine's attack, hold and release loop (worst %.4f)", worst))
        }
        w.openPluginWindow(track: track, slot: slot)
        guard let pw = w.pluginWindows[slot], let editor = pw.builtinEditor as? GateEditor else { return check(false, "the Gate's window shows its own editor") }
        defer { pw.window?.close() }
        editor.layoutSubtreeIfNeeded()
        check(editor.dials.count == 6 && editor.dials.allSatisfy { editor.bounds.contains($0.view.frame) }, "six dials fit the Gate editor")
        pw.window?.setContentSize(CGSize(width: 620, height: 400)); editor.layoutSubtreeIfNeeded()
        check(editor.dials.allSatisfy { editor.bounds.contains($0.view.frame) }, "and the minimum size")
        pw.window?.setContentSize(GateEditor.preferredSize); editor.layoutSubtreeIfNeeded()
        // Drag right on the hysteresis screen: the threshold rises 10 dB.
        let view = editor.loop, t0 = editor.plain(P.threshold)
        let pts = view.x(-30) - view.x(-40)
        func at(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: x, y: view.bounds.midY), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: at(.leftMouseDown, 60))
        for k in 1...4 { view.mouseDragged(with: at(.leftMouseDragged, 60 + pts * CGFloat(k) / 4)) }
        view.mouseUp(with: at(.leftMouseUp, 60 + pts))
        check(abs(editor.plain(P.threshold) - (t0 + 10)) < 0.2 && abs(view.settings.threshold - editor.plain(P.threshold)) < 1e-9,
              String(format: "dragging the hysteresis screen right raises the threshold 10 dB (%.1f → %.1f)", t0, editor.plain(P.threshold)))
        // Live: −12 dBFS bursts with 300 ms gaps through a −30 dB threshold: open on the bursts, closed between them.
        dalnok_plugin_set_parameter(h, slot, P.threshold.id, CompressorParams.normalized(P.threshold, -30))
        dalnok_plugin_set_parameter(h, slot, P.range.id, CompressorParams.normalized(P.range, -60))
        dalnok_plugin_set_parameter(h, slot, P.hold.id, CompressorParams.normalized(P.hold, 10))
        dalnok_plugin_set_parameter(h, slot, P.release.id, CompressorParams.normalized(P.release, 20))
        editor.setEditorActive(true)
        playFromFirstClip(track)
        let gated = await waitLive(editor) {
            editor.key.reductions.contains { $0 >= 20 } && editor.key.reductions.contains { $0 < 1 } && !editor.loop.trail.isEmpty
        }
        e.pause()
        let open = editor.loop.trail.filter { $0.0 > -20 }
        check(gated, String(format: "playing, the gate reports closing between bursts and opening on them (deepest %.0f dB, %d readings)",
                            editor.key.reductions.max() ?? 0, editor.key.reductions.count))
        check(!open.isEmpty && open.allSatisfy { $0.1 > -1.5 }, "measured points on the bursts sit on the open branch (\(open.suffix(3).map { String(format: "%.1f", $0.1) }))")
        saveView(editor, "gate-editor.png")
        pw.window?.close()
        check(!editor.editorActive, "closing the window stops the Gate polling")
    }

    func filterEditor(_ track: DalnokTrackId) async {
        typealias P = FilterParams
        let e = s.engine, h = e.handle
        w.headers.select(track)
        let slot = (try? s.addPlugin(track, path: "dalnok:filter")) ?? 0
        guard slot != 0 else { return check(false, "Dalnok Filter inserts") }
        defer { s.removePlugin(track, slot) }
        let bad = mappingMismatches(slot, [P.cutoff, P.resonance, P.mix])
        let names = (0..<4).map { i -> String in
            var buf = [CChar](repeating: 0, count: 64); _ = dalnok_plugin_parameter_text(h, slot, P.type, Double(i) / 3, &buf, 64); return String(cString: buf).uppercased()
        }
        check(bad.isEmpty && names == P.typeNames, "the Filter editor maps every parameter as the engine does (\(bad.prefix(3)), \(names))")
        // The exact response against a copy of the engine's loop (Filter::process, no glide), sines at 48 kHz.
        do {
            var worst = 0.0
            for (type, fc, q, mix, f) in [(0, 1000.0, 0.707, 100.0, 1000.0), (0, 1000, 4, 100, 700), (1, 300, 2, 100, 150), (2, 2000, 3, 100, 2500),
                                          (3, 500, 1, 100, 400), (0, 8000, 0.707, 50, 15000), (1, 50, 10, 100, 51)] {
                let st = P.Settings(type: type, cutoff: fc, resonance: q, mix: mix, rate: 48_000)
                let g = st.g, k = st.k, a1 = 1 / (1 + g * (g + k)), a2 = g * a1, a3 = g * a2
                var ic1 = 0.0, ic2 = 0.0, peak = 0.0
                let n = 96_000
                for i in 0..<n {
                    let v0 = sin(2 * Double.pi * f * Double(i) / 48_000), v3 = v0 - ic2
                    let v1 = a1 * ic1 + a2 * v3, v2 = ic2 + a2 * ic1 + a3 * v3
                    ic1 = 2 * v1 - ic1; ic2 = 2 * v2 - ic2
                    let y = [v2, v0 - k * v1 - v2, v1 * k, v0 - k * v1][type], out = v0 + mix / 100 * (y - v0)
                    if i > n - 24_000 { peak = max(peak, abs(out)) }
                }
                worst = max(worst, abs(20 * log10(peak) - P.response(f, st).db))
            }
            check(worst < 0.05, String(format: "the exact response matches the engine's filter loop on sines (worst %.3f dB)", worst))
            // Poles and zeros reproduce the same magnitude shape (up to a constant gain), and sit where the theory puts them.
            var spread = 0.0
            for type in 0..<4 {
                let st = P.Settings(type: type, cutoff: 1200, resonance: 3, mix: 100, rate: 48_000), (poles, zeros) = P.polesAndZeros(st)
                let ratios = stride(from: 40.0, to: 20_000, by: 997).compactMap { f -> Double? in
                    let wv = 2 * Double.pi * f / 48_000, z = P.Complex(re: cos(wv), im: sin(wv))
                    func dist(_ p: P.Complex) -> Double { hypot(z.re - p.re, z.im - p.im) }
                    let pz = zeros.map(dist).reduce(1, *) / poles.map(dist).reduce(1, *), m = P.response(f, st).magnitude
                    return pz > 1e-9 && m > 1e-9 ? m / pz : nil
                }
                if let lo = ratios.min(), let hi = ratios.max() { spread = max(spread, hi / lo - 1) }
            }
            let notch = P.polesAndZeros(P.Settings(type: 3, cutoff: 1200, resonance: 3, mix: 100, rate: 48_000)).zeros[0]
            check(spread < 1e-6 && abs(notch.magnitude - 1) < 1e-9 && abs(atan2(notch.im, notch.re) - 2 * Double.pi * 1200 / 48_000) < 1e-9,
                  String(format: "the z-plane's poles and zeros give the same response (spread %.1e); the notch's zeros sit on the circle at the cutoff", spread))
        }
        w.openPluginWindow(track: track, slot: slot)
        guard let pw = w.pluginWindows[slot], let editor = pw.builtinEditor as? FilterEditor else { return check(false, "the Filter's window shows its own editor") }
        defer { pw.window?.close() }
        editor.layoutSubtreeIfNeeded()
        let fits = { editor.dials.allSatisfy { editor.bounds.contains($0.view.frame) } && editor.typeKeys.allSatisfy { editor.bounds.contains($0.frame) } }
        check(editor.dials.count == 3 && editor.typeKeys.count == 4 && fits(), "three dials and four type keys fit the Filter editor")
        pw.window?.setContentSize(CGSize(width: 660, height: 420)); editor.layoutSubtreeIfNeeded()
        check(fits(), "and the minimum size")
        pw.window?.setContentSize(FilterEditor.preferredSize); editor.layoutSubtreeIfNeeded()
        _ = editor.typeKeys[1].accessibilityPerformPress()
        check(editor.typeIndex == 1 && editor.typeKeys[1].isSelected && editor.response.settings.type == 1, "the High-pass key selects high-pass")
        _ = editor.typeKeys[0].accessibilityPerformPress()
        // Drag one octave right on the response: the cutoff doubles.
        let view = editor.response, c0 = editor.plain(P.cutoff), dx = view.x(c0 * 2) - view.x(c0), x0 = view.x(c0)
        func at(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: x, y: view.bounds.midY), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: at(.leftMouseDown, x0))
        for k in 1...4 { view.mouseDragged(with: at(.leftMouseDragged, x0 + dx * CGFloat(k) / 4)) }
        view.mouseUp(with: at(.leftMouseUp, x0 + dx))
        check(abs(editor.plain(P.cutoff) / c0 - 2) < 0.03, String(format: "dragging the response one octave right doubles the cutoff (%.0f → %.0f Hz)", c0, editor.plain(P.cutoff)))
        // Live: a resonant low-pass at the bursts' 220 Hz; the response measured from the signal matches the curve there.
        dalnok_plugin_set_parameter(h, slot, P.cutoff.id, CompressorParams.normalized(P.cutoff, 220))
        dalnok_plugin_set_parameter(h, slot, P.resonance.id, CompressorParams.normalized(P.resonance, 2))
        editor.setEditorActive(true)
        playFromFirstClip(track)
        func near220() -> (Double, Double)? { editor.response.measured.min { abs(log($0.0 / 220)) < abs(log($1.0 / 220)) }.flatMap { abs(log($0.0 / 220)) < 0.06 ? $0 : nil } }
        let heard = await waitLive(editor) { (near220().map { abs($0.1 - 6) < 1.5 } ?? false) }
        e.pause()
        let point = near220(), exact = P.response(point?.0 ?? 220, editor.response.settings).db
        check(heard, String(format: "playing, the measured response at %.0f Hz is %.1f dB where the curve says %.1f dB", point?.0 ?? 0, point?.1 ?? -99, exact))
        check(editor.response.measured.count == 1 && editor.response.measured.allSatisfy { abs($0.0 - 220) < 4 }, "one measured dot, at the tone (220 Hz) and nowhere else (\(editor.response.measured.count) dots)")
        saveView(editor, "filter-editor.png")
        pw.window?.close()
        check(!editor.editorActive, "closing the window stops the Filter polling")
    }

    func chorusEditor(_ track: DalnokTrackId) async {
        typealias P = ChorusParams
        let e = s.engine, h = e.handle
        w.headers.select(track)
        let slot = (try? s.addPlugin(track, path: "dalnok:chorus")) ?? 0
        guard slot != 0 else { return check(false, "Dalnok Chorus inserts") }
        defer { s.removePlugin(track, slot) }
        let bad = mappingMismatches(slot, [P.rate, P.depth, P.delay, P.mix])
        check(bad.isEmpty, "the Chorus editor maps every parameter as the engine does (\(bad.prefix(3)))")
        // The comb against a copy of the engine's loop (Chorus::process) with the sweep stopped (depth 0), 48 kHz.
        do {
            let rate = 48_000.0
            func run(_ f: Double, delayMs: Double, mix: Double) -> Double {
                let size = Int((rate * 0.05).rounded(.up)) + 4, d = delayMs * 1e-3 * rate, m = mix / 100
                var line = [Float](repeating: 0, count: size), write = 0, peak = 0.0
                let n = 48_000
                for i in 0..<n {
                    var pos = Double(write) - d; while pos < 0 { pos += Double(size) }
                    let k = Int(pos), fr = pos - Double(k)
                    let a = line[k % size], b = line[(k + 1) % size], wet = Double(a) + fr * Double(b - a)
                    let dry = Double(Float(sin(2 * .pi * f * Double(i) / rate)))
                    line[write] = Float(dry)
                    let out = dry + m * (0.5 * (dry + wet) - dry)
                    if i > n - 12_000 { peak = max(peak, abs(out)) }
                    write = (write + 1) % size
                }
                return 20 * log10(max(peak, 1e-9))
            }
            var worst = 0.0
            for (f, d, m) in [(200.0, 12.0, 100.0), (1000, 12, 100), (3100, 7, 60), (530, 25, 30)] {
                worst = max(worst, abs(run(f, delayMs: d, mix: m) - P.combDb(f, delayMs: d, mix: m)))
            }
            let notch = run(1000 / 24, delayMs: 12, mix: 100)
            check(worst < 0.05 && notch < -40, String(format: "the comb matches the engine's loop (worst %.3f dB; first notch at 41.7 Hz %.0f dB)", worst, notch))
            let st = P.Settings(rateHz: 1, depthMs: 4, delayMs: 12, mix: 100, rate: rate)
            let opposite = stride(from: 0.0, to: 1, by: 0.01).allSatisfy { abs(P.delayMs(phase: $0, right: false, st) + P.delayMs(phase: $0, right: true, st) - 24) < 1e-9 }
            check(opposite && abs(P.delayMs(phase: 0.25, right: false, st) - 16) < 1e-9 && abs(P.delayMs(phase: 0.25, right: true, st) - 8) < 1e-9,
                  "the sweep swings the two sides in opposite directions between delay ± depth")
        }
        w.openPluginWindow(track: track, slot: slot)
        guard let pw = w.pluginWindows[slot], let editor = pw.builtinEditor as? ChorusEditor else { return check(false, "the Chorus's window shows its own editor") }
        defer { pw.window?.close() }
        editor.layoutSubtreeIfNeeded()
        check(editor.dials.count == 4 && editor.dials.allSatisfy { editor.bounds.contains($0.view.frame) }, "four dials fit the Chorus editor")
        pw.window?.setContentSize(CGSize(width: 620, height: 400)); editor.layoutSubtreeIfNeeded()
        check(editor.dials.allSatisfy { editor.bounds.contains($0.view.frame) }, "and the minimum size")
        pw.window?.setContentSize(ChorusEditor.preferredSize); editor.layoutSubtreeIfNeeded()
        // Drag up on the sweep: the depth grows 2 ms.
        let view = editor.sweep, d0 = editor.plain(P.depth), pts = view.y(0) - view.y(2)
        func at(_ type: NSEvent.EventType, _ y: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: view.bounds.midX, y: y), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: at(.leftMouseDown, 60))
        for k in 1...4 { view.mouseDragged(with: at(.leftMouseDragged, 60 - pts * CGFloat(k) / 4)) }
        view.mouseUp(with: at(.leftMouseUp, 60 - pts))
        check(abs(editor.plain(P.depth) - (d0 + 2)) < 0.1, String(format: "dragging the sweep up deepens it 2 ms (%.1f → %.1f)", d0, editor.plain(P.depth)))
        // Live: a mono source widens with depth (correlation drops) and is identical on both sides without it.
        dalnok_plugin_set_parameter(h, slot, P.depth.id, CompressorParams.normalized(P.depth, 6))
        dalnok_plugin_set_parameter(h, slot, P.mix.id, CompressorParams.normalized(P.mix, 100))
        dalnok_plugin_set_parameter(h, slot, P.rate.id, CompressorParams.normalized(P.rate, 2))
        editor.setEditorActive(true)
        playFromFirstClip(track)
        let wide = await waitLive(editor) { (editor.image.correlation ?? 1) < 0.95 }
        let widened = editor.image.correlation
        saveView(editor, "chorus-editor.png")
        dalnok_plugin_set_parameter(h, slot, P.depth.id, CompressorParams.normalized(P.depth, 0))
        let narrow = await waitLive(editor) { (editor.image.correlation ?? 0) > 0.999 }
        e.pause()
        check(wide && narrow, String(format: "playing, depth widens a mono source (correlation %.2f) and none leaves it mono (%.3f)", widened ?? 9, editor.image.correlation ?? 9))
        pw.window?.close()
        check(!editor.editorActive, "closing the window stops the Chorus polling")
    }

    func utilityEditor(_ track: DalnokTrackId) async {
        typealias P = UtilityParams
        let e = s.engine, h = e.handle
        w.headers.select(track)
        let slot = (try? s.addPlugin(track, path: "dalnok:utility")) ?? 0
        guard slot != 0 else { return check(false, "Dalnok Utility inserts") }
        defer { s.removePlugin(track, slot) }
        let bad = mappingMismatches(slot, [P.gain, P.width, P.balance])
        check(bad.isEmpty, "the Utility editor maps every parameter as the engine does (\(bad.prefix(3)))")
        // The matrix against a copy of the engine's per-sample code (Utility::changed + process).
        do {
            var worst = 0.0
            for st in [P.Settings(), P.Settings(gainDb: -6, width: 150, balance: 0.4), P.Settings(gainDb: 3, width: 0, invertL: true, balance: -0.7),
                       P.Settings(gainDb: -60, width: 100), P.Settings(gainDb: 12, width: 200, mono: true, invertR: true)] {
                let m = P.matrix(st)
                let gain = st.gainDb <= -60 ? 0 : pow(10, st.gainDb / 20), b = st.balance, wd = st.mono ? 0 : st.width / 100
                let gl = (st.invertL ? -1.0 : 1) * (b > 0 ? 1 - b : 1), gr = (st.invertR ? -1.0 : 1) * (b < 0 ? 1 + b : 1)
                for (x, y) in [(0.3, -0.2), (1.0, 0.0), (0.0, 1.0), (-0.5, 0.25)] {
                    let l = x * gl, r = y * gr, mid = 0.5 * (l + r), side = 0.5 * (l - r) * wd
                    worst = max(worst, abs((mid + side) * gain - (m[0][0] * x + m[0][1] * y)), abs((mid - side) * gain - (m[1][0] * x + m[1][1] * y)))
                }
            }
            check(worst < 1e-12, String(format: "the matrix is the engine's polarity, balance, width, mono and gain (worst %.1e)", worst))
        }
        w.openPluginWindow(track: track, slot: slot)
        guard let pw = w.pluginWindows[slot], let editor = pw.builtinEditor as? UtilityEditor else { return check(false, "the Utility's window shows its own editor") }
        defer { pw.window?.close() }
        editor.layoutSubtreeIfNeeded()
        let fits = { editor.dials.allSatisfy { editor.bounds.contains($0.view.frame) } && editor.switches.allSatisfy { editor.bounds.contains($0.view.frame) } }
        check(editor.dials.count == 3 && editor.switches.count == 3 && fits(), "three dials and three switches fit the Utility editor")
        pw.window?.setContentSize(CGSize(width: 620, height: 400)); editor.layoutSubtreeIfNeeded()
        check(fits(), "and the minimum size")
        pw.window?.setContentSize(UtilityEditor.preferredSize); editor.layoutSubtreeIfNeeded()
        // Drag a quarter of the image's width right: balance +0.5.
        let view = editor.image, b0 = editor.plain(P.balance), dx = view.bounds.width / 4
        func at(_ type: NSEvent.EventType, _ x: CGFloat) -> NSEvent {
            NSEvent.mouseEvent(with: type, location: view.convert(CGPoint(x: x, y: view.bounds.midY), to: nil), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                               windowNumber: view.window?.windowNumber ?? 0, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!
        }
        view.mouseDown(with: at(.leftMouseDown, 40))
        for k in 1...4 { view.mouseDragged(with: at(.leftMouseDragged, 40 + dx * CGFloat(k) / 4)) }
        view.mouseUp(with: at(.leftMouseUp, 40 + dx))
        check(abs(editor.plain(P.balance) - (b0 + 0.5)) < 0.02, String(format: "dragging the image right moves the balance (%.2f → %.2f)", b0, editor.plain(P.balance)))
        dalnok_plugin_set_parameter(h, slot, P.balance.id, CompressorParams.normalized(P.balance, 0))
        // Live: inverting one side of the mono burst track gives a correlation of −1; Mono then cancels it to silence.
        guard let invert = editor.switches.first(where: { $0.id == P.invertL })?.view, let mono = editor.switches.first(where: { $0.id == P.mono })?.view else {
            return check(false, "the Utility has Ø LEFT and MONO keys")
        }
        _ = invert.accessibilityPerformPress()
        check(editor.on(P.invertL) && editor.matrix.settings.invertL, "Ø LEFT inverts the left channel")
        editor.setEditorActive(true)
        playFromFirstClip(track)
        let opposite = await waitLive(editor) { (editor.image.correlation ?? 1) < -0.99 }
        let corr = editor.image.correlation ?? 9
        saveView(editor, "utility-editor.png")
        _ = mono.accessibilityPerformPress()
        let cancelled = await waitLive(editor) { editor.levels.input > -30 && editor.levels.left < -100 && editor.levels.right < -100 }
        e.pause()
        check(opposite, String(format: "playing, Ø LEFT on a mono source measures correlation %.3f", corr))
        check(cancelled, String(format: "and Mono cancels it to silence while the input plays (in %.0f dB, out %.0f / %.0f dB)", editor.levels.input, editor.levels.left, editor.levels.right))
        pw.window?.close()
        check(!editor.editorActive, "closing the window stops the Utility polling")
    }
}

/// Self-test helper for nearest grid index.
enum ChannelEQ {
    static func nearest(_ xs: [Double], _ v: Double) -> Int { xs.indices.min { abs(xs[$0] - v) < abs(xs[$1] - v) } ?? 0 }
}

/// Editors whose live readings the self-test can pump when their window can't be active.
@MainActor protocol LiveEditor { var editorActive: Bool { get }; func tick() }
extension CompressorEditor: LiveEditor {}
extension ChannelEQEditor: LiveEditor {}
extension DelayEditor: LiveEditor {}
extension ReverbEditor: LiveEditor {}
extension SaturatorEditor: LiveEditor {}
extension LimiterEditor: LiveEditor {}
extension GateEditor: LiveEditor {}
extension FilterEditor: LiveEditor {}
extension ChorusEditor: LiveEditor {}
extension UtilityEditor: LiveEditor {}
