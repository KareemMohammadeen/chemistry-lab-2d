# Final review (2026-12-05) — branch `feature/observable-reactions`

Method: two independent read-only reviews (code audit of the branch diff; scientific audit of reaction, chemical and generated data), each finding re-checked by the author, then a full regression run in Godot 4.7.2.

## Fixed in this review (all verified by running tests)
| # | Finding | Fix |
|---|---------|-----|
| 1 | Electrolysis of water created gas without using water | `solvent_water_consumed_mol` on electrolysis reactions; the engine removes that solvent pro rata. Test: water used matches 2 × 18.015 mL per mole of reaction within 5 %. |
| 2 | `get_enabled_reaction_ids_by_type` walked the whole registry for every powered cell every step | per-type cache in `ReactionRegistryV3` |
| 3 | Indicator log lines repeated after undo / load | band stored in `fired_observations` (saved) instead of a transient field |
| 6 | Copper plating rectangle hung below the glass | height fixed |
| 7 | `compute_ph` ran once per indicator per frame | once per call |
| 8 | Indicator drawn "acid-coloured" when pH undefined (no water) | no colour claimed, consistent with the log |
| 9 | Indicator tint depended on absolute mL | now depends on the indicator's fraction of the liquid |
| 13 | Electrolysis supply box outside the hit area | hit bounds extended for the cell |
| S1 | NH₃ + 0.1 M HCl(aq) claimed white smoke / solid | now NH₄Cl(aq), no smoke; gas + gas smoke is **not modelled** (no HCl gas chemical) |
| S2–S4 | 0.1 M Ca(OH)₂ and silver acetate solutions cannot exist (solubility ≈ 0.02 and ≈ 0.06 mol/L); "no reaction" claims for Ca²⁺ + OH⁻ and Ag⁺ + acetate were wrong | solutions removed; both pairs are now generated as precipitates |
| S5 | Hydrate-crystal equations printed without the 5 H₂O | equation text balanced (data already carried the water) |
| S6 | 0.0 kJ enthalpies with no status read as "athermal" | marked `unknown` with a note |
| S7 | Electrolysis ΔH undocumented | note explains why no temperature change is applied (electrical energy, Joule heating) |
| S14 | NaHCO₃ had a melting point of 50 °C (it decomposes) | removed |
| — | Reactions consuming dilute solutions deleted their solvent water (100 mL → 0.09 mL) | D-034 (found during the titration check; before this review) |

## Reviewed and left as known limits (not fixed)
- **Performance (inferred, not measured):** per-frame allocations in `EquipmentView._draw_active_effects` (hex parse, StyleBox, string replaces); `observable_notes()` rebuilt each executing step; `_candidate_reaction_ids` rebuilt each step; Library search rebuilds all cards per keystroke (no debounce/cap). Idle step cost was measured earlier at 0.1 ms; these only matter with many busy vessels.
- **Design debt:** two parallel equipment id lists (`CLASSROOM_EQUIPMENT_IDS`, `ALLOWED_EQUIPMENT`) must be edited together; the view holds a precipitate colour-name table and the id `"copper"` for plating (chemistry knowledge in the UI).
- **Effects while paused:** active effects freeze at full strength and bubbles keep animating (unconfirmed).
- **Science, doubtful but kept:** ammonium + hydroxide needs ≥ 40 °C (sources say "warm"; a cold test may smell faintly); Mg ignition threshold 650 °C is a teaching value (ribbon ignites ≈ 470–630 °C in a flame); Zn/Mg in 0.1 M acetic acid and Al in dilute acid have no rate/oxide-layer delay; Fe₂O₃ + dilute acid at 50 °C is optimistic; Ca/Ba sulfate neutralisation heats ignore precipitation enthalpy; Fe(OH)₂ oxidising in air and Ag⁺/Fe²⁺ redox are not modelled; ~30 chemicals still lack a molar mass.
- **Not implemented from the plan:** complex ions other than the Cu²⁺/NH₃ one, titre readout (burette stand and tongs are now added, see D-037), concentrated-brine electrolysis, official-textbook curriculum alignment, and the 14 library materials with no reaction (organics, bismuth, tin–water, etc., left unclassified because no source was found).

## Added after the review
- Al(OH)₃ and Zn(OH)₂ redissolving in excess NaOH (gate: pH ≥ 12, a teaching approximation of "excess hydroxide"; source: creative-chemistry cation tests). Test: precipitate with a little NaOH, complex with excess.

