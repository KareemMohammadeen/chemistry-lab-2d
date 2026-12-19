# Testing

## 1. Static validator (no engine needed)
```
python3 tests/validate_project.py
```
Checks `res://` references, snake_case names, scene resource/NodePath consistency, that every node-typed `@export`
is assigned in its scene, tab indentation, bracket balance, unique `class_name`, autoload conflicts, unknown class
names, risky `:=` inference from Variant values, JSON validity and data cross-references (equipment interactions,
setups, reactions, profile ordering, interaction points). Expected: 0 errors; one informational warning about
placeholder data. Run it before ending every session.

## 2. Headless scenario tests (needs Godot 4.3+)
```
godot --headless --path . --import
godot --headless --path . -s tests/run_simulation_tests.gd
```
Drives the real commands: setup, refused actions and their reasons, the water + copper sulfate demo (blue solution,
observations, inspector content), undo/redo, neutralisation (pH, heat), heating with the hot plate and thermometer,
conservation of dissolved salt when pouring, gas auto-sealing and pressure, opening/closing the virtual vessel, the magnesium
observation-only visual model, guided water/salt activity progress from first accepted action through its dissolution condition, and session save/load of gas/system state including invalid-file refusal and log restoration.
Exit code 0 means all checks passed.

## 2b. Phase 1 tests (thermal / phase change)
- `python3 tests/test_phase_model.py`: independent reference model on the project data (energy conservation, plateaus,
  eutectic, equilibrium). Runs without Godot.
- `res://tests/run_phase_change_tests.tscn` (Godot 4.7, run as a scene): 16 tests of the GDScript implementation.
  Passed 114/114 in Godot 4.7.2 on 2026-11-28.

## 2d. Burner and magnesium tests
`godot --headless --path . res://tests/run_burner_tests.tscn` (16 checks): support rules, magnesium burning in an open dish, no burn
without a flame, sealed-vessel oxygen limit, save validation. The scripted UI session also runs the burner scenario.
Known: `tests/run_reaction_executor_tests.gd` and `tests/run_reaction_registry_tests.gd` (run with `-s`) report failures that are
identical on `main`; they are not caused by this work.

## 2e. No-reaction tests
`godot --headless --path . res://tests/run_no_reaction_tests.tscn` (50 checks): the catalogue loads, sand + dilute acid reports "no reaction"
once, limestone + acid still reacts, unlisted pairs are silent, saved sessions do not repeat the note, and no entry contradicts a reaction.

## 2f. Decomposition tests
`godot --headless --path . res://tests/run_decomposition_tests.tscn` (49 checks): data balance by mass, stoichiometry and energy of the three
heating reactions, nothing below the onset, venting in open vessels and retention in closed ones, a dry solid cannot dissolve, full simulations on
the burner and hot plate, the Inspector's heating rows, saving.

## 2c. Scripted UI session (needs a display)
`tests/gameplay_probe.tscn` boots the real main scene and does what a user does: opens the Library, adds every
reagent to a beaker, adds plates, stands a beaker on a plate, switches it on, advances time and writes screenshots.
```
VK_ICD_FILENAMES=<lavapipe>/lvp_icd.json xvfb-run -a -s "-screen 0 1920x1080x24" godot --rendering-driver vulkan \
  --resolution 1600x900 res://tests/gameplay_probe.tscn -- <outdir>
```
Limits: synthetic mouse events cannot start Godot's own GUI drag, so Library drops call the same app code a drag ends in
(`LabDropZone._drop_data`), and a vessel is stood on a plate by running the controller's plan-drop path. Real mouse dragging
is still a manual check. Screenshots are for a person to look at; the probe only checks state.

