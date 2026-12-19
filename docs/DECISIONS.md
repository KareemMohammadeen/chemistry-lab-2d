# Decision Log

Format: ID - decision - reason - alternatives considered.

**D-001 (2026-11-07) snake_case file names, `docs/` folder.** Owner's final convention; overrides PascalCase and `documentation/` examples.

**D-002 Audio under `assets/audio/`.** The owner's latest layout nests audio with assets; keeps imported media together. Alternative: top-level `audio/` (earlier brief) - rejected for consistency with the latest layout.

**D-003 Interaction types are data, identified by `StringName` ids.** New interaction types need no code or enum change (extensibility rule). Alternative: a GDScript enum - rejected because every new type would modify shared code.

**D-004 Interaction is component-based (`Interactable` as a child node).** Composition over inheritance; any physics body can become interactable. Alternative: base class `InteractableBody` - rejected (forces inheritance on all equipment).

**D-005 `InteractionManager` is per actor, not an autoload.** Keeps it replaceable and supports multiple actors later (e.g. observer modes). Autoloads are reserved for truly global services.

**D-006 Controls are data (JSON -> `InputMap` at startup).** Satisfies "no hardcoded controls", enables rebinding and new devices without editing project.godot. Alternative: static InputMap entries in project.godot - rejected as harder to extend and edit programmatically.

**D-007 JSON for early data files.** Simple, diff-friendly, trivial to validate. Chemicals may move to Godot Resources in Milestone 4/8 if editor tooling is wanted; `JsonDataLoader` keeps loading in one place.

**D-008 Deferred systems.** Save, inventory, tools, experiments, tutorials and the educational database are not scaffolded in Milestone 1: empty stubs would violate the no-placeholder rule. They arrive with the milestones that need them (see TODO.md).

**D-009 No `class_name` on autoloads.** Godot reports an error when a global class hides an autoload singleton.

**D-010 Static validator instead of an in-repo Godot dependency.** No engine was available in the build environment; `tests/validate_project.py` catches broken references, scene-tree and NodePath errors, indentation and naming problems. It does not replace running the project.

**D-011 `supported_interactions` typed as `Array[StringName]`.** Zero parse risk and fully data-compatible; trade-off is no inspector dropdown. Revisit in TODO.

**D-012 (2026-11-07) Chemistry data foundation precedes liquid simulation.** Viscosity, density and phase points are needed from Milestone 4 onward, so the substance schema, `ChemicalDatabase` loader and periodic table are built as the first step of Milestone 4 (not earlier: Milestone 3 equipment must not depend on substances; it exposes a generic container interface). Alternative: a separate milestone - rejected to keep the agreed 12-milestone order.

**D-013 Data provenance and uncertainty.** Every element/compound value records its source and whether it is measured, predicted or unknown (many superheavy-element properties are only predicted). Missing values are `null`, never guessed. Scientific accuracy has priority, and the 118-element table will be built from a vetted reference rather than written from memory.

**D-014 Single phase-resolution function.** Substance + temperature + pressure -> state of matter lives in one place (heat/state logic), used by heating, cooling, liquids and the reaction engine. Initial fidelity: pure substances at fixed pressure; solutions (freezing-point depression, boiling-point elevation), supercooling and pressure effects are documented extensions.

**D-015 Equipment is data-defined where possible.** Glassware shares one container component; capacity, graduations, openings and material come from data. Equipment-specific behavior (burette tap, centrifuge spin, condenser flow) is a separate small component, never a copy of container logic. Milestone 3 is delivered in sub-phases (see MILESTONES.md).

**D-016 Education levels are tags, not code paths.** `education_levels` on substances, equipment and experiments; UI shows simple or advanced readouts via a setting. The simulation never forks per level.

