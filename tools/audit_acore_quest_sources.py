"""Audit quest source coverage against a verified snapshot without changing addon data."""
import argparse
from collections import Counter
from contextlib import ExitStack
import copy
import hashlib
import inspect
import json
import re
from pathlib import Path
import subprocess
import struct
from unittest.mock import patch

import audit_acore_item_sources as shared
import db_snapshot
import acore_item_source_reader as sql_reader
import validate_acore_quest_metadata as metadata_reader
import validate_acore_quest_relations as relation_reader
import acore_quest_compatibility as compatibility
import acore_quest_guides as guides
from acore_quest_guide_labels import clean_guide_labels
import acore_quest_routes as routes
import acore_quest_acquisition as acquisition
import acore_quest_cpp_events as cpp_events
import acore_quest_cpp_credits as cpp_credits
import acore_quest_script_events as script_events
import acore_quest_area_scripts as area_scripts
import acore_quest_smart_guides as smart_guides
import acore_quest_summon_guides as summon_guides
import acore_quest_classic_guides as classic_guides
import acore_quest_spell_guides as spell_guides
import acore_npc_source_reader as coordinates


ROOT = Path(__file__).resolve().parents[1]
FIELDS = ("name", "startedBy", "finishedBy", "requiredLevel", "questLevel", "requiredRaces",
          "requiredClasses", "objectivesText", "triggerEnd", "objectives", "sourceItemId",
          "preQuestGroup", "preQuestSingle", "childQuests", "inGroupWith", "exclusiveTo",
          "zoneOrSort", "requiredSkill", "requiredMinRep", "requiredMaxRep", "requiredSourceItems",
          "nextQuestInChain", "questFlags", "specialFlags", "parentQuest", "reputationReward",
          "breadcrumbForQuestId", "breadcrumbs", "extraObjectives", "requiredSpell",
          "requiredSpecialization", "requiredMaxLevel", "availableUntilCompleted",
          "availableStartingWith", "requiredRanks", "disabledByQuest", "requiredItemConditions")
SOURCE_FIELDS = set(metadata_reader.FIELD_ORDER) | {"startedBy", "finishedBy", "zoneOrSort", "childQuests", "inGroupWith", "availableUntilCompleted", "triggerEnd", "extraObjectives"}
PRESERVED_FIELDS = ("triggerEnd", "childQuests", "inGroupWith", "extraObjectives", "requiredSpecialization",
                    "availableUntilCompleted", "availableStartingWith", "requiredRanks", "disabledByQuest")
# Ordinary starter lists audited for the first faction migration. Scripted
# letter distributors, event quests and disputed eligibility rules stay separate.
FACTION_STARTER_QUESTS = frozenset({687, 737, 1718, 1947, 1953, 2861, 5050, 7562, 8254})
TABLE_KEYS = {
    "quest_poi": ("QuestID", "id"), "quest_poi_points": ("QuestID", "Idx1", "Idx2"),
    "quest_template": ("ID",), "quest_template_addon": ("ID",), "item_template": ("entry",),
    "spell_dbc": ("ID",), "conditions": metadata_reader.CONDITION_KEY_COLUMNS,
    "disables": ("sourceType", "entry"),
    "creature_template": ("entry",), "gameobject_template": ("entry",), "factiontemplate_dbc": ("ID",),
    "smart_scripts": ("entryorguid", "source_type", "id", "link"),
    "areatrigger_involvedrelation": ("id", "quest"), "areatrigger": ("entry",),
    "areatrigger_scripts": ("entry",),
    "reference_loot_template": ("Entry", "Item"), "gameobject_loot_template": ("Entry", "Item"),
    "fishing_loot_template": ("Entry", "Item"), "item_loot_template": ("Entry", "Item"),
    "skinning_loot_template": ("Entry", "Item"), "pickpocketing_loot_template": ("Entry", "Item"),
    "creature_loot_template": ("Entry", "Item"),
    "waypoints": ("entry", "pointid"),
    "script_waypoint": ("entry", "pointid"),
    "creature": ("guid",),
    "gameobject": ("guid",),
    "npc_spellclick_spells": ("npc_entry", "spell_id"),
    "gossip_menu_option": ("MenuID", "OptionID"),
    "spell_script_names": ("spell_id", "ScriptName"),
    "spell_linked_spell": ("spell_trigger", "spell_effect", "type"),
    "spell_target_position": ("ID", "EffectIndex"), "outdoorpvp_template": ("TypeId",),
    "event_scripts": ("id", "delay", "command", "datalong", "datalong2", "dataint", "x", "y", "z", "o"),
    **{table: (("eventEntry", "id", "quest") if table.startswith("game_event_") else ("id", "quest"))
       for table in relation_reader.TARGET_TABLES},
}


def typed(value):
    if isinstance(value, (tuple, list)):
        return {f"n:{i}": typed(v) for i, v in enumerate(value, 1) if v is not None}
    if isinstance(value, dict):
        return {("n:" if type(k) is int else "s:") + str(k): typed(v) for k, v in value.items() if v is not None}
    return value


def guide_spell_fields(row):
    """Keep effect, focus and reagent inputs needed by source-derived guides."""
    # AC's custom spell_dbc names these columns without the Effect prefix.
    # Normalize SQL overrides before reading merged export/SQL spell fields,
    # retaining explicit zeros as overrides too.
    row = dict(row)
    for side in ("A", "B"):
        for index in range(1, 4):
            value = metadata_reader.get_numbered_spell_field(row, "ImplicitTarget" + side, index)
            if value is not None:
                row[f"EffectImplicitTarget{side}_{index}"] = value
    result = {f"{prefix}{i}": int(metadata_reader.get_numbered_spell_field(row, prefix, i) or 0)
              for prefix in ("Effect", "EffectMiscValue", "EffectMiscValueB", "EffectTriggerSpell", "EffectItemType", "EffectApplyAuraName",
                             "EffectImplicitTargetA", "EffectImplicitTargetB", "EffectBasePoints",
                             "EffectDieSides") for i in range(1, 4)}
    result.update({f"Reagent{i}": int(metadata_reader.get_numbered_spell_field(row, "Reagent", i) or 0)
                   for i in range(1, 9)})
    result["RequiresSpellFocus"] = int(row.get("RequiresSpellFocus") or 0)
    result["AreaGroupId"] = int(row.get("AreaGroupID", row.get("AreaGroupId", 0)) or 0)
    return result


def rotation_only_update(statement, table):
    if table != "gameobject":
        return False
    assignments, _where, matched = sql_reader.split_update_statement(statement, table)
    if not matched:
        return False
    values = sql_reader.split_sql_values(assignments)
    return bool(values) and all(re.fullmatch(
        r"\s*`?rotation[0-3]`?\s*=\s*(?:SIN|COS)\s*\(\s*`?orientation`?\s*/\s*2\s*\)\s*",
        value, re.IGNORECASE) for value in values)


