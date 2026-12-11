# Milestone A3 — native editors for the core effects

2026-12-10. Branch `feat/core-daw-evolution`. Builds on A2 ([A2](a2-workflow-and-laptop.md)). Code main is unchanged.

![The six editors](evidence/a3-native-editors.jpg)

## The rule every display follows

Each screen shows either measured engine data or an exact computation from the processor's own parameters and
topology (read from the DSP source). A computed picture that summarizes behaviour, rather than reproducing it
exactly, is labelled MODEL. Nothing decorative is drawn on a data screen: the glass reflection was removed after a
reviewer mistook it for a spectrum.

| Editor | Screens | Data source | Direct manipulation |
|---|---|---|---|
| Compressor | Transfer curve, gain-reduction history, envelope model | Engine curve formula (threshold, ratio, knee, make-up, Auto Gain); measured in/out peaks; reported GR meter; one-pole dB envelope | Drag curve: threshold (x), ratio (y) |
| Channel EQ | Response, live spectrum, 8 handles | `dalnok_plugin_response` (the running filters); tapped output spectrum (relative, ⅓ octave) | Drag handles, ⌥-drag/scroll Q, double-click on/off; band keys |
| Delay | Repeat map, per-repeat tone, output | Delay topology (separate or ping pong), feedback × one-pole loop filters at 1 kHz; tapped L/R peaks | Drag a lane: that side's time (⌥ both) |
| Reverb | Space (8 lines), decay by frequency (MODEL), tail | Real line lengths × Size and per-pass gains; Decay with damping loss per pass; tapped in/out RMS | Drag space: size; drag decay: decay |
| Saturator | Curve with measured samples, harmonics 2–9 + THD | Engine shapers (soft/hard/tube) at drive/output; DFT of the curve for a sine at the measured input peak | Drag curve: drive; Soft/Hard/Tube keys |
| Limiter | Gain-staging staircase, reduction history, mix loudness | Measured in/out peaks, input + Gain, reported reduction (one 1 s hold); master EBU R128 meter (labelled as the whole mix) | Drag staircase: ceiling |
| Gate | Hysteresis loop, input level with reported closing, envelope model | Engine open/close levels (threshold, hysteresis), Range floor; tapped input/output peaks; reported reduction; closed form of the engine's attack/hold/release recursion | Drag loop: threshold (x), range (y) |
| Filter | Response, z-plane, phase | Exact TPT state-variable response (analog prototype at Ω = tan(πf/rate)/g, with Mix); its digital poles/zeros; measured output/input at the input spectrum's peaks only | Drag response: cutoff (x), resonance (y); type keys |
| Chorus | Output image, comb, sweep | Tapped stereo output (goniometer + correlation); exact comb of dry + delayed at the centre delay and the sweep's ends; exact L/R delay over one LFO cycle (live LFO phase isn't reported, so none is drawn) | Drag sweep: depth (y), delay (x) |
| Utility | Matrix, output image, levels | The engine's exact 2×2 matrix (polarity, balance, width, mono, gain) as signal flow; tapped stereo output (goniometer, correlation); tapped input (mono mix) and output L/R peaks | Drag image: balance (x), width (y); Mono/Ø keys |

All six share the white-plastic/black-glass kit of the guitar editors (`SpaceKit.swift`). Each has its own screens,
so they read as one collection without looking alike. All register through `BuiltinEditors` and poll at 30 Hz
only while active. Dial values print under each dial. Controls and screens carry VoiceOver names and values.
`SpaceSwitch` (latching key; selected state) lives in `CompressorEditor.swift`.

## Verification

`SelfTest+Editors.swift` (also `DALNOK_SELFTEST_ONLY=editors`), per editor:
- the editor's parameter mapping (min/max/scale copied from the DSP) against the engine's own text at four positions;
- the display maths independently: curve values, envelope 63% point, the delay loop's closed form against running
  its recursion (0.01 tolerance), echo timing and level, −60 dB per line over Decay, odd-only harmonics from a
  symmetric curve and even ones from the tube, a clean clip at 0 dB drive;
