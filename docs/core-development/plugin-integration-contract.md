# Studio Collection host integration contract — v1

2026-12-09. Additive compatibility contract. Engine ownership, C API v48 and ADRs 0005,
0009, 0011, 0014, 0015 and 0017 remain authoritative. No DSP or project-format change.
This file is shared with the plugin developer; implementation status is explicit below.

## Available now

Registered native editors (2026-12-10): guitar-studio, guitar-tune, compressor, channel-eq, delay, reverb, saturator,
limiter. The A3 editors follow the same lifecycle and show only engine data or exact parameter maths; see
[A3](a3-native-editors.md). Studio Collection products add their own registrations; don't edit these.

- Stable plugin paths use `dalnok:<id>`. Existing saved identifiers never change. Short IDs
  are accepted by the native editor registry for compatibility. Register new processors in
  the engine built-in catalog independently of editor registration.
- On the main actor, register a `BuiltinEditors.Registration` once at application startup,
  before opening editors. Supply preferred/minimum content sizes in points and a factory
  returning `NSView & NativePluginEditor`. Duplicate/invalid registrations return false.
  Add the registration in the registry's startup table or the collection's startup function;
  no host-window type branch is required. Unknown IDs retain generic Controls.
- Editors resize with their content bounds and expose meaningful keyboard/accessibility
  controls. Host initial sizing fits the usable display area. Current minimum for both
  guitar editors is 640 × 380. Preferred sizes remain plugin-specific.
- `setEditorActive(false)` suspends polling and decorative animation when Controls is
  selected, the window closes/is occluded, or the application becomes inactive. Activation
  refreshes from the engine. The host detaches the view on close. Closures must capture
  editors weakly. DSP never depends on the existence/visibility of an editor.
- Parameter metadata comes from `DalnokPluginParameter`: stable UInt32 ID (not array
  index), normalized value/default [0,1], units, display text, steps, automatable/read-only/
  hidden flags. Never recycle an ID with a different meaning. Version opaque plugin state;
  migrate old states inside the processor and preserve existing parameter meanings.
- Write using the C parameter API on the control thread. Read-only telemetry is never a
  control, automation target, preset setting or undo entry. Poll only while active; normally
  at most 30 Hz. Telemetry reports measured DSP facts, not fabricated activity.
- Use `Motion.reduced` and existing Motion/figure infrastructure. Essential state remains
  legible without motion. Stop custom display links/timers when inactive. No UI, state
  capture, analysis, allocation or I/O enters the audio callback.
- Isolated third-party editors remain host-owned windows under ADR-0015. This registry
  does not load third-party code for discovery or change isolation policy.

## Pending host transactions — do not claim implemented

The current setter marks dirty state but plugin parameter, preset and internal module edits
are NOT undoable. Grouping existing setters with model undo groups does not fix this.
Plugin developers can ship with that explicit limitation while the following engine-owned
interface is designed and tested:

- Begin/update/end/cancel gesture keyed by plugin instance and stable parameter ID. Begin
  captures once; end commits one named undo step only if changed; cancel restores the start.
  Numeric edits are one atomic transaction. Interrupted gestures must terminate safely.
- Presets, module edits, A/B changes and racks require before/after plugin-state snapshots
  on the control thread. Define capture failure and third-party capability reporting before
  exposing undo. Never capture opaque state on the audio thread.
- Automation playback never enters undo. Gesture boundaries must integrate existing Touch/
  Latch write semantics; a gesture cannot silently change automation modes. Existing plugin
  automation is block-rate, not claimed sample-accurate. Offline/live equivalence needs tests.
- Plugin serialization remains the existing versioned opaque state saved by the engine.
  A/B snapshots and a universal host preset bar are pending, not supplied by this registry.
  Factory preset metadata stays with the plugin; user presets use existing persistence.

## Shared-file coordination

Host agent owns BuiltinEditors.swift, PluginWindow.swift, shared parameter bindings, C API,
engine transactions, schema, Motion.swift and theme infrastructure. Plugin agent owns its
DSP/editor files, state migrations, presets and telemetry. Add one registration per plugin;
coordinate table edits rather than replacing the registry. Propose shared engine/API changes
in this contract first, with compatibility and test requirements. No dependence on future racks.