def world_map_area_path(area_group_dbc):
    if area_group_dbc:
        path = Path(area_group_dbc).with_name("WorldMapArea.dbc")
        if path.is_file():
            return path


def load_world_map_areas(path):
    if not path:
        return {}
    data = path.read_bytes()
    if len(data) < 20 or data[:4] != b"WDBC":
        raise ValueError("Invalid WorldMapArea.dbc header")
    count, fields, size, strings = struct.unpack_from("<4I", data, 4)
    if not count or fields != 11 or size != 44 or len(data) != 20 + count * size + strings:
        raise ValueError("Invalid WotLK WorldMapArea.dbc layout")
    areas = {}
    for offset in range(20, 20 + count * size, size):
        key, map_id, zone = struct.unpack_from("<3I", data, offset)
        if key in areas:
            raise ValueError("Duplicate WorldMapArea.dbc ID")
        areas[key] = (map_id, zone)
    return areas


def project_event_poi(marker, point, zone_maps, areas):
    map_id = int(marker["MapID"])
    area_map, zone = areas.get(int(marker["WorldMapAreaId"]), (None, 0))
    if area_map != map_id or zone <= 0:
        return None
    ui = coordinates.zone_to_ui(zone, zone_maps)
    if (zone_maps["ui_map_data"].get(ui, {}).get("instance") != map_id
            and (map_id, zone) not in coordinates.ACORE_WORLD_RECT_OVERRIDES):
        return None
    return zone, coordinates.convert_world_to_zone(float(point["Y"]), float(point["X"]), zone, zone_maps, map_id=map_id)


def project_escort_endpoint(node, spawn, quest, zone_maps):
    """Use explicit geography, a verified floor, or one unambiguous outdoor zone."""
    map_id = int(spawn.get("map") or 0)
    zone = int(quest.get("QuestSortID") or 0)
    if zone <= 0:
        zone = int(spawn.get("zoneId") or spawn.get("zoneid") or 0)
    seen = set()
    while zone > 0 and not coordinates.zone_to_ui(zone, zone_maps):
        if zone in seen or zone not in zone_maps.get("subzone_parents", {}):
            return None, None
        seen.add(zone)
        zone = zone_maps["subzone_parents"][zone]
    x, y, z = (float(node[field]) for field in ("position_x", "position_y", "position_z"))
    floor, point = coordinates.resolve_wdm_instance_floor(y, x, z, map_id, zone_maps)
    if floor:
        return floor, point
    if zone > 0:
        ui = coordinates.zone_to_ui(zone, zone_maps)
        data = zone_maps["ui_map_data"].get(ui, {})
        if data.get("instance") != map_id and (map_id, zone) not in coordinates.ACORE_WORLD_RECT_OVERRIDES:
            return None, None
        point = coordinates.convert_world_to_zone(y, x, zone, zone_maps, map_id=map_id)
        if point:
            return zone, point
    return coordinates.resolve_transport_coordinate_zone(
        {"map": map_id, "position_x": x, "position_y": y}, zone_maps)


def source_signature(source, spell_sql, spell_table, tool_candidates=None, creature_sql=None, area_group_dbc=None):
    paths = {p.resolve() for table in TABLE_KEYS for p in sql_reader.source_sql_files(source, table)}
    paths.update(source / "data/sql/base/db_world" / f"{table}.sql" for table in TABLE_KEYS)
    paths.update(source / name for name in (
        "src/server/game/AI/SmartScripts/SmartScript.cpp", "src/server/game/AI/SmartScripts/SmartScriptMgr.h",
        "src/server/game/Spells/SpellInfo.cpp", "src/server/game/Spells/Spell.cpp", "src/server/game/Spells/SpellEffects.cpp",
        "src/server/game/Entities/Player/PlayerQuest.cpp", "src/server/game/Handlers/QuestHandler.cpp"))
    paths.add(source / "src/server/game/Handlers/MiscHandler.cpp")
    paths.add(source / "src/server/game/AI/SmartScripts/SmartAI.cpp")
    paths.update(source / path for path in script_events.CORE_SOURCE_FILES)
    paths.update(source / path for path in routes.CORE_SOURCE_FILES)
    paths.update(source / path for path in acquisition.CORE_SOURCE_FILES)
    paths.update(source / path for path in cpp_credits.CORE_SOURCE_FILES)
    paths.update(source / path for path in getattr(guides, "CORE_SOURCE_FILES", ()))
    paths.update(source / path for path in area_scripts.CORE_SOURCE_FILES)
    paths.update(source / path for path in smart_guides.CORE_SOURCE_FILES)
    paths.update(source / path for path in summon_guides.CORE_SOURCE_FILES)
    paths.update(source / path for path in classic_guides.CORE_SOURCE_FILES)
    paths.update(source / path for path in spell_guides.CORE_SOURCE_FILES)
    paths.update(cpp_events.source_files(source))
    for root in metadata_reader.get_excluded_module_sql_roots(source):
        paths.update(p.resolve() for p in root.rglob("*.sql"))
    revision = subprocess.run(["git", "-C", str(source), "rev-parse", "HEAD"], capture_output=True, text=True)
    readers = ("audit_acore_quest_sources.py", "acore_item_source_reader.py", "validate_acore_quest_metadata.py", "validate_acore_quest_relations.py",
                "acore_quest_compatibility.py", "acore_quest_guides.py", "acore_quest_guide_labels.py", "acore_quest_routes.py",
                "acore_quest_flight_guides.py", "acore_quest_cpp_events.py", "acore_quest_acquisition.py",
                "acore_quest_area_scripts.py",
                "acore_quest_smart_guides.py",
               "acore_quest_script_events.py",
               "acore_quest_cpp_credits.py",
               "acore_quest_summon_guides.py",
               "acore_quest_classic_guides.py", "acore_quest_spell_guides.py", "acore_cpp_geometry.py",
               "acore_scripted_geometry.py",
               "acore_item_compatibility.py",
               "acore_npc_source_reader.py")
    return {"version": 7, "sourceRoot": str(source), "includeModules": False,
            "toolCandidates": tool_candidates or {},
            "sourceRevision": revision.stdout.strip() if revision.returncode == 0 else None,
            "sourceFiles": {str(p.relative_to(source)): db_snapshot.file_hash(p) for p in sorted(paths)},
            "spellExport": {"path": str(spell_sql), "sha256": db_snapshot.file_hash(spell_sql), "table": spell_table},
            "summonGuideInputs": {name: {"path": str(path), "sha256": db_snapshot.file_hash(path)} if path else None
                                  for name, path in (("creatureExport", creature_sql), ("areaGroupDbc", area_group_dbc),
                                                     ("worldMapAreaDbc", world_map_area_path(area_group_dbc)))},
            "readers": {name: db_snapshot.file_hash(ROOT / "tools" / name) for name in readers},
            "mapInputs": {name: db_snapshot.file_hash(ROOT / name)
                          for name in ("Database/Zones/zoneTables.lua", "Compat/UiMapData.lua")},
            "extractor": hashlib.sha256((inspect.getsource(load_source) + inspect.getsource(guide_spell_fields) + inspect.getsource(typed)
                                         + inspect.getsource(build_relations) + inspect.getsource(missing_spell_references)
                                         + inspect.getsource(starter_teams) + inspect.getsource(script_quest_starters)
                                         + inspect.getsource(faction_reputation_rewards)
                                         + inspect.getsource(derive_child_quests)
                                         + repr(sorted(FACTION_STARTER_QUESTS))).encode()).hexdigest()}


