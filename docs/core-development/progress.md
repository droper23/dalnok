# Core DAW evolution — resumable progress

**2026-12-10:** Milestone A2 (edit bar, fitted mixer, workspaces, Increase Contrast) is committed and verified
12/12. Read [A2](a2-workflow-and-laptop.md) and the per-agent [queues](queues.md) first; the sections below
describe A0/A1.

Updated 2026-12-09. Current priority: Milestone A1 visual finish and motion in all six looks.
A0 (baseline/shared editor contract/compact native windows) is verified below.
Branch `feat/core-daw-evolution`; worktree `/Users/derek/Projects/Code/DAW-core-evolution`.
Base commit `16321fc`. Latest verified source commit: `f964aeb` (Graphite controller option; A1 baseline source `3218287`).
The following documentation/evidence commit changes no application source. Do not merge into main without owner approval.

## Graphite controller follow-up

Owner requested the former brushed-metal controls as an option. Settings ▸ Appearance ▸
Graphite controllers selects Digital (default) or Brushed Metal, persisted as
`graphiteBrushedMetal`. Existing unit views redraw in place; no plugin/editor recreation.
Full Graphite GUI runs pass at both rates (1325/1306 checks, 12 skips each); metal plugin
interaction passes 77 checks; four-family focused visual tests and signed bundle pass.
Details and verification are in [visual finish](visual-finish.md).

## Current visual milestone

Owner steering prioritizes finishing the visual styles and animation before new layout features.
See [A1 visual finish](visual-finish.md) for implemented changes, review coverage, exact checks,
blocked compositor recording and remaining style work. A1 source `3218287` passes the full 12-run matrix and current engine tests; the final Retina
review, source evidence and delivered screenshots are recorded in the linked visual document.
Remaining style acceptance is explicit, especially live compositor/VoiceOver review.
A1 source/evidence are pushed through `90e5b5f`; site-only publication `63f6b83` is live,
with Pages run `48331244725` successful and parity JSON verified.

## Orientation and evidence

- Original checkout main has tracked clangd cache changes and untracked `.claude/` and
  cache files. Preserved untouched. Existing parity worktree preserved; no open PRs at start.
- Read current state, README, roadmap, architecture/RT rules, recent crash journal, November
  modernization and UI audits, parity source and hosting/guitar ADRs. Historical current-state
  sections incorrectly suggested live themes, streaming, loudness and separate devices were
  still missing. Marked these as historical; the latest roadmap/source supersede them.
- Independent source reviewers covered producer/recording/beginner, product/motion/accessibility,
  and engine/performance perspectives. These are source reviews, not musician listening tests
  or real VoiceOver validation. Second reviews examined the implementation and baseline guitar
  screenshots. Corrected their initial-activation and minimum-window-size edge cases.
- Engine baseline: `swift build` passes with existing warnings; `swift test` passes 397 tests
  in 115 suites (22.215 s test runtime). This is a fresh worktree build (17.82 s), not a warm
  startup or performance measurement. Logs `/tmp/dalnok-core-baseline-{build,tests}.log`.

## Implemented in this sub-milestone

- Native editor registry: stable plugin ID → factory, preferred/minimum sizes; duplicate and
  invalid entries rejected, unknown IDs retain generic Controls. Both guitar editors migrated.
- Native windows fit usable display bounds, including minimum dimensions. Existing isolated
  third-party hosting path retained. Guitar Tune compact 900 × 540 layout exercised by self-test.
- Native polling suspended on Controls, close, app inactivity and window occlusion; activation
  refreshes engine state. Editors detach on close. Repeated show invalidates the prior host timer.
- Shared [plugin contract](plugin-integration-contract.md) provides a functional narrow interface
  now and explicitly separates pending transactions, A/B and state undo. No engine/API/schema
  changes, no dependencies, and no implied plugin-undo completion.
- Changed source: BuiltinEditors.swift, PluginWindow.swift, GuitarStudioEditor.swift,
  GuitarTuneEditor.swift, SelfTest+Guitar.swift, SelfTest+Mixer.swift and SelfTest+Recording.swift. Documentation updates accompany the change.

## Confirmed defects and remaining priorities

