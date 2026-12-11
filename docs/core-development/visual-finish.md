# Milestone A1 — visual finish and motion

2026-12-09. Owner steering: finish the six visual looks to a high standard before expanding
workspace/customization features. The unintegrated layout-manager prototype was removed.
Branch/worktree remain `feat/core-daw-evolution` / `../DAW-core-evolution`.
Verified source commit: `3218287a003ad4f60c9e61c84d852cfb5db30187`. The documentation/evidence commit changes no application source.

## Implemented direction

- **Graphite:** flat digital device cards, printed titles/values, compact dials with persistent
  setting arcs, quiet digital switches and Open keys. Compression displays the measured dB
  reduction and recent history; output telemetry uses measured RMS, not an invented trace.
  Analog-only wear/needle controls no longer appear in Graphite Appearance settings.
- **Warm Analog:** machined aluminum fader caps with colored index lines, illuminated beveled
  keys, recessed channel meter housings and a wood-framed session desk. The master has separate
  left/right analogue movements and accessible readings. These are **peak-fed ballistic
  indicators**, calibrated at −18 dBFS = 0 VU, not certified IEC VU measurements. LUFS and true
  peak remain the mastering measurements.
- **Prism Dark/Light:** directional refraction, quieter interior reflections, shaped spectral
  edges, better daylight meter/peak/knob visibility, ink-depth waveforms and signal paths.
  Material drawing preserves inherited opacity during transitions/bypass. Browser and command
  palette use the glass surface; table headers and permanent rails match; piano roll shares the
  optical field. State text has stable ink contrast; solo-silenced clip names remain identifiable.
- **Atelier Dark/Light:** restrained paper grain, engraved table headers, native scroll rails,
  turned dial ferrules/hubs, unified glyph weight, and engraved momentary keys. Generic button
  tracking, actions, labels and scroll routing are retained and tested. Overlay scrollbars retain
  the system's transient behavior. No changes to plugin-specific editors or DSP.
- **All looks:** per-family toolbar press/release, interruption-safe entry/confirmation motion,
  analytic spring that starts/lands at rest, live Reduce Motion changes for recording indicators,
  and cancellation/visibility handling in the existing display-linked motion driver. Clip/Devices
  tabs get a reserved device toolbar so they no longer cover plugin headers; unit control sizes
  are preserved. The device area adds 28 points to hold that toolbar.

## Review and evidence

Baseline and iterative native galleries used generated band media, built-in/Apple processors,
and distinct process/preferences/recovery domains. No owner projects were used.

- Before: `/tmp/dalnok-visual-before` (all six looks, 197 native captures).
- Round 1: `/tmp/dalnok-visual-after-r1`; round 2: `/tmp/dalnok-visual-after-r2`.
- First integrated final survey: `/tmp/dalnok-visual-final` (197 captures).
- Retina gallery: `/tmp/dalnok-visual-retina` (scale 2; superseded by toolbar capture below).
- Final source/toolbar Retina gallery: `/tmp/dalnok-visual-approved`, 197 fresh native captures
  across all six looks (scale 2). The capture script checks current-run timestamps and required
  major surfaces, so stale files cannot make a failed capture pass.
- [Six-look before/after comparison](evidence/a1-six-look-comparison.jpg), plus retained
  [Prism browser](evidence/a1-prism-light-browser.jpg) and [Atelier start page](evidence/a1-atelier-light-start.jpg).
  Playback positions/meter readings vary between actual runs. The comparison normalizes image
  width for viewing, without changing the captured layouts.
- All six README/public hero images and in-app theme-picker thumbnails are refreshed from the
  generated Retina gallery. Existing 0.4.0 motion clips remain explicitly dated.
- Final GUI matrix: **12/12 PASS**, six looks × 48/44.1 kHz, 227 s at `-j 4`.
  1283–1331 checks per run; 12 environment skips in Graphite/Warm/Prism and 13–14 in Atelier.
  The additional Atelier skips are Tab-loop checks while macOS Keyboard Navigation is off;
  the output names that reason. Hosted third-party fixture checks are also skipped without
  `DALNOK_TEST_VST3`. No final-run failures.

