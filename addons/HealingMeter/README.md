# Healing Meter

A World of Warcraft Forever addon (interface 16001) that measures your own healing: mana efficiency, throughput, responsiveness and spell scaling, per spell rank. It is written for priests but tracks whatever you cast, so it works for any healing class.

It only observes. It never casts, targets or decides anything for you.

## Installation

1. Copy the `HealingMeter` folder into the game's `Interface/AddOns/` folder.
2. In the game, enable the built-in damage meter: Options > Gameplay Enhancements > Damage Meter. Healing done in combat is read from it.
3. Log in, or type `/reload`.
4. Type `/hm test` once and check the report (see "First run").

## Commands

| Command | Effect |
| --- | --- |
| `/hm` | Open or close the window |
| `/hm reset` | Discard the current session and start a new one |
| `/hm export` | Open the export window with CSV text (`/hm export json` for JSON) |
| `/hm test` | Run the statistics self-test and print what this client provides |
| `/hm experiment [name]` | Start a controlled experimental session |
| `/hm experiment stop` | End it and start a normal session |

## What this client allows

WoW Forever uses the Midnight addon restrictions. This decides what can be measured, so it comes first.

None of the points below could be tried on a live client while writing the addon, and Blizzard has published no Forever-specific API list. They are what the available documentation and community reports lead to expect. `/hm test` tells you what your client really does.

- **The combat log is closed to addons** (documented for the 12.0 API, reported for Forever). There is no per-heal event stream in combat.
- **Health and mana are "secret values" in combat** (documented): the game shows them, but an addon cannot read, add or compare them. One report says the player's health was secret on a Forever build with no mention of combat, so this may also hold out of combat.
- **Your own casts are visible**, in and out of combat (reported): start, success, cancel, interrupt, spell ID, cast time.
- **The built-in damage meter is expected to be readable after a fight ends** (documented for the 12.0 API; one source doubts the API exists on Forever, while published Forever meter addons use it). It gives one total of healing done per spell, and absorbs separately. No hit count, critical hits or timestamps are in its documented data, and nothing in it is documented as overhealing. **If this API is missing on your client, the addon has no healing amounts for fights at all**: it still records casts, mana and timing.
- **Out of combat, health, mana and heal events are expected to be readable**, which allows cast-by-cast measurement. This is the least certain point: the heal event used (`UNIT_COMBAT`) is not confirmed on this client.

Sources: the Blizzard API documentation of the damage meter, the Warcraft Wiki pages on the 12.0 API changes and secret values, and community pages about the Forever client. Because of the uncertainty, every game call goes through a probe (`caps.lua`) that records whether it returned a readable value, a secret one, or does not exist, and nothing is assumed to work.

## Where each number comes from

The table shows the intended source of each number. "Measured" means "measured when the client lets the addon read it"; when it does not, the value is `n/a`.

| Data | In combat | Out of combat |
| --- | --- | --- |
| Casts, cancelled and interrupted casts, cast time | Measured | Measured |
| Mana per cast | Cost listed by the client at cast start | Measured from the mana pool |
| Effective healing per spell | Damage meter total, read after the fight | Measured per cast |
| Absorbs per spell | Damage meter total | Not measured |
| Raw healing, overhealing | Not available | Measured per cast, when the game sends a heal event |
| Critical heals, minimum, maximum | Not available | Measured per cast, when the game sends a heal event |
| Target health at cast start and at delivery | Only if the client answers the health percentage | Measured |
| Damage taken by the target during the cast | Not available | Measured |
| Bonus healing, crit chance, level, intellect, spirit, buffs | Recorded when readable | Recorded |

A value that could not be measured is shown as `n/a`. It is never replaced by zero or by an estimate.

Things to know when reading the numbers:

- **Healing in fights is the damage meter's "healing done".** The addon treats it as effective healing. Whether the meter excludes overhealing on this client is not confirmed: compare one fight against the game's own meter window if in doubt.
- **Listed mana cost is not measured mana.** It includes the cost changes the client knows about, but not refunds or free-cast procs. The "Listed%" column shows how much of a row relies on it.
- **A cast measured as free** (the mana pool was readable and did not drop within 0.5 s) is stored with a cost of 0.
- **Mana refunds and regeneration are not attributed to spells.** Only the drop at the moment of the cast is.
- **Per-cast heal samples** match a heal on the target within 0.4 s of your cast finishing. In a group, another healer's heal landing in that window on the same target would be mistaken for yours. Samples taken alone, out of combat, do not have this problem.
- **A per-cast sample only sees the cast's target.** A heal that lands on several players (Prayer of Healing, Holy Nova) is under-reported by samples; its damage meter total is complete.
- **One of your own periodic ticks** landing on the target in the same 0.4 s window can be mistaken for the direct heal.
- **The heal event amount is taken as the raw heal** (before overhealing). This is how the event behaves on other clients; it is not confirmed here. Overhealing figures depend on it.
- **Without a heal event**, the target's health gain is used instead, for spells with a cast time only. It is effective healing with unknown critical status.
- **Periodic heals** (Renew) and **shields** have no per-cast samples; their numbers come from the damage meter.
- **The meter may list a heal under another spell ID** than the one you cast. If exactly one spell cast in the fight has the same name, the amount is credited to it; otherwise it appears on its own row with no casts.
- **Spell ranks** are shown when the client reports them; otherwise the spell ID is shown after the name.
- **Talents are not recorded**: no talent API is confirmed on this client.
- **"Eff/GCD" assumes a global cooldown** (1.5 s by default, see Settings). It is not measured.

