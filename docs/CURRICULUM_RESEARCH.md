# Egyptian curriculum research (draft)

Goal: build the app curriculum-first for Egyptian schools. This file records what was found, how reliable it is, and what the
simulator can do today. Machine-readable version: `data/curricula/egypt_core_experiments.json` (checked by `tests/validate_curriculum.py`).

## What could and could not be verified
- The official textbooks are PDFs on the Ministry portals (`ellibrary.moe.gov.eg`, `studentbooks.moe.gov.eg`). They could not be opened
  from the build environment, so **no unit order, experiment list or procedure is confirmed against an official book**.
- Third-party listings were used as leads only: a teacher site listing the eight Prep 1 term 2 practical experiments, and a learning platform
  (Sahl) listing the five Third Secondary chemistry chapters and the analysis topics. Their reliability is lower than the books.
- Every entry in the data file is marked a draft. Before a school uses an entry as "the curriculum", it must be checked against the book for
  the student's grade and pathway (Senior 2 chemistry depends on the pathway).

## Leads found
| Grade | Lead | Source reliability |
|-------|------|--------------------|
| Prep 1, term 2 | Burning a magnesium ribbon; ammonia gas with concentrated HCl; distinguishing limestone from sandstone (plus physics/earth-science activities) | teacher site, titles only |
| Senior 3 | Transition elements; chemical analysis (acid radicals, basic radicals, volumetric and gravimetric analysis); chemical equilibrium; electrochemistry; organic chemistry | learning platform, titles only |

## What the simulator can do today
| Experiment | Status |
|------------|--------|
| Burning a magnesium ribbon | **implemented** (this branch): Bunsen burner, porcelain dish, magnesium, oxygen from the air |
| Limestone vs sandstone | partial: limestone + acid exists; "no reaction" for sandstone needs Phase 2 |
| NH3 + HCl fumes | Phase 2 (needs vapour-phase reagents and a smoke product) |
| Acid / basic radical tests | Phase 2 (needs test reagents and a sourced observation table) |
| Titration | needs a burette, indicators and an endpoint model |
| Electrochemistry | needs electrodes and a power source; no electrical model yet |

## Burning magnesium: model and sources
- Reaction `2 Mg + O2 -> 2 MgO`, observations (very bright light, white powder, exothermic) from LibreTexts and Harvard demo notes.
- Enthalpy: `deltaH = 2 x (-601.6) = -1203.2 kJ` per reaction as written, from the MgO formation enthalpy in the Wikipedia infobox
  (+/- 0.3 kJ/mol). The infobox does not name its primary source, so the status is *reference*, not verified.
- Ignition: the reaction needs the vessel to be at or above 650 C, magnesium's melting point. Harvard's notes say the metal melts before it
  lights; no source with an ignition temperature was found, so none is invented. Real ignition depends on ribbon shape and flame.
- Burner: flame ceiling 1649 C is the general gas-flame figure quoted by McGee (via hypertextbook.com); not a Bunsen measurement. Heating
  rate and heat transfer are placeholders. The setpoint stands for the flame setting.
- Air: open vessels take oxygen from the room (never limiting); a closed vessel only has its trapped air x 0.2095 (dry-air oxygen fraction,
  recalled value marked "confirm source" in `simulation_constants.json`).
- Kinetics: burn time constant 0.05 s is a placeholder chosen so the burn finishes before the vessel's single temperature reaches
  magnesium's boiling point.

## Known limits of this slice
- One temperature per vessel; the ribbon and dish are not separate. A toast "Magnesium is boiling..." can appear during the burn.
- Magnesium vapour is not tracked in open vessels. Very small amounts at fine time steps can lose up to about 3 % of the metal.
- Tongs, a held ribbon, the UV/glare hazard and magnesium nitride (a minor product in air) are not modelled.
- The older qualitative "Show magnesium model" demo still exists beside the executable reaction; remove it once the guided experiment replaces it.

## Periodic table
All 118 elements already exist as reference cards (`data/elements/elements.json`); only a few are usable materials. Making more elements playable
is a Phase 2 task because an element is only useful with reactions. Proposed order, driven by the experiments above: Mg (done), Zn, Cu, Fe, Al,
Na, K, Ca, S, C, then halogens and the analysis reagents (Ba, Ag, Pb, I) as their tests are added.
