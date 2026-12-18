"""Reviewed transport and multi-location quest guides from AzerothCore."""
import hashlib
import math
import re

from acore_cpp_geometry import _clean
from acore_item_compatibility import number
from acore_quest_flight_guides import TAXI_DIGEST, TAXI_SOURCE
from acore_quest_guide_labels import describe_guide
from acore_quest_guides import _inside_event, _point
from acore_scripted_geometry import typed


MOONGLADE = "src/server/scripts/Kalimdor/zone_moonglade.cpp"
ENCLAVE = "src/server/scripts/EasternKingdoms/zone_the_scarlet_enclave.cpp"
AB = "src/server/game/Battlegrounds/Zones/BattlegroundAB"
TF = "src/server/scripts/OutdoorPvP/OutdoorPvPTF"
BG = "src/server/game/Battlegrounds/Battleground.h"
RFD = "src/server/scripts/Kalimdor/RazorfenDowns/razorfen_downs"
ICC = "src/server/scripts/Northrend/IcecrownCitadel/"
TERRACE = "src/server/scripts/EasternKingdoms/MagistersTerrace/"
QUEST_SPELLS = "src/server/scripts/Spells/spell_quest.cpp"
UNDERCITY = "src/server/scripts/EasternKingdoms/zone_undercity.cpp"
CORE_SOURCE_FILES = (MOONGLADE, ENCLAVE, BG, QUEST_SPELLS, UNDERCITY,
                     TERRACE + "magisters_terrace.h", TERRACE + "instance_magisters_terrace.cpp",
                     *(path + ext for path in (AB, TF, RFD) for ext in (".h", ".cpp")),
                     *(ICC + name for name in ("icecrown_citadel.h", "icecrown_citadel.cpp",
                                               "boss_festergut.cpp", "boss_rotface.cpp")))
DRUID_DIGEST = "6029f784317856f281bf102a28e195ff4269d0674f52ce0d331f510b846269e5"
PERSUASION_DIGEST = "5e98aba995365aaf5472a61e04e106b1da0bbad9f9b0c32da83edf674a2c5ea7"


def _code(source, path):
    file = source / path
    return re.sub(r"\s+", "", _clean(file.read_text(encoding="utf-8-sig"))) if file.is_file() else ""


def _matches(row, **values):
    return all(number(row, field) == value for field, value in values.items())


def _departures(source, rows, npcs, spells):
    if hashlib.sha256(_code(source, MOONGLADE).encode()).hexdigest() == DRUID_DIGEST:
        for npc, script, path, end, quests in (
                (11800, "npc_silva_filnaveth", 315, 4217, (5061, 5931, 6125)),
                (11798, "npc_bunthen_plainswind", 316, 3033, (31, 5932, 6130))):
            actor = npcs.get(npc, {})
            if actor.get("ScriptName") == script and number(actor, "npcflag") & 1:
                for quest in quests:
                    yield quest, 11802, end, 1024, npc, path

    if hashlib.sha256(_code(source, TAXI_SOURCE).encode()).hexdigest() == TAXI_DIGEST:
        for quest, start, end, npc, menu, option, path in (
                (12123, 26443, 26917, 26443, 9455, 0, 878),
                (12124, 26443, 26917, 26443, 9455, 0, 878),
                (12435, 26917, 27575, 26949, 9457, 1, 880)):
            actor = npcs.get(npc, {})
            if (actor.get("ScriptName") == "npc_taxi" and number(actor, "gossip_menu_id") == menu
                    and number(actor, "npcflag") & 1 and any(
                        _matches(r, MenuID=menu, OptionID=option, OptionType=1, OptionNpcFlag=1)
                        for r in rows("gossip_menu_option"))):
                yield quest, start, end, 0, npc, path

    for npc, spell, path, trips in (
            (29488, 54568, 1053, ((12670, 28510, 28377), (12714, 28444, 28907), (12778, 28444, 29110))),
            (29501, 54575, 1054, ((12706, 28377, 28444),))):
        if (not number(npcs.get(npc, {}), "npcflag") & 16777216
                or not _matches(spells.get(spell, {}), Effect1=123, EffectMiscValue1=path, EffectImplicitTargetA1=1)
                or not any(_matches(r, npc_entry=npc, spell_id=spell, cast_flags=3, user_type=0)
                           for r in rows("npc_spellclick_spells"))):
            continue
        gates = {(number(r, "ConditionTypeOrReference"), number(r, "ConditionValue1"))
                 for r in rows("conditions") if _matches(r, SourceTypeOrReferenceId=18, SourceGroup=npc,
                                                        SourceEntry=spell, NegativeCondition=0)}
        if gates == ({(8, 12670), (28, 12670)} if npc == 29488 else {(15, 32)}):
            for quest, start, end in trips:
                yield quest, start, end, 32, npc, path


