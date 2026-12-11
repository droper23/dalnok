# Agent task queues

Updated 2026-12-10 (Claude, A2 and A3). Each item names its evidence and acceptance. Take an item by moving it to
"In progress" with your agent name and date. Don't take items from another agent's queue without the owner.
Source of most items: four independent A2 reviews (see [A2](a2-workflow-and-laptop.md)), verified against source.

## Claude: design, creative interfaces, interaction architecture

1. **Native editors for the rest of the collection.** Done in A3: Compressor, Channel EQ, Delay, Reverb, Saturator,
   Limiter ([A3](a3-native-editors.md)). Next: Gate (reuse the compressor's history + a hysteresis/hold diagram),
   Filter (the SVF's exact response), Chorus, Utility, Analyzer, Pitch Correct, then Synth (modulation workflow),
   Sampler and Drums. Same rule: only real data or exact parameter maths; label models.
2. **Mixer strip gain staging:** peak hold done (`7f63d11`). Still open: trim and Ø on the strip (phase is in the
   Inspector only, `Inspector.swift:52`; trim needs Codex-4).
3. **Insert picker:** "+ Insert" opens a searchable popover with Favorites/Recents (Library has both).
4. **Track header automation:** per-track lane disclosure with parameter popup and Read/Touch/Latch chip
   (automation lane choice is global today, from the View menu).
5. **Piano roll:** scale guide and lock done (`9376019`). Still open: ghost notes from other clips on the track,
   fold to used notes, chord tools.
6. **Start page and first launch:** card descriptions done (`7f63d11`). Still open: inline input picker with a live
   meter, "Skip: use Graphite" on the look picker.
7. **Look distinctness:** designer review says Warm Analog dark and Atelier dark are both warm brown with
   amber; consider moving Atelier dark toward ink/indigo paper. Needs owner sign-off (subjective).
8. **Arrangement under the panels:** snap the arrangement viewport to whole rows or fade the last row
   (every hero capture cuts track 3 mid-row).
9. **Fixed-grid drawing:** faint lines at the snap value when zoomed in.

10. ~~A plug-in that fails to restore~~ Done 2026-12-10: the unit already showed the engine's reason; opening a project
    now also names the first failed plug-in and why in the status line (stopped loads excluded). Self-test in
    `deferredPluginLoading`.
11. **Panel-animation hitches in Prism and Warm Analog** (53–67 ms gaps vs ≤ 27–40 ms elsewhere, measured from
    live recordings; `visual-finish.md` update 2026-12-10). Profile a Mix/Compose workspace switch with Instruments
    (Time Profiler + Core Animation), then cache or rasterize glass/console backgrounds during panel animations.
    Re-measure with the same script (`scripts/dev/motion-measure.py`). Also measure live theme switching.

## Codex: DSP, algorithms, engine transactions, correctness

1. **Plugin parameter/preset/module undo** — engine-owned gesture transactions (begin/update/end/cancel),
   state snapshots on the control thread, Touch/Latch integration. Contract:
   [plugin-integration-contract.md](plugin-integration-contract.md) ("Pending host transactions").
2. **Plug-in parameter automation write** (Touch/Latch writes volume/pan only, `AutomationWriter.swift`).
3. **Pre-roll and record-safe** (engine change, small).
4. **Strip trim** parameter (pre-insert gain) if item Claude-2 goes ahead.
5. **Plug-in description hook** (`dalnok_plugin_describe` or similar) so native editors read parameter ranges and
   internal constants (e.g. reverb line lengths) from the engine instead of copies. The A3 self-test catches range drift
   only through display text.
6. **Ripple/shuffle edit modes** need engine edit commands if the edit bar grows an edit-mode popup.

## Freebuff: bounded tests, docs, consistency

1. Audit `site/parity.json` rows against source/tests (the VST3 row still lists automation/PDC as todo).
2. Self-test: drag a clip with a fixed 1/4 grid and assert the start lands on a beat (the snap function is
   tested directly; the drag path with a fixed grid isn't).
3. Grep for symbol-only buttons without `accessibilityDescription`/labels and add them.
4. Minimum text size: list every font below 8 pt (`FaceplateDisplays.swift:643,655,1126`, `Analog.swift:293`,
   `Faceplate.swift:1286`, `PedalScreen.swift:73`) with a snapshot of each, for a Claude/owner decision.

## Owner: subjective decisions, listening, hardware

0. Open the six new native editors (Open on Compressor, Channel EQ, Delay, Reverb, Saturator, Limiter) on real
   material and say what feels wrong. Judge by ear whether the displays match what you hear.

1. Try the edit bar, compact mixer and workspaces on the 14-inch display; say which workspaces you'd change.
2. Turn on Increase Contrast (System Settings ▸ Accessibility ▸ Display) and look at your usual screens.
3. Decide whether Atelier dark should move away from Warm Analog's brown/amber (queue item Claude-7).
4. Still outstanding from A1: VoiceOver pass (live animation recording now works; see visual-finish.md), Scarlett
   loopback latency, MiniLab recording, listening checks.