**D-017 (2026-11-07, PROPOSED) Direction change to a 2D teacher-controlled demonstration simulator.** Owner statement supersedes the earlier 3D/first-person presentation. Full analysis and proposed changes (presentation-agnostic core, pointer interaction, interaction context, drop zones, command layer, simulation clock, state-driven animation) in `docs/DIRECTION_REVIEW.md`. Not accepted until the owner answers its open questions; nothing was implemented or deleted.

**D-014 (2026-11-08) Strictly 2D.** Accepted (supersedes the 3D scenes of the first prototype, see DIRECTION_REVIEW.md as D-017). A fixed front view with pointer interaction; 3D, first-person and VR are out of scope.

**D-015 Simulation core is presentation-independent.** `RefCounted` classes, no nodes; one `SimulationHost` node drives it. Makes headless tests, replay and reports possible and keeps views replaceable.

**D-016 Undo by full-state snapshots.** Chemistry is not reversible by inverse operations (dissolution progress, heat released). The state is small, so snapshots are cheap and exactly correct. Alternative: inverse commands, rejected.

**D-018 Views draw with `_draw()` instead of sprites.** No art assets exist yet; a vessel profile drives outline, liquid level (integrated w squared) and graduations from data. Sprites can replace views later without touching the simulation.

**D-019 Commands carry an `InteractionContext`.** (source, target, interaction_id, pointer, payload, time) is the single input to every command and is logged, which prepares replay, undo and lab reports.

**D-020 Aspect `keep`, reference 1920x1080.** Fixed-size front-view art and layout data in pixels; letterboxing is predictable. Revisit for tablets.

**D-021 Reaction results come only from data plus the engine.** Dissolution, neutralisation and boiling are defined in `data/reactions`; equipment and UI contain no chemical rules.

**D-022 Provenance on values.** Numeric content carries a status. The validator reports how many `placeholder` values remain.

**D-023 Enthalpy method for phase changes.** Heat is conserved as H = C·T + latent state; temperature is found by inverting the monotone H(T). Plateaus and ordering of several melting solids fall out without special cases. Alternative: per-step temperature clamps, rejected (they lose energy).

**D-024 Fusing solids only for listed binary systems.** Two solids become one material only if listed in `data/materials/binary_systems.json` and melted together; otherwise a physical mixture. Never invent alloys.

**D-025 Legacy `ReactionEngine` deprecated.** Kept until Phase 2, not extended. `phase_change` reaction definitions are no longer stepped ambiently; `PhaseChangeSystem` handles them.

**D-026 One data rule for Library reagents.** `ChemicalDefinition.is_library_reagent()` decides what the Library shows and what drops and commands accept. Three hand-written lists had drifted apart and refused substances the Library displayed. Alternative: keep per-file lists, rejected.

**D-029 Heating behaviour is reaction data, not code.** Decomposition and dehydration are reactions of type `thermal_decomposition` with a temperature condition, an enthalpy and gas products flagged `vents_when_open`. The engine, the Inspector's "Heating:" rows and the tests all read the same definition. Alternative: a hard-coded list of heating rules per material, rejected (duplicates data, drifts).

**D-030 A solid cannot dissolve without a solvent.** The dissolution handler now requires water in the vessel. Four "classroom" definitions listed only the solid as a reactant, so dry sodium carbonate "dissolved" into an empty hot dish. The one test that built vessels without water was corrected to add the solvent.

**D-028 "No reaction" is curated data, never inferred.** `data/no_reaction/no_reaction_pairs.json` lists pairs that are known not to react, each with a source. `ContentDatabase` rejects an entry that names an unknown chemical or that covers all reactants of an enabled reaction. The engine reports a listed pair once per vessel (kind `no_reaction`). A pair that is not listed stays silent: absence means unknown. Alternative: report "no reaction" for every unmatched pair, rejected because it would assert chemistry nobody checked.

**D-027 Appliances are added once and stay anchored.** `library_spawnable` lets the Library create a fixed appliance (movable false). A plate that moves under a vessel would need to carry its contents; anchoring is simpler and matches a real bench.