- NH₃(g) + HCl(g) → NH₄Cl(s) white smoke: new `hydrogen_chloride_gas` chemical and a `synthesis` reaction type (generic pipeline). ΔH unknown (no sourced value). HCl melting/boiling points are standard reference values not re-fetched this session.

- Halogen displacement: chlorine water + KBr (yellow), chlorine water + KI and bromine water + KI (orange-brown), with explicit no-reaction statements for the reverse and same-halide pairs (source: RSC halogen displacement worksheet, fetched 2026-12-06). Halogen-water concentrations (0.05 and 0.02 mol/L) are teaching placeholders, not sourced values; ΔH is not modelled. I₃⁻ formation in excess iodide is not modelled.

- Copper(II) + ammonia: pale blue Cu(OH)₂ with a little ammonia, dark blue [Cu(NH₃)₄]²⁺ in excess (source: RSC, stored copy), plus ammonia + HCl and H₂SO₄ neutralisation so the pH model does not ignore the weak base. Limits: ammonia solution is 0.1 mol/L (placeholder; classroom stock is 1–2 mol/L); the gate pH ≥ 10.5 is a teaching approximation of "excess ammonia"; precipitation is made faster than complexation (placeholder timescales) so a little ammonia makes the precipitate first; the two water molecules in the precipitation equation are not tracked (about 0.07 mL per 2 mmol); the "little ammonia" test allows <5 % complex; Kb(NH₃) 1.8×10⁻⁵ is a recalled value, not re-fetched.

- Lead(II) hydroxide: `lead_ii` + hydroxide moved out of the generator's unmodelled pairs (white precipitate, six generated precipitations) and Pb(OH)₂ redissolves in excess NaOH (pH ≥ 12 gate, same teaching approximation as Al/Zn). Sources: chemguide lead page and LibreTexts lead-ion page, fetched 2026-12-09. Pb(OH)₂ real-world hydrolysis/basic-salt behaviour and its thermodynamics are not modelled (ΔH from the generator is unknown for it).

- Iodine test for starch: new `iodine_solution` reagent and `starch_iodine_complex`; starch gets a per-glucose-unit molar mass (162.141 g/mol). Colour (orange-brown to blue-black) is sourced (LibreTexts, stored copy); the 1:1 iodine-to-glucose-unit stoichiometry and the 0.01 mol/L reagent strength are PLACEHOLDERS (no ratio found). Only pure starch is covered; cornstarch, flour and oatmeal are mixtures with no sourced starch fraction and still have no reaction.

- Burette: scale numbered 0 at the top (numbers drawn beside the glass, because the tube is too narrow) and a "Burette reading" inspector row (capacity minus the liquid inside), so students compute titre = final - initial. No stand or clamp is drawn.
- Brine electrolysis (chlor-alkali) is deliberately NOT built: the ledger cannot hold a product solution at an arbitrary concentration, and modelling NaOH as 0.1 mol/L liquid would create tens of mL of water per mmol. It needs a concentration-aware solution model first.

## Second independent review (fresh-eyes agent, commits after 080b460)
Fixed: vacuous warm-vs-cold cache test (now a new engine and an explicit revision-bump invalidation test); no-reaction data reload now bumps `content_revision`; 10 % test tolerances tightened to 1 %; halogen test now covers excess of either reagent; iodine reagent set to 0.001 mol/L (I₂ solubility ~0.0013 mol/L, recalled); halogen products now feed later tests (`synthesis_starch_displaced_iodine_test`, `halogen_displacement_displaced_bromine_potassium_iodide`); recalled densities and HCl melting/boiling points relabelled `unverified_reference`; burette 0 mark now drawn; duplicated `scale_from_top` reads use the helper; misplaced doc comments fixed.
Known and left (documented, not fixed): NH₄⁺ acidity is not modelled, so an ammonia/HCl titration ends at pH 7 (real NH₄Cl ≈ 5); NH₃(g) + HCl(g) has ΔH unknown (about −176 kJ/mol from recalled standard values, not applied, so the vessel does not warm); starch reagent consumption is mass-based 1:1 (placeholder), so iodine is shown used up; halogen colours differ slightly between the chemicals and the colour-change notes (sources say chlorine water is colourless); `_presence_key` is built twice per step (O(n²) in the number of chemicals present, small n); dissolved-product densities 2.0 are `unknown` placeholders; the two legacy registry file was unused and has been removed (v3 is the only registry).