def _waygates(rows, spells, project):
    triggers = {number(r, "entry"): r for r in rows("areatrigger")}
    bindings = {number(r, "entry") for r in rows("areatrigger_scripts") if r.get("ScriptName") == "SmartTrigger"}
    for quest, start, end, entry, spell, world, area, zone, destination in (
            (12548, 27801, 28092, 5046, 52056, 571, 493, 3711, 5047),
            (12797, 28092, 27801, 5047, 52057, 1, 201, 490, 5046)):
        trigger, arrival = triggers.get(entry), triggers.get(destination)
        if (entry not in bindings or not trigger or not arrival or number(trigger, "map") != world
                or not _matches(spells.get(spell, {}), Effect1=5, EffectImplicitTargetA1=1, EffectImplicitTargetB1=17)):
            continue
        actions = [r for r in rows("smart_scripts") if _matches(r, entryorguid=entry, source_type=2)]
        if len(actions) != 1 or not _matches(actions[0], id=0, event_type=46, event_param1=entry, event_chance=100,
                                              action_type=134, action_param1=spell, target_type=7):
            continue
        gates = {number(r, "ConditionValue1") for r in rows("conditions")
                 if _matches(r, SourceTypeOrReferenceId=22, SourceId=2, SourceEntry=entry, SourceGroup=1,
                             ElseGroup=1, ConditionTypeOrReference=8, NegativeCondition=0)}
        if gates != {12559, 12613}:
            continue
        for pos in rows("spell_target_position"):
            if not _matches(pos, ID=spell, EffectIndex=0, MapID=number(arrival, "map")):
                continue
            if math.dist([float(pos["Position" + k]) for k in "XYZ"], [float(arrival[k]) for k in "xyz"]) > 20:
                continue
            location = _point(project({"MapID": world, "WorldMapAreaId": area},
                                      {"X": float(trigger["x"]), "Y": float(trigger["y"])}))
            if location and location[0] == zone:
                yield quest, start, end, entry, spell, {zone: [location[1]]}


def _capture_sites(source, rows, spells):
    code = _code(source, AB + ".cpp")
    if ("SPELL_AB_QUEST_REWARD_4_BASES=24061," in _code(source, BG)
            and ">=4)CastSpellOnTeam(SPELL_AB_QUEST_REWARD_4_BASES," in code
            and "BG_AB_NodePositions[node]" in code
            and _matches(spells.get(24061, {}), Effect1=16, Effect2=16, EffectMiscValue1=8114, EffectMiscValue2=8121)):
        header = _code(source, AB + ".h")
        block = re.search(r"BG_AB_NodePositions\[BG_AB_DYNAMIC_NODES_COUNT\]\[4\]=\{(.*?)\};", header)
        if block:
            yield (8114, 8121), 529, 461, 3358, re.findall(r"\{(-?[\d.]+)f,(-?[\d.]+)f,", block[1])

    header, code = _code(source, TF + ".h"), _code(source, TF + ".cpp")
    if (any(number(r, "TypeId") == 3 and r.get("ScriptName") == "outdoorpvp_tf" for r in rows("outdoorpvp_template"))
            and "SetCapturePointData(TFCapturePoints[type].entry," in code
            and all(f"{key}={quest};" in header and f"AreaExploredOrEventHappens({key})" in code
                    for key, quest in (("TF_ALLY_QUEST", 11505), ("TF_HORDE_QUEST", 11506)))):
        block = re.search(r"TFCapturePoints\[TF_TOWER_NUM\]=\{(.*?)\};", header)
        if block:
            yield (11505, 11506), 530, 478, 3519, re.findall(r"\{\d+,MAP_OUTLAND,(-?[\d.]+)f,(-?[\d.]+)f,", block[1])