def model_digest(saved):
    payload = {key: saved[key] for key in ("quests", "tableCoverage", "diagnostics", "disabledQuestIds", "moduleQuestIds", "spellCoverage")}
    payload["starterTeams"] = saved.get("starterTeams", {})
    payload["scriptQuestStarters"] = saved.get("scriptQuestStarters", {})
    payload["factionReputationRewards"] = saved.get("factionReputationRewards", {})
    if "addonQuestHandoffs" in saved:
        payload["addonQuestHandoffs"] = saved["addonQuestHandoffs"]
    if "addonPrevQuestCandidates" in saved:
        payload["addonPrevQuestCandidates"] = saved["addonPrevQuestCandidates"]
    if "objectiveCreditSources" in saved:
        payload["objectiveCreditSources"] = saved["objectiveCreditSources"]
    if "objectiveEventSources" in saved:
        payload["objectiveEventSources"] = saved["objectiveEventSources"]
    if "questGuides" in saved:
        payload["questGuides"] = saved["questGuides"]
    if "objectiveSpellSources" in saved:
        payload["objectiveSpellSources"] = saved["objectiveSpellSources"]
    # Proof maps use integer IDs in memory; JSON object keys reload as strings.
    # Normalize before sorting so fresh and cached models have the same digest.
    payload = json.loads(json.dumps(payload, ensure_ascii=True, allow_nan=False))
    return hashlib.sha256(json.dumps(payload, sort_keys=True, ensure_ascii=True, allow_nan=False,
                                     separators=(",", ":")).encode()).hexdigest()


def derive_child_quests(quests):
    """Reverse source parentQuest links (negative PrevQuestID), not ordinary chains.

    Questie's lifecycle uses childQuests for quests available while a parent is
    active. A positive completed prerequisite or NextQuestID is not that relation.
    """
    children = {int(key): [] for key in quests}
    for key, row in quests.items():
        quest_id = int(key)
        parent = row.get("s:parentQuest", 0)
        if type(parent) is not int or parent < 0 or parent == quest_id:
            raise ValueError(f"Quest {quest_id}: invalid active parent {parent}")
        if parent in children:
            children[parent].append(quest_id)
    return {str(key): typed(sorted(values)) for key, values in children.items()}


def preserved_field_inventory(records):
    """Report actual usage; an absent model column is not proof of impossibility."""
    result = {}
    for field in PRESERVED_FIELDS:
        present = {quest: row["s:" + field] for quest, row in records.items() if "s:" + field in row}
        populated = [quest for quest, value in present.items() if value not in (None, False, 0, {}, [])]
        result[field] = {"presentRecords": len(present), "populatedRecords": len(populated),
                         "questIds": sorted(populated), "sourceDerived": field in SOURCE_FIELDS}
    return result


def build_relations(rows, module_ids, disabled_ids):
    result = {}
    excluded = set(module_ids) | set(disabled_ids)
    for table, (side, kind) in relation_reader.TARGET_TABLES.items():
        for row in rows(table):
            quest, source_id = int(row.get("quest") or 0), int(row.get("id") or 0)
            if not quest or not source_id or quest in excluded:
                continue
            source_id = relation_reader.normalize_relation_source_id(kind, source_id)
            result.setdefault(quest, relation_reader.empty_relation())[side][kind].add(source_id)
    for row in rows("item_template"):
        quest = int(row.get("startquest") or row.get("StartQuest") or 0)
        if quest > 0 and quest not in excluded:
            result.setdefault(quest, relation_reader.empty_relation())["start"]["item"].add(int(row["entry"]))
    return result


def script_quest_starters(rows, templates):
    """Locate Ravenholdt letter distributors through their gossip action chains.

    Spell21100 creates item17126, which starts quest6681. This explicit script
    interpretation supplies map helpers, not additional server quest relations.
    """
    if 6681 not in templates:
        return {}
    scripts = [row for row in rows("smart_scripts") if int(row.get("source_type") or 0) == 0]
    by_npc = {}
    for row in scripts:
        by_npc.setdefault(int(row["entryorguid"]), {})[int(row["id"])] = row
    menus = {(int(row["SourceGroup"]), int(row["SourceEntry"])) for row in rows("conditions")
             if int(row.get("SourceTypeOrReferenceId") or 0) == 15
             and int(row.get("ConditionTypeOrReference") or 0) in (8, 9, 28)
             and int(row.get("ConditionValue1") or 0) == 6681}
    givers = set()
    for npc, actions in by_npc.items():
        if npc <= 0:
            continue
        for root in actions.values():
            if int(root.get("event_type") or 0) != 62 or (
                    int(root.get("event_param1") or 0), int(root.get("event_param2") or 0)) not in menus:
                continue
            action, visited = root, set()
            while action is not None:
                identifier = int(action["id"])
                if identifier in visited:
                    raise ValueError(f"Quest6681 letter NPC {npc}: cyclic gossip action chain")
                visited.add(identifier)
                if (int(action.get("action_type") or 0) == 11 and int(action.get("action_param1") or 0) == 21100
                        and int(action.get("target_type") or 0) == 7):
                    givers.add(npc)
                link = int(action.get("link") or 0)
                if link and link not in actions:
                    raise ValueError(f"Quest6681 letter NPC {npc}: missing linked gossip action {link}")
                action = actions.get(link) if link else None
    if not givers:
        raise ValueError("Quest6681 letter distributors are unavailable; review current SmartAI/gossip rules")
    return {"6681": sorted(givers)}


