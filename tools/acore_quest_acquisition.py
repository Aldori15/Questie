"""Quest-specific acquisition sites that are not ordinary item drops."""
import math
import re

from acore_cpp_geometry import _compact, _integer
from acore_item_compatibility import number
from acore_quest_guide_labels import describe_guide
from acore_quest_guides import _point
from acore_quest_routes import _code, _matches
from acore_scripted_geometry import typed


PLAGUELANDS = "src/server/scripts/EasternKingdoms/zone_western_plaguelands.cpp"
AREAS = "src/server/game/Maps/AreaDefines.h"
SILITHUS = "src/server/scripts/Kalimdor/zone_silithus.cpp"
CORE_SOURCE_FILES = (PLAGUELANDS, AREAS, SILITHUS)


def _direct_loot(rows, table, wanted):
    return {(number(r, "Entry"), number(r, "Item")) for r in rows(table)
            if number(r, "Item") in wanted and not number(r, "Reference")
            and number(r, "LootMode") & 1 and float(r.get("Chance") or 0) > 0}


def _wind_stones(source, rows, npcs, objects, spells, loot):
    if not (source / SILITHUS).is_file():
        return
    script = (source / SILITHUS).read_text(encoding="utf-8-sig")
    code = _compact(script)
    if "go->SummonCreature(npc,go->GetPositionX(),go->GetPositionY(),go->GetPositionZ()," not in code:
        return
    placed = {number(r, "id") for r in rows("gameobject") if _matches(r, map=1, phaseMask=1)}
    for tier, menu, item in (("TEMPLAR", "LESSER_WS", 20513), ("DUKE", "WS", 20514), ("ROYAL", "GREATER_WS", 20515)):
        branch = code.partition(f"if(sender==GOSSIPID_{menu})")[2].split("elseif(sender==", 1)[0]
        names = [f"NPC_{tier}_{element}" for element in ("WATER", "FIRE", "EARTH", "AIR")]
        if f"SummonNPC(me,player,RAND({','.join(names)}),SPELL_{tier}_RANDOM)" not in branch:
            continue
        spell = _integer(script, f"SPELL_{tier}_RANDOM")
        actors = [_integer(script, name) for name in names]
        if (not number(spells.get(spell, {}), "EffectTriggerSpell1")
                or not all((number(npcs.get(actor, {}), "lootid"), item) in loot for actor in actors)):
            continue
        gossip = _integer(script, "GOSSIPID_" + menu)
        stones = sorted(entry for entry, obj in objects.items() if entry in placed
                        and obj.get("ScriptName") == "go_wind_stone" and _matches(obj, type=2, Data3=gossip))
        if not stones:
            continue
        stone = ("object", stones[0], objects[stones[0]])
        refs = [["object", entry] for entry in stones]
        yield item, {**describe_guide("Interact with %s", stone), 2: 3, 5: refs}
        if tier == "DUKE" and "SummonNPC(me,player,NPC_DUKE_FIRE,SPELL_DUKE_FIRE)" in branch:
            duke = _integer(script, "NPC_DUKE_FIRE")
            if ((number(npcs[duke], "lootid"), 21989) in loot
                    and number(spells.get(_integer(script, "SPELL_DUKE_FIRE"), {}), "EffectTriggerSpell1")):
                label = describe_guide("Use %s to summon %s", stone, ("monster", duke, npcs[duke]))
                yield 21989, {**label, 2: 3, 5: refs}


def _cauldrons(source, rows, npcs, spawns):
    if npcs.get(11152, {}).get("ScriptName") != "npc_the_scourge_cauldron":
        return
    script = _code(source, PLAGUELANDS)
    if "switch(me->GetAreaId())" not in script or not (source / AREAS).is_file():
        return
    areas = (source / AREAS).read_text(encoding="utf-8-sig")
    loot = _direct_loot(rows, "creature_loot_template", {13194, 13195, 13196, 13197})
    actors = [s for s in spawns if _matches(s, map=0, zoneId=28, phaseMask=1)
              and (number(s, "id") or number(s, "id1")) == 11152]
    for area, first, second, lord in re.findall(
            r"case(AREA_\w+):if\(player->GetQuestStatus\((\d+)\)==QUEST_STATUS_INCOMPLETE\|\|"
            r"player->GetQuestStatus\((\d+)\)==QUEST_STATUS_INCOMPLETE\)\{"
            r"me->SummonCreature\((\d+),0\.0f,0\.0f,0\.0f,0\.0f,", script):
        entry = int(lord)
        if entry not in npcs:
            continue
        area_id = _integer(areas, area)
        sites = [s for s in actors if number(s, "areaId") == area_id]
        keys = [item for owner, item in loot if owner == number(npcs[entry], "lootid")]
        if len(sites) == len(keys) == 1:
            for quest in (first, second):
                yield int(quest), keys[0], entry, sites[0]


def _testing_sites(rows, quests, relations, spawns):
    chemists = [s for s in spawns if _matches(s, id=10136, zoneId=1497, phaseMask=1)]
    if len(chemists) != 1:
        return
    chemist = chemists[0]
    contents = _direct_loot(rows, "item_loot_template", {12234, 12236})
    for q, test in ((4293, 4661), (4294, 4561)):
        parent, child = quests.get(q, {}), quests.get(test, {})
        bag, item = number(child, "RewardItem1"), number(parent, "RequiredItemId1")
        links = relations.get(test, {})
        targets = links.get("start", {}).get("object", set())
        if (len(targets) != 1 or targets != links.get("end", {}).get("object")
                or not _matches(parent, QuestSortID=1497, ItemDrop2=number(child, "RequiredItemId1"))
                or not number(parent, "ItemDrop2") or not number(child, "RewardAmount1")
                or (bag, item) not in contents):
            continue
        obj, = targets
        sites = [s for s in rows("gameobject") if _matches(s, id=obj, phaseMask=1, map=number(chemist, "map"))
                 and math.dist([s["position_" + a] for a in "xyz"], [chemist["position_" + a] for a in "xyz"]) < 10]
        if len(sites) == 1:
            yield q, item, obj, sites[0]