def _item_sites(rows, quests, items, spells, spawns):
    markers = [r for r in rows("quest_poi") if number(r, "ObjectiveIndex") == 16
               and number(r, "QuestID") in (2932, 10204)]
    points = [p for p in rows("quest_poi_points") if number(p, "QuestID") in (2932, 10204)]

    def regions(quest, world, area):
        selected = [r for r in markers if number(r, "QuestID") == quest]
        if all(_matches(r, MapID=world, WorldMapAreaId=area, Floor=0) for r in selected):
            return [[p for p in points if _matches(p, QuestID=quest, Idx1=number(r, "id"))] for r in selected]
        return []

    villages = regions(2932, 0, 26)
    if (len(villages) == 2 and all(len(v) == 1 for v in villages)
            and number(quests.get(2932, {}), "StartItem") == 15002
            and number(items.get(15002, {}), "spellid1") == 18887
            and _matches(spells.get(18887, {}), Effect1=24, EffectItemType1=9319)
            and number(items.get(9319, {}), "spellid1") == 11547
            and _matches(spells.get(11547, {}), RequiresSpellFocus=303, Effect2=16, EffectMiscValue2=2932)):
        focus = {number(r, "entry"): number(r, "Data1") for r in rows("gameobject_template")
                 if _matches(r, type=8, Data0=303)}
        candidates = [((float(r["position_x"]), float(r["position_y"])), focus[number(r, "id")])
                      for r in rows("gameobject") if _matches(r, map=0, phaseMask=1) and number(r, "id") in focus]
        matches = [[xy for xy, radius in candidates if math.dist(xy, (number(p, "X"), number(p, "Y"))) <= radius]
                   for p, in villages]
        if all(len(match) == 1 for match in matches) and matches[0] != matches[1]:
            yield (2932,), 0, 26, 47, sorted(match[0] for match in matches)

    crystals = regions(10204, 530, 479)
    if (len(crystals) == 1 and len(crystals[0]) == 5
            and number(items.get(28452, {}), "spellid1") == 34367
            and _matches(spells.get(34367, {}), EffectApplyAuraName3=23, EffectTriggerSpell3=34379)
            and _matches(spells.get(34379, {}), Effect3=16, EffectMiscValue3=10204)
            and any(_matches(r, SourceTypeOrReferenceId=13, SourceGroup=1, SourceEntry=34367,
                             ConditionTypeOrReference=31, ConditionValue1=3, ConditionValue2=19421, NegativeCondition=0)
                    for r in rows("conditions"))):
        sites = []
        for r in spawns:
            if (number(r, "id") or number(r, "id1")) == 19421 and _matches(r, map=530, phaseMask=1):
                x, y = float(r["position_x"]), float(r["position_y"])
                if _inside_event(crystals[0], {"X": x, "Y": y}):
                    sites.append((x, y))
        if sites:
            yield (10204,), 530, 479, 3523, sorted(sites)


def _persuasion(source, rows, items, spawns):
    if (not _matches(items.get(39371, {}), spellid1=52781, spelltrigger1=2)
            or not any(_matches(r, Entry=39418, Item=39371, Reference=0) for r in rows("item_loot_template"))
            or not any(number(r, "spell_id") == 52781 and r["ScriptName"] == "spell_chapter2_persuasive_strike"
                       for r in rows("spell_script_names"))):
        return []
    block = re.search(r"QUEST_HOW_TO_WIN_FRIENDS=.*?classspell_chapter2_persuasive_strike.*?};",
                      _code(source, ENCLAVE))
    if not block or hashlib.sha256(block[0].encode()).hexdigest() != PERSUASION_DIGEST:
        return []
    # Keep NPC references so Questie applies the player's phase at runtime.
    entries = {number(r, "id") or number(r, "id1") for r in spawns if _matches(r, map=609, phaseMask=4)}
    return sorted(entries & {28939, 28936, 28940, 28610, 28964})


def _scripted_locations(source, rows, npcs, items, spells, relations, spawns):
    ritual = _code(source, RFD + ".cpp")
    brazier = re.search(r"SummonGameObject\(GO_BELNISTRASZS_BRAZIER,([\d.]+)f,([\d.]+)f,([\d.]+)f,", ritual)
    if (brazier and "GO_BELNISTRASZS_BRAZIER=152097" in _code(source, RFD + ".h")
            and "QUEST_EXTINGUISHING_THE_IDOL=3525," in ritual
            and "player->CompleteQuest(QUEST_EXTINGUISHING_THE_IDOL)" in ritual
            and npcs.get(8516, {}).get("ScriptName") == "npc_belnistrasz"
            and 152097 in relations.get(3525, {}).get("end", {}).get("object", ())
            and any(_matches(s, map=129, phaseMask=1) and (number(s, "id") or number(s, "id1")) == 8516
                    for s in spawns)):
        x, y, z = map(float, brazier.groups())
        yield 3525, "ritualBrazier", dict(map=129, position_x=x, position_y=y, position_z=z)

    code = _code(source, QUEST_SPELLS)
    check = re.search(r"GetDistance\(([\d.-]+),([\d.-]+),([\d.-]+)\);if\(dist<40.0f\)\{caster->ToPlayer\(\)"
                      r"->GroupEventHappens\(QUEST_MY_HEART_IS_IN_YOUR_HANDS,caster\)", code)
    if (check and "QUEST_MY_HEART_IS_IN_YOUR_HANDS=12802," in code
            and number(items.get(35797, {}), "spellid1") == 47110
            and number(spells.get(47110, {}), "RequiresSpellFocus") == 1509
            and any(number(r, "spell_id") == 47110 and r["ScriptName"] == "spell_image_of_drakuru_reagent_check"
                    for r in rows("spell_script_names"))
            and any(_matches(r, entry=188358, type=8, Data0=1509) for r in rows("gameobject_template"))):
        center = tuple(map(float, check.groups()))
        matches = [r for r in rows("gameobject") if _matches(r, id=188358, map=571, phaseMask=1)
                   and math.dist(center, [float(r["position_" + k]) for k in "xyz"]) < 40]
        if len(matches) == 1:
            yield 12802, "drakuruBrazier", matches[0]