def faction_reputation_rewards(derived, rows, excluded):
    """Mirror Player::RewardReputation for the audited Hilary exception.

    The core picks the first template by ID for each reputation faction, then
    skips a reward if its EnemyGroup contains that player's team. New/changed
    rewards refresh here rather than being hidden by a permanent empty table.
    """
    if 3741 not in derived or 3741 in excluded:
        return {}
    first = {}
    for row in sorted(rows("factiontemplate_dbc"), key=lambda value: int(value["ID"])):
        first.setdefault(int(row.get("Faction") or 0), int(row.get("EnemyGroup") or 0))
    rewards = derived[3741]["reputationReward"]
    return {"3741": {team: typed([reward for reward in rewards if not first.get(int(reward[0]), 0) & mask])
                     for team, mask in (("Alliance", 2), ("Horde", 4))}}


def starter_teams(relations, rows, script_starters=None):
    """Filter only explicit opposite-team hostility, not neutral reputation.

    Match AC FactionTemplateEntry::IsHostileTo, including explicit relations.
    This is a faction map selection, not a replacement for quest eligibility,
    player reputation, conditions or scripted item-distribution helpers.
    """
    wanted = {npc for quest in FACTION_STARTER_QUESTS
              for npc in relations.get(quest, {}).get("start", {}).get("creature", ())}
    wanted.update(npc for givers in (script_starters or {}).values() for npc in givers)
    if not wanted:
        return {}
    creatures = {int(row["entry"]): row for row in rows("creature_template")}
    factions = {int(row["ID"]): row for row in rows("factiontemplate_dbc")}
    # The same player-race templates used by the NPC source reader. Differing
    # hostility within one team needs race-specific handling, not an approximation.
    player_templates = {"Alliance": (1, 3, 4, 115, 1629), "Horde": (2, 5, 6, 116, 1610)}
    for anchors in player_templates.values():
        if any(anchor not in factions for anchor in anchors):
            raise ValueError("Quest starters: missing player faction templates")

    def hostile(template, player):
        faction = int(player.get("Faction") or 0)
        if faction:
            if any(int(template.get(f"Enemies_{i}") or 0) == faction for i in range(1, 5)):
                return True
            if any(int(template.get(f"Friend_{i}") or 0) == faction for i in range(1, 5)):
                return False
        return bool(int(template["EnemyGroup"]) & int(player["FactionGroup"]))

    result = {}
    for npc in sorted(wanted):
        template = creatures.get(npc)
        faction = factions.get(int(template.get("faction") or 0)) if template else None
        if faction is None or "EnemyGroup" not in faction:
            raise ValueError(f"Quest starter NPC {npc}: missing source faction hostility data")
        teams = 0
        for team, bit in (("Alliance", 1), ("Horde", 2)):
            reactions = {hostile(faction, factions[anchor]) for anchor in player_templates[team]}
            if len(reactions) != 1:
                raise ValueError(f"Quest starter NPC {npc}: race-specific hostility within {team}; review eligibility")
            if reactions == {False}:
                teams |= bit
        if not teams:
            raise ValueError(f"Quest starter NPC {npc}: hostile to both teams; review scripted eligibility")
        result[str(npc)] = teams
    return result


def missing_spell_references(missing_ids, items, quests):
    """Separate unresolved spells on arbitrary items from quest source-item uses."""
    missing_ids = set(missing_ids)
    item_spells = metadata_reader.build_item_use_spell_map({int(row["entry"]): row for row in items})
    references = []
    for spell_id in sorted(missing_ids):
        affected = {item_id for item_id, spells in item_spells.items() if spell_id in spells}
        source_quests, start_quests, required_quests = set(), set(), set()
        for row in quests:
            quest_id = int(row["ID"])
            if any(int(row.get(f"ItemDrop{i}") or 0) in affected for i in range(1, 5)):
                source_quests.add(quest_id)
            if int(row.get("StartItem") or 0) in affected:
                start_quests.add(quest_id)
            if any(int(row.get(f"RequiredItemId{i}") or 0) in affected for i in range(1, 7)):
                required_quests.add(quest_id)
        references.append({"spellId": spell_id,
                           "items": [{"itemId": int(row["entry"]), "name": row.get("name", "")}
                                     for row in items if int(row["entry"]) in affected],
                           "requiredSourceItemQuestIds": sorted(source_quests),
                           "startItemQuestIds": sorted(start_quests), "requiredItemQuestIds": sorted(required_quests)})
    return references


def derive_addon_quest_handoffs(rows):
    """Find SQL rows where NextQuestID and the successor's PrevQuestID agree."""
    by_id = {int(row["ID"]): row for row in rows}
    handoffs = {}
    for quest_id, row in by_id.items():
        successor = int(row.get("NextQuestID") or 0)
        if (successor and successor != quest_id and successor in by_id
                and int(by_id[successor].get("PrevQuestID") or 0) == quest_id):
            handoffs[str(quest_id)] = successor
    return handoffs


def derive_prev_quest_candidates(rows):
    """Find completed-quest prerequisites whose parent declares no NextQuestID."""
    outgoing = {int(row["ID"]): int(row.get("NextQuestID") or 0) for row in rows}
    candidates = {}
    for row in rows:
        child = int(row["ID"])
        parent = int(row.get("PrevQuestID") or 0)
        if parent > 0 and parent != child and not outgoing.get(parent):
            candidates[str(child)] = parent
    return candidates