**Priority update:** visual finish and motion (A1) come first per the owner's latest steering.
Plugin transactions and named layouts remain follow-on work; the list below records the broader
program backlog, not permission to expand features before the style review.


The full row-by-row documentation/parity audit remains open. For example the VST3 entry still
lists automation/PDC as todo despite newer implementation and test references elsewhere;
run the required fake-plugin fixture suites before changing those claims. This sub-milestone
reconciles the stale CURRENT_STATE tail and updates only the native editor parity steps.


1. Plugin parameter/preset/module undo: direct setters bypass model undo; not solved by grouping
   setters. Design engine-owned transactions with gesture cancellation, state capture failure,
   Touch/Latch and automation-playback exclusions before implementing. Coordinate shared files.
2. Milestone A visual review: inspect every surface in all six looks at laptop/desktop sizes.
   Baseline matrix screenshots exist, but full 14-inch and multi-display interaction review,
   real VoiceOver, recordings and all-surface acceptance remain open. Guitar Studio has excess
   empty canvas at its preferred size; evaluate compact card legibility with real input.
   The second visual review confirms compact tuner controls fit and flags low-contrast idle
   telemetry (plugin editor owner) and narrow arrangement space with both side panels open.
   Six-look static survey reviewed: [retained survey](evidence/baseline-six-look-survey.jpg); it is too reduced
   for a contrast/accessibility judgment and does not complete every-screen acceptance.
3. Customization gaps: named layouts, rearrangeable transport/toolbars, UI scale/density,
   per-section reset; build on existing searchable Settings and panel sizing, not a parallel system.
4. Theme improvements: Graphite quiet telemetry; Prism Light contrast; Atelier focus/scrollers;
   Warm Analog signal path. Existing figures and Motion already provide substantial behavior.
5. Then Milestone B pitch-note editing, differentiated warp modes, phase-coherent drum timing,
   tempo ramps; C articulation/per-note expression/alternatives; D transactions/racks/routing;
   E freeze/mastering/browser; F MP3/interchange; G hardware/accessibility/performance hardening.
   These are proposed work, not claimed implemented. Validate each against source first.

## Already completed features to preserve

Live six-look switching; searchable Settings; Library/Inspector; Capture MIDI/step input;
controller/bend lanes and recording; groove/quantize; hand warp markers/Follow Tempo;
synth/sampler/drums; loudness and normalization; export queue and track/bus stems;
streaming; isolated AU/VST3/CLAP; deterministic offline rendering and RT compile checks.
Pitch Correct is a monophonic processor, not a Flex Pitch note editor. Bounce in Place
is not reversible track freeze. Automated accessibility naming is not VoiceOver usability.

## Verification and evidence

Release measurements (generated 7-track/7-clip demo, no third-party plugins): 5.2 s native
`--perf` run: 0 overloads/missed blocks/budget skips, worst render 0.24 ms / 10.67 ms budget;
main run-loop P50 0.83 ms, P99 7.36 ms, max 17.16 ms, no passes over 50 ms.
`load-bench --play 2`: prepare 0.01 s, peak RSS 35 MB, worst playback block 0.54 ms,
0 over budget. This RSS is the CLI load process, not app RSS. Release `bench --tracks 64
--seconds 2`: mean 125.7 µs, worst 220.3 µs (1.2% average budget); offline 102× realtime.
These are initial candidate measurements, not a before/after speedup or large-session proof.
Logs `/tmp/dalnok-core-{perf,load,bench64}.log`. The release build predates the final sizing/
activation guards; engine and rendering code are identical. Full app startup time and app
RSS baseline remain unmeasured. Owner preferences compared equal before/after the perf run.

Final GUI result: **12/12 PASS**, six looks × 48/44.1 kHz, 222 seconds at `-j 4`;
1266–1312 checks per run, with 12 environment SKIPs each. All new editor, compact-display,
recording-clock and transport-state checks pass. No final-run failures.