def _icc_residues(source, npcs):
    header = _code(source, ICC + "icecrown_citadel.h")
    if ("QUEST_RESIDUE_RENDEZVOUS_10=24873," not in header or "QUEST_RESIDUE_RENDEZVOUS_25=24878," not in header
            or "HasAllAuras(SPELL_ORANGE_BLIGHT_RESIDUE,SPELL_GREEN_BLIGHT_RESIDUE)"
            not in _code(source, ICC + "icecrown_citadel.cpp")):
        return False
    for npc, script, color in ((36626, "boss_festergut", "ORANGE"), (36627, "boss_rotface", "GREEN")):
        code = _code(source, ICC + script + ".cpp")
        if (npcs.get(npc, {}).get("ScriptName") != script or "QUEST_RESIDUE_RENDEZVOUS_10" not in code
                or "QUEST_RESIDUE_RENDEZVOUS_25" not in code or f"CastSpell(p,SPELL_{color}_BLIGHT_RESIDUE" not in code):
            return False
    return npcs.get(38501, {}).get("ScriptName") == "npc_alchemist_adrianna"


def _thrall(source, npcs, spawns):
    code = _code(source, UNDERCITY)
    if (npcs.get(32518, {}).get("ScriptName") != "npc_thrall_bfu" or "QUEST_BATTLE_H=13267," not in code
            or "NPC_SYLVANAS=32365," not in code or "thrall_ai->Start(true,player->GetGUID())" not in code
            or "GetQuestStatus(QUEST_BATTLE_H)==QUEST_STATUS_INCOMPLETE)AddGossipItemFor" not in code):
        return False
    actors = {(number(r, "id") or number(r, "id1")): tuple(float(r["position_" + k]) for k in "xyz")
              for r in spawns if _matches(r, map=0, phaseMask=64)}
    return actors.keys() >= {32518, 32365} and math.dist(actors[32518], actors[32365]) < 50


def _summoned_finishers(rows, npcs, spells, spawns):
    scripts = rows("smart_scripts")
    overrides = {-number(r, "entryorguid") for r in scripts if number(r, "source_type") == 0}
    blocked = {(number(r, "SourceEntry"), number(r, "SourceGroup")) for r in rows("conditions")
               if number(r, "SourceTypeOrReferenceId") == 22}
    for r in scripts:
        if not _matches(r, source_type=0, event_type=6, event_phase_mask=0, event_chance=100,
                        action_type=11, target_type=1) or not number(r, "action_param2") & 2:
            continue
        npc, spell = number(r, "entryorguid"), number(r, "action_param1")
        template, effect = npcs.get(npc, {}), spells.get(spell, {})
        target = number(effect, "EffectMiscValue1")
        if (npc <= 0 or target not in npcs or template.get("AIName") != "SmartAI" or template.get("ScriptName")
                or (npc, number(r, "id") + 1) in blocked
                or not _matches(effect, Effect1=28, EffectImplicitTargetA1=32, EffectImplicitTargetB1=0)):
            continue
        sites = [s for s in spawns if (number(s, "id") or number(s, "id1")) == npc]
        if (len(sites) == 1 and number(sites[0], "phaseMask") == 1 and not sites[0].get("ScriptName")
                and number(sites[0], "guid") not in overrides
                and not any((number(s, "id") or number(s, "id1")) == target for s in spawns)):
            yield target, npc, spell


def _gossip_finishers(rows):
    options = {(number(r, "MenuID"), number(r, "OptionID")) for r in rows("gossip_menu_option")}
    for r in rows("smart_scripts"):
        if not _matches(r, source_type=1, event_type=62, event_phase_mask=0, event_chance=100,
                        action_type=50, target_type=8):
            continue
        entry, target = number(r, "entryorguid"), number(r, "action_param1")
        menu, option = number(r, "event_param1"), number(r, "event_param2")
        obj = next((o for o in rows("gameobject_template") if number(o, "entry") == entry), {})
        if ((menu, option) not in options or obj.get("AIName") != "SmartGameObjectAI" or obj.get("ScriptName")
                or not _matches(obj, type=2, Data3=menu)
                or not any(_matches(s, id=entry, phaseMask=1) for s in rows("gameobject"))
                or any(number(s, "id") == target for s in rows("gameobject"))):
            continue
        for c in rows("conditions"):
            if _matches(c, SourceTypeOrReferenceId=15, SourceGroup=menu, SourceEntry=option,
                        ConditionTypeOrReference=28, ConditionTarget=0, NegativeCondition=0):
                yield number(c, "ConditionValue1"), target, entry, obj


