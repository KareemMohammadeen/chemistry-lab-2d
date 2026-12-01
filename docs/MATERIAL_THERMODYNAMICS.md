# Material Thermodynamics (Phase 1)

How the simulator models heating, cooling, melting, freezing, boiling, evaporation, condensation and the fusing of
solids. Code: `scripts/chemistry/thermal_profile.gd`, `melt_equilibrium.gd`, `binary_melt_system.gd`,
`scripts/simulation/phase_change_system.gd`, called from `HeatSystem`.

> **Verification status.** Run in Godot 4.7.2 (2026-11-28, headless): `tests/run_phase_change_tests.tscn` 114/114 and
> `tests/run_simulation_tests.tscn` 301/0. Running the tests exposed a real solver bug (see CHANGELOG), now fixed.
> The UI and visuals of the new features have not been looked at by a person. See "Verification" at the end.

## Heating that changes the material (thermal decomposition)
Some solids do not melt when heated; they turn into other substances. These are `thermal_decomposition` reactions in `data/reactions`:

| Reaction | Onset in the model | Enthalpy (per reaction as written) | Sources |
|----------|--------------------|-------------------------------------|---------|
| CaCO3 -> CaO + CO2 (limestone) | 825 C | +178 kJ (endothermic) | Wikipedia Calcium carbonate (enthalpy of calcination); cross-checked with dHf of CaO and CO2 (OpenStax App. G) |
| 2 NaHCO3 -> Na2CO3 + H2O + CO2 | 100 C | +135.57 kJ (derived by Hess) | Wikipedia infoboxes (NaHCO3, Na2CO3); OpenStax for the gases; Frostburg FAQ for the temperatures |
| CuSO4.5H2O -> CuSO4 + 5 H2O(g) (blue to white) | 200 C | +298.2 kJ (derived: +78.2 from heats of solution, plus 5 x 44.01 to vaporise water) | Univ. of Sydney CHEM1612 2007 data sheet; OpenStax; Wikipedia/Science Madness for temperatures and colours |

Rules and limits:
- Gases leave an open vessel (`vents_when_open`), so the solid loses mass; a closed vessel keeps them and its pressure rises (and a reaction that would exceed the model's pressure limit is refused).
- The real threshold for limestone depends on the CO2 pressure around the sample (outgassing starts near 550 C in air, is rapid at 898 C at 101 kPa); 825 C is the commonly quoted teaching value.
- Copper sulfate loses water in steps (about 63, 109 and 200 C); the intermediate hydrates are not modelled, so the model goes straight to the white anhydrous salt at 200 C.
- The heat capacity of these solids is not in the data, so the sample's own heat capacity is not counted (only the dish's); the temperature dip while a sample decomposes is therefore larger than real.
- A source disagreement was found and recorded: OpenStax lists dHf(CaCO3) = -1220.0 kJ/mol while Wikipedia gives -1207; the latter agrees with the stated calcination enthalpy and was used.
- Not modelled: softening of amorphous solids (glass, wax, polymers), sublimation, caramelisation of sugar, and decomposition of the anhydrous salts at higher temperature.

## 1. Data: one thermal profile per material family
A chemical gets a `thermal` block (see `docs/CHEMICAL_DATABASE.md`). Materials that are phases of one substance
(water / ice / water_vapor) share one *family*: the root entry lists `phases`, members say `"family": "<root>"`.
Every numeric field carries `value`, `unit`, `status`, `source`. Nothing is guessed: a missing value stays absent
and the model refuses the behaviour that needs it (for example no boiling without a heat of vaporisation).

| Field | Use |
|-------|-----|
| melting / boiling point | phase-change temperatures (1 atm) |
| enthalpy_fusion_j_per_g, enthalpy_vaporization_j_per_g | latent heats |
| specific_heat_solid / liquid / gas | heat capacity per phase |
| density_solid / liquid | volume bookkeeping |
| antoine (water) | vapour pressure in a sealed vessel |

## 2. Energy model (enthalpy method)
For a vessel the conserved quantity is H = C·T + Σ m_k·f_k, where C is the heat capacity of the contents and
f_k the latent-heat state of material k. Heat input changes H; the temperature is recovered by inverting the monotone
function T → H, which has plateaus (latent heat absorbed at constant T) and jumps. Consequences:
- a melting solid holds its melting point until all of it is liquid, then warms; freezing mirrors this;
- no energy is created or lost by a phase change (tested on 4,000 random states in the Python model);
- several materials melt in order of their melting points, each with its own plateau.
C is held constant within one step (see limitations).

## 3. Pure substances and mixtures
Pure substances melt and freeze at one temperature. Two different solids put in one vessel stay a **physical
mixture** and each melts on its own. They become a single material only if the pair is listed in
`data/materials/binary_systems.json` **and** both were liquid together; this is recorded in `vessel.fused_systems`
and shown by the inspector ("one fused solid material"). Unlisted pairs never fuse.