## Galvanic cell (D-036) and its independent review
Built as two real vessels, a salt bridge and a meter (see D-036). Two independent reviewers (physics/data, UI/interaction) found: a hand-edited session with looping or misplaced `links` overflowing the stack in the view transform and displacing a beaker (fixed: strict pruning, guarded anchors); a wired bridge's legs stealing clicks and drops from the beaker under them (fixed: plain objects win a pick); an armed Connect surviving a selection change (fixed); the bridge behaving like a plain vessel (demo action, thermometer insertion; fixed); two meters on one pair draining the cell twice (fixed: one meter and one bridge per pair, one discharge per circuit per step); a KCl bridge accepted with a silver cathode, foreign oxidising ions ignored, a solvent-free bridge conducting, an infinite temperature giving an infinite voltage, thin data validation, and several vacuous or weak tests (all fixed, tests now 107 checks). Known and left as is: hover and selection highlights of a wired bridge or meter use the large enclosing rectangle (cosmetic); E0 values have mixed decimal places as published; a hydrate's crystal water is not added to the volume; the load is a fixed 10 ohm placeholder with no internal resistance.

## Performance work (measured in headless Godot 4.7.2, editor binary, so absolute numbers are pessimistic)
- Per-step engine cost for one vessel, before -> after presence-keyed caching of the reaction-candidate list and the no-reaction pair list: empty 33 -> 25 µs; water + two salts 337 -> 39 µs; six solutions 2234 -> 868 µs.
- `ReactionDefinition.observable_notes()` is now built once per reaction instead of on every step a reaction progresses (not separately measured).
- Still open: about 0.8 ms per step for a vessel with six solutions is spent executing ~20 candidate reactions (not reduced). Profiled per reaction: 40-100 µs each; several are no-ops because a dissolution reaction counts as a candidate when its product is already dissolved even though the solid is gone (the presence check is pool-agnostic). Making the check phase-aware would save roughly a third but must also put the pool into the cache key and could change molten-metal reactants (liquid phase, solid chemical), so it was not attempted without a way to test it against every reaction; Library search still rebuilds every card per keystroke (not measured, not changed: debouncing touches focus and input behaviour and needs manual testing); `_draw_active_effects` allocations only occur while an effect is fading (not measured).

## Verified by running (Godot 4.7.2, headless / xvfb + lavapipe)
simulation 1695/0, observable 1471/0, generated 82/0, galvanic 107/0, titration 38/0, electrolysis 34/0, decomposition 49/0, phase change 162/0, burner 16/0, element catalog 485/0, no-reaction 1,051,973/0, registry 17/0, executor 54/0, `ui_probe` and `gameplay_probe` 0 failures; Python validators pass (including atom balance of every generated reaction).

## Needs manual testing
Real mouse and touch drag from the Library (including search and the new burette/cell cards), different window sizes, undo/redo and save/load mid-electrolysis and mid-titration, the look of bubbles/plating/indicator colours at real speeds, performance on a phone, and a teacher's read-through of the wording.

## Second final review (2026-12-14 to 2026-12-16)

Three independent reviewers (code and architecture, scientific data, UI and input) worked from the repository with no conclusions supplied. The UI reviewer read the code only and did not run the project.

**Fixed after the review (each re-run headless, all suites green):**
- Sodium acetate solubility curve was wrong (170 to 500 g/100 mL; sourced 119 to 162.9). Ammonium chloride solubility used the 0 °C figure for 20 °C; replaced with the sourced 0, 25 and 100 °C points. Sugar and sucrose now agree.
- An armed Pour survived a change of selection and poured from the wrong object; any armed action is now cancelled when the selection changes.
- A lifted burette (or flask) still blocked its stand or plate; held objects no longer occupy a support.
- Saved sessions with an object on equipment that cannot carry it (a burette on a hot plate) are refused on load.
- Inspector text for the stand and tongs; Library icons for the stand, tongs, meter, salt bridge and burner (screenshot checked).