def _northrend_point(rows, q, index):
    markers = [r for r in rows("quest_poi") if _matches(r, QuestID=q, ObjectiveIndex=index, MapID=571, Floor=0)]
    if len(markers) != 1:
        return
    marker, = markers
    points = [p for p in rows("quest_poi_points") if _matches(p, QuestID=q, Idx1=number(marker, "id"))]
    if len(points) == 1:
        return marker, points[0]


def _jokkum(rows, npcs, spawns):
    npc = npcs.get(30105, {})
    site = _northrend_point(rows, 13010, 0)
    if not (site and npc.get("AIName") == "SmartAI" and number(npc, "gossip_menu_id") == 9900
            and any(_matches(r, SourceTypeOrReferenceId=15, SourceGroup=9900, SourceEntry=0,
                             ConditionTypeOrReference=9, ConditionValue1=13010, NegativeCondition=0)
                    for r in rows("conditions"))
            and any(_matches(r, MenuID=9900, OptionID=0, ActionMenuID=9899) for r in rows("gossip_menu_option"))
            and any(_matches(r, source_type=0, entryorguid=30105, event_type=62, event_param1=9899,
                             event_param2=0, link=1) for r in rows("smart_scripts"))
            and any(_matches(r, source_type=0, entryorguid=30105, id=1, event_type=61, action_type=134,
                             action_param1=56541) for r in rows("smart_scripts"))):
        return False
    point = site[1]
    sites = [s for s in spawns if (number(s, "id") or number(s, "id1")) == 30105]
    return (len(sites) == 1 and _matches(sites[0], map=571, phaseMask=4)
            and math.dist((float(sites[0]["position_x"]), float(sites[0]["position_y"])),
                          (number(point, "X"), number(point, "Y"))) < 1)


def _item_destinations(rows, quests, items, spells, npcs, project, area_groups):
    for q, target in ((11248, 24060), (11256, 24130), (12872, 29775), (12928, 29775)):
        quest = quests.get(q, {})
        item = number(quest, "StartItem")
        template = items.get(item, {})
        spell = number(template, "spellid1")
        effect = spells.get(spell, {})
        if target not in npcs or not spell or template.get("ScriptName") or number(template, "spelltrigger1"):
            continue
        if target == 29775:
            if not (_matches(quest, RequiredItemId1=41258, RequiredItemCount1=1)
                    and _matches(effect, Effect1=61, EffectMiscValue1=19410)):
                continue
            index = 4
        else:
            if not (_matches(effect, Effect1=28, EffectMiscValue1=target, EffectImplicitTargetA1=32)
                    and set(area_groups.get(number(effect, "AreaGroupId"), ())) == {4002}
                    and any(number(r, "spell_id") == spell and r.get("ScriptName") == "spell_item_summon_or_dismiss"
                            for r in rows("spell_script_names"))):
                continue
            index = -1
        poi = _northrend_point(rows, q, index)
        if not poi:
            continue
        marker, point = poi
        if index == 4 and not any(_matches(e, id=19410, command=10, datalong=target) and
                                  math.dist((float(e["x"]), float(e["y"])), (number(point, "X"), number(point, "Y"))) < 1
                                  for e in rows("event_scripts")):
            continue
        site = _point(project(marker, point))
        if site and site[0] == number(quest, "QuestSortID"):
            label = describe_guide("Use %s to summon %s", ("item", item, template), ("monster", target, npcs[target]))
            yield q, target, spell, {**label, 1: {site[0]: [site[1]]}, 2: 3}


def _runestone(rows, quest, items, spells):
    item = number(quest, "StartItem")
    spell = number(items.get(item, {}), "spellid1")
    if not _matches(spells.get(spell, {}), Effect2=61, EffectMiscValue2=12530, RequiresSpellFocus=1401):
        return
    events = [r for r in rows("event_scripts") if _matches(r, id=12530, command=10, datalong=19456)]
    if len(events) != 1:
        return
    event, = events
    focuses = {number(r, "entry"): r for r in rows("gameobject_template") if _matches(r, type=8, Data0=1401)}
    sites = [s for s in rows("gameobject") if number(s, "id") in focuses and _matches(s, map=530, phaseMask=1)]
    if len(sites) == 1:
        site, = sites
        entry = number(site, "id")
        if math.dist([float(site["position_" + k]) for k in "xyz"], [float(event[k]) for k in "xyz"]) <= number(focuses[entry], "Data1"):
            return entry, describe_guide("Use %s at %s", ("item", item, items[item]), ("object", entry, focuses[entry]))


