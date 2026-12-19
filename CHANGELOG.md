## Material-specific heating: decomposition and dehydration (2026-12-02) - verified in Godot 4.7.2 (headless suites and a scripted UI session)
- New reaction type `thermal_decomposition`, data-driven (D-029): limestone calcination (825 C, +178 kJ), baking-soda decomposition (100 C, +135.57 kJ), dehydration of blue copper sulfate to white anhydrous (200 C, +298.2 kJ). Each has a sourced enthalpy and onset, balanced by mass, and gases flagged `vents_when_open` leave an open vessel (solid loses mass) but stay in a closed one. New materials: calcium oxide, anhydrous copper sulfate (products, not in the Library).
- The Inspector now shows "Heating: ..." rows telling the student what each material in the vessel does when heated, read from the reaction data.
- Bug fixed (D-030): solids dissolved into empty vessels (dry sodium carbonate "dissolved" in a hot dish). The dissolution handler now requires water; one test that built vessels without a solvent was corrected.
- Visuals: a solid bed is at least 8 px tall (display only) so a colour change in a shallow dish is visible, and the bed colour is the mass-weighted colour of the contents (it was the first solid's colour). Verified on screen: blue, blue/white mix, white.
- Tests: new `run_decomposition_tests.tscn` 49/0 (stoichiometry, energy, venting, thresholds, closed vessel, full simulations on the burner and a hot plate, inspector, saving); simulation suite 309/0; phase-change 162/0; burner 16/0; no-reaction 53/0; `ui_probe` 0 failures; `gameplay_probe` 0 failures including a copper sulfate scenario. The two older `-s` scripts still show the same 5 and 2 failures as `main`.
- Limits and source notes are in `docs/MATERIAL_THERMODYNAMICS.md` (threshold depends on CO2 pressure, intermediate hydrates not modelled, sample heat capacity not counted, one conflicting enthalpy found and recorded).

## Unreleased — observable reactions
- Independent review of the redox section (2026-12-19): equations, charge balance and E0 values confirmed. Fixed: I2 couple relabelled I2(s) and the table now notes that the I2(aq) potential is higher, that 0.1 mol/L acid lowers the permanganate/dichromate potentials, and that I2 shown dissolved is a display simplification; the explanation no longer says Fe3+/I- 'goes essentially to completion' (reversible, equilibrium far to the right). Left as known limits: Cu + Fe3+ ignores chloro-complexes, product colour of the permanganate reaction is simplified.
- Complexation analysis (2026-12-19): sourced formation constants and Ksp table plus `tools/complexation_feasibility.py`. No complexation reaction qualifies at 0.1 mol/L ammonia (AgCl 5.2 %, Cu(OH)2 0.2 % dissolved), so none was generated; the existing Cu(OH)2/excess ammonia reaction is documented as a concentrated-ammonia teaching approximation. See docs/FINAL_REVIEW.md. Verified by running the script only; the Godot suites are unchanged by this step.
- Redox between solutions (2026-12-19): new `data/generated/redox_table.json` holds standard electrode potentials from OpenStax Chemistry 2e Appendix L (Fe3+/Fe2+ 0.771 V, I2/I- 0.5355, Cu2+/Cu 0.34, MnO4-/Mn2+ 1.507, Cr2O7 2-/Cr3+ 1.232, Cl2, Br2, Ag+/Ag) and the generator only emits a reaction when log10 K = n*E0cell/0.05916 is at least 4 (it aborts otherwise). +38 `redox` reactions (generated total 734 -> 772): Fe3+ salts with iodide salts (I2 forms, brown), copper metal with Fe3+ (Cu2+ and Fe2+), and acidified KMnO4 / K2Cr2O7 with FeSO4 or KI. New handler `redox_v1` (generic pipeline). Left out as unsourced or equilibrium-limited: Cu2+ + I- (CuI), Ag + Fe3+ (K about 3), MnO4- with chloride, Fe3+ with Cl-/Br- (no reaction). Four old claims "copper cannot displace iron(III)" were removed because copper does reduce Fe3+ to Fe2+. Verified by running: generated 91/0 (8 new redox checks that compare amounts to the equations), observable 0 fail, simulation 0 fail, no-reaction 0 fail, galvanic, titration, electrolysis, decomposition, phase-change, burner, handling, registry, executor, element-catalog suites 0 fail, `validate_project.py` passes, and `tests/check_redox_balance.py` (independent atom balance, 38/0). UI probes (ui, gameplay, galvanic, handling, input) re-run afterwards: 0 failures. Demo video script `tests/demo_video.tscn` (scripted real-input walkthrough) added.
- Final gap-filling pass (2026-12-18): new `tests/input_probe.tscn` drives the running app with injected real-input events under xvfb (mouse drag, undo/redo, two-finger pinch, one-finger touch drag, wheel zoom, middle-button pan, wiring a bridge and meter by clicks and dragging them, save/load and undo while a reaction runs, a flask dragged beside the burette stand): 0 failures. Fix: dropping an object with the pointer over an appliance that cannot take it (burette stand rod, a plate that does not carry it) now puts it on the bench instead of refusing. phone-sized windows could NOT be tested: the window cannot shrink below its 960 px minimum, so a phone-size sweep would only repeat 960x540 (an attempt to add them to `ui_probe` was removed because the checks were vacuous); the drop preview now agrees with the drop; independent review fixed vacuous probe checks; new `tests/perf_probe.tscn` measures step cost (about 0.3 ms per busy vessel). Curriculum notes for acid/basic radicals mention the new sulfide and sulfite precipitations and the tests that are still not modelled.
- Reaction expansion (2026-12-17): sulfide and sulfite anions added to the sourced generator, +66 generated precipitation reactions (78 first, 12 magnesium sulfite ones removed after review because MgSO3 sits at its solubility limit at 0.1 mol/L) (generated total 668 -> 734): ZnS white, PbS/CuS/FeS/Ag2S black; Ca, Zn, Pb, Ag sulfites white (sparingly soluble wording). Sulfide insolubility from the LibreTexts rules (rule 7), sulfite solubilities from Wikipedia pages (see `species_table.json` sources). Barium and magnesium sulfite, ammonium/iron(III)/aluminium sulfides and other redox or hydrolysing pairs are left unmodelled on purpose, and no sulfite/sulfide + acid gas reaction is added because SO2 and H2S are too soluble in water to be modelled as bubbling gas at 0.1 mol/L. Verified: generated bundle regenerates identically; generated 83/0, observable 1632/0, simulation 1851/0, no-reaction 1,198,535/0.
- Data quality pass (2026-12-13/14): bromine is now a liquid (density 3.1028 g/mL, melting −7.2 °C, boiling 58.8 °C; D-035 relaxed so a dissolved participant may be in any state). Neutralisation, NH3+HCl(g) and the halogen-displacement enthalpies now carry sourced values (reference or derived from OpenStax Appendix G). Density, melting point and solubility of 13 compounds were checked against Wikipedia infobox values; a citric-acid solubility error (59 was a mass percentage; 145 g per 100 g water) was fixed, the glucose 20/40 °C points were replaced by the one sourced 25 °C point, and the sodium carbonate and sulfate solubilities stay `unverified_reference` because the source disagrees with the stored value.
- Burette stand (holds a burette above a flask; plates and the burner refuse a burette) and tongs (a vessel with contents at or above the 60 °C HOT threshold can be picked up only while tongs are on the bench; deliberately simplified). Verified headless: handling 31/0; full regression and three UI probes 0 failures; screenshot of the stand with the clamped burette.
- Pre-release audit fixes: a sealed electrolysis cell that reaches its pressure limit now says so once instead of going silently dead; the unused legacy `reaction_registry.json` and its dead loader class were removed (v3 is the only registry); the three classroom-approximation neutralisation enthalpies are marked `placeholder`; stale test counts corrected.
- Galvanic cell (decision D-036): `salt_bridge` and `galvanic_meter` equipment, sourced standard potentials for Zn/Cu/Ag/Fe, Nernst voltage, a connect command, a load switch that discharges the cell by Faraday's law with exact ion bookkeeping, inspector rows, drawing and precise hit-testing of the wired parts. Wiring is saved and undone with the rest of the state. Verified headless: galvanic 107/0, all older suites unchanged, ui_probe, gameplay_probe and the new galvanic_probe 0 failures.
- Gas smoke: new `hydrogen_chloride_gas` chemical, new `synthesis` reaction type, and NH3(g) + HCl(g) -> NH4Cl(s) with white-smoke observable (ΔH unknown). Verified headless: generated 49/0, simulation 1661/0, observable 1447/0, no-reaction 0 failures, other suites unchanged.
- Review fixes (see docs/FINAL_REVIEW.md, second review): real cache invalidation tests, tighter tolerances, halogen products chain into later tests, iodine reagent strength, provenance labels, burette 0 mark.
- Burette: scale numbered from 0 at the top plus a "Burette reading" inspector row. Verified headless (titration 38/0) and by screenshot.
- Iodine test for starch (orange-brown -> blue-black; placeholder stoichiometry). Verified headless: generated 75/0, simulation 1691/0, observable 1469/0, no-reaction 0 failures, both probes 0 failures.
- Lead(II) hydroxide: white precipitate with NaOH (6 generated precipitations) and redissolving in excess NaOH as sodium tetrahydroxoplumbate. Verified headless: generated 71/0, simulation 1689/0, observable 1468/0, no-reaction 0 failures, both probes 0 failures.
- Performance: reaction-candidate and no-reaction lookups are cached by which chemicals are present (six-solution vessel: 2.2 ms -> 0.87 ms per step; water + salts: 0.34 -> 0.04 ms); observable notes are built once per reaction. Regression test added for cache invalidation. All suites and both probes pass.
- Copper(II) + ammonia: new ammonia solution (weak base) and Cu-ammonia complex chemicals; precipitation, redissolving in excess, and ammonia + HCl / H2SO4 neutralisation. Verified headless: generated 67/0, simulation 1675/0, observable 1455/0, no-reaction 0 failures, ui_probe and gameplay_probe 0 failures.
- Halogen displacement: new chlorine water, bromine water, bromine and iodine chemicals; three displacement reactions and three explicit no-reaction pairs. Verified headless: generated 61/0, simulation 1667/0, observable 1450/0, no-reaction 0 failures, ui_probe and gameplay_probe 0 failures.
- Amphoteric Al(OH)3 and Zn(OH)2 redissolve in excess NaOH (pH >= 12 gate).
- New `observable` data block (gas identity/colour/odour/test, precipitate, colour change, heat, light, flame, smoke, odour, sources) with load-time validation and `tests/run_observable_tests.gd` (97 checks).
- Vessel view draws fizzing, a "CO2 ↑" chip, precipitate clouds, colour tint, warm/cold glow, flame, smoke, odour waves.
- Evolved gases now escape from open vessels (previously an open beaker was auto-"SEALED").
- Heat of solution supported; Hess-derived, sourced enthalpies for Zn/Mg + acid, carbonate/bicarbonate + acid, NaCl/NH4Cl/Na2CO3 dissolution. Removed unsourced −25 kJ/mol for CaSO4 precipitation.

## Unreleased — Phase 3 (equipment)
- New 100 mL beaker and 100 mL graduated cylinder (flared foot, 10 mL graduations); both in the Library and the spawn whitelist. The existing glass rendering (meniscus, reflections, rims) was reviewed in screenshots and kept.

## Unreleased — Phase 2: rule-generated reactions
- `tools/generate_reactions.py` + curated `data/generated/species_table.json` generate 668 sourced, atom-balanced reactions (precipitation by solubility rules, metal–acid, metal displacement from the activity series, acid–carbonate, neutralisation, acid–oxide, NH₃ release, acid–salt precipitation, dissolved-crystal tests) and 1,445 explicit no-reaction pairs, plus 172 materials. Coverage report: `docs/REACTION_COVERAGE.md`.
- Loader/registry integration (`ContentDatabase`), reactant index (idle vessel step 2.1 ms → 0.1 ms), indexed no-reaction lookup.
- Library: 56 core reagents + 72 extended solutions found by a new search box.
- Curated vinegar/chalk reactions; molar mass for chalk and magnesium carbonate; vinegar concentration.
- `tests/run_generated_reaction_tests.gd` (31) and a Python atom-balance/contradiction validator for the generated bundle.

## Phase 2, slice 1: explicit "no reaction" results (2026-12-01) - verified in Godot 4.7.2 (headless)
- New curated catalogue `data/no_reaction/no_reaction_pairs.json` (first entry: sand + dilute hydrochloric acid, sourced) loaded and validated by `ContentDatabase`; `ReactionEngineFinal.no_reaction_observations` reports a listed pair once per vessel as an observation of kind `no_reaction`. Unlisted pairs stay silent (D-028). This completes the limestone-versus-sandstone comparison from the Prep 1 listing (limestone fizzes, sand does not) apart from sandstone itself.
- Tests: new `run_no_reaction_tests.tscn` 50/0 (message once, not repeated after save/load, limestone still reacts, no contradiction with any real reaction).
- Not started: the large reaction generator, per-material coverage report, and the 3,000 reaction target.

## Curriculum slice 1: Bunsen burner and burning magnesium (2026-12-01) - verified in Godot 4.7.2 (headless suites and a scripted UI session)
- Research record `docs/CURRICULUM_RESEARCH.md` and draft map `data/curricula/egypt_core_experiments.json` (third-party leads, **not** verified against the official books; validated by `tests/validate_curriculum.py`).
- New equipment: `bunsen_burner` (flame heater) and `evaporating_dish_porcelain` (heat-resistant vessel); drawn burner with tripod and flame. Supports can now restrict equipment (`support.accepts_equipment`, `EquipmentDefinition.can_support`), so a glass beaker cannot stand on the burner.
- Reaction format: a gas reactant may be `"atmospheric": true` (open vessels never run out of air; closed vessels use trapped air x oxygen fraction).
- Magnesium combustion rewritten: ignition condition at 650 C, enthalpy -1203.2 kJ (was a placeholder 0.0), `combustion_magnesium_liquid_oxygen` added because magnesium melts before it lights. Liquid mole conversion now uses the liquid density the rest of the simulation uses.
- Bug fixed: with overlapping appliances `support_target_at` picked the first match; it now picks the nearest top (found when a dish landed on a hot plate beside the burner).
- Tests: new `run_burner_tests.tscn` 16/0; `run_simulation_tests.tscn` 303/0; `run_phase_change_tests.tscn` 162/0; `ui_probe.tscn` 0 failures; `gameplay_probe.tscn` 0 failures including the burner scenario. `run_reaction_executor_tests.gd` (5 failures) and `run_reaction_registry_tests.gd` (2 failures) fail identically on `main` without these changes; not investigated yet.
- Limits: see the end of `docs/CURRICULUM_RESEARCH.md` (single vessel temperature, no magnesium vapour tracking, placeholder flame and kinetics).

## Phase 1 gameplay fixes (2026-11-29) - verified in Godot 4.7.2 (headless suites and a scripted UI session under xvfb)
Reported: could not add materials to beakers, cold plate unusable, nothing looked like it melted. Causes found by driving the real UI:
- **Three hand-written reagent lists** (Library, drop handler, add/spawn commands) disagreed; the drop handler in `interaction_controller.gd` still allowed only water, sodium chloride and CO2, so ice, tin and bismuth were refused even though the Library showed them. All four now use one data rule, `ChemicalDefinition.is_library_reagent()` (`simulation.enabled`, role `classroom_reagent`, gases need `max_virtual_addition_mol`, generated concentration series are excluded with `simulation.library: false`). The Library now offers 47 substances (was 3 to 6).
- **Plates could not be added**: `movable: false` also blocked spawning, so the cooling plate (and any extra hot plate) was refused with "cannot be placed on the workbench". New `library_spawnable` flag: plates can be added but stay anchored (cannot be picked up).
- **Nothing could be heated above 100 degC** (pre-existing): the legacy `boil_water` rule matched a vessel with no water, clamped it to 100 degC and printed "The liquid is boiling". It now requires aqueous liquid. This is why tin and bismuth never melted on the hot plate.
- **Grade profile hid the plates**: the Library filtered instruments by grade and no grade listed a hot plate; all classroom instruments are now always offered.
- **Visuals**: new `PhaseStatus` (molten / melting-freezing / frozen / cold) drives a labelled chip (MOLTEN 293 degC, FROZEN -9 degC), molten metal is drawn as a glowing mirror pool, solid metal as chunks, ice as floating cubes, frost on cold glass; small amounts get a minimum visible height (display only); the plate's own HOT chip is hidden when a vessel stands on it.
- **Inspector**: a long property value (e.g. "Physical mixture of Tin and Bismuth ...") squeezed the name column to one letter per line; it is now shown under its name.
- Tests: `run_phase_change_tests.tscn` 162/0 (new: Library rule, plates, phase status, hot-plate heating), `run_simulation_tests.tscn` 301/0, new `tests/gameplay_probe.tscn` (scripted UI session, 0 failures). `ui_probe.tscn` had one failure that predates Phase 1; it was fixed afterwards (views are now positioned immediately after a state restore).

## Phase 1: thermal properties and phase changes (2026-11-28) - verified headless in Godot 4.7.2
- New per-material thermal profiles (`ThermalProfile`), energy-conserving `PhaseChangeSystem` (melting, freezing, boiling, evaporation, condensation), Sn-Bi eutectic fusing (`BinaryMeltSystem`), cold plate, `fused_systems` in vessel state and sessions (old sessions load unchanged), inspector text for mixtures vs fused solids.
- Data: thermal blocks for water/ice/vapour, ethanol, glycerol, NaCl, Zn, Mg; new tin and bismuth; `data/materials/binary_systems.json`.
- Allowlists widened: ice, tin, bismuth, carbon dioxide, cold plate.
- Legacy `ReactionEngine` marked deprecated.
- Tests (run in Godot 4.7.2): `run_phase_change_tests.tscn` 114/114, `run_simulation_tests.tscn` 301/0; Python model 21 checks; validators pass. `ui_probe.tscn` has 1 failure that also occurs before Phase 1.
- Bug found by the Godot run and fixed: `MeltEquilibrium` counted a solid whose melting point lies above the current interval as already liquid, so with several melting solids the solved temperature lost energy. Fix in `Entry.f_above_open`.
- Test fixes: GDScript has no `%e`; closed-vessel test uses the headspace the solver actually uses; the cooling-plate test uses 50 mL x water density, not 50 g. See `docs/MATERIAL_THERMODYNAMICS.md`.

## Stability pass (2026-11-24) - verified in Godot 4.7.2
Simulation suite: 295 checks, 0 failures (was 215 checks with 13 failures); UI probe 61/61; `validate_project.py`, `validate_curriculum.py`, `validate_teacher_demo.py` pass; all 84 scripts compile; no runtime errors or exit-time leak warnings.
- **Save/Load ("The saved object counter is invalid")**: `JSON.parse` returns every number as a float, but the loader required `TYPE_INT`, so every correctly saved file was refused. It now accepts whole-number values (`_is_whole_number`). Sessions are written with `full_precision`; Godot's JSON writer can still move a double by one ulp, so reload equality is within 1e-12 relative.
- **Generic reaction executor mixed units**: the extent was `available / coefficient` in raw ledger units (mL, g) but was applied to products as moles, so 0.2 g CaCO3 became "0.2 mol" of CO2 (about 100x too much) and the pressure guard refused every gas reaction; reactants were also removed in the wrong units. The executor now works in moles using `molar_mass_g_mol` / `concentration_mol_per_l` (new optional chemical fields; molar mass falls back to the compound record), converts back to mL/g/mol at the ledger, and fails closed with a named error when a participant lacks the data. Extents use a mole-scale threshold (`MIN_EXTENT_MOL`) instead of the 1e-6 mL/g ledger epsilon.
- **Matcher accepted an empty ledger**: `is_equal_approx(0, 1e-6)` is true (absolute epsilon 1e-5), so "water but no salt" matched. Replaced with an explicit relative tolerance.
- **Two condition schemas**: engine and matcher each evaluated conditions differently (and `ph`/`catalyst`/`closed_system` were ignored by one). Both now call `ReactionConditions.evaluate`; unknown condition types fail closed.
- **Water froze at room temperature**: freezing/melting had no temperature conditions.
- **Content integrity**: 15 reactions were unregistered; 4 dissolutions used the wrong key (`substance` instead of `solute`); missing chemicals (`sulfuric_acid_0_1m`) and definitions (`dissolve_sugar`, `dissolve_sucrose`); sulfuric-acid neutralisation fixed; a duplicate evaporation definition removed; the ethanol-combustion condition used `kind` instead of `type`; disabled reactions now all carry a `disabled_reason`; molar masses added for zinc, magnesium, magnesium chloride/oxide, sodium acetate/nitrate, zinc chloride, calcium sulfate, ice, sugar, hydrogen and oxygen.
- **Tests**: stale guided-pack and boiling assertions updated to the shipped data; new stoichiometry test with hand-computed moles; new audit that builds a vessel from each enabled reaction's own reactants/conditions and runs the real engine (33/33 execute, ledgers stay finite and non-negative); the runner now frees its un-parented `SimulationHost` (it was reported as 1300 leaked objects at exit; the game itself exited clean and resets did not grow the object count).
- **Validator**: `validate_project.py` now checks reaction/registry consistency (registration, handler/type match, chemical ids, disabled reasons, supported conditions, mole-conversion data).
- Known limit: evaporation, condensation and combustion remain disabled (they need an open-system vapour model and an ignition condition).

## Verified in Godot 4.7.2 (2026-11-24)
- Added `tests/ui_probe.tscn`: boots the real main scene on a virtual display, resizes to 960x540 ... 2560x1440, and checks the top bar and six speed buttons fit, beakers dropped on the stage land where released (also after a far pan), clicks outside the stage cannot pick or drag objects, and a click on a visible object still selects it. 61 checks pass; the same probe fails 19 checks on the pre-fix code.
- Fixed found by that probe: speed labels rendered as `%gx` (GDScript has no `%g`), the Experiment Log window was open at startup, the stage header made the main area wider than a 960x540 window, the Library button text overlapped its icon, the title was truncated, and `KP_Add`/`KP_Subtract` were invalid key names.
- The simulation test suite is now a scene (`res://tests/run_simulation_tests.tscn`): as a `-s` script it could not compile under 4.7 (autoloads missing) and hung. It runs: 215 checks, 13 pre-existing failures remain (content data and session-load issues, unrelated to this change).

## Workspace layering, input gating and desktop UI (2026-11-23) - awaiting Godot verification
- Root cause of invisible/ghost objects: `main.tscn` gave the workspace `z_index = -1000`, then `main.gd` moved it into the clipped stage slot of the UI tree. Equipment was depth-sorted with `z = int(position.y)`, so every object with y < 1000 (and the bench backdrop itself) was drawn *behind* the opaque stage-frame panel, while the controller still hit-tested it. Items only showed while dragged (z 1500) and vanished on drop; element tokens (Controls) stayed clickable while hidden.
- Layering: workspace z values are now explicit (`VIEW_Z_BASE`/`VIEW_Z_SPAN`, specimens, drag, effects), clamped so far-away objects stay valid (Godot rejects |z| > 4096), the scene no longer sets a negative z, and stage overlays (toast, hint, pinned references, welcome overlay) sit above the workspace.
- Coordinates: the stage rect is now kept in screen space everywhere (it was passed as a 0-based local rect, which broke wheel/pan gating, zoom centre, background coverage and the flash overlay). Moving the slot moves the workspace automatically, so the old position compensation was removed.
- Input: only the visible stage responds to the pointer; presses, hover, drops and `object_id_at` reject anything outside it (panels, header, margins, scrolled-off objects).
- Desktop UI: the top bar sheds optional content level by level (app label, text labels, curriculum chip, title, brand) until it fits, so it no longer overflows small windows with the six speed buttons; shortcuts L (Library), Ctrl+S / Ctrl+O (save / open); shorter hint text.
- Validation: `validate_project.py` checks z ordering/ranges and the absence of a negative workspace z.

## Speed control and navigation (2026-11-23) - awaiting Godot verification
- Speed control: added slow-motion presets (0.25x, 0.5x) and 8x; `SimulationClock.set_speed` clamps and rejects invalid values; `[` / `]` / `\` shortcuts; top-bar buttons follow the active speed.
- Navigation: empty-bench drag pan, two-finger pinch/pan, trackpad gestures, keyboard pan/zoom; bindings are data-driven in `data/input/default_bindings.json`.
- Tests: clock/speed scenarios in `tests/run_simulation_tests.gd`; `validate_project.py` now checks input bindings, speed presets, setup equipment ids and `res://` paths; `validate_teacher_demo.py` accepts the sucrose guided activity.
- Not yet verified in the Godot editor or headless runner.

## Reaction Engine V3 foundation (2026-11-16) - awaiting Godot verification
- Added a versioned, explicit reaction registry outside the legacy reaction-definition directory; registry entries validate reaction IDs, handler/type mappings, enable flags and virtual-only scope.
- Added a read-only matcher for approved chemical participants and phase-aware vessel ledgers, including bounded virtual quantity requirements and temperature comparisons.
- Added a structured result envelope with matched/missing participants, status, observations, output ledgers and error/warning fields.
- Connected the registry to ContentDatabase and explicitly ignore the short-lived legacy registry JSON if it appears inside `data/reactions/`.
- Added participant metadata for the current dissolution and neutralisation definitions, plus static schema checks and headless matcher/result scenarios.
- Added explicit threshold units to reactants (`mL` for liquid, `g` for solid/dissolved, `mol` for gas); the matcher and static validator reject phase/unit mismatches.
- Only the existing dissolution and neutralisation handlers are enabled. Boiling and the magnesium visual demo remain disabled for generic matching.
- This is not yet a generic reaction executor: matching is read-only and does not consume reactants, produce products, or prove mass/charge conservation.
- Godot runtime and editor verification are pending.

## Guided virtual experiment v1 (2026-11-16) - awaiting Godot verification
- Added a JSON-defined water-and-sodium-chloride guided activity with ordered accepted-action checks and a final dissolved-mass condition.
- Added a restricted tracker that evaluates only the approved classroom commands (pour, add_solid and mix), the water/sodium-chloride virtual material subset and supported vessel types.
- Added a Library entry point and progress window; the guide observes the existing command history and simulation state rather than issuing commands itself.
- Added a headless regression scenario, static validation for the guided activity data, and a manual editor checklist.
- The first activity is a starter implementation only. Full grade-by-grade guided lesson content, replay, teacher/student restriction controls and generic reaction execution remain open roadmap items.
- Godot 4.3 CI/editor verification is pending.

## Chemistry Engine v2 foundations (2026-11-15) - awaiting Godot verification
- Reworked vessel state to keep an explicit virtual-gas ledger, closed/open-system flag and trapped-air amount; pressure is estimated with a simplified ideal-gas model using the remaining headspace.
- Added a pressure guard at both command validation and the ReactionEngine gas-product entry point. Gas addition to an open vessel automatically seals it; liquid/solid additions and pours are rejected while sealed; a reversible Inspector action returns the model to open and clears retained gas.
- Added session serialization and validation for gas amounts, closed-state consistency, trapped air and calculated pressure. Legacy sessions remain readable through safe defaults.
- Reworked the 118 periodic-table tokens as compact movable sample figures on the infinite workbench: labelled metal cubes, selected powder/crystal forms, magnesium ribbon, liquid-drop and sealed gas-cylinder illustrations. The 118 remain visual-only and non-reactive.
- Added a separate opt-in virtual carbon-dioxide Library item; it is not a real gas-handling feature.
- Added a qualitative, observation-only magnesium visual model with a brief white flash and an illustrative white MgO product. It is not a procedure and does not calculate a real yield.
- Added a Safe Experiment Bank window for all five grade profiles; the magnesium observation is suggested for Prep 2 but is not verified against the exact official textbook.
- Added headless regression coverage for gas auto-sealing, pressure, vent/undo/redo, session round-trip and the magnesium visual-demo state. Godot 4.3 CI/runtime results are pending.

# Changelog

## Ghost-interaction audit (2026-11-26) - NOT verified in Godot (no engine was available)
Builds on `fix/stability-and-tests` (PR #22/#23). Found by reading the code; each item needs the probe or a manual run.
- Views were matched to objects by id only. Ids are reused after Open experiment, Reset and Undo/Redo, so a view kept the geometry, drawing and hit box of the equipment that used to own the id. `LabWorkspace._sync_view_set` now rebuilds a view when its equipment differs, removes dead views from the tree at once, and runs synchronously on `LabSimulation.state_restored`.
- Reference samples (periodic-table tokens) were never cleared by Reset or Open experiment and stayed draggable. They now live in a `ReferenceSamples` node cleared by `InteractionController.on_lab_replaced()`.
- The controller kept selection, drag, hover, armed pour and per-object pour amounts by id across Undo/Redo/Reset/Open. It now reconciles on `state_restored`; amounts are dropped when the lab is replaced.
- Picking: ties between equal z are broken by sibling order (matches painting); views of missing objects never answer a pick; the stage rectangle is read live from the stage slot and every pointer feature (pick, pan, zoom, magnify) uses the same check.
- Session files with circular support chains are refused, and `_z_for` is depth-limited.
- Debug builds: F9 prints a pointer diagnostic (what is under the cursor, view/object audit) to the Output log.
- Tests: `tests/ui_probe.gd` gains an off-stage sweep and a state-replacement scenario; `run_simulation_tests.gd` checks `state_restored` and cycle refusal; `validate_project.py` guards the structure.

## Infinite workbench and Library drag/drop (2026-11-14) - awaiting Godot verification
- Added an infinite, lab-styled work surface with a world-space grid, middle-mouse panning, cursor-anchored wheel zoom, zoom buttons, Center and Home reset.
- Library equipment cards can be dragged onto the stage to spawn additional movable glassware and instruments.
- Water and table-salt cards can be dragged onto a vessel to add classroom quantities directly, or onto open space to create a refillable virtual reagent bottle.
- Added validated, undoable spawn and reagent-add commands; existing Mix, pour, heating, reaction and session systems remain the simulation authority.
- Infinite placement accepts finite coordinates throughout the supported world range; reference-only periodic-table specimens remain non-reactive.
- Added headless scenarios for spawning, far-world placement, direct reagent additions, mixing, and undo/redo. Godot runtime verification is still required.

## Session persistence, experiment log and optional audio (2026-11-14) - awaiting Godot verification
- Added versioned JSON session save/load for the complete serialisable simulation state: simulation time, equipment locations, vessel contents, temperatures, observations and command history.
- Validate session format, version, object/equipment references, quantities, capacities and relationships before replacing the live simulation; invalid files leave the current lab state unchanged.
- Added a top-bar Session menu with Save experiment, Open experiment, Experiment log and a Sound effects toggle.
- Added a chronological Experiment Log for accepted/refused commands and vessel observations.
- Added short procedural, low-volume feedback tones for actions and observations; sound is optional and can be muted.
- Added headless round-trip and invalid-session regression checks; Godot 4.3 runtime/editor testing is still required.
- Periodic-table tokens remain visual-only and are not stored as chemical reagents. Existing reaction models remain limited to their documented data.

## Teacher presentation flow and classroom previews (2026-11-13) - awaiting Godot verification
- Added a polished welcome screen with separate Classroom Demo and Teacher Mode entry actions.
- Added grade-specific teacher preview cards for Prep 1, Prep 2, Prep 3, Senior 1 and Senior 2; each preview is explicitly labelled as suggested rather than verified against exact official unit order.
- Connected Teacher Mode to the selected grade, guide window, learning goals, virtual lesson flow and teacher discussion prompt.
- Added collapsible Inspector sections for properties, contents, observations and safety without changing simulation state or chemistry rules.
- Updated README to use the water + table-salt classroom scenario and point to the teacher presentation.
- Added a static teacher-demo validator and GitHub Actions static validation workflow.
- Added docs/TEACHER_PRESENTATION.md; final in-app screenshots still need to be captured after running the project in Godot.
- Godot runtime and visual checks have not been performed in this environment.


## Periodic table reference and curriculum selector (2026-11-12) - awaiting in-engine verification
- Exposed all 118 already-loaded elements in a read-only periodic-table reference grid.
- Element cards show only basic reference facts (atomic number, category, position, block and electron configuration); they do not create reagents or enable reactions.
- Added a data-driven Egyptian 2026-2027 grade selector for Prep 1, Prep 2, Prep 3, Senior 1 and Senior 2.
- Senior 1 is labelled Integrated Science based on the Ministry statement dated 2026-09-01.
- Senior 2 remains pathway-dependent until the applicable General Secondary or Egyptian Baccalaureate pathway is confirmed.
- Unit-level curriculum mapping remains explicitly pending review of each matching official textbook.
- Added a standalone validator for the five profiles and the 118-element reference records.
- Not run in Godot yet.

## Drag & drop visual polish (2026-11-10) - awaiting in-engine verification
- Dragged equipment now eases upward, scales slightly and leans subtly with horizontal pointer movement.
- Added a detached, soft contact shadow so the object visibly lifts from the bench or shelf.
- Drop surfaces show a restrained active-zone treatment; the hovered surface or equipment target previews green when its command validates and red when it is refused.
- Equipment inserted into a dragged vessel inherits the vessel's lift so it stays visually attached.
- Preview feedback calls command validation only; it does not execute commands or change simulation state.
- Not run in Godot yet; verify the visual states and existing drag/drop interactions in-engine.

## UI redesign, part 1 (2026-11-10) - unreleased
- Layout: three docked areas - Library (left), laboratory stage (centre), Inspector (right) - under a grouped top bar
  (library toggle, brand and experiment title, lab-time chip, undo/redo group, reset, pause + 1x/2x/4x group). All built with
  containers; panel widths follow the window width, the Library starts hidden on narrow windows and has a toggle.
- Stage: the laboratory is scaled and centred into the space between the panels (`LabWorkspace.fit_to_rect`); the 1920x1080 cabinet
  area is gone. Canvas is now 1240x900, a compact reagent rack, a glassware shelf and a deeper bench; the backdrop extends past the
  canvas so any window shape is filled. Stretch aspect is `expand`; `Main` raises the content scale so text never drops below 0.75.
- Library: playable reagents (the 5 loaded chemicals only, grouped by category, formula, state, stock) and equipment (grouped,
  with capacity, availability). Clicking a card selects the matching object. Reference elements/compounds are not listed.
- Inspector: header, empty state with tips, cards for actions, properties, contents, observations and safety, scrolling content.
- Design system: dark slate palette with teal/cyan accents and amber heat; `LabTheme` type variations (SidePanel, CardPanel,
  GroupPill, ToolButton, AccentButton, Title/Heading/Caption labels). Paper labels on bottles now fit their text (shrink, then wrap).
- Fixes: pointer position and hit-testing use laboratory-local coordinates (needed because the stage is scaled); the panel
  blocking test uses the screen position.
- Not run in the Godot engine.

## Polish and database pass (2026-11-08/09) - unreleased
- UI: shared theme (button hover/pressed/disabled/focus states, inputs, scrollbars, tooltips), SVG toolbar icons, pause/resume
  state, Inspector fade-in, minimum window size.
- Graphics: shaded glass with rims and highlights, liquid gradients and meniscus, convection and steam when hot, crystal speckles,
  bottle caps and label bands, rounded hot plate with knob and glow, shaded shelves/bench/cabinet, curved pour stream with ripples.
- Data: removed placeholder wording (safety text written per chemical, notes reworded); provenance statuses kept.
- Reference database: 118 elements and 38 compounds (see docs/CHEMICAL_DATABASE.md), `ElementDefinition`, `CompoundDefinition`,
  loaders in `ContentDatabase`, validator and headless-test checks, build scripts in `tools/`.
- Still not run in the Godot engine.

## Milestone 1 (2D prototype) - unreleased
- New 2D project (replaces the 3D first-person Milestone 1; the old ZIP is untouched).
- Simulation core: lab state, vessel ledger (liquids, solids, dissolved), fixed-step clock, heat system,
  command stack with snapshot undo/redo, seven commands (pick up, place, pour, add solid, mix, heat, insert via place).
- Chemistry: data-driven reaction engine (dissolution, strong acid/base neutralisation, boiling clamp),
  derived pH and solution colour, observations with explanations.
- Content: 5 chemicals, 7 equipment items, 4 reactions, shelf/bench layout, first-demo setup.
- Interaction: pointer controller (select, drag, drop, armed pour), reasons for every refusal.
- UI: `_draw()` equipment views, pour animation, Inspector panel, top bar, toasts.
- Tests: static validator (adapted), headless scenario test (`tests/run_simulation_tests.gd`).
- Not run in the Godot engine yet (no binary was available while building).

## Unreleased — titration, electrochemistry, gap-filling
- Indicators (phenolphthalein, methyl orange, bromothymol blue; ranges from LibreTexts) colour the liquid by pH and announce colour changes and the end-point; 50 mL burette (0.5 mL default delivery). `tests/run_titration_tests.gd` (31).
- Electrolysis cell with power switch and Faraday's-law amounts: water (acid/NaOH/Na₂SO₄) and copper sulfate with graphite. `tests/run_electrolysis_tests.gd` (33).
- **Bug fixed (D-034):** neutralisation and other reactions that consume dilute solutions deleted their solvent water (100 mL became 0.09 mL), distorting pH and the vessel view.
- Citric acid + baking soda, tin + warm HCl, KCl dissolution; molar masses for citric acid, glucose, KCl.
- Fixed the seven long-standing failures in the registry/executor tests (stale expectations) and gave generic dissolution a fallback visual effect.