## 3. In-engine checklist (not yet performed)
- [ ] Project opens with no script errors in Output / Debugger (reload once if class names are unknown).
- [ ] F5 shows wall, two shelves with 5 bottles and glassware, the bench with the hot plate, top bar and Inspector.
- [ ] Hover highlights objects; click selects with corner brackets and fills the Inspector.
- [ ] Drag feedback eases the object upward with a slight scale/lean change and leaves a soft shadow on the surface below.
- [ ] While dragging, valid drop targets/surfaces glow green and refused targets glow red; the preview changes as the pointer moves.
- [ ] Drag a beaker card from the Library onto the stage; it creates another movable beaker.
- [ ] Drag water and sodium-chloride cards directly onto a beaker; verify 50 mL and 5 g are added, then press Mix.
- [ ] Drag a reagent card onto open workbench space; verify a refillable bottle is created.
- [ ] Drag the CO2 virtual-gas card onto a vessel; verify it auto-seals, retains a model amount, and displays a pressure estimate.
- [ ] While sealed, confirm pouring and liquid/solid additions are refused; Return to open system clears the virtual gas ledger.
- [ ] Check gas auto-seal / vent Undo and Redo, then save and restore a closed-system session.
- [ ] Open the Safe experiment bank for all five grades; run the qualitative magnesium observation model and verify white flash, MgO product, log entry and Undo.
- [ ] Middle-drag to pan, mouse-wheel to zoom around the cursor, and use Center / Home to restore the initial view.
- [ ] Place equipment far beyond the original 1600×900 canvas; it remains on the infinite workbench.
- [ ] Drag the Water bottle onto the beaker: tilt, stream, level rises smoothly; Inspector shows 50 mL (default amount).
- [ ] Drag the CuSO4 bottle onto the beaker: grains fall, crystals dissolve, water turns blue, a toast and the Inspector explain it.
- [ ] Change the amount in the Inspector and pour again; pour more than fits and read the message.
- [ ] Drag the beaker onto the hot plate, select the plate, Switch on; temperature rises; "HOT" label appears above 60 degC.
- [ ] Put the thermometer into the beaker (drop it on the beaker); it follows the beaker when moved and reads its temperature.
- [ ] Pour acid and base into the flask: pH about 7 and a small warming.
- [ ] Ctrl+Z / Ctrl+Y and the buttons; Reset bench; Space pauses; 0.25x, 0.5x, 2x, 4x and 8x speed; `[`, `]` and `\` change speed and the top-bar buttons follow.
- [ ] Resize the window (16:9 and 4:3): the workbench remains usable and the Inspector stays readable.
- [ ] Open **Session**: Save an experiment, change the bench, then reopen the saved file; check positions, contents, temperatures and observations are restored.
- [ ] Open **Experiment Log**: confirm accepted and refused commands plus chemistry observations appear in time order.
- [ ] Toggle **Sound effects** off and on; confirm no sounds play while muted and actions still work.
- [ ] Confirm sample tokens remain read-only visual references; they cannot enter chemistry commands.
- [ ] Open **Start guided virtual experiment**, start tracking, complete the water/salt virtual actions in one beaker, and confirm progress updates only after accepted actions and the dissolved-mass condition.
Record results in CHANGELOG.md.


## 4. Curriculum and element reference data
Run:
```
python3 tests/validate_curriculum.py
```
Checks the five requested grade profiles, source references, Senior 1 Integrated Science status,
Senior 2 pathway uncertainty, and all 118 element reference records. This does not validate
chemical reactions or imply that periodic-table entries are usable reagents.

## 5. Teacher demo data validation
Run:
```
python3 tests/validate_teacher_demo.py
```
Checks that all five grade profiles have an evidence-labelled preview, that teacher preview materials and equipment IDs
are known, that the classroom demo setup only contains water and sodium chloride, and that the learning guide references
the expected scientific/safety and Ministry source catalogue.

## 6. Curriculum source review status
- Prep 1–3: current grade books must be checked individually before importing unit-level topics.
- Senior 1: Integrated Science is confirmed by the Ministry statement dated 2026-09-01.
- Senior 2: do not infer one chemistry map without selecting General Secondary or the Egyptian Baccalaureate pathway.
- The application currently labels the selected grade and evidence status; lesson-level mapping remains pending until the exact official books are reviewed.

## Touch and view navigation (manual)
- [ ] Drag empty bench with the left mouse button: the view pans; a plain click still deselects.
- [ ] Touch device: one finger on empty bench pans, two fingers pinch-zoom and pan, one finger on an object still drags it.
- [ ] Arrow keys pan, + / - zoom, Home resets the view. Trackpad pinch and two-finger scroll work.
- [ ] Top bar still fits at the minimum window size with the six speed buttons.

## Layering and desktop layout (manual)
- [ ] Drop a beaker from the Library near each corner of the stage: it appears where released, stays after the drop, and is selectable.
- [ ] Pan far away and drop items; they stay visible above the grid. Items never render over the Library, Inspector or top bar.
- [ ] Click and drag over the header, side margins and status bar: nothing on the bench can be picked from there.
- [ ] Resize from 960x540 up to 2560x1440: the top bar never overflows; icon-only buttons keep tooltips.
- [ ] L toggles the Library, Ctrl+S / Ctrl+O open the save / open dialogs.

## Ghost-interaction checks
Automated (needs a display, e.g. xvfb): `tests/ui_probe.tscn` now sweeps the whole window with objects everywhere and
asserts that no point outside the stage picks anything, and replays Open/Reset/Undo to prove views, selection,
samples and remembered amounts follow the state. Manual:
- [ ] Place several items, drop an element sample, Save, change the bench, Open the file: no leftover sample, every item matches its saved type, nothing is clickable where nothing is drawn.
- [ ] Reset: the sample disappears and the Inspector shows no stale selection.
- [ ] Select a spawned item, press Ctrl+Z: it disappears and nothing remains selected.
- [ ] If a ghost still appears, put the cursor on the spot and press F9 (debug build); send the Output log lines starting `[pointer diagnostic]`.


## 2g. Observable effects
`godot --headless --path . res://tests/run_observable_tests.tscn` (1,471 checks): coverage of gas/precipitate/heat declarations for every enabled reaction, validator rejection cases, gas notes, effect lifetime and save exclusion, heat sign vs enthalpy. `tests/gameplay_probe.gd` adds a fizzing-beaker scenario (screenshots 50_fizz_*).