def load_source(source, spell_sql, spell_table, signature, cache, refresh=False, tool_candidates=None,
                creature_sql=None, area_group_dbc=None):
    if cache.exists() and not refresh:
        saved = json.loads(cache.read_text(encoding="utf-8"))
        if saved.get("signature") == signature:
            if saved.get("modelSha256") != model_digest(saved):
                raise ValueError("Quest cache checksum mismatch; use --refresh-source")
            print(f"Using validated quest source cache: {cache}", flush=True)
            return saved
    tables, coverage, skipped_statements, rotation_updates = {}, {}, [], []
    spell_coverage = {}
    script_spell_items = {}
    complete_spells = {}
    original_rows, original_statements = sql_reader.load_row_table, sql_reader.load_sql_statements
    original_table = metadata_reader.load_acore_sql_table
    current_file = {"path": None}

    def statements(path):
        current_file["path"] = Path(path).resolve()
        return original_statements(path)

    def trace_mutation(name, original):
        def replay(statement, table, *args, **kwargs):
            if name == "apply_multirow_update" and rotation_only_update(statement, table):
                rotation_updates.append({"table": table, "statementSha256": hashlib.sha256(statement.encode()).hexdigest()})
                return 0
            skipped = original(statement, table, *args, **kwargs)
            if skipped:
                path = current_file["path"]
                skipped_statements.append({"table": table, "operation": name.removeprefix("apply_multirow_"),
                                           "file": str(path.relative_to(source)) if path and path.is_relative_to(source) else str(path),
                                           "skippedCount": skipped, "statement": statement[:4000],
                                           "statementTruncated": len(statement) > 4000,
                                           "statementSha256": hashlib.sha256(statement.encode()).hexdigest()})
            return skipped
        return replay

    def rows(table):
        if table not in tables:
            print(f"Reading {table}...", flush=True)
            if table == "conditions":
                # Every condition primary-key column is NOT NULL DEFAULT 0 in
                # AC's schema. Apply those defaults only for omitted columns;
                # explicit NULL must still fail rather than becoming zero.
                values, skipped = original_rows(source, table, TABLE_KEYS[table], False,
                                                column_defaults={column: 0 for column in TABLE_KEYS[table]})
            else:
                values, skipped = original_rows(source, table, TABLE_KEYS[table], False)
            tables[table] = values
            coverage[table] = {"rows": len(values), "skippedMutations": skipped}
        return tables[table]

    def keyed(root, table, base_file_override=None, key_column="ID", include_modules=False, wanted_keys=None):
        if include_modules:
            raise ValueError("Quest audit must not include module SQL")
        if base_file_override is not None:
            if Path(base_file_override).resolve() != spell_sql or table != spell_table:
                raise ValueError("Unexpected quest audit SQL export")
            if wanted_keys is not None and any(int(row["ID"]) == 6681 for row in rows("quest_template")):
                wanted_keys = set(wanted_keys) | {21100}
            exported = original_table(root, table, base_file_override, key_column=key_column)
            sql_spells = {int(row["ID"]): row for row in rows("spell_dbc")}
            # Numeric SQL spell overrides, including zeros, supersede the DBC.
            for spell_id, row in sql_spells.items():
                exported[spell_id] = {**exported.get(spell_id, {}), **row}
            for spell_id, spell_row in exported.items():
                complete_spells[spell_id] = guide_spell_fields(spell_row)
            wanted = set(wanted_keys or ())
            spell = exported.get(21100, {})
            script_spell_items[21100] = sorted({metadata_reader.get_numbered_spell_field(spell, "EffectItemType", i)
                                               for i in range(1, 4)
                                               if metadata_reader.get_numbered_spell_field(spell, "Effect", i) in (24, 157)})
            spell_coverage.update({"requestedSpellIds": len(wanted), "resolvedRequestedSpellIds": len(wanted & set(exported)),
                                   "missingRequestedSpellIds": sorted(wanted - set(exported)), "sqlRows": len(sql_spells)})
            return {key: value for key, value in exported.items() if wanted_keys is None or key in wanted}
        return {int(row[key_column]): copy.deepcopy(row) for row in rows(table)}

    with ExitStack() as stack:
        stack.enter_context(patch.object(sql_reader, "load_sql_statements", statements))
        for name in ("apply_multirow_insert", "apply_multirow_delete", "apply_multirow_update"):
            stack.enter_context(patch.object(sql_reader, name, trace_mutation(name, getattr(sql_reader, name))))
        stack.enter_context(patch.object(metadata_reader, "load_acore_sql_table", keyed))
        stack.enter_context(patch.object(metadata_reader, "load_acore_conditions", lambda root: copy.deepcopy(rows("conditions"))))
        derived = metadata_reader.derive_acore_metadata(source, spell_sql=spell_sql, spell_table=spell_table)
        module_ids = metadata_reader.load_module_created_quest_ids(source)
        disabled_ids = {int(row["entry"]) for row in rows("disables") if int(row.get("sourceType") or 0) == 1}
        relations = build_relations(rows, module_ids, disabled_ids)
        templates = {int(row["ID"]): row for row in rows("quest_template")}
        eligible_templates = {key: row for key, row in templates.items() if key not in disabled_ids and key not in module_ids}
        if 6681 in eligible_templates and 17126 not in script_spell_items.get(21100, []):
            raise ValueError("Quest6681: spell21100 no longer creates item17126; review letter-distribution helpers")
        script_starters = script_quest_starters(rows, eligible_templates)
        faction_rewards = faction_reputation_rewards(derived, rows, disabled_ids | module_ids)
        spell_coverage["scriptItemSpells"] = {str(key): value for key, value in script_spell_items.items() if value}
        teams = starter_teams(relations, rows, script_starters)
        spell_coverage["missingSpellReferences"] = missing_spell_references(
            spell_coverage.get("missingRequestedSpellIds", []), rows("item_template"), list(templates.values()))
        escort_paths = {int(row["entry"]) for row in rows("waypoints")}
        credit_sources = compatibility.build_credit_sources(
            rows("creature_template"), rows("gameobject_template"), rows("smart_scripts"), complete_spells,
            creature_spawns=rows("creature"), escort_paths=escort_paths)
        cpp_credit_proofs = cpp_credits.collect(source, rows("creature_template"), rows("gameobject_template"))
        for credit, actors in cpp_credit_proofs["credits"].items():
            credit_sources[credit] = [list(actor) for actor in sorted(
                {tuple(actor) for actor in credit_sources.get(credit, ())} | {tuple(actor) for actor in actors})]
        event_sources = compatibility.build_event_sources(
            rows("creature_template"), rows("gameobject_template"), rows("smart_scripts"),
            creature_spawns=rows("creature"), escort_paths=escort_paths)
        scripted = script_events.collect(rows("creature_template"), rows("smart_scripts"), complete_spells,
                                         quest_templates=templates, creature_spawns=rows("creature"))
        for destination, additions in ((credit_sources, scripted["credits"]), (event_sources, scripted["events"])):
            for identity, actors in additions.items():
                destination[identity] = [list(actor) for actor in sorted(
                    {tuple(actor) for actor in destination.get(identity, ())} | {tuple(actor) for actor in actors})]
        cpp = cpp_events.collect(source, rows("creature_template"), rows("gameobject_template"))
        for quest, actors in cpp["events"].items():
            event_sources[quest] = [list(actor) for actor in sorted(
                {tuple(actor) for actor in event_sources.get(quest, ())} | {tuple(actor) for actor in actors})]
        groups = compatibility.derive_in_group_with(derived, rows("quest_template_addon"))
        availability = compatibility.source_available_until_completed(rows("conditions"))
        zone_maps = coordinates.parse_zone_maps(ROOT)

        def project_trigger(trigger, quest):
            placement = {"map": int(trigger["map"]), "position_x": float(trigger["x"]),
                         "position_y": float(trigger["y"]), "position_z": float(trigger["z"]),
                         "zoneId": max(0, int(quest.get("QuestSortID") or 0))}
            return coordinates.resolve_coordinate_zone(placement, zone_maps)

        area_script_proofs = area_scripts.collect(source, rows("areatrigger_scripts"), rows("smart_scripts"), rows("conditions"))
        area_script_credits = []
        for proof in area_script_proofs["credits"]:
            if int(derived.get(proof["questId"], {}).get("specialFlags") or 0) & 2:
                area_script_credits.append(proof)
            else:
                area_script_proofs["omissions"].append({**proof, "reason": "questDoesNotRequireExplorationEvent"})
        area_guides = guides.derive_area_guide_packet(
            eligible_templates, rows("areatrigger_involvedrelation"), rows("areatrigger"), project_trigger,
            rows("areatrigger_scripts"), smart_scripts=rows("smart_scripts"),
            script_credits=area_script_credits)
        area_guides["omissions"].extend(area_script_proofs["omissions"])

        escort_guides = guides.derive_escort_guide_packet(
            eligible_templates, rows("creature_template"), rows("smart_scripts"), rows("waypoints"),
            rows("creature"), lambda node, spawn, quest: project_escort_endpoint(node, spawn, quest, zone_maps),
            rows("conditions"), {quest: int(fields.get("specialFlags") or 0) for quest, fields in derived.items()})
        cpp_escort_guides = guides.derive_cpp_escort_guide_packet(
            eligible_templates, rows("creature_template"), cpp, rows("script_waypoint"), rows("creature"),
            lambda node, spawn, quest: project_escort_endpoint(node, spawn, quest, zone_maps),
            {quest: int(fields.get("specialFlags") or 0) for quest, fields in derived.items()})
        cpp_destinations = guides.derive_cpp_destination_guide_packet(
            eligible_templates, rows("creature_template"), cpp, rows("creature"),
            lambda node, spawn, quest: project_escort_endpoint(node, spawn, quest, zone_maps),
            {quest: int(fields.get("specialFlags") or 0) for quest, fields in derived.items()})
        smart_locations = smart_guides.derive(
            eligible_templates, rows("creature_template"), rows("gameobject_template"), rows("smart_scripts"),
            rows("waypoints"), rows("creature"),
            lambda node, spawn, quest: project_escort_endpoint(node, spawn, quest, zone_maps),
            rows("conditions"), {quest: int(fields.get("specialFlags") or 0) for quest, fields in derived.items()},
            gameobject_spawns=rows("gameobject"), spells=complete_spells)
        smart_quests = set(smart_locations["guides"]) | {proof["questId"] for proof in smart_locations["interactions"]}
        for proof in smart_locations["evidence"]:
            if proof["questId"] in smart_quests:
                key = str(proof["questId"])
                event_sources[key] = [list(actor) for actor in sorted(
                    {tuple(actor) for actor in event_sources.get(key, ())} | {tuple(proof["actor"])})]
        interactions = guides.derive_interaction_guide_packet(
            eligible_templates, rows("creature_template"), rows("gameobject_template"),
            cpp.get("interactionCredits", []) + smart_locations["interactions"]
            + [{**proof, "creditActor": proof["actor"], "actor": ["monster", proof["destinationNpcId"]]}
               for proof in cpp.get("followerDestinations", [])],
            rows("creature"), rows("gameobject"),
            lambda node, spawn, quest: project_escort_endpoint(node, spawn, quest, zone_maps),
            {quest: int(fields.get("specialFlags") or 0) for quest, fields in derived.items()})
        escort_guides = guides.combine_location_guide_packets(
            [escort_guides, cpp_escort_guides, cpp_destinations, smart_locations, interactions], event_sources)
        for quest_id in set(escort_guides["guides"]) & set(area_guides["guides"]):
            del escort_guides["guides"][quest_id]
            escort_guides["omissions"].append({"questId": quest_id, "reason": "existingAreaTriggerGuide"})
        references = {}
        for loot in rows("reference_loot_template"):
            references.setdefault(int(loot["Entry"]), []).append(loot)
        object_templates = {int(row["entry"]): row for row in rows("gameobject_template")}
        container_items = sql_reader.add_item_sources_from_loot(
            rows("gameobject_loot_template"), references,
            sql_reader.build_gameobject_loot_source_map(object_templates))
        container_sources = {str(item): {"objectDrops": sorted(actors)} for item, actors in container_items.items()}
        item_templates = {int(row["entry"]): row for row in rows("item_template")}
        extra_guides = guides.derive_extra_guide_packet(
            eligible_templates, item_templates, object_templates, complete_spells, rows("conditions"),
            rows("smart_scripts"), container_sources, rows("creature_template"),
             npc_spellclick_rows=rows("npc_spellclick_spells"), quest_relations=relations,
            gossip_options=rows("gossip_menu_option"), spell_scripts=rows("spell_script_names"), source_root=source,
            linked_spells=rows("spell_linked_spell"), waypoints=rows("waypoints"),
            creature_spawns=rows("creature"), gameobject_spawns=rows("gameobject"))
        summon_spawns = None
        if creature_sql:
            summon_spawns, skipped = coordinates.load_rows_from_sql_file(creature_sql, "creature", ("guid",))
            if skipped:
                raise ValueError("Quest summon-guide creature export has skipped SQL mutations")
            coverage["summon_guide_creature_export"] = {"rows": len(summon_spawns), "skippedMutations": skipped}
        if 10909 in eligible_templates:
            summon_guides.validate_source(source)
        area_groups = summon_guides.load_area_groups(area_group_dbc) if area_group_dbc else {}
        summon_locations = summon_guides.derive(
            eligible_templates, item_templates, complete_spells, rows("smart_scripts"), rows("conditions"),
            summon_spawns, area_groups,
            lambda spawn, quest: project_escort_endpoint(spawn, spawn, quest, zone_maps))
        for quest_id, additions in summon_locations["guides"].items():
            selected = extra_guides["guides"].setdefault(quest_id, {})
            for value in additions.values():
                selected[f"n:{max((int(k[2:]) for k in selected), default=0) + 1}"] = value
        extra_guides["evidence"].extend(summon_locations["evidence"])
        extra_guides["omissions"].extend(summon_locations["omissions"])
        classic_locations = classic_guides.derive(
            eligible_templates, item_templates, complete_spells, rows("smart_scripts"), rows("conditions"),
            rows("creature_template"), object_templates, rows("spell_script_names"), source_root=source)
        source_locations = spell_guides.derive(
            eligible_templates, item_templates, complete_spells, rows("smart_scripts"), rows("conditions"),
            rows("creature_template"), object_templates, summon_spawns or rows("creature"), rows("gameobject"),
            rows("event_scripts"), credit_sources,
            lambda spawn, quest: project_escort_endpoint(spawn, spawn, quest, zone_maps),
            existing_guides={**extra_guides["guides"], **classic_locations["guides"]},
            source_root=source, area_groups=area_groups)
        for packet in (classic_locations, source_locations):
            for quest_id, additions in packet["guides"].items():
                selected = extra_guides["guides"].setdefault(quest_id, {})
                for value in additions.values():
                    if value not in selected.values():
                        selected[f"n:{max((int(k[2:]) for k in selected), default=0) + 1}"] = value
            extra_guides["evidence"].extend(packet["evidence"])
            extra_guides["omissions"].extend(packet["omissions"])
        guides.append_interaction_hints(extra_guides, interactions["interactions"],
                                       set(area_guides["guides"]) | set(escort_guides["guides"]))
        guides.append_fishing_hints(extra_guides, eligible_templates, item_templates,
                                    rows("fishing_loot_template"), rows("reference_loot_template"), rows("item_loot_template"),
                                    rows("gameobject_template"), rows("gameobject_loot_template"))
        covered = set(area_guides["guides"]) | set(escort_guides["guides"])
        if 11516 in eligible_templates and 11516 not in covered:
            event, hint, proof = summon_guides.living_flare(
                eligible_templates[11516], item_templates.get(34253, {}),
                {int(row["entry"]): row for row in rows("creature_template")}, complete_spells,
                rows("smart_scripts"), rows("conditions"), summon_spawns,
                lambda spawn, quest: project_escort_endpoint(spawn, spawn, quest, zone_maps))
            area_guides["guides"][11516] = event
            area_guides["evidence"].append(proof)
            hints = extra_guides["guides"].setdefault(11516, {})
            if hint not in hints.values():
                hints[f"n:{len(hints) + 1}"] = hint
                extra_guides["evidence"].append(proof)
        world_areas = load_world_map_areas(world_map_area_path(area_group_dbc))
        npcs = {int(r["entry"]): r for r in rows("creature_template")}
        project = lambda marker, point: project_event_poi(marker, point, zone_maps, world_areas)
        sites = guides.scripted_event_sites(
            source, relations, event_sources, npcs,
            object_templates, rows("smart_scripts"), summon_spawns or rows("creature"), rows("gameobject"))
        poi_guides = guides.event_pois(
            eligible_templates, derived, rows("quest_poi"), rows("quest_poi_points"),
            covered | set(extra_guides["guides"]),
            project,
            event_sources, summon_spawns or (), sites)
        routes.extend(source, rows, eligible_templates, derived, relations, npcs, item_templates, complete_spells,
                      summon_spawns or rows("creature"), project,
                      lambda s, q: project_escort_endpoint(s, s, q, zone_maps), covered, extra_guides, poi_guides,
                      area_groups=area_groups)
        acquisition.extend(source, rows, eligible_templates, derived, relations, npcs, object_templates,
                           item_templates, complete_spells, summon_spawns or (),
                           lambda s, q: project_escort_endpoint(s, s, q, zone_maps),
                           covered | set(poi_guides["guides"]), extra_guides)
        tool_index = compatibility.build_required_tool_index(item_templates, complete_spells)
    quests, tool_evidence = {}, {}
    for quest_id, fields in sorted(derived.items()):
        row = {}
        for field in metadata_reader.FIELD_ORDER:
            value = fields[field]
            if field == "objectives":
                value = metadata_reader.raw_objectives_from_normalized(value)
            row["s:" + field] = typed(value)
        if fields.get("_preQuestGroupAlternatives"):
            row["s:preQuestGroupAlternatives"] = typed(fields["_preQuestGroupAlternatives"])
        relation = relations.get(quest_id, relation_reader.empty_relation())
        for field, side in (("startedBy", "start"), ("finishedBy", "end")):
            row["s:" + field] = typed({i: sorted(relation[side][kind]) for i, kind in enumerate(("creature", "object", "item"), 1)
                                      if kind in relation[side] and relation[side][kind]})
        if quest_id in templates:
            row["s:zoneOrSort"] = int(templates[quest_id].get("QuestSortID") or 0)
            row["s:objectives"] = compatibility.source_objectives_with_reputation(row["s:objectives"], templates[quest_id])
        row["s:inGroupWith"] = groups[str(quest_id)]
        row["s:availableUntilCompleted"] = availability.get(str(quest_id), 0)
        if quest_id in area_guides["guides"]:
            row["s:triggerEnd"] = area_guides["guides"][quest_id]
        elif quest_id in escort_guides["guides"]:
            row["s:triggerEnd"] = escort_guides["guides"][quest_id]
        elif quest_id in poi_guides["guides"]:
            row["s:triggerEnd"] = poi_guides["guides"][quest_id]
        if quest_id in extra_guides["guides"]:
            row["s:extraObjectives"] = extra_guides["guides"][quest_id]
            clean_guide_labels(row["s:extraObjectives"], templates.get(quest_id, {}), item_templates, npcs, object_templates)
        if quest_id in templates:
            tool_proof = compatibility.derive_required_tool_items(
                templates[quest_id], item_templates, complete_spells,
                (tool_candidates or {}).get(str(quest_id), ()), index=tool_index, with_reasons=True)
            row["s:requiredSourceItems"] = typed(tool_proof["items"])
            if tool_proof["reasons"]:
                tool_evidence[str(quest_id)] = tool_proof
        quests[str(quest_id)] = row
    for key, children in derive_child_quests(quests).items():
        quests[key]["s:childQuests"] = children
    if source_signature(source, spell_sql, spell_table, tool_candidates, creature_sql, area_group_dbc) != signature:
        raise ValueError("Quest source inputs changed during extraction")
    unresolved_source_spells = [row["spellId"] for row in spell_coverage["missingSpellReferences"] if row["requiredSourceItemQuestIds"]]
    if rotation_updates:
        coverage["gameobject"]["ignoredRotationOnlyUpdates"] = rotation_updates
    saved = {"signature": signature, "quests": quests, "tableCoverage": coverage,
             "diagnostics": {"skippedSqlMutations": skipped_statements,
                             "missingRequiredSourceItemSpellIds": unresolved_source_spells},
             "disabledQuestIds": sorted(disabled_ids), "moduleQuestIds": sorted(module_ids), "spellCoverage": spell_coverage,
             "starterTeams": teams, "scriptQuestStarters": script_starters,
             "addonQuestHandoffs": derive_addon_quest_handoffs(rows("quest_template_addon")),
             "addonPrevQuestCandidates": derive_prev_quest_candidates(rows("quest_template_addon")),
             "factionReputationRewards": faction_rewards, "objectiveCreditSources": credit_sources,
              "objectiveEventSources": event_sources,
              "questGuides": {"version": 1, "area": area_guides, "escort": escort_guides, "extra": extra_guides,
                               "eventPois": poi_guides, "cppEvents": cpp, "cppCredits": cpp_credit_proofs,
                               "scriptEvents": scripted, "requiredTools": tool_evidence},
              "objectiveSpellSources": {str(key): row for key, row in complete_spells.items()
                                        if any(metadata_reader.get_numbered_spell_field(row, "Effect", i) == 16
                                               for i in (1, 2, 3))}}
    saved["modelSha256"] = model_digest(saved)
    shared.write_json(cache, saved)
    return saved