**Known and accepted (documented, not fixed):**
- Tongs rule applies to picking a vessel up, not to Pour; any tongs on the bench enable it (D-037).
- Dragging a wired bridge or meter unwires it (undo restores); no notice is shown and the drawing stays at the beakers until the drop.
- Active-effect animations keep playing while the clock is paused.
- `galvanic_status` and the reaction presence key are recomputed more than once per step; not profiled, no measured problem.
- About 30 pre-existing unused helper functions and constants (listed by the reviewer) were not removed in this branch.
- Eight curated enthalpies are bare numbers with a Hess or source note rather than a structured status; the CaCO3 + HCl value (-13) has a recorded source conflict.
- Calcium carbonate "melting point" 825 °C is an aragonite figure; the compound decomposes near 840 °C.
- Ammonia neutralisation enthalpies remain `unknown` (stored 0 means not modelled).
- Not verified by any reviewer: touch pinch starting on an object, large fixed objects blocking pan, a flask dropped beside the stand with the pointer over a stand part.

**Follow-ups from the automated pull-request review (fixed, each with a test in `tests/run_handling_tests.gd`):** the electrolysis power message no longer claims a current for a liquid the engine cannot electrolyse (`ReactionEngineFinal.can_electrolyse`); the generic-reaction capacity check now counts the solvent water a consumed solution returns (a full beaker of 0.1 M HCl + NaOH used to end 0.07 mL over capacity and produced a session that failed to load); Library search matches plain-text formulas such as `CuSO4` against subscripted display formulas.

## Gap-filling pass (2026-12-18)
**Verified by running:** input_probe 0 failures (all scenarios above); ui_probe 0 failures at the desktop sizes 960x540 to 2560x1440 (phone sizes cannot be emulated: the window clamps at 960 px, an attempt was removed as vacuous); gameplay, galvanic and handling probes 0 failures; perf_probe numbers in TESTING.md.
**Probe artefacts, not app bugs (found while debugging):** a bridge that "stayed unwired after undo" was a stale object reference in the probe (undo rebuilds objects); a flask "that would not drag" was an injected event position scaled by the window stretch landing on the Inspector panel.
**Fixed:** a drop with the pointer over an appliance that cannot take the object now places it on the bench (`_is_passive_appliance`).
**Not verifiable here:** physical mouse/touchscreen, a real phone (frame rate, touch-target size, portrait layout; the layout is the desktop three-column design scaled by the stretch, so phones will show a small stage), official textbook alignment (PDFs not supplied; mapping stays pending).
**Third independent review (data + UI/input), fixed:** magnesium sulfite moved to unmodelled (solubility equals the mixed 0.1 mol/L ion concentration), sulfite explanations say "sparingly soluble", comment on `is_soluble` that it is valid only after `stable()`; drop preview used to highlight an appliance the drop ignored (now one decision); five vacuous or weak probe checks were made real (meter hit, zoom-out, bridge outcome, flask support/position/preview, undo restoring the reacting solid). **Accepted:** a bottle dropped over a plate/burner that cannot carry it lands on the bench unheated with no toast; Na2S/Na2SO3 solutions are really hydrolysed/air-oxidised (not modelled); Ag2SO3 darkens and dissolves in excess sulfite (not modelled); `input_probe` pokes private controller members and is xvfb-specific; `perf_probe` does not assert that reactions are still running.


## Complexation review (2026-12-19)
`data/generated/complexation_table.json` (OpenStax Appendix K formation constants and Appendix J Ksp, with the Zn(OH)4 2- source conflict 2e15 vs 2.0e20 recorded) and `python3 tools/complexation_feasibility.py` compute, from sourced numbers only, how much precipitate dissolves in ammonia. Result at the Library's 0.1 mol/L ammonia: AgCl 5.2 %, AgBr 0.3 %, AgI 0.0 %, Cu(OH)2 0.2 % of a 0.1 M precipitate. At 6 mol/L ammonia AgCl dissolves fully and Cu(OH)2 about half, in agreement with school practice (AgCl dissolves in dilute-to-concentrated ammonia, AgBr only in concentrated, AgI not). No new complexation reaction was added, because none passes the 99 % gate at 0.1 mol/L and the engine has no equilibrium solver (the optional `equilibrium` factor only slows progress). Finding: the existing curated `complex_copper_hydroxide_excess_ammonia` (pH >= 10.5 gate) is a teaching approximation of concentrated ammonia and overstates dissolution at 0.1 mol/L; it stays labelled as an approximation. Not added for lack of sourced data: Zn(NH3)4 2+, Al(OH)4-, Pb(OH)3- constants, Zn(OH)2 Ksp, thiocyanate chemical (Fe3+ + SCN-, Kf 890 is available but KSCN has no sourced density/solubility yet). Next step if wanted: add a 6 mol/L ammonia reagent and an equilibrium-limited dissolution handler.