Independent Prism reviews covered both variants at full size (hero, arrangement, mixer,
devices, piano roll, browser, Settings and compact view), then corrected contrast and inherited
opacity. The Atelier reviewer identified stock catalog headers/status, rails and start controls;
those informed the shared integration. That reviewer's second pass hit a model usage limit;
post-change Atelier inspection continued in the parent. Root reviewed actual Graphite/Warm
before/after heroes, both Prism heroes, browsers, palettes, piano rolls and start pages, rather
than treating successful compilation as visual proof.

The second review identified the device-tab/header overlap; the reserved toolbar corrects it.
Further root corrections reduced desk grain, replaced remaining Graphite raised switches,
and kept labels readable when another track is soloed. A complete all-surface sign-off remains
open; static survey thumbnails cannot establish pixel contrast or VoiceOver usability.

**Live compositor animation recording remains unverified:** capture access was available but
the display was initially locked. After unlocking, the window-only CLI recorder stalled and was
stopped; a ScreenCaptureKit recorder restricted to the Dalnok process/window then returned
“Failed due to failure to process first sample buffer”. It captured no usable video. Desktop,
system audio and microphone capture were excluded; no OS input was posted. The gallery's 8 staged
figure-motion frames are sampled native drawings, not a screen recording or proof of temporal
smoothness. Timing, interruption, spring and accessibility behavior have automated checks.

## Verification

- `swift build`: passes (existing warnings).
- Focused `visual` self-test: Graphite/Warm Analog/Prism Light/Atelier Light PASS at 48 kHz,
  45/50/47/48 checks after the material/control integration. Checks include independent stereo
  values, RMS/reduction telemetry, engraved button action and scroll-position/action retention.
- API generation consistency: up to date. No engine, API, parser, project schema or DSP change.
- Current `swift test`: 397 tests / 115 suites PASS (20.783 s).
- Final source build and release bundle/signature verification pass. All four families pass
  the focused device-panel suite, including the reserved-toolbar non-overlap check.
- Final matrix: 12/12 PASS as above. No failures; 12–14 environment skips per run.
- Release audio smoke: generated **8-track / 8-clip band**, ~3.1–3.2 s per look, internal 48 kHz,
  zero overloads/missed blocks/budget skips in every look. These are short continuity checks,
  not plugin-heavy/large-session or visible animation benchmarks. The display remained locked.
- `/usr/bin/time -l` records cold-process peak RSS, not steady-state or total system memory:

| Look | Worst render (ms) | Peak RSS (MiB) |
|---|---:|---:|
| graphite-dark | 0.28 | 225.8 |
| warmAnalog-dark | 0.28 | 297.3 |
| prism-dark | 0.28 | 306.1 |
| prism-light | 0.26 | 306.3 |
| atelier-dark | 0.26 | 226.4 |
| atelier-light | 0.26 | 227.1 |

The render budget is 10.67 ms. Raw per-look logs/JSON live under `/tmp/dalnok-visual-perf`;
[condensed verification](evidence/a1-verification.txt) and [measurement JSON](evidence/a1-perf.json)
are retained. No before/after performance improvement is claimed. UI run-loop measurements in
the JSON exclude a real unlocked compositor workload; use them accordingly.

```sh
swift build
python3 scripts/dev/visual-matrix.py /tmp/dalnok-visual-approved -j 2 --scale 2
env DALNOK_SELFTEST_ONLY=visual scripts/dev/selftest-matrix.sh -j 2 -l 'graphite:dark warmAnalog:dark prism:light atelier:light' -r '48000' -o /tmp/dalnok-visual-focused-final
scripts/dev/selftest-matrix.sh -j 4 -o /tmp/dalnok-visual-matrix
swift test
python3 scripts/gen-api.py --check
scripts/bundle.sh
codesign --verify --deep --strict dist/Dalnok.app
```

## Remaining style completion work

1. Complete the remaining per-surface sign-off, including secondary dialogs and dense real
   production workflows. Final Retina review corrected the inverted Open text and tab/header
   collision; it does not establish that every visual surface is finished.