## D-031 Rule-generated reaction bundle (Phase 2)
Reactions that follow rules (solubility, activity series, acid–base, acid–carbonate) are generated offline by `tools/generate_reactions.py` from a curated, sourced species table and committed as `data/generated/*.json`; the game loads them like hand-written content and auto-registers them with the handler of their type. Reasons: reviewable diffs, no runtime generation cost, deterministic output. Rules never guess: combinations that are redox-active, hydrolyse or form unstable compounds are listed as *unmodelled* and get neither a reaction nor a "no reaction" claim. Hand-written data stays authoritative: a generated reaction is skipped when a curated one has the same reactants. Heat is only claimed where it follows from sourced formation enthalpies (Hess) or the existing neutralisation value; everything else is `status: unknown`.
Known limits: amphoteric hydroxides dissolving in excess NaOH, complex ions (e.g. ammonia + Cu²⁺), nitric acid oxidation, halogen displacement and redox pairs (Fe³⁺/I⁻, Cu²⁺/I⁻) are not generated. Precipitate colours marked "recalled" in the table are standard classroom values not re-fetched.

## D-032 Electrolysis is charge-driven and only runs in a powered cell
Reaction type `electrolysis` is never stepped ambiently. A switched-on `electrolysis_cell` (equipment data block `electrolysis`: voltage, constant current) calls `ReactionEngineFinal.execute_electrolysis`, which sets the extent from Faraday's law, extent = I·t / (n·F) (n per reaction as written, F = 96 485.33212 C/mol, a data constant), limited by any reactant, and reuses the generic ledger for products. `LabObject.power_on` is reused for the switch (already saved). Electrolysis reactions are excluded from the "no reaction" contradiction checks because mixing alone never triggers them. Limits: constant current (placeholder 0.5 A), water consumption and Joule heating not modelled, dilute-chloride anode chemistry (O₂ vs Cl₂) deliberately not offered.

## D-033 Indicators are display plus log, never chemistry
An `indicator` data block (transition pH range, colours below/above, sourced) tints the liquid by the *computed* pH and announces the colour band once per change (`ReactionEngineFinal.indicator_observations`). It does not alter pH or any amount. Tint opacity versus volume is a display choice.

## D-034 A consumed solution returns its solvent water
The generic ledger counts solutions in mL of solution, so a reaction consuming 0.1 mol/L solutions used to delete their water (100 mL of acid + base became 0.09 mL). The executor now returns the solvent of consumed solution reactants (minus the solvent carried by solution products), taking the solution volume as water (the data declare these solutions within ~1 % of water density). This fixed neutralisation pH (it is concentration-based) and the vessel view.

## D-035 A dissolved solute may have any pure state; its amount is held by mass
The ledger holds every dissolved solute by mass (g), so a `dissolved` participant needs only a molar mass. The first version of this decision required the chemical to be a "solid", which forced bromine (a liquid, melting point -7.2 C, boiling point 58.8 C) to be stored with the wrong state. That was wrong: the contract is now relaxed so a dissolved participant can have any chemical state, and bromine is a liquid with sourced density, melting and boiling points. `ContentDatabase` still reports a load error when a *gas*, *liquid* or *solid* product does not match its chemical's state (reactants are exempt: molten metals are liquid-phase reactants with solid chemicals).

