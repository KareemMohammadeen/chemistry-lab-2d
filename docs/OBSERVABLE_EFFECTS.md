# Observable reaction effects

Goal: a student should *see* what a real experiment shows (gas, precipitate, colour change, heat, light,
flame, smoke, odour), not only read an equation.

## Data: the `observable` block (data/reactions/*.json)

```json
"observable": {
  "gas": {"chemical_id": "carbon_dioxide", "name": "Carbon dioxide", "formula": "CO₂", "colour": "colourless",
          "odour": "odourless", "rate": "vigorous|steadily|slow", "test": "limewater turns milky"},
  "precipitate": {"chemical_id": "...", "colour": "white", "kind": "precipitate", "form": "...", "explanation": "..."},
  "colour_change": {"from_name": "blue", "to_name": "white", "to_colour": "#EDEDE6", "explanation": "..."},
  "heat": "exothermic | endothermic",
  "light": "text", "flame": "text", "smoke": "text",
  "odour": {"description": "...", "hazard_note": "..."},
  "sources": ["URL (fetched YYYY-MM-DD) or honest note"]
}
```

Rules enforced by `ContentDatabase._validate_observable` (load-time) and `tests/run_observable_tests.gd`:
known keys only; `sources` required; `gas`/`precipitate` must be real products of the reaction; `heat` must
agree with the sign of `enthalpy_kj_per_mol`; every enabled reaction that makes a gas, a solid precipitate,
burns to a solid, or has |ΔH| ≥ 10 kJ/mol must declare the matching observable.

Odour is only ever described as "waft gently, never sniff directly".

## Runtime
* `ReactionEngineFinal._apply_observable` writes `VesselState.active_effects` (transient, never saved) after each
  executed step whose extent is visible (≥ 2×10⁻⁶ mol) and emits each student-facing note once per vessel
  (toast + "What happened" log). Effects fade 2.5 s after the last visible step.
* `EquipmentView._draw_active_effects` draws bubbles + a gas chip ("CO2 ↑"), a precipitate cloud, a colour
  tint, warm/cold glow, light, flame, smoke and odour waves. Identity is always text, never colour alone.
* Evolved gases (`vents_when_open`) escape from open vessels and stay in stoppered ones.
* Dissolution with an `enthalpy_kj_per_mol` (per mole of solute, + = endothermic) now warms/cools the solution.

## Sourced enthalpies added (Hess, kJ per mole of reaction as written)
Zn + 2H⁺ −153.9; Mg + 2H⁺ −466.9; Na₂CO₃ + 2H⁺ −28.8; NaHCO₃ + H⁺ +31.4 (cools); NaHCO₃ + CH₃COOH +29.7 (approx.,
liquid acid); dissolving NaCl +3.9, NH₄Cl +14.7 (cools), Na₂CO₃ −26.6 (warms). Sources: LibreTexts T1 and
OpenStax Appendix G (fetched 2026-12-02); NaHCO₃(s) −950.8 from the Wikipedia infobox. CaCO₃ precipitation is
left at ≈0 because OpenStax (−1220.0) and LibreTexts (−1207.6) disagree. The earlier unsourced −25 kJ/mol for
CaSO₄ precipitation was removed (status unknown).

## Known limits
Gas/odour colour and "pale blue ethanol flame" rely on general references not re-fetched this session (flagged in
each `sources`). Gas bubbles are drawn only when liquid is present. No smoke/odour physics (purely visual).