2. With an unlocked display: real temporal review/recordings of panels, toolbar presses,
   device insertion/folding/reorder, clip movement and theme transitions in all six looks.
3. Check VoiceOver, focus rings and Increase Contrast on the custom control families. Existing
   automated naming checks are useful but not a real assistive-technology usability test.
4. Dense 14-inch production workflows and detached/plugin windows need further hands-on review;
   the 1024×640 gallery request can grow to the window minimum, so it is not proof of that size.
5. Continue the secondary-surface style inventory (dialogs, take/launcher/overview variants,
   editing tools) before moving back to layouts, plugin undo or the B–G feature backlog.

## Delivery

Release app: `/Users/derek/Projects/Code/DAW-core-evolution/dist/Dalnok.app`.
Code main remains unchanged. Source commit `3218287` is committed on the feature branch;
evidence commit `90e5b5f` is pushed alongside it. Published **site/ only** to
`droper23/dalnok-status` as `63f6b83`. Pages run `48331244725` succeeded;
the live parity JSON was fetched and contains the A1 source evidence.
The original checkout and main branch were preserved.

## Exact performance reproduction

The run used a separately named copy of `.build/release/Dalnok` for each look, with its
SwiftPM resource bundle and helper executables beside it, so preferences/recovery were
isolated (as in the GUI matrix). For each copied executable:

```sh
env DALNOK_BACKGROUND=1 DALNOK_THEME=<style> DALNOK_VARIANT=<variant> DALNOK_SAMPLE_RATE=48000 DALNOK_RECOVERY_DIR=<scratch> /usr/bin/time -l <named-executable> /tmp/dalnok-visual-approved/fixture/band.dalnok --perf 3
```

The temporary orchestration is `/tmp/dalnok-visual-perf.py`; the archive's JSON and command
above are sufficient to reproduce the measurement without relying on that file.


## Follow-up — optional Graphite brushed-metal controllers

Settings ▸ Appearance ▸ Graphite controllers offers **Digital** (default) and **Brushed Metal**.
The latter reuses the original hardware drawing: brushed faceplates, engraved labels, machined
knobs, illuminated switches, dot-matrix readouts, recessed glass and moving-coil meters. The
choice persists in `graphiteBrushedMetal` and is included in Reset Plug-in Defaults. Wear and
needle-response rows appear only while the metal option is selected. It affects only Graphite.

Presentation updates redraw the existing device subtree, preserving the project, undo history,
parameter bindings and native plugin/editor lifecycle. No engine/API/DSP/schema changes.
Native Retina review: `/tmp/dalnok-metal-gallery/graphite-dark`, 33 fresh captures; hero and
Appearance page inspected. [Metal controller screenshot](evidence/a1-graphite-metal.png).
SelfTest+VisualFinish covers defaults, persistence, Settings selection/search, switching back,
theme isolation, view identity and project/undo retention. Verification results follow below.

Follow-up source: `f964aeb`. `swift build` passes. Focused visual/motion checks pass in
Graphite/Warm Analog/Prism Light/Atelier Light (53/58/55/56 checks). Metal-mode device/plugin
interaction self-test passes 77 checks. API generation and diff consistency checks pass.
An initial full run exposed three unnamed Appearance sliders; explicit labels were added.
A subsequent overlapping test invocation reused the same preferences domain and disturbed
panel-state checks; the final regression uses distinct process names to avoid that collision.
The signed release app was rebuilt with the option. No engine tests were rerun for this UI-only
change; the earlier 397-test engine result belongs to A1 as recorded above.

Final isolated full Graphite regression: **2/2 PASS**, 1325 checks at 48 kHz and 1306 at
44.1 kHz, 12 environment skips each (74 s). Logs: `/tmp/dalnok-metal-verified`.
Focused logs: `/tmp/dalnok-metal-final-focused`; metal interaction logs:
`/tmp/dalnok-metal-plugins`. `scripts/bundle.sh` and strict code-signature verification pass.
Reproduce with `scripts/dev/selftest-matrix.sh -j 2 -l 'graphite:dark' -r '48000 44100'`;
run one matrix invocation at a time because concurrent invocations use identical process names.

