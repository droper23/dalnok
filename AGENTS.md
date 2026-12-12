# AGENTS.md — guidance for coding agents

Dalnok is an open-source DAW: a portable C++20 engine behind a plain-C API, with a native
Swift/AppKit front end on macOS. GPL-3.0-or-later. This repo is also the project's Obsidian vault.

## Start here
1. Read `CURRENT_STATE.md`: what works, what doesn't, and the next task.
2. Read `03 - Architecture/System Overview.md` and `Real-Time Processing.md` before touching `engine/`.
3. Read the ADRs in `09 - Decisions/`, and don't contradict an accepted ADR without writing a new one.

## Layout
- `engine/include/dalnok/dalnok.h` is the only public engine surface. Keep it plain C, versioned with `DALNOK_API_VERSION`.
  `DalnokTrackInfo` and `DalnokClipInfo` are generated: edit `engine/api/views.def` and run `scripts/gen-api.py`
  (it writes the C struct, the engine code that fills it and the app's Swift fields; CI runs it with `--check`).
- `engine/src/`: C++20 internals. `platform/macos/` holds the only OS-specific engine code.
- `app/macos/Dalnok/` is the AppKit UI, which talks to the engine only through the C API.
- `tools/dalnok-cli/` is a headless driver for smoke tests, rendering, and benchmarks.
- `tests/engine/` holds engine tests (Swift Testing, run through the C API).
- The numbered folders (`00 - …` to `12 - …`) are project documentation and Obsidian notes.

## Commands
- `swift build` and `swift test` for fast verification.
- `scripts/check.sh` builds, tests, and runs a live audio smoke test (needs an output device).
  `DALNOK_SANITIZE=1 scripts/check.sh` also runs the engine tests under ASan and TSan (CI always does).
- `scripts/bundle.sh` creates `dist/Dalnok.app` and installs it as `/Applications/Dalnok.app` (skipped on CI or with `DALNOK_NO_INSTALL=1`).
  The owner launches from /Applications, so run it after app changes to keep that copy current.
- `scripts/dev/compile-commands.sh` writes `compile_commands.json` (gitignored) for clangd and clang-tidy.
  Incremental builds are already per-file: a one-line change in a hosting adapter rebuilds in about 3 s (debug).
- `.build/debug/Dalnok <files…> --snapshot out.png [--play]` renders the UI to a PNG for visual checks.
- `.build/debug/Dalnok <project> --uiwalk <dir>` sends real NSEvents through the windows (clicks, drags, keys,
  palette, piano roll, device panel, plug-in window, secondary windows) and writes a PNG of every visible window
  at each step, including mid-drag. Use it for visual review in both themes (`DALNOK_THEME=warmAnalog`).
  `DALNOK_WINDOW_DUMP=<dir>` makes a running app write its windows and `windows.json` on `kill -USR1`;
  `scripts/dev/drive.swift` posts OS-level input (unlocked screen + Accessibility access only). The owner wants real
  keyboard and mouse testing where it's useful. Before posting, confirm Dalnok is frontmost (input goes to whatever
  app is in front). Run it with `DALNOK_RECOVERY_DIR=<scratch>`, because killing the app leaves a session marker that
  makes the next real launch offer crash recovery. Restore any preferences the run changed (`defaults read Dalnok`).
  The driver presses and releases modifier keys, so it never leaves ⌘/⌥ latched system-wide.
- `.build/debug/Dalnok <files…> --selftest <dir>` drives real menus and synthesized drags end to end.
  Extend the self-test for every new UI interaction: the harness is `app/macos/Dalnok/SelfTest.swift`, steps live in
  `SelfTest+<Area>.swift`. A check that depends on the machine rather than Dalnok (e.g. becoming the active app)
  passes `needs: .frontmost` and reports SKIP with the reason instead of failing. `DALNOK_SAMPLE_RATE=44100` runs
  the engine at 44.1 kHz whatever the device's rate (the self-test must pass at 44.1 and 48 kHz).
  `scripts/dev/selftest-matrix.sh` runs it in all six looks at both rates at once (about 85 s instead of 14 min): each
  run is its own copy named `Dalnok-<look>-<rate>`, so it has its own preferences domain and never touches "Dalnok";
  `DALNOK_BACKGROUND=1` keeps such runs out of the Dock and menu bar (use it for any batch of app runs).
  Wait for state in new steps with `waitUntil { … }` / `settle(e, frame)`, not fixed sleeps, so steps hold under load.
- `.build/debug/dalnok-cli commands`, `command <proj> <name> '<json>' [--save]`, `render-project`,
  `bench --tracks N` (release build for meaningful numbers),
  `import <.rpp|.als|.logicx|.fcpxml|stems-folder> [--report-only] [--save x.dalnok] [--render x.wav]`.