def extend(source, rows, quests, metadata, relations, npcs, objects, items, spells, spawns, endpoint, covered, extra):
    def add(q, item, hint, rule, **proof):
        if q in covered or q in extra["guides"] or q not in quests:
            return
        objectives = metadata.get(q, {}).get("objectives")
        if not objectives or objectives[0] or objectives[1] or objectives[2].count((item,)) != 1:
            return
        slot = objectives[2].index((item,)) + 1
        extra["guides"][q] = typed([{**hint, 4: slot}])
        extra["evidence"].append({"questId": q, "itemId": item, "rule": rule, **proof})

    loot = _direct_loot(rows, "creature_loot_template", {20513, 20514, 20515, 21989})
    stones = dict(_wind_stones(source, rows, npcs, objects, spells, loot))
    for q, fields in metadata.items():
        objectives = fields.get("objectives")
        if objectives and len(objectives) == 3:
            for ids in objectives[2]:
                if len(ids) == 1 and ids[0] in stones:
                    add(q, ids[0], stones[ids[0]], "windStone")

    for q, item, entry, spawn in _cauldrons(source, rows, npcs, spawns):
        point = q in quests and _point(endpoint(spawn, quests[q]))
        if point and point[0] == 28 and item in items:
            label = describe_guide("Defeat %s to find %s", ("monster", entry, npcs[entry]), ("item", item, items[item]))
            add(q, item, {**label, 1: {28: [point[1]]}, 2: 3}, "cauldronLord", guid=spawn["guid"], creatureId=entry)

    for q, item, obj, spawn in _testing_sites(rows, quests, relations, spawns):
        point = _point(endpoint(spawn, quests[q]))
        if point and point[0] == 1497 and obj in objects:
            label = describe_guide("Interact with %s", ("object", obj, objects[obj]))
            add(q, item, {**label, 1: {1497: [point[1]]}, 2: 3}, "sampleTesting", guid=spawn["guid"], objectId=obj)

    skins = _direct_loot(rows, "skinning_loot_template", {11512, 12731, 17012})
    for item, parents in ((11512, (4106, 4111, 5885, 5890)), (12731, (5063, 5067, 5068)), (17012, (6645,))):
        # Shared skinning templates also include unrelated NPCs outside the quest zone.
        refs = [["monster", actor] for actor, drop in sorted(skins)
                if drop == item and actor and number(npcs.get(actor, {}), "skinloot") == actor]
        if refs and item in items:
            label = describe_guide("Skin creatures for %s", ("item", item, items[item]))
            for q in parents:
                add(q, item, {**label, 2: 3, 5: refs}, "skinning")

    if (number(npcs.get(6188, {}), "pickpocketloot"), 19775) in _direct_loot(rows, "pickpocketing_loot_template", {19775}):
        label = describe_guide("Pickpocket %s", ("monster", 6188, npcs[6188]))
        add(8234, 19775, {**label, 2: 3, 5: [["monster", 6188]]}, "pickpocket")

    scripts = rows("smart_scripts")
    hatchling = extra["guides"].get(9397, {})
    if (9397 not in covered and len(hatchling) == 1
            and hatchling.get("n:1", {}).get("n:5") == typed([["monster", 17034]])
            and _matches(quests.get(9397, {}), RequiredItemId1=23486, StartItem=23485)
            and objects.get(181582, {}).get("AIName") == "SmartGameObjectAI"
            and npcs.get(19656, {}).get("AIName") == "SmartAI"
            and any(_matches(r, source_type=1, entryorguid=181582, event_type=70, event_param1=2,
                             action_type=12, action_param1=19656, target_type=1) for r in scripts)
            and any(_matches(r, source_type=0, entryorguid=19656, event_type=11, action_type=87,
                             action_param1=1965600, target_type=1) for r in scripts)
            and any(_matches(r, source_type=9, entryorguid=1965600, action_type=11,
                             action_param1=29396, target_type=1) for r in scripts)
            and _matches(spells.get(29396, {}), Effect1=28, EffectMiscValue1=17034)):
        label = describe_guide("Interact with %s", ("object", 181582, objects[181582]))
        hatchling["n:2"] = typed({**label, 2: 3, 4: 1, 5: [["object", 181582]]})
        extra["evidence"].append({"questId": 9397, "rule": "kaliriNest", "spellId": 29396})

    if (npcs.get(26477, {}).get("AIName") == "SmartAI"
            and any(_matches(r, npc_entry=26477, spell_id=61832, cast_flags=1) for r in rows("npc_spellclick_spells"))
            and any(_matches(r, entryorguid=26477, source_type=0, event_type=8, event_param1=61832,
                             action_type=11, action_param1=47096, target_type=7) for r in scripts)
            and _matches(spells.get(47096, {}), Effect1=24, EffectItemType1=35792)
            and (35792, 35783) in _direct_loot(rows, "item_loot_template", {35783})):
        label = describe_guide("Interact with %s", ("monster", 26477, npcs[26477]))
        for q in (11999, 12000):
            add(q, 35783, {**label, 2: 3, 5: [["monster", 26477]]}, "spellClickContainer", spellId=47096)