def empty_table(value):
    return isinstance(value, dict) and all(empty_table(v) for v in value.values())


def representation_only(field, actual, expected):
    kind = metadata_reader.FIELD_KIND.get(field)
    if field in {"startedBy", "finishedBy", "childQuests", "inGroupWith"} or kind not in ("int", "string", None):
        return (actual is shared.ABSENT or actual is False or empty_table(actual)) and empty_table(expected)
    if kind == "string":
        return actual is shared.ABSENT and expected == ""
    return actual is shared.ABSENT and type(expected) in (int, float) and expected == 0


def compare_fields(baseline, source, fields):
    reports = {}
    for field in fields:
        counts, differences = Counter(), []
        key = "s:" + field
        for quest_id, current in sorted(baseline.items()):
            if quest_id not in source:
                counts["missingSourceTemplate"] += 1
                continue
            raw = source[quest_id]
            actual, expected = current.get(key, shared.ABSENT), raw.get(key, shared.ABSENT)
            if field not in SOURCE_FIELDS or expected is shared.ABSENT:
                counts["unavailableInSource"] += 1
                if actual is shared.ABSENT:
                    continue
                status = "unavailableInSource"
            elif shared.same_value(actual, expected):
                counts["exactMatches"] += 1
                continue
            elif representation_only(field, actual, expected):
                counts["representationOnly"] += 1
                continue
            else:
                status = "valueDifferences"
                counts[status] += 1
            differences.append({"questId": quest_id, "name": raw.get("s:name"), "status": status,
                                "snapshotPresent": actual is not shared.ABSENT, "sourcePresent": expected is not shared.ABSENT,
                                "snapshot": None if actual is shared.ABSENT else actual,
                                "source": None if expected is shared.ABSENT else expected})
        reports[field] = {"counts": dict(counts), "differences": differences}
    return reports


