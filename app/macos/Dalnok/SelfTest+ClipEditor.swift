// Self-test: the docked clip editor (double-click to open, Clip / Devices switch), MIDI clip resize and creation in
// the lanes, notes drawn by double-click-drag, note and plug-in copy/paste, Q on MIDI and audio, the hover playhead
// and Play from a selection.
// SPDX-License-Identifier: GPL-3.0-or-later
import AppKit
import DalnokEngine

extension SelfTest {
    private func click(_ v: NSView, _ windowPoint: CGPoint, clicks: Int = 1, mods: NSEvent.ModifierFlags = []) -> NSEvent {
        NSEvent.mouseEvent(with: .leftMouseDown, location: windowPoint, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: w.window!.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }
    private func ev(_ type: NSEvent.EventType, _ p: CGPoint, clicks: Int = 1) -> NSEvent {
        NSEvent.mouseEvent(with: type, location: p, modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
                           windowNumber: w.window!.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
    }
    /// A window point in a track's lane at a timeline frame.
    private func lanePoint(_ track: DalnokTrackId, frame: Double) -> CGPoint? {
        guard let i = s.tracks.firstIndex(where: { $0.id == track }) else { return nil }
        let tl = w.timeline
        let y = tl.laneY(i) + s.laneHeight(i) / 2
        return tl.convert(CGPoint(x: tl.xPos(forFrame: frame), y: y), to: nil)
    }

    /// Edit commands as key presses (the menu path the app takes even while another app is active).
    private func key(_ chars: String, _ code: UInt16) -> Bool {
        NSApp.mainMenu?.performKeyEquivalent(with: keyEvent(chars, code: code, .command)) ?? false
    }

    func clipEditorSteps() async {
        let e = s.engine
        e.pause()
        let savedMode = MainWindowController.bottomMode, savedShown = MainWindowController.showDevicePanel
        let savedStrength = QuantizeSetting.strength, savedGrid = QuantizeSetting.grid
        QuantizeSetting.strength = 1; QuantizeSetting.grid = 0.25
        defer {
            QuantizeSetting.strength = savedStrength; QuantizeSetting.grid = savedGrid
            MainWindowController.bottomMode = savedMode
            if MainWindowController.showDevicePanel != savedShown { w.toggleDevicePanel(nil) }
            w.applyBottomMode()
            DevicePanel.copied = nil
            w.clipEditor.focused = false
        }
        w.window?.makeKeyAndOrderFront(nil)
        let tracksBefore = s.tracks.map(\.id)
        let bar = Double(s.framesPerBeat * 4)

        // An empty audio track: double-clicking its lane makes a one-bar MIDI clip (the track becomes an instrument
        // track) and opens it in the docked editor.
        let fresh = s.addTrack("Selftest Empty")
        w.timeline.layoutSubtreeIfNeeded()
        if let i = s.tracks.firstIndex(where: { $0.id == fresh }) { w.timeline.revealTrack(at: i) }
        guard let p = lanePoint(fresh, frame: bar * 1.5) else { return check(false, "the new track's lane is on screen") }
        w.timeline.mouseDown(with: click(w.timeline, p, clicks: 2))
        w.timeline.mouseUp(with: ev(.leftMouseUp, p, clicks: 2))
        let made = s.track(fresh)?.clips.first
        check(made?.isMidi == true && s.track(fresh)?.isInstrument == true, "double-clicking an empty lane makes a MIDI clip (the track becomes an instrument track)")
        check(made.map { abs(Double($0.start) - bar) < 2 && abs(Double($0.length) - bar) < 2 } == true,
              "the new clip fills the bar that was clicked (\(made?.start ?? -1), \(made?.length ?? -1))")
        check(MainWindowController.bottomMode == .clip && !w.clipEditor.isHidden && w.clipEditor.clipId == made?.id && w.devicePanel.isHidden,
              "the new clip opens in the clip editor at the bottom, in place of the devices")
        guard let midi = made?.id else { return }

        // Resizing a MIDI clip from its right edge lengthens it (it used to collapse to one frame).
        w.timeline.selectClips([midi])
        let len0 = s.clip(midi)?.length ?? 0
        dragClip(midi, zone: "right", fraction: 1)
        let len1 = s.clip(midi)?.length ?? 0
        check(len1 > len0 + Int64(bar / 2), "dragging a MIDI clip's right edge lengthens it (\(len0) → \(len1))")
        dragClip(midi, zone: "right", fraction: -0.25)
        check((s.clip(midi)?.length ?? 0) > len0 / 2 && (s.clip(midi)?.length ?? 0) < len1, "and shortens it without it disappearing")

        // Notes: double-click and drag draws a note as long as the drag.
        w.openInClipEditor(midi)
        let roll = w.clipEditor.roll
        w.clipEditor.layoutSubtreeIfNeeded()
        roll.fitToClip()
        guard let c = s.clip(midi) else { return }
        let beat = Double(s.framesPerBeat)
        let a = roll.convert(CGPoint(x: roll.x(Double(c.start) + 0.1 * roll.snapFrames), y: roll.y(64) + roll.rowHeight / 2), to: nil)
        let b = roll.convert(CGPoint(x: roll.x(Double(c.start) + beat * 2), y: roll.y(64) + roll.rowHeight / 2), to: nil)
        roll.mouseDown(with: click(roll, a, clicks: 2))
        for k in 1...6 { roll.mouseDragged(with: ev(.leftMouseDragged, CGPoint(x: a.x + (b.x - a.x) * CGFloat(k) / 6, y: a.y), clicks: 2)) }
        roll.mouseUp(with: ev(.leftMouseUp, b, clicks: 2))
        let drawn = s.clip(midi)?.notes.first { $0.pitch == 64 }
        check(drawn.map { abs(Double($0.length) - beat * 2) <= roll.snapFrames / 2 + 1 } == true && e.undoName == "Add Note",
              "double-click-dragging draws a note two beats long, one undo step (\(drawn?.length ?? -1) frames, \(e.undoName))")
        check(w.pianoRollIsKey, "the docked piano roll takes the editing keys once clicked")
        await scaleGuide(roll, midi)
        try? w.snapshot(to: workdir.appendingPathComponent("clip-editor-midi.png"))

        // Copy and paste notes (⌘C / ⌘V at the playhead), duplicate (⌘D).
        roll.selection = Set((s.clip(midi)?.notes ?? []).map { roll.key($0) })
        check(key("c", 8) && PianoRollView.clipboard.count == roll.selection.count, "⌘C copies the selected notes")
        let pasteAt = c.start + Int64(beat * 3)
        e.seek(pasteAt); await waitUntil { e.position == pasteAt }
        let n0 = s.clip(midi)?.notes.count ?? 0
        check(key("v", 9) && s.clip(midi)?.notes.count == n0 + 1, "⌘V pastes the notes in the clip")
        check(s.clip(midi)?.notes.contains { $0.pitch == 64 && $0.start == pasteAt - c.start + c.offset } == true, "at the playhead")
        check(key("d", 2) && s.clip(midi)?.notes.count == n0 + 2, "⌘D repeats the selected notes")

        // The piano roll's playhead follows the transport.
        let into = c.start + Int64(beat)
        e.seek(into); _ = await waitUntil { e.position == into }
        w.clipEditor.tick()
        check(!roll.playheadLayer.isHidden && abs(roll.playheadLayer.frame.midX - roll.x(Double(into))) <= 2,
              "the piano roll shows the playhead (\(roll.playheadLayer.frame.midX) vs \(roll.x(Double(into))))")
        // Q quantizes the selected notes with the quantize value; Play starts at the selected notes.
        let off = Int64(roll.snapFrames * 0.3)
        let sixteenth = beat / 4
        s.setNotes(midi, [DalnokNote(start: c.offset + Int64(sixteenth) + off, length: Int64(sixteenth), pitch: 70, velocity: 100)])
        roll.selection = []
        roll.keyDown(with: keyEvent("q", code: 12))
        let q = s.clip(midi)?.notes.first?.start ?? -1
        check(abs(Double(q - c.offset) - sixteenth) <= 1 && e.undoName == "Quantize", "Q quantizes the notes to 1/16 (\(q - c.offset) vs \(sixteenth))")
        roll.selection = Set((s.clip(midi)?.notes ?? []).map { roll.key($0) })
        e.seek(0); await waitUntil { e.position == 0 }
        w.togglePlay()
        _ = await waitUntil { e.position > 0 }
        check(abs(Double(e.position) - (Double(c.start) + sixteenth)) <= 4_096, "Play starts at the selected notes (\(e.position))")
        e.pause()
        // Clip ▸ MIDI Functions on the docked editor: the selected note only (and it stays selected), then every note.
        let oneBeat = Int64(beat)
        s.setNotes(midi, [DalnokNote(start: c.offset, length: 100, pitch: 60, velocity: 100),
                          DalnokNote(start: c.offset + oneBeat, length: 100, pitch: 62, velocity: 100)])
        roll.selection = [PianoRollView.NoteKey(start: c.offset + oneBeat, pitch: 62)]
        w.clipEditor.focused = true
        let vel = s.clip(midi)?.notes.map(\.velocity) ?? []
        check(perform("Set Velocity to 64", exact: true) && (s.clip(midi)?.notes.map(\.velocity) ?? []) == [100, 64] && roll.selection.count == 1,
              "MIDI Functions ▸ Set Velocity changes the selected note only (\(vel) → \(s.clip(midi)?.notes.map(\.velocity) ?? []))")
        roll.selection = []
        check(perform("Legato", exact: true) && s.clip(midi)?.notes.first?.length == oneBeat && e.undoName == "Legato",
              "MIDI Functions ▸ Legato joins every note to the next (\(s.clip(midi)?.notes.first?.length ?? -1))")
        _ = perform("Undo")
        check(s.clip(midi)?.notes.first?.length == 100, "undo restores the lengths")
        // Delete with the docked editor focused (as after double-clicking a region) and no notes selected: the region goes.
        w.timeline.selectClips([midi])
        w.clipEditor.focused = true
        roll.selection = []
        check(w.clipEditorEditsNotes && perform("Delete") && s.clip(midi) == nil, "Delete removes a selected MIDI region while its notes are open")
        _ = perform("Undo")
        check(s.clip(midi) != nil, "undo brings the MIDI region back")
        w.clipEditor.show(clip: midi)
        // Clip ▸ Quantize ▸ Swing and grooves: straight eighths swung at 62 %, then that groove copied onto another clip.
        let eighth = Int64(beat / 2)
        let straight = (0..<4).map { DalnokNote(start: c.offset + Int64($0) * eighth, length: 100, pitch: 60, velocity: 100) }
        s.setNotes(midi, straight)
        w.clipEditor.focused = false
        w.timeline.selectClips([midi])
        let strength = QuantizeSetting.strength
        QuantizeSetting.strength = 1
        check(perform("Swing 8ths 62%", exact: true), "Clip ▸ Quantize ▸ Swing 8ths 62% runs")
        let swungStarts = (s.clip(midi)?.notes ?? []).map { $0.start - c.offset }.sorted()
        let late = Int64((beat * 0.12).rounded()) // (62 % - 50 %) of two eighths (one beat) = 0.12 beat
        check(swungStarts.count == 4 && swungStarts[0] == 0 && abs(swungStarts[1] - eighth - late) <= 1 && swungStarts[2] == 2 * eighth,
              "the offbeats are late by 0.12 beat (\(swungStarts))")
        let gridSaved = QuantizeSetting.grid
        QuantizeSetting.grid = 0.5
        check(perform("Copy Groove from Clip", exact: true) && MainWindowController.copiedGroove != nil, "Copy Groove from Clip takes the clip's feel")
        s.setNotes(midi, straight)
        check(perform("Apply Groove of \(s.clip(midi)?.name ?? "")", exact: true)
              && abs(((s.clip(midi)?.notes ?? []).map { $0.start - c.offset }.sorted()[1]) - eighth - late) <= 1,
              "Apply Groove puts the copied swing on straight notes")
        QuantizeSetting.grid = gridSaved
        QuantizeSetting.strength = strength

        // Clip ▸ Step Input: a chord on the first step, one note on the next; the playhead moves one step each time.
        s.setNotes(midi, [])
        e.seek(c.start); _ = await waitUntil { e.position == c.start }
        w.clipEditor.focused = true
        check(perform("Step Input", exact: true) && roll.stepInput, "Clip ▸ Step Input turns step input on")
        let oneStep = roll.stepLength(at: c.start)
        for (status, pitch, vel) in [(0x90, 60, 90), (0x90, 64, 90), (0x80, 60, 0), (0x80, 64, 0), (0x90, 67, 70), (0x80, 67, 0)] {
            roll.stepNote(pitch: UInt8(pitch), velocity: UInt8(vel), on: status == 0x90)
            if status == 0x80 { _ = await waitUntil { e.position != c.start || pitch == 60 } }
        }
        let stepped = (s.clip(midi)?.notes ?? []).sorted { ($0.start, $0.pitch) < ($1.start, $1.pitch) }
        // Steps follow the beat grid: at 44.1 kHz a sixteenth is 5,512.5 frames, so steps round to ±1 frame.
        check(stepped.count == 3 && stepped[0].start == stepped[1].start && abs(stepped[2].start - stepped[0].start - oneStep) <= 1
              && stepped.allSatisfy { abs($0.length - oneStep) <= 1 },
              "step input writes a chord then a note, one step apart (\(stepped.map { ($0.start - c.offset, $0.pitch) }), step \(oneStep))")
        _ = await waitUntil { abs(e.position - c.start - 2 * oneStep) <= 1 }
        check(abs(e.position - c.start - 2 * oneStep) <= 1, "the playhead moved two steps (\(e.position - c.start))")
        check(perform("Step Input", exact: true) && !roll.stepInput, "Step Input turns off")
        // Transport ▸ Capture MIDI: notes played (not recording) become a clip on the selected instrument track.
        if let keys = s.clip(midi)?.track {
            w.headers.select(keys)
            let before = s.track(keys)?.clips.count ?? 0
            dalnok_midi_inject(e.handle, 0x90, 72, 100)
            dalnok_midi_inject(e.handle, 0x80, 72, 0)
            dalnok_midi_inject(e.handle, 0x90, 76, 100)
            dalnok_midi_inject(e.handle, 0x80, 76, 0)
            let handle = e.handle
            let heard = await waitUntil { dalnok_midi_capture_pending(handle) >= 2 } // the audio callback reads MIDI input
            check(heard && perform("Capture MIDI", exact: true) && (s.track(keys)?.clips.count ?? 0) == before + 1 && e.undoName == "Capture MIDI",
                  "Transport ▸ Capture MIDI adds the played notes as a clip (heard \(heard))")
            if e.undoName == "Capture MIDI" { _ = perform("Undo") }
        }

        // The lower lane as a controller lane (mod wheel): click sets a point, a drag draws more, one undo step.
        roll.laneController = 1
        roll.layoutSubtreeIfNeeded()
        let lane = roll.velocityLane
        let x0 = roll.x(Double(c.start) + beat), x1 = roll.x(Double(c.start) + beat * 2)
        let top = roll.convert(CGPoint(x: x0, y: lane.minY + 8), to: nil), low = roll.convert(CGPoint(x: x1, y: lane.maxY - 6), to: nil)
        roll.mouseDown(with: ev(.leftMouseDown, top))
        roll.mouseDragged(with: ev(.leftMouseDragged, low))
        roll.mouseUp(with: ev(.leftMouseUp, low))
        let modPoints = roll.controllerEvents().filter { $0.controller == 1 }
        check(modPoints.count >= 2 && (modPoints.first?.value ?? 0) > 100 && (modPoints.last?.value ?? 127) < 20 && e.undoName == "Draw Controller",
              "the mod wheel lane draws points high to low (\(modPoints.map(\.value)))")
        try? w.snapshot(to: workdir.appendingPathComponent("controller-lane.png"))
        _ = perform("Undo")
        check(roll.controllerEvents().isEmpty, "one undo removes the drawn controller points")
        roll.laneController = -1

        // The Clip / Devices switch.
        w.bottomTabs.selectedSegment = 1
        w.bottomTabChosen(w.bottomTabs)
        check(!w.devicePanel.isHidden && w.clipEditor.isHidden, "the switch shows the device chain")
        check(perform("Clip Editor", exact: true) && !w.clipEditor.isHidden && w.devicePanel.isHidden, "View ▸ Clip Editor switches back")

        // Dalnok Drums: dropping audio files on the unit fills its pads in order; note 36 plays the first.
        let kit = s.addTrack("Selftest Drums")
        w.headers.select(kit)
        let drumSlot = (try? s.addPlugin(kit, path: "dalnok:drums")) ?? 0
        check(drumSlot != 0 && s.track(kit)?.plugins.first?.instrument == true, "Dalnok Drums loads as an instrument")
        w.setBottomMode(.devices)
        w.devicePanel.rebuild()
        if let unit = w.devicePanel.devices.first(where: { $0.slot == drumSlot }) {
            let files = ["/System/Library/Sounds/Glass.aiff", "/System/Library/Sounds/Ping.aiff"].map { URL(fileURLWithPath: $0) }
            check(unit.dropSamples(files) && unit.samplePath(0).hasSuffix("Glass.aiff") && unit.samplePath(1).hasSuffix("Ping.aiff"),
                  "dropping two sounds on Dalnok Drums loads pads 1 and 2")
            let menu = unit.deviceMenu()
            check(menu.items.contains { $0.title == "Load Sample into Pad" }, "the unit's menu offers Load Sample into Pad")
            let clip = dalnok_midi_clip_add(e.handle, kit, 0, 48_000)
            var hit = DalnokNote(start: 1_000, length: 100, pitch: 36, velocity: 127)
            _ = dalnok_midi_clip_set_notes(e.handle, clip, &hit, 1)
            var l = [Float](repeating: 0, count: 24_000), r = l
            s.setSolo(kit, true)
            _ = dalnok_render_offline(e.handle, 0, 24_000, &l, &r)
            s.setSolo(kit, false)
            check(l[0..<1_000].allSatisfy { $0 == 0 } && l[1_000..<6_000].map(abs).max()! > 0.01, "note 36 plays the Glass pad from its frame")
            check(unit.padGrid != nil, "Dalnok Drums shows its 16 pads")
            w.setBottomMode(.devices)
            try? w.snapshot(to: workdir.appendingPathComponent("drum-pads.png"))
            s.refresh()
            w.openInClipEditor(clip)
            w.clipEditor.roll.scrollY = max(0, CGFloat(127 - 52) * w.clipEditor.roll.rowHeight) // the pads in view
            try? w.snapshot(to: workdir.appendingPathComponent("drum-roll.png"))
        } else { check(false, "the Drums unit is in the device chain") }
        s.removeTrack(kit)

        // Dalnok Sampler: dropping files named by note maps them across the keyboard (C4 up to F#4, C5 above).
        let keys = s.addTrack("Selftest Keys")
        w.headers.select(keys)
        let keysSlot = (try? s.addPlugin(keys, path: "dalnok:sampler")) ?? 0
        w.setBottomMode(.devices)
        w.devicePanel.rebuild()
        if keysSlot != 0, let unit = w.devicePanel.devices.first(where: { $0.slot == keysSlot }) {
            func tone(_ note: Int, _ amp: Double, _ name: String) -> URL {
                let rate = Int(e.sampleRate), f = 440 * pow(2, Double(note - 69) / 12), frames = rate
                var data = Data()
                func le<T: FixedWidthInteger>(_ v: T) { withUnsafeBytes(of: v.littleEndian) { data.append(contentsOf: $0) } }
                data.append(contentsOf: Array("RIFF".utf8)); le(UInt32(36 + frames * 2)); data.append(contentsOf: Array("WAVEfmt ".utf8))
                le(UInt32(16)); le(UInt16(1)); le(UInt16(1)); le(UInt32(rate)); le(UInt32(rate * 2)); le(UInt16(2)); le(UInt16(16))
                data.append(contentsOf: Array("data".utf8)); le(UInt32(frames * 2))
                for i in 0..<frames { le(Int16(amp * sin(2 * .pi * f * Double(i) / Double(rate)) * 32_767)) }
                let url = workdir.appendingPathComponent(name)
                try? data.write(to: url)
                return url
            }
            let files = [tone(72, 0.5, "Selftest Keys C5.wav"), tone(60, 0.25, "Selftest Keys C4.wav")]
            check(unit.dropSamples(files) && unit.samplePath(0).hasSuffix("C4.wav") && unit.samplePath(1).hasSuffix("C5.wav"),
                  "dropping two note-named files on Dalnok Sampler loads both, lowest first")
            check(unit.zoneSummary(0) == "C-1–F#4, root C4" && unit.zoneSummary(1) == "G4–G9, root C5",
                  "the zones meet halfway (\(unit.zoneSummary(0)); \(unit.zoneSummary(1)))")
            check(unit.deviceMenu().items.contains { $0.title == "Zones (2)" }, "the unit's menu lists its two zones")
            let clip = dalnok_midi_clip_add(e.handle, keys, 0, 48_000)
            var notes = [DalnokNote(start: 0, length: 12_000, pitch: 55, velocity: 127), DalnokNote(start: 24_000, length: 12_000, pitch: 79, velocity: 127)]
            _ = dalnok_midi_clip_set_notes(e.handle, clip, &notes, 2)
            var l = [Float](repeating: 0, count: 48_000), r = l
            s.setSolo(keys, true)
            _ = dalnok_render_offline(e.handle, 0, 48_000, &l, &r)
            s.setSolo(keys, false)
            let low = l[2_000..<10_000].map(abs).max()!, high = l[26_000..<34_000].map(abs).max()!
            check(abs(low - 0.25) < 0.02 && abs(high - 0.5) < 0.02, "G3 plays the C4 sample, G5 the C5 sample (\(low), \(high))")
        } else { check(false, "the Sampler unit is in the device chain") }
        s.removeTrack(keys)

        // Plug-ins: copy a unit on one track and paste it on another (new instance, same settings).
        let fx = s.addTrack("Selftest FX")
        w.headers.select(fx)
        let slot = (try? s.addPlugin(fx, path: "dalnok:channel-eq")) ?? 0
        check(slot != 0, "a built-in plug-in loads for the copy test")
        _ = dalnok_plugin_set_parameter(e.handle, slot, 18, 0.875)
        w.setBottomMode(.devices)
        w.devicePanel.rebuild()
        w.window?.makeFirstResponder(nil) // nothing being typed (an earlier step may leave a field editing)
        w.devicePanel.select(slot, [])
        check(key("c", 8) && DevicePanel.copied?.slots == [slot], "⌘C copies the selected plug-in")
        let target = s.addTrack("Selftest Paste")
        w.headers.select(target)
        check(key("v", 9) && s.track(target)?.plugins.count == 1 && e.undoName == "Paste Plug-in",
              "⌘V puts a copy on the selected track (\(s.track(target)?.plugins.count ?? 0), \(e.undoName))")
        if let copy = s.track(target)?.plugins.first?.id {
            var p = DalnokPluginParameter(), v = -1.0
            for i in 0..<dalnok_plugin_parameter_count(e.handle, copy) where dalnok_plugin_parameter(e.handle, copy, i, &p) == DALNOK_OK && p.id == 18 { v = p.value }
            check(abs(v - 0.875) < 1e-6, "the pasted plug-in keeps the copied settings (\(v))")
        }
        check(trackMenuHas("Duplicate Track"), "the track's right-click menu offers Duplicate Track")

        // Audio: double-click opens the sample view; Q cuts at the transients and puts them on the grid.
        let drums = s.addTrack("Selftest Drums")
        let rate = e.sampleRate, step = Int(beat / 2) // eighths
        let total = step * 9
        var x = [Float](repeating: 0, count: total)
        for k in 1...7 {
            let at = k * step + [0, 900, -800, 600, -700, 500, -400, 300][k] * Int(rate / 48_000)
            for i in 0..<Int(rate * 0.12) where at + i < total {
                let t = Double(i) / rate
                x[at + i] += Float(min(1, t / 0.0003) * exp(-t / 0.03) * 0.6 * sin(2 * .pi * 200 * t))
            }
        }
        let audioClip: DalnokClipId = x.withUnsafeBufferPointer { buf in
            var ptr: UnsafePointer<Float>? = buf.baseAddress
            guard let m = dalnok_media_from_samples(&ptr, 1, Int64(total), rate) else { return 0 }
            defer { dalnok_media_release(m) }
            return DalnokEngine.dalnok_clip_add(e.handle, drums, dalnok_pool_add(e.handle, m, nil), 0, 0, 0)
        }
        s.refresh()
        w.timeline.layoutSubtreeIfNeeded()
        if let i = s.tracks.firstIndex(where: { $0.id == drums }) { w.timeline.revealTrack(at: i) }
        if let ap = w.timeline.windowPoint(ofClip: audioClip) {
            w.timeline.mouseDown(with: click(w.timeline, ap, clicks: 2))
            w.timeline.mouseUp(with: ev(.leftMouseUp, ap, clicks: 2))
        }
        check(w.clipEditor.clipId == audioClip && !w.clipEditor.audio.isHidden && w.clipEditor.roll.isHidden,
              "double-clicking an audio clip opens it in the clip editor's sample view")
        try? w.snapshot(to: workdir.appendingPathComponent("clip-editor-audio.png"))
        // Warp markers by hand: double-click adds one, dragging it moves that moment, ⌥-click removes it.
        if let ac = s.clip(audioClip), ac.warp.isEmpty, !ac.isStretched {
            let av = w.clipEditor.audio
            av.layoutSubtreeIfNeeded()
            let mid = Double(ac.offset) + Double(ac.sourceSpan) / 2
            let at = av.convert(CGPoint(x: av.x(mid), y: av.bounds.midY), to: nil)
            func avEvent(_ type: NSEvent.EventType, _ p: CGPoint, clicks: Int = 1, mods: NSEvent.ModifierFlags = []) -> NSEvent {
                NSEvent.mouseEvent(with: type, location: p, modifierFlags: mods, timestamp: ProcessInfo.processInfo.systemUptime,
                                   windowNumber: w.window!.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
            }
            av.mouseDown(with: avEvent(.leftMouseDown, at, clicks: 2)); av.mouseUp(with: avEvent(.leftMouseUp, at, clicks: 2))
            let added = s.clip(audioClip)?.warp ?? []
            check(added.count == 3, "double-clicking the sample view adds a warp marker (\(added.count) anchors)")
            let before = added.count == 3 ? added[1].source : 0
            let to = CGPoint(x: at.x + 30, y: at.y)
            av.mouseDown(with: avEvent(.leftMouseDown, at)); av.mouseDragged(with: avEvent(.leftMouseDragged, to)); av.mouseUp(with: avEvent(.leftMouseUp, to))
            let moved = s.clip(audioClip)?.warp ?? []
            check(moved.count == 3 && moved[1].source > before, "dragging the marker pins later audio there (\(before) → \(moved.count == 3 ? moved[1].source : -1))")
            av.mouseDown(with: avEvent(.leftMouseDown, to, mods: .option)); av.mouseUp(with: avEvent(.leftMouseUp, to, mods: .option))
            check(s.clip(audioClip)?.warp.isEmpty == true, "⌥-click removes it (one speed again)")
            _ = perform("Undo"); _ = perform("Undo"); _ = perform("Undo")
            check(s.clip(audioClip)?.warp.isEmpty == true, "undo takes the marker gestures back")
        }
        w.timeline.selectClips([audioClip])
        w.clipEditor.focused = false
        check(perform("Quantize Selection", exact: true) && s.track(drums)?.clips.count == 1 && (s.clip(audioClip)?.warp.count ?? 0) > 2,
              "Q quantizes audio in place: one clip, warped (\(s.track(drums)?.clips.count ?? 0) clips, \(s.clip(audioClip)?.warp.count ?? 0) anchors)")
        // The sample view's playhead follows the transport through the warp.
        let inside = Int64(step * 3 + step / 2)
        e.seek(inside); _ = await waitUntil { e.position == inside }
        w.openInClipEditor(audioClip)
        w.clipEditor.tick()
        let av = w.clipEditor.audio
        if let qc = s.clip(audioClip) {
            let want = av.x(qc.sourceFrame(atClipTime: Double(inside - qc.start)))
            check(!av.playheadLayer.isHidden && abs(av.playheadLayer.frame.midX - want) <= 2, "the audio editor shows the playhead (\(av.playheadLayer.frame.midX) vs \(want))")
        }
        s.setSolo(drums, true) // only the drums in the offline mix
        var l = [Float](repeating: 0, count: total), r = l
        _ = dalnok_render_offline(e.handle, 0, Int64(total), &l, &r) // only this track plays here? the mix: check the track's own peaks
        let hits = (1...7).map { k -> Int in
            let lo = k * step - step / 3, hi = min(total, k * step + step / 3)
            return (lo..<hi).first { abs(l[$0]) > 0.1 } ?? -1
        }
        check(hits.enumerated().allSatisfy { abs($0.element - ($0.offset + 1) * step) <= Int(rate * 0.001) },
              "every hit sounds on its eighth note within 1 ms (\(hits.enumerated().map { $0.element - ($0.offset + 1) * step }))")
        s.setSolo(drums, false)
        try? w.snapshot(to: workdir.appendingPathComponent("clip-quantized.png"))
        // Moving a quantized hit by hand in the arrangement: ⌃-drag its marker; the hit sounds where it was dropped.
        if let qc = s.clip(audioClip), let i = qc.warpMarkers(sampleRate: rate).dropFirst(2).first,
           let mp = w.timeline.windowPoint(ofWarp: i, in: audioClip) {
            let before = qc.warp[i].time
            let dx = CGFloat(rate * 0.02 / w.timeline.framesPerPoint) // 20 ms later
            w.timeline.mouseDown(with: NSEvent.mouseEvent(with: .leftMouseDown, location: mp, modifierFlags: .control, timestamp: 0,
                                                          windowNumber: w.window!.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            for k in 1...6 {
                w.timeline.mouseDragged(with: NSEvent.mouseEvent(with: .leftMouseDragged, location: CGPoint(x: mp.x + dx * CGFloat(k) / 6, y: mp.y),
                                                                 modifierFlags: .control, timestamp: 0, windowNumber: w.window!.windowNumber,
                                                                 context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!)
            }
            w.timeline.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: mp.x + dx, y: mp.y), .control))
            let after = s.clip(audioClip)?.warp[i].time ?? before
            check(abs(Double(after - before) - rate * 0.02) <= w.timeline.framesPerPoint * 2 && e.undoName == "Move Quantized Hit",
                  "dragging a quantized hit's marker moves it (\(after - before) frames, \(e.undoName))")
            var l2 = [Float](repeating: 0, count: total), r2 = l2
            _ = dalnok_render_offline(e.handle, 0, Int64(total), &l2, &r2)
            if let moved = s.clip(audioClip) {
                let hitAt = Int(moved.start + moved.warp[i].time + moved.warpHitOffset(sampleRate: rate))
                let first = (hitAt - step / 3..<min(total, hitAt + step / 3)).first { abs(l2[$0]) > 0.1 } ?? -1
                check(abs(first - hitAt) <= Int(rate * 0.001), "the moved hit sounds where it was dropped (\(first - hitAt) frames)")
            }
            // The sample view: dragging the same hit's marker pins that time to other audio.
            let av = w.clipEditor.audio
            if let mc = s.clip(audioClip) {
                let srcBefore = mc.warp[i].source
                let ax = av.x(Double(srcBefore) + (rate * 0.006).rounded())
                let ap = av.convert(CGPoint(x: ax, y: av.bounds.height - 20), to: nil)
                let adx = CGFloat(rate * 0.003 / av.framesPerPoint)
                av.mouseDown(with: mouse(.leftMouseDown, ap))
                av.mouseDragged(with: mouse(.leftMouseDragged, CGPoint(x: ap.x + adx, y: ap.y)))
                av.mouseUp(with: mouse(.leftMouseUp, CGPoint(x: ap.x + adx, y: ap.y)))
                let srcAfter = s.clip(audioClip)?.warp[i].source ?? srcBefore
                check(srcAfter > srcBefore && e.undoName == "Move Quantized Hit",
                      "dragging a hit in the sample view pins other audio to it (\(srcAfter - srcBefore) frames)")
            }
        } else { check(false, "the quantized clip has hit markers on screen") }
        for _ in 0..<6 where (s.clip(audioClip)?.warp.count ?? 0) > 0 { _ = perform("Undo") } // the hits, Unsolo, Solo, the quantize
        check(s.clip(audioClip)?.warp.isEmpty == true, "undo restores the clip as recorded")

        // The hover playhead follows the mouse over the arrangement.
        if let hp = lanePoint(drums, frame: bar * 2) {
            w.timeline.mouseMoved(with: ev(.mouseMoved, hp))
            check(!w.timeline.hoverLine.isHidden && w.timeline.hoverFrame.map { abs(Double($0) - bar * 2) <= Double(w.timeline.snapQuantum()) } == true,
                  "hovering over the timeline shows a playhead outline there (\(w.timeline.hoverFrame ?? -1))")
            w.timeline.mouseExited(with: ev(.mouseMoved, hp))
            check(w.timeline.hoverLine.isHidden, "and it goes when the mouse leaves")
        }
        // Play from a selected clip.
        if let ap = w.timeline.windowPoint(ofClip: audioClip) {
            e.seek(Int64(bar * 4)); await waitUntil { e.position == Int64(bar * 4) }
            w.timeline.mouseDown(with: click(w.timeline, ap))
            w.timeline.mouseUp(with: ev(.leftMouseUp, ap))
            w.togglePlay()
            _ = await waitUntil { e.position < Int64(bar) }
            check(e.position < Int64(bar), "Play starts at the selected clip, not the playhead (\(e.position))")
            e.pause()
        }
        // Input Monitoring with no input chosen: a connected interface, not the Mac's own microphone.
        let devices = Engine.recordingDevices()
        if devices.contains(where: { !MainWindowController.isBuiltInOrPhone($0) }) && !MainWindowController.simulatedInput {
            let chosen = MainWindowController.recordingInputUID
            MainWindowController.recordingInputUID = nil
            check(w.recordingDevice.map { !MainWindowController.isBuiltInOrPhone($0) } == true,
                  "with no input chosen, monitoring uses the audio interface (\(w.recordingDevice?.name ?? "none"))")
            MainWindowController.recordingInputUID = chosen
        } else {
            print("SKIP  interface preferred for monitoring (no audio interface connected)")
        }
        for t in s.tracks.map(\.id) where !tracksBefore.contains(t) { s.removeTrack(t) }
    }

    private func trackMenuHas(_ title: String) -> Bool {
        w.headers.contextMenu?.items.contains { $0.title == title } == true
    }

    /// The scale guide: the clip editor's Scale pull-down sets it, the roll shades rows outside it, Lock places drawn
    /// notes in it, and its nearest-degree choice matches the engine's Scale Quantize note for note.
    func scaleGuide(_ roll: PianoRollView, _ midi: DalnokClipId) async {
        let saved = (PianoScale.mode, PianoScale.root, PianoScale.lock)
        defer { PianoScale.mode = saved.0; PianoScale.root = saved.1; PianoScale.lock = saved.2 }
        guard let original = s.clip(midi)?.notes else { return }
        let pop = w.clipEditor.scalePopup
        func choose(_ title: String, in menu: NSMenu? = nil) -> Bool {
            guard let item = (menu ?? pop.menu)?.items.first(where: { $0.title == title }), let action = item.action else { return false }
            return NSApp.sendAction(action, to: item.target, from: item)
        }
        PianoScale.mode = -1
        check(!pop.isHidden && pop.menu?.items.first?.title == "Scale: No Scale", "a MIDI clip shows the Scale guide, off")
        check(choose("Minor") && PianoScale.mode == 1, "choosing Minor in the pull-down sets the guide")
        if let roots = pop.menu?.items.first(where: { $0.title.hasPrefix("Root") })?.submenu { _ = choose("A", in: roots) }
        check(PianoScale.root == 9 && pop.menu?.items.first?.title == "Scale: A Minor", "and the root, shown on the button (\(pop.menu?.items.first?.title ?? ""))")
        check(PianoScale.contains(69) && PianoScale.contains(72) && !PianoScale.contains(70) && !PianoScale.contains(73), "A minor holds A and C, not B♭ or C♯")
        // The guide's nearest degree is the engine's Scale Quantize: transform 24 chromatic notes and compare.
        let rate = Int64(s.framesPerBeat / 2)
        guard let c = s.clip(midi) else { return }
        let chromatic = (0..<24).map { DalnokNote(start: c.offset + Int64($0) * rate / 8, length: rate / 8, pitch: UInt8(55 + $0), velocity: 90) }
        s.setNotes(midi, chromatic)
        var out = [DalnokNote](repeating: DalnokNote(), count: chromatic.count)
        let status = dalnok_midi_transform(s.engine.handle, midi, Int32(DALNOK_MIDI_SCALE_QUANTIZE.rawValue), chromatic, Int32(chromatic.count), 9, 1, &out)
        s.refresh()
        let engineSorted = (s.clip(midi)?.notes ?? []).sorted { $0.start < $1.start }.map { Int($0.pitch) }
        let guide = chromatic.map { PianoScale.nearest(Int($0.pitch)) }
        check(status == DALNOK_OK && engineSorted == guide, "the guide's nearest degrees match the engine's Scale Quantize (\(engineSorted.prefix(6)) vs \(guide.prefix(6)))")
        s.setNotes(midi, original)
        // Lock: a note drawn on C♯ lands on C (a tie goes down: B and C♯ are one step... C is the nearest degree).
        check(choose("Lock Notes to Scale") && PianoScale.lock, "Lock Notes to Scale turns on from the pull-down")
        roll.selection = []
        let at = CGPoint(x: roll.x(Double(c.start) + Double(rate) * 2), y: roll.y(73) + roll.rowHeight / 2)
        let added = roll.addNote(at: at)
        check(added?.pitch == 72, "with Lock on, a note drawn on C♯5 lands on C5 (\(added.map { Int($0.pitch) } ?? -1))")
        PianoScale.lock = false
        let free = roll.addNote(at: CGPoint(x: at.x + 40, y: at.y))
        check(free?.pitch == 73, "with Lock off it stays where it was drawn")
        roll.display()
        try? w.snapshot(to: workdir.appendingPathComponent("clip-editor-scale.png"))
        s.setNotes(midi, original)
    }
}
