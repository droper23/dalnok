# Milestone A2 — editing workflow, workspaces and the 14-inch laptop

2026-12-10. Branch `feat/core-daw-evolution`, worktree `/Users/derek/Projects/Code/DAW-core-evolution`.
Builds on A1 (`9e81422`). Code main is unchanged; nothing is merged.

## How the work was chosen

Six-look native gallery (`python3 scripts/dev/visual-matrix.py /tmp/dalnok-m2-gallery -j 3 --scale 1`,
197 captures) reviewed by four independent subagents: producer + recording/mix engineer, macOS product +
motion designer, first-time musician, accessibility + small-screen specialist. They read screenshots and
source, not the running app. Their findings were verified against source before acting on them.
Unaddressed findings are in [queues](queues.md).

## Implemented (each committed with its self-test)

| Commit | Change | Evidence |
|---|---|---|
| `05bf7be` | **Edit bar** in the corner above the track headers: snap on/off, grid value (Adaptive, 1 bar … 1/32, 1/2T … 1/16T), follow playhead. View menu: Snap to Grid ⌘4, Finer ⌘1, Coarser ⌘2, Triplet ⌘3, Adaptive Grid, Follow Playhead. Nudge uses the grid. Catalog entries for all. The corner held only a "TRACKS" title, so no height is lost; the hidden-track count moved beside +. Atelier's heavy gold band became the engraved rule in both variants (designer review). | Self-test: bar default state, menu/bar sync, exact placement with snap off, 1/4 and triplet quanta, family stepping, Adaptive, follow, VoiceOver names. |
| `91bc1b1` | **Resizable, fitted mixer**: top-edge drag (236–560 pt, remembered); below 300 pt strips fold sends/inserts (Inspector keeps them) and the console master drops its needle meters; on a short window the open mixer gives way so the arrangement keeps 256 pt (about three tracks) and takes its height back when the bottom panel closes, without changing the remembered height. | `SelfTest+Layout.swift`: drag/clamp, compact fold with ≥ 60 pt fader throw (measured 72 pt), 1512 × 945 window: arrangement 256 pt, mixer 317 pt (clip editor open), restore 400 pt. |
| `23d5a61` | **Workspaces** (Window menu): Arrange, Record, Compose, Sound Design, Mix, Perform, Focus (⌃⌘1–7); Save Workspace…, Saved Workspaces (ticked when in use; Delete), Reset Panel Sizes. A workspace writes the same preference keys the panels already use and runs the normal panel toggles, so there is one layout system. | Self-test: each built-in's panel state and sizes, menu tick, Focus fills the window, save/recall/refuse built-in or blank names, reset sizes, delete. |
| `b15d8f3` | **Increase Contrast** (live): dim/faint text toward full ink, stronger rules/grid/ink/shade marks, plug-in display legends near full strength. **First-arm hint** (once) explaining input monitoring. Recording error names the real menu. **Fix:** intermittent abort in Guitar Studio/Tune dial text (CoreText substitution for "♯" in the monospaced face). | Dim text vs panel at 6.6–8.6:1 → 9.1–12.1:1 across the six looks (self-test computes WCAG ratios). Crash: two aborts in 24 runs before; 36/36 guitar-only and 12/12 full runs after. |

Also: the device-panel self-test now selects Devices mode itself. It failed when seeded preferences
(`bottomMode` = Clip in the owner's domain) opened the clip editor. The test was fragile; the app had no bug.

## Verification

- Full GUI matrix after all four commits: **12/12 PASS** (`/tmp/dalnok-m2-st9`, 239 s, `-j 4`), 1326–1373
  checks per run, 12–14 environment skips (no `DALNOK_TEST_VST3`, Full Keyboard Access off).
- `swift build` passes. No engine, C API, schema, DSP or parser change, so engine tests, fuzzing and
  sanitizers were not rerun. The A1 result (397 tests) still stands for the engine.
- **Concurrency caution, learned here:** never run two `selftest-matrix.sh` invocations at once (identical
  process names). One overlapped run hung and produced false failures; it was killed and discarded.

## Not verified / open

- The edit bar, compact mixer and workspaces were reviewed in native captures, not by hand with a real mouse
  and keyboard on the owner's display. Owner: try them on the 14-inch display.
- Grid lines still draw adaptively (by zoom) while a fixed grid value snaps finer or coarser than the lines.
  Logic behaves the same; consider drawing faint lines at the snap value when zoomed in.
- Increase Contrast was checked by token measurement and one Prism Light capture, not with the system
  setting on and a person reading every surface. VoiceOver itself has still not been used.
- Workspaces don't store window frames or secondary windows yet (Logic's screensets do).

## Resume

```sh
cd /Users/derek/Projects/Code/DAW-core-evolution
swift build
DALNOK_SELFTEST_ONLY=panels scripts/dev/selftest-matrix.sh -j 3 -l 'graphite:dark warmAnalog:dark atelier:light' -r 48000 -o /tmp/x
scripts/dev/selftest-matrix.sh -j 4 -o /tmp/dalnok-matrix   # alone; nothing else running
```