## 2h. Generated reactions
`godot --headless --path . res://tests/run_generated_reaction_tests.tscn` (91): load time, classic experiments end to end, no-reaction notes, Library shelves, step cost. `python3 tests/validate_project.py` now also atom-balances every generated reaction, checks chemical references and rejects no-reaction claims that contradict a reaction. Regenerate with `python3 tools/generate_reactions.py` and commit the output.

## 2i. Titration, electrolysis and solvent conservation
- `res://tests/run_titration_tests.tscn` (38): indicator data and colours by pH, burette data, a full 0.1 M NaOH-into-HCl titration (end-point just past 25 mL, volume and pH against hand calculation).
- `res://tests/run_handling_tests.tscn` (31): burette stand support rules (a burette only on the stand, never on a plate or burner), the hot-vessel-needs-tongs rule, save/load of stand and tongs. `tests/handling_probe.tscn` (needs a display) clamps a burette over a flask and screenshots it.
- `res://tests/run_galvanic_tests.tscn` (107): standard and Nernst voltages, anode/cathode choice, refusals, conservation of every metal and ion, Faraday's law in the full simulation, wiring through undo and save/load, data validation. `tests/galvanic_probe.tscn` (needs a display) wires a cell with real clicks and takes screenshots.
- `res://tests/run_electrolysis_tests.tscn` (34): Faraday's-law amounts for H₂/O₂ and Cu, 2 : 1 ratios, stops when copper ions run out, no reaction without current/electrolyte, power command, save/load of the switch.
- `gameplay_probe` also drops the new equipment and powers a cell (screenshot `61_electrolysis_titration`).

## Real-input probe and performance (2026-12-18)
- `tests/input_probe.tscn` (needs a display; run like `gameplay_probe`): injects real mouse buttons/motion/wheel and touch events with `Input.parse_input_event`, so the true input path (Control gui, `_unhandled_input`, the controller's polled pointer) is exercised. Events are scaled down by the window stretch before injection (the engine scales them up again) and the first finger also warps the pointer, because injected touch does not move the viewport pointer under xvfb. Covers drag/undo/redo, pinch on empty bench and on an object, one-finger drag, wheel zoom, middle-button pan, bridge and meter wiring and dragging with undo, save/load and undo during a running reaction, and a flask dragged to the stand. 0 failures; the flask/stand and preview checks fail if the fix is removed. This is still software-injected input: a physical mouse, a physical touchscreen and a phone are not covered.
- `tests/perf_probe.tscn` (headless): prints ms per `LabSimulation.step` for 10/30/60/120 busy vessels (about 3/9/18/36 ms on the build server; linear). The clock caps steps per frame at 8, so high speed cannot freeze the app, but it can lower the frame rate with many reacting vessels.

`python3 tests/check_redox_balance.py` independently atom-balances every generated redox reaction from the chemical formulas (not the generator's solver). `tests/demo_video.tscn` records a scripted walkthrough with `--write-movie` (see its header); it is a demo, not a test.