### Tin–bismuth (the only binary system so far)
Simple eutectic. Eutectic 138.8 °C at 56.97 mass % Bi (NIST calculated Bi–Sn diagram). The liquid appears at the
eutectic temperature, then the liquid fraction follows the lever rule up to the liquidus. Fusion heats mix ideally;
terminal solid solubility (21 % Bi in Sn) and heat of mixing are neglected. **The liquidus is a straight line
between the sourced endpoints; real liquidus curves are curved**, so temperatures between 138.8 °C and the melting
points are approximate. Only the eutectic temperature and the pure melting points are sourced data.

## 4. Boiling, evaporation, condensation
- **Open vessel:** heat beyond the boiling point vaporises liquid (latent heat removed from the vessel); vapour vents.
  Slow evaporation below the boiling point uses a mass-transfer constant
  (`evaporation_mass_transfer_g_per_s_per_kpa`, status `placeholder`) and only occurs while the liquid is warmer
  than ambient, so it cools the liquid.
- **Closed vessel:** vapour–liquid equilibrium is solved by bisection with latent-heat coupling; vapour pressure from
  Antoine (water, NIST/Stull) or Clausius–Clapeyron from boiling point and heat of vaporisation; pressure is capped by
  `max_virtual_pressure_kpa`. Cooling condenses vapour back to liquid.
- Solutions (liquids with dissolved solute) are not frozen or boiled by this system: freezing-point depression
  and boiling-point elevation are not modelled, and the older aqueous boil clamp still applies to them.

## 5. Equipment
Both plates are added from the Library (`library_spawnable`) and stay fixed to the bench. Hot plate otherwise unchanged. The **cold plate** (`cold_plate_basic`) reuses the heater mechanism with
`min_surface_temperature_c` as its setpoint lower bound. Library allowlists were widened to include ice, tin,
bismuth, carbon dioxide and the cold plate; these are one-line constants in `ChemicalDefinition.is_library_reagent()` (one data rule; see CHEMICAL_DATABASE.md).

Visual feedback: `PhaseStatus` classifies a vessel as molten, melting/freezing, frozen or cold; the view shows a text chip
(not colour alone), a glowing pool for molten metal, chunks for solid metal, floating ice cubes and frost. Very small
amounts are drawn at least 7 % of the vessel height (display only). A pre-existing rule that clamped any vessel to 100 degC
(`boil_water` matched vessels without water) was fixed; without that fix nothing could be melted on the hot plate.

## 6. Undo/redo and save/load
`fused_systems` is part of `VesselState.to_dictionary`/`from_dictionary`, so snapshot undo/redo and sessions carry it.
Sessions without it load with an empty dictionary. `SessionStore` accepts molten/frozen phases per profile and derives
the gas-amount limit from the pressure limit.

## 7. Data sources (fetched 2026-11-28)
Wikipedia "Properties of water"; element infoboxes (values citing the CRC Handbook) for Sn, Bi, Zn, Mg; NIST Chemistry
WebBook for ethanol, glycerol and water Antoine constants; Wikipedia data pages for ethanol, glycerol, sodium chloride;
NIST metallurgy Bi–Sn diagram and PMC5578286. Status tags: `reference` (quoted), `derived` (e.g. kJ/mol ÷ molar mass).
Wikipedia is a secondary source; each value should be re-checked against the primary handbook when available.

## 8. Not found / omitted
GHS classifications; liquid heat capacity of metals (falls back to the solid value and is flagged); glycerol heat of
vaporisation at the boiling point; NaCl liquid heat capacity and a consistent boiling point; Sn–Bi liquidus at
intermediate compositions.

## 9. Known limitations
- No freezing-point depression, boiling-point elevation, solid solutions, sublimation or supercooling.
- Only the eutectic kind of binary system is implemented; `kind` is reserved for others.
- Linear Sn–Bi liquidus (see above). Evaporation rate constant is a placeholder.
- Constant heat capacity per step; error shrinks with the step size.
- Vapour from open vessels disappears; dissolved solutes do not crystallise when water boils away.
- Only 10 materials (water, ice, water vapour, ethanol, glycerol, NaCl, Zn, Mg, Sn, Bi) have thermal profiles; the rest keep the legacy behaviour.
- Most metals' melting points exceed the hot plate's 300 °C maximum.
- Cold plate visuals and the new `phase_change` observation kind in the UI are untested.

## 10. Verification
| Level | What |
|-------|------|
| Run in Godot 4.7.2 (headless) | `run_phase_change_tests.tscn`: 114 checks, 0 failures. `run_simulation_tests.tscn`: 301 checks, 0 failures. All new scripts compile and load. |
| Run in Godot 4.7.2 (xvfb + lavapipe) | `ui_probe.tscn`: 77 pass, 1 fail ("the restored beaker is picked where it stands"). The same single failure occurs on the commit before Phase 1 (808675f), so it is pre-existing and not caused by this work; not yet investigated. |
| Run outside Godot | `python3 tests/test_phase_model.py` (21 checks), `tests/validate_project.py` (with thermal checks) |
| Not verified | Appearance of the cold plate, the tin/bismuth/ice library cards and the new observation messages; real mouse/touch play; behaviour in a CI run on Godot 4.3 (CI is not authoritative). Manual play-through: heat ice, tin + bismuth on the hot plate, cold plate with water, save/load and undo during a melt. |