- real mouse drags and key presses changing the engine parameters by the expected amounts;
- live data while a generated 220 Hz −12 dBFS burst track plays: GR > 1 dB, spectrum present, repeats/tail/output
  measured; Limiter at +18 dB gain into −6 dB holds output peaks at −6.00 dBFS;
- preferred and minimum sizes fit every control; closing the window stops polling.

Full matrix after all editors: **12/12 PASS** (`/tmp/dalnok-m5-full5`, 1389–1436 checks per run). No engine,
API, schema or DSP change.

The editor tests import their own generated signal track. Earlier full-run steps leave the session's first
audio track silent at the plug-in input. The Limiter's strict check exposed this; the looser checks had passed by chance.

## Limits, stated plainly

- Plug-in parameter edits still aren't undoable: the engine transaction model is pending (Codex queue 1). The editors
  call the same C API setters as every other editor and add no UI-level undo.
- Editor parameter ranges are copied from the DSP source; drift is caught by the mapping check, not prevented.
- Reverb line lengths (`kReverbMs`) are copied too and aren't exposed by the API, so a change to them would not
  be detected. Consider a `dalnok_plugin_describe` hook (Codex).
- Not judged by ear, and not used by a person with a mouse on the owner's display. The editors are not in the
  device panel; they open from Open.
- Still generic Controls: Chorus, Utility, Analyzer, Pitch Correct, Synth, Sampler, Drums.

## Update 2026-12-10: Gate, and live checks that don't depend on the desktop

![Gate](evidence/a3-gate-editor.png)

The Gate editor's envelope model is checked against a copy of the engine's per-sample loop at 48 kHz (worst
difference 0.0000 in linear gain). With a sidechain key the tapped input isn't the key, so the measured point is
hidden and the key screen names the keying track.

Editors poll only while Dalnok is active and their window visible (`PluginWindow.swift`). During a batch run with
another app in front (the owner was playing a game) they correctly stopped, and the live checks starved. Those checks
now tick the editor themselves when it isn't active (`waitLive`), so they measure the engine either way. Editor-only
runs: 71/71 in Graphite and Prism Light, 4–5 s each (were 36–59 s while starving).

## Update 2026-12-10: Filter

![Filter](evidence/a3-filter-editor.png)

The Filter's response is exact without an engine hook: the engine's state-variable filter is a bilinear
(topology-preserving) design, so its response is the analog prototype at a warped frequency. Self-test: that
formula against a copy of the engine's loop on sines (worst 0.036 dB over seven type/cutoff/Q/mix cases); the
z-plane's poles and zeros reproduce the same magnitude shape (spread 3e-13) with notch zeros on the circle at the
cutoff; live, the response measured from the signal at 220 Hz is 6.1 dB where the curve says 6.0 dB.

A first version drew measured dots at every band with input energy, and the bands beside the 220 Hz tone showed
that tone's gain at the wrong frequencies (up to +2 dB off the curve). Dots are now drawn only at the input
spectrum's local peaks, placed at the band's power-weighted frequency; the test requires exactly one dot at 220 Hz.

## Update 2026-12-10: Chorus

![Chorus](evidence/a3-chorus-editor.png)

Self-test: the comb formula against a copy of the engine's loop with the sweep stopped (worst 0.000 dB; the first
notch at 41.7 Hz for 12 ms is −180 dB); the two sides' delays always sum to twice the centre; live, 6 ms of depth
turns the mono burst track into a correlation of 0.25–0.32 and no depth leaves it at 1.000. Two first drafts were
rejected on review of the snapshots: a goniometer scaled so mono overshot the screen, and a log-frequency comb at
nine sweep points that was an unreadable thicket.

## Update 2026-12-10: Utility

![Utility](evidence/a3-utility-editor.png)

Self-test: the matrix against a copy of the engine's per-sample code over five settings (worst 1.1e-16); live,
Ø LEFT on the mono burst track measures a correlation of −1.000 and Mono then cancels the output to silence while
the input reads −12 dB. Levels come from the tap windows, not `dalnok_meter_plugin`, whose read resets the peaks
the device panel is also reading.