## Tabs

- **Overview**: totals for the selected data and the most efficient ranks by effective HPM.
- **Spell Efficiency**: one row per spell rank. The "Columns" button switches between efficiency metrics and healing detail. The best effective HPM is highlighted in green.
- **Spell Comparison**: click rows to build a group, for example Flash Heal ranks against Greater Heal ranks. The last column is a projection (mana needed for a chosen amount of effective healing at the measured HPM); everything else is measured.
- **Responsiveness**: cast-to-delivery delay, target health at cast start and at delivery, damage taken during the cast, deaths during the cast, time lost on stopped casts, intervals between heals.
- **Scaling Analysis**: experimental. For each rank, heal amount is regressed on bonus healing using your own non-critical heals: the slope is the measured coefficient, the intercept the measured base heal, each with its standard error and sample count. No Classic formula or downranking rule is assumed.
- **Graphs**: ten graphs; left click a button for the next option, right click for the previous one.
- **History**: stored sessions; view or delete them.
- **Settings**: options, reset, export, and the capability report.

Filters (session, zone, encounter, target) apply to every tab except History. Click a column header to sort.

HPS appears twice on purpose: **Eff HPS** divides by the time spent casting that spell, **Enc HPS** by the duration of the fights. All ratios divide accumulated totals; they are not averages of per-cast ratios.

## Measuring a healing coefficient

1. `/hm experiment gear-a`
2. Out of combat and alone, cast one rank repeatedly on a damaged target (yourself works) that is not being healed by anything else.
3. Change gear so your bonus healing differs, and repeat. A coefficient needs at least two different bonus healing values; more values and more casts shrink the error.
4. Open Scaling Analysis and select "All" sessions to combine the runs.

Repeat at other character levels to see whether the coefficient moves with level (graph 4).

## Sessions and data

A session starts at every login and `/reload`. Inside a session, each fight is a segment, and casts between fights are grouped in out-of-combat segments. Dungeon and raid runs are selected with the zone filter.

Only raw observations are saved (`HealingMeterDB`): casts, meter readings, and the conditions they were made in. All metrics are recomputed from them when shown. History is limited to 20000 casts; the oldest sessions are dropped first.

## First run

Nothing in this addon has been run in the game yet. Type `/hm test`, once out of combat and once during a fight, and read the list:

- `readable` means the value can be used;
- `SECRET` means the game hides it in that situation;
- `MISSING` means the function does not exist on this client.

The lines that matter most: `C_DamageMeter` (healing in fights), `UnitHealth` and `UnitPower` (per-cast measurement), `UNIT_COMBAT` (heal amounts and critical hits; it appears after you have cast a heal on a group member or yourself), `GetSpellPowerCost` (listed mana cost), `GetSpellBonusHealing` (scaling analysis).

After the first fight, check that the Overview reports "1 with a damage meter reading". If it reports fights without a reading, the reason is shown (`missing`, `disabled`, `secret`, `missed`, `error`).

## Tests

```
cd addons/HealingMeter
lua run-tests.lua
```

`selftest.lua` checks the statistics against hand-computed values (also run by `/hm test`). `run-tests.lua` additionally drives the collector with synthetic game events through a fake game API. The window itself is not covered by these tests.

## Files

| File | Role |
| --- | --- |
| `caps.lua` | Game API access and capability probing |
| `collector.lua` | Events to raw cast records and segments |
| `stats.lua` | Totals, metrics, regression (no game API) |
| `graphs.lua` | Graph data (no game API) |
| `store.lua` | SavedVariables, sessions, export |
| `ui.lua` | Window, tables, graphs |
| `core.lua` | Startup and slash commands |
| `selftest.lua`, `run-tests.lua` | Tests |
| `plan.md` | Original requirements |