Baseline and candidate matrices were initially overlapped; the
baseline Prism Dark runs reported recorded MIDI note length 0/116 ms against the existing
150–400 ms tolerance. Serial exact-baseline reruns recorded 277/267 ms (44.1 kHz full run PASS); the 48 kHz rerun
instead caught a stale LCD (2.2.1 rather than 4.1). Both original checks used fixed sleeps.
The candidate now waits for device-clock progress when injecting/holding/releasing MIDI,
and waits for exact expected tempo/meter/LCD values after seeking (2 s timeout). The MIDI
150–400 ms tolerance and exact transport assertions are unchanged. No engine fix is claimed.
The final 12/12 matrix above passes with these test changes and latest source.

`python3 scripts/gen-api.py --check`: generated views up to date.
`scripts/ci/rt-effects.sh`: Homebrew clang 23.1.6, all engine sources effect-clean;
negative allocation violation correctly rejected. `scripts/bundle.sh` builds the release app;
`codesign --verify --deep --strict dist/Dalnok.app` passes. Existing compiler warnings remain.
These checks do not substitute for sanitizers, crash fixtures or hardware validation.
No parsers/DSP/engine APIs changed, so fuzzing and sanitizer workflows were not rerun here.

The initial candidate matrix passed 12/12 (10 new registry checks per run). The final matrix
adds non-finite registration and synthetic 14-inch/offset-display checks, adapts minimum-size
assertions to genuinely small displays, and includes the state-based recording/transport waits.
Twelve environment checks per run are skipped: third-party UI/loading fixture not supplied
(`DALNOK_TEST_VST3`) and Full Keyboard Access is off. Actual VoiceOver and physical device
hotplug/loopback/simultaneous capture are not newly verified. The matrix result excludes these twelve checks.

## Delivery

- A0 source/evidence were pushed to `origin/feat/core-daw-evolution`; code main remains unchanged.
  A1 verified source: `3218287` (delivery/publication recorded in the visual progress document).
- Final `scripts/bundle.sh` passes; `codesign --verify --deep --strict dist/Dalnok.app` passes.
  Built app: `/Users/derek/Projects/Code/DAW-core-evolution/dist/Dalnok.app`.
- Published **site/ only** with `scripts/publish-site.sh`. GitHub Pages run `48270894731`
  completed successfully; live `parity.json` fetched and checked on 2026-12-09: all three
  native-editor steps verified. [Public parity](https://droper23.github.io/dalnok-status/).
- Worktree clean after commits. Original checkout/worktree changes remain untouched.

## Resume

1. Read this file and contract, inspect `git status`/`git log -3`; work in the dedicated worktree.
2. Preserve plugin-agent files. Register editors additively; discuss C API/engine changes first.
3. Prioritize remaining Milestone A screen-by-screen review and visual improvements before B.
4. Use generated projects only. GUI matrix isolates preferences/recovery. Hardware actions need
   available devices and an unlocked screen; never imply skipped checks passed.
5. After changes: `swift build`, relevant engine tests, `python3 scripts/gen-api.py --check`,
   `scripts/dev/selftest-matrix.sh -j 4 -o /tmp/dalnok-core-final-matrix`, review screenshots;
   run real-time checks for engine changes and fuzz for parsers. Update this progress file,
   CURRENT_STATE, CHANGELOG, journal and parity, then commit. Publish only site/ at milestones.

## Exact measurement commands

Run from the dedicated worktree (generated media only):

```sh
swift build
swift test
swift build -c release
.build/release/dalnok-cli make-test-project /tmp/dalnok-core-fixture --preset demo
env DALNOK_BACKGROUND=1 DALNOK_RECOVERY_DIR=/tmp/dalnok-core-perf-rec .build/release/Dalnok /tmp/dalnok-core-fixture/demo.dalnok --perf 5
.build/release/dalnok-cli load-bench /tmp/dalnok-core-fixture/demo.dalnok --play 2
.build/release/dalnok-cli bench --tracks 64 --seconds 2
python3 scripts/gen-api.py --check
scripts/ci/rt-effects.sh
scripts/bundle.sh
codesign --verify --deep --strict dist/Dalnok.app
scripts/dev/selftest-matrix.sh -j 4 -o /tmp/dalnok-core-final-matrix
```

Hardware: Apple M3 Max, macOS 27.3, Apple Swift 6.4.2, arm64. Screenshots and condensed
verification evidence are retained in [evidence](evidence/); full temporary logs retain
per-check details. No new hardware durability, loopback or listening claim is made.