def _scrying_orb(source, rows, spells):
    header = _code(source, TERRACE + "magisters_terrace.h")
    script = _code(source, TERRACE + "instance_magisters_terrace.cpp")
    if (re.search(r"EVENT_SPAWN_KALECGOS=16547[,}]", header) and re.search(r"NPC_KALECGOS=24844[,}]", header)
            and "if(eventId==EVENT_SPAWN_KALECGOS)" in script
            and "instance->SummonCreature(NPC_KALECGOS,KalecgosSpawnPos)" in script
            and _matches(spells.get(46307, {}), Effect1=134, EffectMiscValue1=25042)
            and any(_matches(r, source_type=0, entryorguid=24844, event_type=59, event_param1=1,
                             action_type=11, action_param1=46307, target_type=1) for r in rows("smart_scripts"))):
        return next((r for r in rows("gameobject_template") if _matches(r, entry=187578, type=13, Data2=16547)), None)


def _reward_steps(quests, addons, metadata, relations, npcs, objects, unavailable):
    # Other parent quests already have item-source markers for their rewards.
    candidates = {}
    for child, addon in addons.items():
        parent = -number(addon, "PrevQuestID")
        if (parent not in (338, 1712, 6543, 7643, 8507, 8731) or parent in unavailable
                or parent not in quests or child not in quests):
            continue
        links = relations.get(child, {})
        actors = [(kind, entry) for kind, entries in links.get("start", {}).items() for entry in entries]
        finishers = [(kind, entry) for kind, entries in links.get("end", {}).items() for entry in entries]
        if len(actors) != 1 or actors != finishers:
            continue
        kind, entry = actors[0]
        if kind == "creature" and entry in npcs:
            label = describe_guide("Speak with %s", ("monster", entry, npcs[entry]))
            hint = {**label, 2: 5, 5: [["monster", entry]]}
        elif kind == "object" and entry in objects:
            label = describe_guide("Interact with %s", ("object", entry, objects[entry]))
            hint = {**label, 2: 3, 5: [["object", entry]]}
        else:
            continue
        objectives = metadata.get(parent, {}).get("objectives")
        if not objectives or objectives[0] or objectives[1]:
            continue
        rewards = {number(quests[child], f"RewardItem{i}") for i in range(1, 5)
                   if number(quests[child], f"RewardAmount{i}") > 0}
        for index, ids in enumerate(objectives[2], 1):
            if len(ids) == 1 and ids[0] in rewards:
                candidates.setdefault(parent, {}).setdefault(index, []).append((child, ids[0], hint))
    for parent, slots in sorted(candidates.items()):
        steps = [(index, *matches[0]) for index, matches in sorted(slots.items()) if len(matches) == 1]
        if not steps:
            continue
        hints = [{**hint, 4: index} for index, _, _, hint in steps]
        if (len(steps) > 1 and len(steps) == len(metadata[parent]["objectives"][2])
                and all(step[3] == steps[0][3] for step in steps)):
            hints = [{**steps[0][3], 4: 0}]
        yield parent, hints, [{"questId": parent, "rule": "childQuestReward", "childQuestId": child, "itemId": item}
                              for _, child, item, _ in steps]


def _horn_encounter(rows, npcs, spells, project):
    scripts = rows("smart_scripts")
    if (npcs.get(30474, {}).get("AIName") != "SmartAI"
            or not any(_matches(r, entryorguid=30474, source_type=0, event_type=2, event_chance=100,
                                action_type=80, action_param1=3047400, target_type=1) for r in scripts)
            or not any(_matches(r, entryorguid=3047400, source_type=9, action_type=11, event_chance=100,
                                action_param1=56892, target_type=1) for r in scripts)
            or not _matches(spells.get(56892, {}), Effect1=32, EffectTriggerSpell1=56890)
            or not _matches(spells.get(56890, {}), Effect1=76, EffectMiscValue1=194123)):
        return
    poi = _northrend_point(rows, 13058, 0)
    location = poi and _point(project(*poi))
    if location and location[0] == 67:
        return location[1]