## Update 2026-12-10: live recording now works (unlocked display)

`screencapture -v -l<window id>` recorded the Dalnok window with real OS input from `scripts/dev/drive.swift`
(isolated app copy `Dalnok-Live`, own preferences and recovery folder, generated band project, Graphite Dark,
1920×1049 window on a 60 Hz display). Measured from the video's own frame timestamps (75 Hz capture clock):

- **Workspace switches** (⌃⌘5 Mix, ⌃⌘7 Focus, ⌃⌘1 Arrange, ⌃⌘3 Compose, ⌃⌘4 Sound Design, typed as real
  keystrokes): each animates in 170–213 ms over 9–11 captured frames, change per frame rising then tapering (the
  Motion ease-out). The longest gap between changed frames inside a transition is 26.7 ms, one display frame plus
  capture jitter. The zero-change frames in between are the 75 Hz capture sampling a 60 Hz display, not stalls.
- **While playing and switching workspaces:** the position display updated with a median gap of 13 ms and a
  maximum of 40 ms. The capture itself never had a gap longer than 40 ms, so no UI stall longer than the capture
  could resolve.
- **Real clicks:** the edit bar's snap button toggled the preference 1 → 0 → 1 and its lit state.
- **Real plug-in workflow:** + Add Plug-in → browser search → double-click inserted Dalnok Compressor → Open
  showed the native editor. A real drag moved the threshold −20 → 0 dB and the ratio 4 → 6.2:1 while the curve,
  the measured-point trail and the reduction history updated during playback.

Clips: [workspaces](evidence/a3-live-workspaces.mp4), [compressor drag](evidence/a3-live-compressor-drag.mp4).
**All six looks, same keystrokes (Mix, Focus, Arrange, Compose, Sound Design):**

| Look | Transition durations (ms) | Longest gap inside a transition |
|---|---|---|
| Graphite Dark | 173–213 | 27 ms |
| Atelier Dark | 280–307 | 40 ms |
| Atelier Light | 280–333 | 40 ms |
| Prism Dark | 213–333 | **53 ms** (Compose) |
| Prism Light | 240–347 | **53 ms** (Focus, Compose) |
| Warm Analog Dark | 147–280 | **67 ms** (Mix) |

Durations differ by design (per-look Motion). A 53–67 ms gap means two or three missed 60 Hz frames mid-panel
animation, a small but visible hitch in Prism and Warm Analog. Not yet profiled: the likely cause is the glass
(`Prism.liquidPane`) and console surfaces redrawing on each layout pass while a panel's constraint animates
(queued). The Warm Analog recording also shows isolated one-frame changes outside transitions, probably its
continuously animated reels and lamps.
Still not done: theme switching live, device insertion/reorder motion, VoiceOver.

Follow-up (same day): a live `sample` profile showed two per-frame costs, now removed: every header gain ring rebuilt its
layers and committed its own Core Animation transaction each frame even in silence (now skipped when the level is
unchanged or below the ring's floor; the header loop commits once), and the Library's first open read all plug-in
metadata (~234 ms) on the main thread (now prefetched 2.5 s after launch while stopped). Re-recording Prism after these
changes still showed 53 ms gaps, so neither was the cause of the Prism/Warm hitch; it stays queued (Claude-11).
Full matrix 12/12 (`/tmp/dalnok-m9-full`). One earlier full run with the same code failed 8/12 on playback-timing checks
(editor live data, F.FWD) while the machine was in use; a 4-run subset and then the full matrix passed unchanged.

Two incidents during the session, both mine and both confined to the isolated copy (nothing saved, nothing
recorded): typed text reached the arrangement as single-key shortcuts because the command palette had not
opened, and a hand-written project entry with empty plug-in state loaded as an empty unit. From now on, check
the text target with a capture before typing. The app could also report a plug-in that failed to restore instead
of showing an empty unit silently (queued).
