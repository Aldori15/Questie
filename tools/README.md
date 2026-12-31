# Database maintenance tools

Run these tools from the addon directory, outside WoW. The addon loads generated
Lua databases; it does not load Python tools, tests, manifests or reports.

Use Python 3.13 and Lua 5.2. Database tools and Python tests use the standard
library. The separate Windows utility `generate_exploration_masks.py` also needs
Pillow and StormLib.

## Tool roles

- `generate_acore_{item,npc,object,quest}_base.py generate`: update base data.
- `acore_{item,npc,object}_source_reader.py`: shared readers for source SQL,
  loot, and NPC and gameobject geometry.
- `audit_acore_*_sources.py`: source models and coverage reports. Changed source
  inputs or readers invalidate caches automatically.
- `tools/data/acore_*_compatibility.json`: maintained generation policies.
- `generate_acore_full_base.py`: shared serializer and migration utilities;
  snapshot export and `bootstrap` are not routine update steps.
- `db_snapshot.py`: effective base data across both factions and Isle stages
  1/9; excludes auxiliary datasets and live server state.
- `run_regressions.py`: shared local/CI test runner.
- `acore_quest*_guides.py`: source-backed guidance, including optional flight
  hints. These do not establish live flight availability.
- `report_extra_objective_localization.py`: translation usage audit. Use
  `--quest-db` for candidates; review unused keys before deleting them. Active
  translations live in `Localization/Translations/ExtraObjectives.lua`.

## Regression checks before pushing

Run these checks after generation and all final edits, against the files you will commit.

```powershell
$env:QUESTIE_TEST_LUA = "C:\path\to\lua52\lua.exe"
python -B tools/run_regressions.py
if ($LASTEXITCODE -ne 0) { throw "Regression checks failed" }
```

The runner discovers Lua suites and Python tests, stopping on failure. Missing
local tools are reported as skipped. CI uses `--ci` and requires all tools.
Optional executable overrides:

- `QUESTIE_TEST_LUA51`: Lua 5.1 for suites declaring Lua 5.1 support.
- `QUESTIE_TEST_LUAC`: Lua 5.1 compiler for addon syntax checks.
- `QUESTIE_TEST_LUAC52`: Lua 5.2 compiler for regression-suite syntax checks.

## Database update workflow

These commands overwrite generated Lua files. Review changes before committing;
use `--output tools/reports/<candidate>.lua` to stage a generator's output first.
Do not recreate the retired static correction layer from validator suggestions.

### Inputs and failure handling

Replace placeholder paths and use matching source, world exports and client
data. Run the workflow as one `.ps1` script or inside one `& { ... }` block so a
thrown error stops subsequent commands. Choose fresh snapshot filenames below
to retain evidence from previous updates.

```powershell
$acoreSource = "C:\path\to\azerothcore-wotlk"
$spellSql = "C:\path\to\exports\spell.sql"
$creatureSql = "C:\path\to\exports\creature.sql"
$creatureMultispawnSql = "C:\path\to\exports\creature_multispawn.sql"
$gameobjectSql = "C:\path\to\exports\gameobject.sql"
$mapDifficultyDbc = "C:\path\to\dbc\MapDifficulty.dbc"
$wdmRoot = "C:\path\to\wdm"
$questXpCsv = "C:\path\to\exports\QuestXP.csv"
$env:QUESTIE_TEST_LUA = "C:\path\to\lua52\lua.exe"

function Invoke-QuestiePython {
    & python -B @args
    if ($LASTEXITCODE -ne 0) {
        throw "Questie command failed with exit code $LASTEXITCODE"
    }
}

Invoke-QuestiePython tools/db_snapshot.py capture `
    --output tools/reports/db-before-update.jsonl.gz
```

Review changed proofs, unsupported SQL, unresolved references and size-limit
failures. Do not bypass them by increasing budgets or replacing proof hashes.
Normal base generation replaces outputs atomically; it does not need `--force`.

### 1. Item base

```powershell
Invoke-QuestiePython tools/generate_acore_item_base.py generate `
    --acore-source $acoreSource --spell-sql $spellSql
```

### 2. NPC base

Registered single-map motion transports use `TaxiPathNode.dbc` to project passenger offsets into
world anchors. Routes are included for NPC quest starters and turn-ins.
Passenger spawn anchors retain their deck offsets; waypoint lines use the shared
transport centerline.
The gunships retain their reviewed Icecrown display zone. Other transport points
require an unambiguous map projection.
Teleporting, ambiguous, or unverified transport geometry remains unmapped.
Explicit quest-bound escort paths are excluded from ordinary NPC patrol lines.

For multi-floor instances, keep matching AzerothCore `Data/vmaps` files
beside `Data/dbc`. NPC and object generation read the instance trees, tiles
and WMO models. Each matching group uses its own WDM elevation rules.
Groups must agree on a single floor with a matching client map rectangle.
Missing or ambiguous geometry falls back to the existing map resolver.