- `dalnok-cli record <device> <ch> <s> <folder>` records an armed track on real hardware; `simulate-record`,
  `recover-takes`, `midi-play`, and `plugins` cover crash tests, recovery, MIDI input and plugin discovery.
  `scripts/ci/record-crash.sh` kills real-time takes and checks every recovered sample.
- `scripts/make-test-project.sh <folder> [demo|band|midi|states|large] [--screenshots] [--open]` generates
  deterministic projects (synthesized audio and MIDI) and optional both-theme snapshots. Use these, never the
  owner's material, for screenshots, UI checks and bug repros.
- Plugins: `tools/dalnok-scan` loads one plugin per process; never load third-party plugin code in the app or
  engine process for scanning. `scripts/ci/plugin-scan.sh` builds fake plugins (incl. crashing and hanging ones).
- Out-of-process hosting (ADR-0014): `tools/dalnok-plughost` runs one plug-in instance per process. `DALNOK_PLUGIN_HOST=<path>`
  makes every engine isolate non-built-in plug-ins (tests, CLI); the app uses Settings ▸ Plug-ins ▸ Safety.
  `scripts/ci/plugin-isolation.sh` runs the hosting suites isolated plus crash/hang fixtures.
- Streaming (ADR-0016): files over `DALNOK_STREAM_SECONDS` (default 60) decode into a cache file in `DALNOK_STREAM_DIR`
  (default: the user cache directory, kept within `DALNOK_STREAM_DISK_MB`, least recently used first) and play from a block cache of `DALNOK_STREAM_CACHE_MB`. The audio thread reads
  only resident blocks (`stream_cache.*`). `dalnok-cli stream-bench <wav> --mode memory|stream` measures RSS and misses.
- Animations go through `app/macos/Dalnok/Motion.swift` (respects Reduce Motion; off during snapshots and tests
  unless a test turns it on).
- Tests record through `DALNOK_SIMULATED_INPUT` + `dalnok_engine_pump_input`, which runs the real duplex callback.
- Time-stretch is rendered off the audio thread (`stretch_cache.*`, `engine/dsp`, ADR-0007). The audio
  thread must only ever copy finished Media.
- Importers live in `engine/src/import/`. They translate to a Dalnok document plus a report (ADR-0006).
  Never commit or publish anything derived from the owner's projects. Tests use generated fixtures.
- `scripts/ci/rt-effects.sh` runs the real-time effect analysis (uses Homebrew LLVM on CI).
- `scripts/ci/fuzz.sh [seconds]` fuzzes the project reader and every importer (libFuzzer + ASan, Homebrew LLVM) and then
  runs 1,000 random save/load round-trips. Run it after touching any parser; new crashes land in `.build/fuzz/artifacts`.
- `Dalnok <project> --perf <seconds>` (release build) plays a project silently on the real device after its plug-ins
  load and prints one `PERF {…}` line: engine overloads, worst render, isolated misses and budget skips, and
  main-thread busy time per run-loop pass (UI lag). Use it for any playback or UI performance work.
- `Dalnok <audio files> --screenshots site/screenshots` regenerates the parity-page screenshots from the real app.
- `Dalnok <project> --tour <dir>` records a scripted walk through the window as TIFF frames plus `times.txt` (README GIFs in `assets/screenshots/`). Use generated projects with built-in or Apple plug-ins only.
- `scripts/publish-site.sh` publishes `site/` (only) to the public repo `droper23/dalnok-status` (GitHub Pages).

## Hard rules
- **Audio thread:** anything reachable from the device callback is marked `DALNOK_NONBLOCKING`. Clang
  checks it at compile time, and violations are build errors. That code must never allocate, free, lock,
  do I/O, or throw. Data reaches the audio thread as immutable `RenderState` snapshots or atomics only.
- **Model:** every mutation is an `Engine::edit` command (undoable), and every user-visible action also gets
  a catalog entry in `commands.cpp`. Front ends never cache model state; they re-query on revision change.
- New engine features need a test with explicit numeric tolerances. Audio changes need an offline-render test.
- Never report a feature as working without evidence: test output, CLI output, or a snapshot.
- Dependencies must be permissive or system frameworks. Record each one in `04 - Research/Licensing.md`.
- Menu shortcuts without a modifier key must never steal typed text. `MainMenu` passes them through while a
  field is being edited. Keep the self-test check when adding shortcuts.
- Don't copy code or assets from proprietary DAWs. Workflows can inspire us, but implementations can't be copied.
- At session end, update `CURRENT_STATE.md`, `CHANGELOG.md`, and `10 - Development Journal/`, then commit.
- **Parity page:** when a feature step changes state, update `site/parity.json`. Mark a step `verified`
  only with a test, self-test, or benchmark behind it, and `implemented` if it's built but unproven.
  Publish at each milestone. Never publish anything outside `site/`.