def main(argv=None):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--snapshot", type=Path, required=True)
    parser.add_argument("--acore-source", type=Path, default=Path("P:/AC/source"))
    parser.add_argument("--spell-sql", type=Path, required=True)
    parser.add_argument("--creature-sql", type=Path)
    parser.add_argument("--area-group-dbc", type=Path)
    parser.add_argument("--spell-table", default="spell")
    parser.add_argument("--source-cache", type=Path, default=Path("tools/reports/acore_quest_source_model.json"))
    parser.add_argument("--report", type=Path, default=Path("tools/reports/acore_quest_source_audit.json"))
    parser.add_argument("--refresh-source", action="store_true")
    args = parser.parse_args(argv)
    source, spell_sql = args.acore_source.resolve(), args.spell_sql.resolve()
    creature_sql = args.creature_sql.resolve() if args.creature_sql else None
    area_group_dbc = args.area_group_dbc.resolve() if args.area_group_dbc else None
    report, cache = (shared.local_output(ROOT, p) for p in (args.report, args.source_cache))
    if report == cache or args.snapshot.resolve() in (report, cache):
        raise ValueError("Report, cache and snapshot must use different paths")
    snapshot_sha = db_snapshot.file_hash(args.snapshot)
    print("Validating snapshot and quest contexts...", flush=True)
    baseline, fields, overrides, metadata = shared.read_static_records(args.snapshot, ROOT, "quest")
    if tuple(fields) != FIELDS:
        raise ValueError("Unexpected quest schema; review field coverage")
    signature = source_signature(source, spell_sql, args.spell_table, creature_sql=creature_sql, area_group_dbc=area_group_dbc)
    saved = load_source(source, spell_sql, args.spell_table, signature, cache, args.refresh_source,
                        creature_sql=creature_sql, area_group_dbc=area_group_dbc)
    model = {int(key): row for key, row in saved["quests"].items()}
    data = {"snapshotSha256": snapshot_sha, "sourceInputs": signature,
            "counts": {"snapshotQuests": len(baseline), "sourceQuests": len(model), "schemaFields": len(fields),
                       "sourceFields": len(SOURCE_FIELDS), "unsupportedFields": len(set(fields) - SOURCE_FIELDS)},
            "unsupportedFields": [field for field in fields if field not in SOURCE_FIELDS],
            "preservedFieldAudit": preserved_field_inventory(baseline),
            "fields": compare_fields(baseline, model, fields), "runtimeOverrides": overrides,
            "snapshotOnlyIds": sorted(set(baseline) - set(model)), "sourceOnlyIds": sorted(set(model) - set(baseline)),
            **{key: saved[key] for key in ("tableCoverage", "diagnostics", "disabledQuestIds", "moduleQuestIds", "spellCoverage")},
            "limitations": ["Audit only; source differences are not approved data changes.",
                            "Derived metadata uses existing quest rules with the shared SQL replay reader; skipped mutations are reported.",
                            "Questie display helpers, event triggers and custom availability fields require explicit compatibility coverage.",
                            "Raw starter/ender relations exclude disabled and module-created quests; manual script-specific relation overrides are not applied.",
                            "Race masks are raw quest metadata; NPC friendliness inference and protected legacy overrides are not applied.",
                            "Objectives contain SQL target IDs, not complete script-driven display targets or Questie helper metadata.",
                            "Spell export uses the existing metadata loader with numeric SQL spell overrides; arbitrary scripts and pending updates are outside the model."]}
    if source_signature(source, spell_sql, args.spell_table, creature_sql=creature_sql, area_group_dbc=area_group_dbc) != signature:
        raise ValueError("Quest source inputs changed during audit")
    if db_snapshot.file_hash(args.snapshot) != snapshot_sha or any(
            db_snapshot.file_hash(ROOT / name) != digest for name, digest in metadata["sources"].items()):
        raise ValueError("Snapshot or addon changed during audit")
    shared.write_json(report, data)
    summary = {key: data[key] for key in ("counts", "unsupportedFields", "tableCoverage", "spellCoverage")}
    summary["spellCoverage"] = {key: len(value) if isinstance(value, list) else value
                                for key, value in saved["spellCoverage"].items()}
    summary["fields"] = {field: row["counts"] for field, row in data["fields"].items()}
    summary["diagnostics"] = {key: len(value) for key, value in data["diagnostics"].items()}
    summary["preservedFieldAudit"] = {field: {k: v for k, v in row.items() if k != "questIds"}
                                      for field, row in data["preservedFieldAudit"].items()}
    summary.update({"snapshotOnlyQuests": len(data["snapshotOnlyIds"]), "sourceOnlyQuests": len(data["sourceOnlyIds"]),
                    "disabledQuests": len(data["disabledQuestIds"]), "moduleQuests": len(data["moduleQuestIds"])})
    print(json.dumps(summary, indent=2))
    print(f"Report: {report}")
    return 0


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (ValueError, OSError, EOFError, KeyError, TypeError) as exc:
        raise SystemExit(f"Quest source audit failed: {exc}")