```powershell
Invoke-QuestiePython tools/generate_acore_npc_base.py generate `
    --acore-source $acoreSource `
    --gameobject-sql $gameobjectSql `
    --creature-sql $creatureSql `
    --creature-multispawn-sql $creatureMultispawnSql `
    --map-difficulty-dbc $mapDifficultyDbc --wdm-root $wdmRoot
```

### 3. Object base

```powershell
Invoke-QuestiePython tools/generate_acore_object_base.py generate `
    --acore-source $acoreSource --gameobject-sql $gameobjectSql `
    --creature-sql $creatureSql `
    --creature-multispawn-sql $creatureMultispawnSql `
    --spell-sql $spellSql `
    --map-difficulty-dbc $mapDifficultyDbc --wdm-root $wdmRoot
```

### 4. Quest base

Quest event guides use source-proven escort credit points, follower destinations,
area triggers, and proximity events. Interactions use existing NPC or object
locations when a fixed endpoint is unsuitable. Reviewed complex scripts require
matching behavior fingerprints; changed or ambiguous cases remain in guide
coverage without copying legacy coordinates. Eligibility calculations are unchanged.

The generator reads `WorldMapArea.dbc` beside `AreaGroup.dbc`. It uses the
map and zone from that file to place single-point outdoor event POIs for quests
without another guide or standard objective. For a diamond-shaped event area,
it can use the exported position of a single quest credit NPC inside the area.
Reviewed scripted events use the summon, movement destination or event starter
only when it falls inside the event boundary. Alterac Valley quests 7141 and
7142 use their single event POIs on map 30. Without a matching world map
entry, the point stays unresolved. The report records skipped POIs under
`guideCoverage.eventPois.omissions`. The Living Flare event uses the
Hellfire Peninsula trigger from the creature export and checks the SmartAI
and spell chain before adding the Fel Spark hint.

Optional travel hints include reviewed vehicle summons, quest portals and the two
quest-specific departures in `npc_taxi.cpp`. Temporary portals point to the NPC
who opens them. Inspect `guideCoverage.extra.flights` for the departure NPC or
object, spell evidence and any changed source bindings.

`acore_quest_routes.py` checks additional departures, quest item sites,
scripted encounters and PvP capture locations. Capture markers show possible
sites regardless of live ownership. Waygates use the departure area trigger and
check its teleport against the opposite gate. Only the Darkweb Victim spawn
with the Kurzel summon script receives a marker.

Run `python -B tools/report_quest_guide_history.py` with `QUESTIE_TEST_LUA`
configured and PR #166 in local Git history to compare the pre-merge, merge
and working databases. It writes `tools/reports/quest-guide-audit.json` and
does not regenerate databases. The comparison checks for event coordinates,
hint slots and referenced entities across both factions and phases 1 and 9.
It does not establish coordinate equivalence or prove that a different guide
covers the same quest stage.

```powershell
Invoke-QuestiePython tools/generate_acore_quest_base.py generate `
    --acore-source $acoreSource --spell-sql $spellSql `
    --creature-sql $creatureSql --area-group-dbc $areaGroupDbc
Invoke-QuestiePython tools/generate_acore_quest_tags.py --acore-source $acoreSource
```

Generate quest tags after the quest base. The tag lookup uses AzerothCore's
`QuestInfoID` for each shipped quest. Questie's PvP exceptions are defined in
`Database/QuestieDB.lua`.

Set `$areaGroupDbc` to the matching client's `AreaGroup.dbc` (beside
`MapDifficulty.dbc`). The creature export must retain calculated `areaId`.
The Fel Spirits guide uses those inputs to select Berserkers inside the relic's
permitted area, preserving the spirit kill objective and avoiding invented
permanent spirit spawns. Missing or changed source proofs stop generation.

For fixes to summoned quest locations, regenerate only the NPC base (step 2)
and quest base (step 4), then recompile Questie's database in-game. Items,
objects, drops and XP need not be regenerated when their inputs are unchanged.
NPC fixed summons now include reviewed gameobject owners; their positions come
from SmartAI summon XYZ and the owning object's map. Aeranas's custom script is
fingerprinted separately and requires review if its behavior changes.

Use the calculated `gameobject` export for NPC generation so an object's
zone can disambiguate its summon coordinates. Quest guides use explicit
source relationships to show where to interact, cast a quest spell, summon a
target, or receive credit. Each guide follows the original objective's progress.
Template-wide kill credit guides reuse NPC locations. Guides that depend on a
specific spawn or area keep their bounded coordinates. The quest output limit
allows for this extra coverage and still guards against unexpected growth.

After regenerating, run the location audit to review remaining coverage:

```powershell
python -B tools/report_quest_location_gaps.py `
    --npc-source-cache tools/reports/acore_npc_source_model.json `
    --quest-source-cache tools/reports/acore_quest_source_model.json
```