def extend(source, rows, quests, metadata, relations, npcs, items, spells, spawns, project, endpoint, covered, extra, events,
           area_groups=None):
    unavailable = covered | set(extra["guides"]) | set(events["guides"])
    addons = {number(r, "ID"): r for r in rows("quest_template_addon")}
    objects = {number(r, "entry"): r for r in rows("gameobject_template")}
    for parent, hints, proof in _reward_steps(quests, addons, metadata, relations, npcs, objects, unavailable):
        extra["guides"][parent] = typed(hints)
        extra["evidence"].extend(proof)

    if (13058 not in unavailable and _matches(quests.get(13058, {}), RequiredNpcOrGo1=-194123, RequiredNpcOrGoCount1=1)
            and _matches(objects.get(194123, {}), type=10, Data1=13058)):
        point = _horn_encounter(rows, npcs, spells, project)
        if point:
            label = describe_guide("Use %s on %s", ("object", 194123, objects[194123]), ("monster", 30474, npcs[30474]))
            extra["guides"][13058] = typed([{**label, 1: {67: [point]}, 2: 3, 4: 1}])
            extra["evidence"].append({"questId": 13058, "rule": "hornEncounter", "spellId": 56890, "point": point})

    def eligible(q, start, end, required_class=0):
        links = relations.get(q, {})
        return (q in quests and q not in unavailable and not any(metadata.get(q, {}).get("objectives") or ())
                and number(addons.get(q, {}), "AllowableClasses") == required_class
                and set(links.get("start", {}).get("creature", ())) == {start}
                and set(links.get("end", {}).get("creature", ())) == {end})

    def travel(q, hint, **proof):
        extra["guides"][q] = typed([{**hint, 4: 0}])
        extra["optional"][str(q)] = [1]
        extra["flights"]["guides"][q] = [{**hint, 4: 0}]
        extra["flights"]["evidence"].append({"questId": q, **proof})

    for q, start, end, cls, npc, path in _departures(source, rows, npcs, spells):
        if eligible(q, start, end, cls):
            label = describe_guide("Mount %s" if cls == 32 else "Speak with %s", ("monster", npc, npcs[npc]))
            travel(q, {**label, 2: 3 if cls == 32 else 5, 5: [["monster", npc]]},
                   rule="reviewedTaxi", creatureId=npc, taxiPathId=path)
    for q, start, end, entry, spell, points in _waygates(rows, spells, project):
        if eligible(q, start, end):
            travel(q, {1: points, 2: 3, 3: "Waygate"}, rule="waygate", triggerId=entry, spellId=spell)

    if (eligible(12037, 26604, 26664) and 26664 in npcs and npcs.get(27909, {}).get("AIName") == "SmartAI"
            and _matches(spells.get(49952, {}), Effect1=28, EffectMiscValue1=26664)
            and any(_matches(r, entryorguid=-127420, source_type=0, event_type=6, event_chance=100,
                             action_type=11, action_param1=49952, target_type=1) for r in rows("smart_scripts"))):
        victim = next((s for s in spawns if _matches(s, guid=127420, map=600, phaseMask=1)
                       and (number(s, "id") or number(s, "id1")) == 27909), None)
        location = victim and _point(endpoint(victim, quests[12037]))
        if location and location[0] == 4196:
            label = describe_guide("Defeat %s to find %s", ("monster", 27909, npcs[27909]),
                                   ("monster", 26664, npcs[26664]))
            travel(12037, {**label, 1: {location[0]: [location[1]]}, 2: 3},
                   rule="summonedFinisher", guid=127420, spellId=49952)

    def delivery(q, kind, target):
        end = relations.get(q, {}).get("end", {})
        fields = metadata.get(q, {})
        return (q in quests and q not in unavailable and q not in extra["guides"]
                and not any(fields.get("objectives") or ()) and not number(fields, "specialFlags") & 2
                and set(end.get(kind, ())) == {target} and sum(map(len, end.values())) == 1)

    for target, npc, spell in _summoned_finishers(rows, npcs, spells, spawns):
        for q, links in relations.items():
            if target in links.get("end", {}).get("creature", ()) and delivery(q, "creature", target):
                label = describe_guide("Defeat %s to find %s", ("monster", npc, npcs[npc]),
                                       ("monster", target, npcs[target]))
                travel(q, {**label, 2: 3, 5: [["monster", npc]]},
                       rule="summonedFinisher", creatureId=npc, spellId=spell)

    for q, target, entry, obj in _gossip_finishers(rows):
        if delivery(q, "object", target):
            label = describe_guide("Interact with %s", ("object", entry, obj))
            travel(q, {**label, 2: 3, 5: [["object", entry]]}, rule="gossipSummonsFinisher", objectId=entry)

    if delivery(10166, "creature", 19456):
        focus = _runestone(rows, quests[10166], items, spells)
        if focus:
            entry, label = focus
            travel(10166, {**label, 2: 3, 5: [["object", entry]]}, rule="summonAtFocus", objectId=entry)

    for q, target, spell, hint in _item_destinations(rows, quests, items, spells, npcs, project, area_groups or {}):
        if delivery(q, "creature", target):
            travel(q, hint, rule="summonAtTurnIn", spellId=spell)
        elif target == 29775 and q not in unavailable:
            extra["guides"][q] = typed([{**hint, 4: 1}])
            extra["evidence"].append({"questId": q, "rule": "summonAtItemObjective", "spellId": spell})

    if 11490 not in unavailable and _matches(quests.get(11490, {}), RequiredNpcOrGo1=25042, RequiredNpcOrGoCount1=1):
        orb = _scrying_orb(source, rows, spells)
        if orb:
            label = describe_guide("Interact with %s", ("object", 187578, orb))
            extra["guides"][11490] = typed([{**label, 2: 3, 4: 1, 5: [["object", 187578]]}])
            extra["evidence"].append({"questId": 11490, "rule": "scryingOrb", "objectId": 187578})

    if (13010 not in unavailable and _matches(quests.get(13010, {}), RequiredNpcOrGo1=30327, RequiredNpcOrGoCount1=1)
            and _matches(spells.get(56541, {}), Effect1=28, EffectMiscValue1=30331) and _jokkum(rows, npcs, spawns)):
        label = describe_guide("Speak with %s", ("monster", 30105, npcs[30105]))
        extra["guides"][13010] = typed([{**label, 2: 5, 4: 1, 5: [["monster", 30105]]}])
        extra["evidence"].append({"questId": 13010, "rule": "jokkumGossip", "creatureId": 30105})

    for q, rule, site in _scripted_locations(source, rows, npcs, items, spells, relations, spawns):
        fields = metadata.get(q, {})
        if (q not in quests or q in unavailable or not number(fields, "specialFlags") & 2
                or any(fields.get("objectives") or ())):
            continue
        location = _point(endpoint(site, quests[q]))
        if location and q == 12802 and location[0] == 394:
            obj = next(r for r in rows("gameobject_template") if number(r, "entry") == 188358)
            label = describe_guide("Use %s at %s", ("item", 35797, items[35797]), ("object", 188358, obj))
            extra["guides"][q] = typed([{**label, 1: {394: [location[1]]}, 2: 3, 4: 0}])
            extra["evidence"].append({"questId": q, "rule": rule, "guid": number(site, "guid")})
        elif location and q == 3525 and location[0] == 722 and quests[q].get("AreaDescription"):
            events["guides"][q] = typed([quests[q]["AreaDescription"], {location[0]: [location[1]]}])
            events["evidence"].append({"questId": q, "rule": rule, "map": site["map"], "point": location})

    if eligible(13267, 31649, 32518) and _thrall(source, npcs, spawns):
        label = describe_guide("Speak with %s", ("monster", 32518, npcs[32518]))
        extra["guides"][13267] = typed([{**label, 2: 5, 4: 0, 5: [["monster", 32518]]}])
        extra["evidence"].append({"questId": 13267, "rule": "thrallEscortStart", "creatureId": 32518})

    if _icc_residues(source, npcs):
        for q in (24873, 24878):
            if eligible(q, 38501, 38501) and number(metadata[q], "specialFlags") & 2:
                extra["guides"][q] = typed([{2: 3, 3: quests[q]["AreaDescription"], 4: 0,
                                             5: [["monster", 36626], ["monster", 36627]]}])
                extra["evidence"].append({"questId": q, "rule": "blightResidues", "creatureIds": [36626, 36627]})

    if (12720 in quests and 12720 not in unavailable and number(quests[12720], "StartItem") == 39418
            and quests[12720].get("AreaDescription") and not any(metadata.get(12720, {}).get("objectives") or ())
            and number(metadata.get(12720, {}), "specialFlags") & 2):
        actors = _persuasion(source, rows, items, spawns)
        if actors:
            extra["guides"][12720] = typed([{2: 3, 3: quests[12720]["AreaDescription"], 4: 0,
                                             5: [["monster", actor] for actor in actors]}])
            extra["evidence"].append({"questId": 12720, "rule": "persuasiveStrike", "creatureIds": actors})

    for group, world, area, zone, sites in [*_capture_sites(source, rows, spells),
                                           *_item_sites(rows, quests, items, spells, spawns)]:
        if len(group) == 2 and len(sites) != 5:
            continue
        projected = [_point(project({"MapID": world, "WorldMapAreaId": area}, {"X": float(x), "Y": float(y)}))
                     for x, y in sites]
        if any(not p or p[0] != zone for p in projected):
            continue
        locations = [p[1] for p in projected]
        if len({tuple(p) for p in locations}) != len(sites):
            continue
        for q in group:
            quest, fields = quests.get(q, {}), metadata.get(q, {})
            if (q in unavailable or number(quest, "QuestSortID") != zone or not quest.get("AreaDescription")
                    or not number(fields, "specialFlags") & 2 or any(fields.get("objectives") or ())):
                continue
            events["guides"][q] = typed([quest["AreaDescription"], {zone: locations}])
            events["evidence"].append({"questId": q, "rule": "captureSites" if len(group) == 2 else "questItemSites",
                                       "map": world, "zone": zone, "points": locations})
    events["omissions"] = [r for r in events["omissions"] if r["questId"] not in events["guides"]
                           and r["questId"] not in extra["guides"]]