## D-036 The galvanic cell is two real vessels, a salt bridge and a meter (no shortcut)
A voltage needs two half-cells, so the model has two beakers, not one "battery" object. A half-cell is an ordinary vessel holding one metal solid with a standard potential (Zn, Cu, Ag, Fe) and a solution of that metal's own ions, so all existing chemistry still applies. `data/electrochemistry/galvanic_couples.json` holds the OpenStax reduction potentials (status `reference`; the source page does not state its conditions, taken as 25 C, 1 mol/L) and a table of salts (solid id, solution id, ion counts and charges); `ContentDatabase.galvanic` (`GalvanicCell`) validates it at load (existence, positive counts, electrical neutrality, charge = electrons).
- **Physics.** E(half-cell) = E0 + (RT/zF) ln c, with the vessel's temperature (clamped to the liquid-water range) in the slope only (E0 is not temperature-corrected); molarity stands in for activity, so values are approximate at high concentration. Ecell = Ecathode - Eanode; the higher potential is the cathode, so two beakers of one metal at different concentrations form a working concentration cell. Nothing is stored: readings are computed from the vessels, so undo, save/load and moving a beaker stay correct.
- **Wiring.** `LabObject.links` (two vessel ids, serialised) is set by `ConnectCommand` for a `salt_bridge` or `galvanic_meter`; the inspector's Connect action arms a two-click flow in `InteractionController` that is abandoned when the selection changes. One bridge and one meter per pair of beakers. Wiring that is invalid on load (wrong owner, loops, targets that are not plain vessels) is dropped by `LabSimulation.prune_links`. Moving a wired part unwires it; moving a beaker carries its wired parts along. A wired part never steals a pick from a beaker it overlaps. A circuit is complete only when the meter and a bridge holding electrolyte in solvent join the same two beakers; otherwise the meter shows no reading and the inspector says why.
- **Discharge.** With the load switch closed (`power_on`, power command) the current is E / R, R = 10 ohm placeholder (internal resistance not modelled). Electrons moved = I dt / F, once per circuit per step. The anode metal dissolves, the cathode metal plates out, and the ledger moves every ion: the bridge's anions join the anode's new cations, the bridge's cations join the cathode's left-over anions, and the bridge pays for them. A consumed solution's volume returns as water (D-034 logic), so volumes stay constant. The load opens itself, with an observation, when the anode metal, the cathode ions or the bridge electrolyte run out.
- **Refused with a reason rather than approximated.** A beaker holding more than one metal or foreign oxidising ions, no ions or no electrode, a bridge anion that precipitates with the anode or cathode cation (silver with chloride or sulfate), and pairings with no salt in the data. Ion transport is the textbook picture (all cations to the cathode, all anions to the anode); real transport numbers are not modelled.
- **Tests.** `tests/run_galvanic_tests.tscn` (107 checks) and `tests/galvanic_probe.tscn` (real clicks, screenshots).

**D-037 Burette stand and tongs are minimal, honest models.** The stand is a fixed support appliance that carries only a burette (`support.accepts_equipment`; plates exclude burettes through the new `support.excludes_equipment`); its hit area is the rod, base and arm, so it never covers the flask beneath. Tongs are movable equipment with a `handling.enables_hot_handling` flag; `PickUpCommand` refuses a vessel with contents at or above the existing `temperature_hot_label_c` (60 C) unless tongs are on the bench. The model is simplified (no grip, balance or cooling time; the threshold is the project's HOT label value, not a burn standard) and the data says so. Tests: `tests/run_handling_tests.tscn`.

## D-038 Redox reactions between solutions are generated only when sourced potentials make them favourable
`data/generated/redox_table.json` stores standard potentials (OpenStax Chemistry 2e Appendix L) and `tools/generate_reactions.py` emits a `redox` reaction only if log10 K = n E0cell / 0.05916 (25 C) is at least 4; it aborts otherwise. Templates: Fe3+ salt + iodide salt, Cu(s) + Fe3+ salt, acidified KMnO4 or K2Cr2O7 with FeSO4 or KI (the acid is a reactant, so there is no reaction without it). Equations are balanced by the generator's atom solver, re-checked by `tests/check_redox_balance.py`, and charge balance is by the textbook half-equations. Pairs without a sourced constant (Cu2+ + I- giving CuI, Ag + Fe3+ with K about 3) are listed under `not_modelled` and stay unmodelled; enthalpies are `unknown`. Speed is a placeholder teaching timescale. Rates, concentration effects (Nernst) and non-standard pH are not modelled.