The JSON report lists possible gaps in base locations for objectives, starters,
and finishers. It records alternate guide coverage and flags cached source leads
for review. Runtime event, phase, dungeon and eligibility rules can affect what
appears in-game.

### 5. Quest relation and metadata review

Relations identify possible questgivers, not currently active script/event
windows. Missing quest templates are reported in `sourceDiagnostics.orphanRelations`.
Metadata compares explicit race fields and source-proven tools; endpoint faction
hints are informational. Manifest tool candidates still require source proof.

Both validators return `0` for a match, `1` for mismatches and `2` for handled
errors. Review orphan diagnostics even when comparisons match.

```powershell
Invoke-QuestiePython tools/validate_acore_quest_relations.py `
    --acore-source $acoreSource `
    --report tools/reports/acore_relation_mismatches.json

Invoke-QuestiePython tools/validate_acore_quest_metadata.py `
    --acore-source $acoreSource --spell-sql $spellSql `
    --report tools/reports/acore_metadata_mismatches.json `
    --condition-report tools/reports/acore_quest_availability_conditions.json
```

### 6. Quest XP

```powershell
Invoke-QuestiePython tools/generate_acore_quest_xp.py `
    --acore-source $acoreSource `
    --quest-xp-csv $questXpCsv --spell-sql $spellSql
```

### 7. Quest availability conditions

```powershell
Invoke-QuestiePython tools/generate_acore_quest_availability_conditions.py `
    --acore-source $acoreSource
```

### 8. Creature drop data

```powershell
Invoke-QuestiePython tools/generate_acore_creature_drops.py `
    --acore-source $acoreSource `
    --item-db Database/AzerothCore/acoreItemDB.lua `
    --coverage-report tools/reports/acore_creature_drop_coverage.json
```

Review the coverage report for skipped SQL and missing creature-drop sources.
An item without creature drops may use another acquisition mechanism.

### 9. Blacklist and relationship audits

Review reports; these commands do not modify curated blacklists or fix links.

```powershell
Invoke-QuestiePython tools/report_acore_quest_blacklist.py `
    --acore-source $acoreSource --report tools/reports/acore_quest_blacklist.json

Invoke-QuestiePython tools/validate_reverse_quest_links.py `
    --report tools/reports/reverse_quest_links_report.json

Invoke-QuestiePython tools/validate_item_start_links.py `
    --report tools/reports/item_start_links_report.json
```

### 10. Reputation

The rates generator reads AzerothCore reward SQL. The starting reputation generator
reads the matching 3.3.5 `Faction.dbc` beside `MapDifficulty.dbc`, applies `faction_dbc` overrides
from the source and module SQL, and extracts
reputation thresholds from the regenerated quest base. No additional SQL export is needed.

```powershell
Invoke-QuestiePython tools/generate_acore_reputation_rates.py `
    --acore-source $acoreSource
Invoke-QuestiePython tools/generate_acore_starting_reputation.py `
    --acore-source $acoreSource --faction-dbc (Join-Path (Split-Path $mapDifficultyDbc) "Faction.dbc")
Invoke-QuestiePython tools/generate_acore_starter_access.py --acore-source $acoreSource
```

### 11. Synchronize localized lookups

Run after regenerating the four catalogs. This reads the AzerothCore base
locale tables and ordered world updates, using the same source and Lua 5.2
interpreter as the other steps. No additional export is needed.

```powershell
Invoke-QuestiePython tools/sync_acore_localizations.py `
    --acore-source $acoreSource --report tools/reports/localization-lookups.json
```

The tool fills missing or English fields and removes IDs absent from the
generated catalogs. It preserves differing translations and lists their IDs
and fields under `conflicts` for review. Custom overrides remain separate.
If the removal guard trips, check for incomplete catalogs before proceeding.
For a read-only comparison, run Python directly with `--check`. Exit code 1
means pending changes. Preserved differences alone do not fail the check.

### Final validation

```powershell
Invoke-QuestiePython tools/run_regressions.py
Invoke-QuestiePython tools/db_snapshot.py capture `
    --output tools/reports/db-after-update.jsonl.gz

python -B tools/db_snapshot.py compare `
    tools/reports/db-before-update.jsonl.gz `
    tools/reports/db-after-update.jsonl.gz `
    --report tools/reports/db-update-differences.jsonl
if ($LASTEXITCODE -gt 1) { throw "Snapshot comparison failed" }
```

Snapshot comparison returns `1` for differences and `2` for errors. Review the
differences, auxiliary outputs and coverage gaps. Check repeatable generation,
then recompile in-game and verify cached reload. Confirm CI before merging;
release version/schema bumps belong to the final migration step.

## Reports and packaging

`tools/reports/` is ignored except for `.gitignore`. Keep snapshots and coverage
evidence while a review is unfinished. Caches may be deleted; extraction reruns
when needed. Tests create their own fixtures and do not require saved reports.
