# Healing Meter — WoW Forever Addon

Develop a World of Warcraft Forever addon named **Healing Meter**, designed to analyze healing performance, mana efficiency, spell scaling, downranking, and healing responsiveness.

The primary target is the Priest class, but the architecture should support other healing classes.

## 1. Spell tracking

Track every healing spell independently, distinguishing each spell rank by spell ID.

For each spell and rank, collect:

- Successful casts
- Cancelled and interrupted casts
- Total mana consumed
- Actual casting time
- Raw healing
- Effective healing
- Overhealing
- Overhealing percentage
- Critical heal count
- Critical heal percentage
- Average normal heal
- Average critical heal
- Minimum and maximum healing
- Healing target

## 2. Efficiency metrics

Calculate the following metrics for every spell rank:

- **Raw HPM:** raw healing / mana consumed
- **Effective HPM:** effective healing / mana consumed
- **Raw HPS:** raw healing / total casting time
- **Effective HPS:** effective healing / total casting time
- Average mana cost per cast
- Average effective healing per cast
- Average wasted healing per cast
- Mana wasted through overhealing
- Effective healing per global cooldown

Distinguish casting-time HPS from encounter-wide HPS.

Aggregate ratios using accumulated totals rather than averaging individual cast ratios.

## 3. Healing responsiveness

Measure:

- Time between cast start and healing delivery
- Target health percentage at cast start
- Target health percentage immediately before healing delivery
- Missing target HP at cast start
- Missing target HP immediately before healing delivery
- Damage received by the target during casting
- Target deaths during casting
- Time spent casting interrupted or cancelled heals
- Actual intervals between successful healing events

The objective is to quantify the practical limitations of long-cast spells such as Greater Heal compared to Flash Heal.

## 4. Healing coefficient analysis

Record character statistics and relevant modifiers:

- Character level
- Bonus healing
- Spell critical chance
- Intellect
- Spirit
- Relevant talents
- Temporary buffs and procs

Provide an experimental mode to estimate the actual healing coefficient of each spell rank.

Compare measured healing against its base healing range and the recorded bonus healing.

Do not assume that WoW Forever uses standard Classic healing coefficients or downranking formulas.

Collect sufficient samples across different equipment configurations and character levels to estimate the actual scaling and downranking penalty.

Report sample size and statistical uncertainty.

## 5. Spell comparison

Allow direct comparisons between individual ranks, particularly:

- Lesser Heal
- Heal
- Greater Heal
- Flash Heal
- Renew
- Power Word: Shield

Display:

- Raw HPM
- Effective HPM
- Raw HPS
- Effective HPS
- Overhealing percentage
- Average healing delivery latency
- Mana consumption
- Critical chance

Calculate the estimated mana required by each spell or group of spells to deliver an equivalent amount of effective healing.

Support comparisons such as Flash Heal R5/R6/R7 versus Greater Heal R2/R5.

Clearly distinguish measured results from hypothetical projections.

## 6. Graphs

Provide graphical visualizations for:

- HP/mana by spell rank
- HP/s by spell rank
- Effective HPM versus overhealing
- Healing coefficient versus character level
- Healing output versus bonus healing
- Healing efficiency versus critical chance
- Cumulative effective healing over time
- Cumulative mana consumption over time
- Overhealing distribution by spell rank
- Target health distribution at cast start and healing delivery

Allow filtering by spell, rank, encounter, target and session.

## 7. Session management

Support separate statistics for:

- Individual encounters
- Entire dungeons
- Entire raids
- Current session
- Historical sessions
- Controlled experimental sessions

Persist historical data using SavedVariables.

Provide reset, delete and export functionality.

Export collected data in CSV or JSON-compatible text format through an in-game export window.

## 8. User interface

Provide a lightweight, movable and resizable window containing the following tabs:

- Overview
- Spell Efficiency
- Spell Comparison
- Responsiveness
- Scaling Analysis
- Graphs
- History
- Settings

Allow sorting tables by any metric.

Highlight the most efficient spell ranks based on effective HPM, not raw healing.

Provide slash commands:

- `/hm`
- `/hm reset`
- `/hm export`
- `/hm test`

## 9. Technical requirements

- Use Lua and the native WoW addon API.
- Verify compatibility with the actual WoW Forever client and API before implementation.
- Do not assume Retail or Classic API compatibility.
- Use combat log and spellcasting events where available.
- Correlate spellcasting events, healing events and resource expenditure.
- Correctly handle critical heals, periodic healing, absorbs, refunds, free casts and mana cost modifiers.
- Track absorbs separately from direct healing.
- Distinguish gross mana expenditure from refunds and passive mana regeneration.
- Preserve raw observations separately from calculated metrics.
- Explicitly identify unavailable, estimated or unreliable measurements.
- Never silently fabricate missing data.
- Avoid unnecessary CPU usage, memory allocations and UI updates during combat.
- Do not automate spellcasting or player decisions.
- Avoid unnecessary external dependencies.

## 10. Development principles

- Use English for source code, documentation and UI.
- Maintain a modular architecture.
- Make only the minimum changes necessary to satisfy each user request.
- Avoid unrelated refactoring and unnecessary abstraction.
- Separate data collection, statistical analysis, persistence and presentation.
- Provide tests for statistical calculations using synthetic combat events.
- Include installation instructions and documentation.

## Primary objective

Determine which healing spells and ranks are genuinely optimal under real gameplay conditions, accounting for mana consumption, overhealing, healing throughput, critical strikes, downranking and healing delivery latency.

The addon must prioritize empirical measurements over theoretical assumptions.
