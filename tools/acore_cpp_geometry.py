"""Bounded generation evidence for explicitly understood AC C++ placements.

This is not a general C++ interpreter. Changed ownership or movement constructs
produce review failures instead of retaining coordinates from an earlier source.
"""
import math
import re
from pathlib import Path


HOR = "src/server/scripts/Northrend/FrozenHalls/HallsOfReflection/"
FOS = "src/server/scripts/Northrend/FrozenHalls/ForgeOfSouls/"
POS = "src/server/scripts/Northrend/FrozenHalls/PitOfSaron/"
AV = "src/server/game/Battlegrounds/Zones/"
SPIRE = "src/server/scripts/EasternKingdoms/BlackrockMountain/BlackrockSpire/"
MC = "src/server/scripts/EasternKingdoms/BlackrockMountain/MoltenCore/"
BWL = "src/server/scripts/EasternKingdoms/BlackrockMountain/BlackwingLair/"
AQ = "src/server/scripts/Kalimdor/TempleOfAhnQiraj/"
TERRACE = "src/server/scripts/EasternKingdoms/MagistersTerrace/"
ICC = "src/server/scripts/Northrend/IcecrownCitadel/"
CULLING = "src/server/scripts/Kalimdor/CavernsOfTime/CullingOfStratholme/"
ULDUAR = "src/server/scripts/Northrend/Ulduar/Ulduar/"
EYE = "src/server/scripts/Northrend/Nexus/EyeOfEternity/"
ZULDRAK = "src/server/scripts/Northrend/zone_zuldrak.cpp"
HALLOWS = "src/server/scripts/Events/hallows_end.cpp"
SPELL_FIXES = "src/server/game/Spells/SpellInfoCorrections.cpp"
SCOURGE_WORLD_STATE = "src/server/game/World/WorldState.cpp"
SCOURGE_SCRIPT = "src/server/scripts/World/scourge_invasion.cpp"
SCOURGE_HEADER = "src/server/scripts/World/scourge_invasion.h"
SCOURGE_CAMP_DROPPERS = (16141, 16298, 16299)
SCOURGE_CITY_STARTERS = (16383, 16431, 16531)
SCOURGE_CIRCLE = 181136
SCOURGE_ZONE_EVENTS = {121: 618, 122: 440, 123: 16, 124: 4, 125: 139, 126: 46}
SOURCE_FILES = (HOR + "halls_of_reflection.h", HOR + "halls_of_reflection.cpp",
                HOR + "instance_halls_of_reflection.cpp", AV + "BattlegroundAV.h",
                AV + "BattlegroundAV.cpp", SCOURGE_WORLD_STATE, SCOURGE_SCRIPT, SCOURGE_HEADER,
                FOS + "forge_of_souls.h", FOS + "instance_forge_of_souls.cpp",
                POS + "pit_of_saron.h", POS + "instance_pit_of_saron.cpp",
                POS + "pit_of_saron.cpp", POS + "boss_scourgelord_tyrannus.cpp",
                SPIRE + "blackrock_spire.h", SPIRE + "instance_blackrock_spire.cpp",
                TERRACE + "magisters_terrace.h", TERRACE + "instance_magisters_terrace.cpp",
                ICC + "icecrown_citadel.h", ICC + "instance_icecrown_citadel.cpp",
                MC + "molten_core.h", MC + "boss_majordomo_executus.cpp",
                BWL + "blackwing_lair.h", BWL + "boss_nefarian.cpp",
                AQ + "temple_of_ahnqiraj.h", AQ + "boss_ouro.cpp",
                "src/server/game/Maps/AreaDefines.h")
OBJECT_SOURCE_FILES = (CULLING + "culling_of_stratholme.h", CULLING + "boss_mal_ganis.cpp",
                       ULDUAR + "ulduar.h", ULDUAR + "boss_thorim.cpp", ULDUAR + "boss_mimiron.cpp",
                       EYE + "eye_of_eternity.h", EYE + "boss_malygos.cpp", ZULDRAK, SOURCE_FILES[-1],
                       "src/server/game/AI/ScriptedAI/ScriptedCreature.h", "src/server/game/Entities/Object/Object.cpp",
                       AV + "BattlegroundAV.h", AV + "BattlegroundAV.cpp", HALLOWS, SPELL_FIXES)
NPC_TEMPLATE_BINDINGS = {36955: {37554: "npc_hor_leader_second"}}
OBJECT_TEMPLATE_BINDINGS = {
    193597: {26533: "boss_mal_ganis"},
    194313: {32865: "boss_thorim"}, 194314: {32865: "boss_thorim"},
    194957: {33350: "boss_mimiron"}, 194958: {33350: "boss_mimiron"},
    194158: {28859: "boss_malygos"}, 194159: {28859: "boss_malygos"},
    202357: {28998: "npc_overlord_drakuru_betrayal"},
    186887: {23543: "npc_hallows_end_soh"},
}
OBJECT_SPELL_BINDINGS = {186887: 44255}
NUMBER = r"[-+]?(?:\d+(?:\.\d*)?|\.\d+)(?:[eE][-+]?\d+)?[fF]?"


def _clean(text):
    return re.sub(r"/\*.*?\*/|//[^\n]*", "", text, flags=re.S)


def _compact(text):
    return re.sub(r"\s+", "", _clean(text))


def _require(text, fragment):
    if _compact(fragment) not in _compact(text):
        raise ValueError("unsupported C++ ownership or movement: " + fragment)


def _integer(text, name):
    match = re.search(r"\b" + re.escape(name) + r"\s*=\s*(\d+)\s*[,;}]", _clean(text))
    if not match:
        raise ValueError("missing numeric source identity: " + name)
    return int(match[1])


def _body(text, name):
    match = re.search(r"\b" + re.escape(name) + r"(?:\s*\[[^]]*\])*\s*=\s*\{", _clean(text))
    if not match:
        raise ValueError("missing C++ geometry array: " + name)
    text, start, depth = _clean(text), match.end(), 1
    for index in range(start, len(text)):
        depth += (text[index] == "{") - (text[index] == "}")
        if depth == 0:
            return text[start:index]
    raise ValueError("unterminated C++ geometry array: " + name)


def _numbers(body):
    parts = [part.strip() for part in body.split(",") if part.strip()]
    if not parts or any(not re.fullmatch(NUMBER, part) for part in parts):
        raise ValueError("unsupported numeric C++ geometry expression")
    values = [float(part.rstrip("fF")) for part in parts]
    if any(not math.isfinite(value) for value in values):
        raise ValueError("non-finite C++ geometry position")
    return values


def _rows(text, name, width):
    body = _body(text, name)
    matches = list(re.finditer(r"\{([^{}]+)\}", body))
    if re.sub(r"[\s,]", "", re.sub(r"\{[^{}]+\}", "", body)):
        raise ValueError("unsupported C++ geometry array contents: " + name)
    rows = [_numbers(match[1]) for match in matches]
    if not rows or any(len(row) != width for row in rows):
        raise ValueError("unexpected C++ geometry row width: " + name)
    return rows


def _function(text, name):
    text = _clean(text)
    match = re.search(r"\bvoid\s+" + re.escape(name) + r"\([^)]*\)\s*(?:override\s*)?\{", text)
    if not match:
        raise ValueError("missing C++ function: " + name)
    start, depth = match.end(), 1
    for index in range(start, len(text)):
        depth += (text[index] == "{") - (text[index] == "}")
        if not depth:
            return text[start:index]
    raise ValueError("unterminated C++ function: " + name)


def is_unrelated_gameobject_event_mutation(statement):
    """Ignore AC's GUID subqueries only when their event is outside this group."""
    sql = re.sub(r"[`\s]", "", statement).rstrip(";").lower()
    guid_query = r"selectguidfromgameobjectwhereidin\(\d+(?:,\d+)*\)"
    for pattern in (
        rf"deletefromgame_event_gameobjectwhere\(evententry=(-?\d+)\)and\(guidin\({guid_query}\)\)",
        rf"insertintogame_event_gameobject\(select(-?\d+),guidfromgameobjectwhereidin\(\d+(?:,\d+)*\)\)",
    ):
        match = re.fullmatch(pattern, sql)
        if match:
            return int(match[1]) not in SCOURGE_ZONE_EVENTS
    return False


def collect_scourge(source_root, zone_maps, circle_rows, circle_events, waypoint_by_path):
    """Guide players to possible invasion camps and city attack routes."""
    import acore_npc_source_reader as reader
    from acore_scripted_geometry import typed

    root = Path(source_root)
    world, script, header = ((root / path).read_text(encoding="utf-8")
                             for path in (SCOURGE_WORLD_STATE, SCOURGE_SCRIPT, SCOURGE_HEADER))
    if _integer(header, "GO_SUMMON_CIRCLE") != SCOURGE_CIRCLE:
        raise ValueError("Scourge summoning-circle template changed")
    actor_names = ("NPC_GHOUL_BERSERKER", "NPC_SPECTRAL_SOLDIER", "NPC_SKELETAL_SHOCKTROOPER",
                   "NPC_FLAMESHOCKER", "NPC_CRACKED_NECROTIC_CRYSTAL", "NPC_FAINT_NECROTIC_CRYSTAL")
    if tuple(_integer(header, name) for name in actor_names) != (*SCOURGE_CAMP_DROPPERS, *SCOURGE_CITY_STARTERS):
        raise ValueError("Scourge camp dropper or city starter identity changed")
    _require(world, "pallid->GetMotionMaster()->MoveWaypoint(pathID, false);")
    _require(world, "pathID = spawnLoc == 0 ? PATH_UNDERCITY_ROYAL_QUARTER : PATH_UNDERCITY_TRADE_QUARTER;")
    _require(world, "pathID = spawnLoc == 0 ? PATH_STORMWIND_KEEP : PATH_STORMWIND_TRADE_DISTRICT;")
    _require(script, "me->SummonCreature(entry, me->GetPosition(), TEMPSUMMON_TIMED_OR_DEAD_DESPAWN")
    _require(script, "GetClosestGameObjectWithEntry(me, GO_SUMMON_CIRCLE, 2.0f)")
    _require(script, "NPC_FLAMESHOCKER, me->GetPositionX(), me->GetPositionY(), me->GetPositionZ()")
    _require(script, "me->GetZoneId() == AREA_UNDERCITY ? SPELL_SUMMON_FAINT_NECROTIC_CRYSTAL : SPELL_SUMMON_CRACKED_NECROTIC_CRYSTAL")

    camps, city = {}, {}
    for row in circle_rows:
        guid = int(row["guid"])
        zone = SCOURGE_ZONE_EVENTS.get(circle_events.get(guid))
        if zone is None:
            continue
        point = reader.convert_world_to_zone(float(row["position_y"]), float(row["position_x"]),
                                             zone, zone_maps, map_id=int(row["map"]))
        if not point:
            raise ValueError(f"Unmapped Scourge summoning circle {guid}")
        camps.setdefault(zone, []).append((point, f"scourge:gameobject:{guid}"))
    if camps.keys() != set(SCOURGE_ZONE_EVENTS.values()):
        raise ValueError("Missing summoning-circle locations for one or more Scourge invasion zones")

    for zone, names in {
        1519: ("PATH_STORMWIND_KEEP", "PATH_STORMWIND_TRADE_DISTRICT"),
        1497: ("PATH_UNDERCITY_ROYAL_QUARTER", "PATH_UNDERCITY_TRADE_QUARTER"),
    }.items():
        sites = city[zone] = []
        for name in names:
            path = _integer(world, name)
            rows = waypoint_by_path.get(path, ())
            if len(rows) < 3:
                raise ValueError(f"Missing Scourge city attack waypoints for {name}")
            # Sample the route without drawing it as a patrol for its summons.
            for row in (rows[0], rows[len(rows) // 2], rows[-1]):
                point = reader.convert_world_to_zone(float(row["position_y"]), float(row["position_x"]),
                                                     zone, zone_maps, map_id=0)
                if not point:
                    raise ValueError(f"Scourge waypoint {path}:{row['point']} falls outside city {zone}")
                sites.append((point, f"scourge:waypoint_data:{path}:{row['point']}"))

    def record(sites_by_zone):
        spawns, origins = {}, {}
        for zone, sites in sites_by_zone.items():
            unique = {}
            for point, identity in sites:
                unique.setdefault(tuple(point), []).append(identity)
            key = f"n:{zone}"
            spawns[key] = typed([list(point) for point in unique])
            origins[key] = {f"n:{i}": values for i, values in enumerate(unique.values(), 1)}
        return {"spawns": spawns, "origins": {"spawns": origins}, "failures": {"spawns": []}}

    entries = {str(entry): record(camps) for entry in SCOURGE_CAMP_DROPPERS}
    entries["16383"] = record(city)
    entries["16431"] = record({1519: city[1519]})
    entries["16531"] = record({1497: city[1497]})
    return entries


def _av_sites(root):
    header = (root / (AV + "BattlegroundAV.h")).read_text(encoding="utf-8")
    script = (root / (AV + "BattlegroundAV.cpp")).read_text(encoding="utf-8")
    areas = (root / SOURCE_FILES[-1]).read_text(encoding="utf-8")
    map_id = _integer(areas, "MAP_ALTERAC_VALLEY")
    zone = _integer(areas, "AREA_ALTERAC_VALLEY")
    if (map_id, zone) != (30, 2597):
        raise ValueError("Alterac Valley map or area identity changed")
    _require(script, "Creature* BattlegroundAV::AddAVCreature(uint16 cinfoid, uint16 type)")
    _require(script, """if (type >= AV_CPLACE_MAX) {
        type -= AV_CPLACE_MAX;
        cinfoid = uint16(BG_AV_StaticCreaturePos[type][4]);
        creature = AddCreature(BG_AV_StaticCreatureInfo[cinfoid],
            type + AV_CPLACE_MAX, BG_AV_StaticCreaturePos[type][0],
            BG_AV_StaticCreaturePos[type][1], BG_AV_StaticCreaturePos[type][2],
            BG_AV_StaticCreaturePos[type][3]);
        isStatic = true;
    }""")
    _require(script, "for (i = 0; i < AV_STATICCPLACE_MAX; i++) AddAVCreature(0, i + AV_CPLACE_MAX);")
    infos = _numbers(_body(header, "BG_AV_StaticCreatureInfo"))
    rows = _rows(header, "BG_AV_StaticCreaturePos", 5)
    declared = re.search(r"\bBG_AV_StaticCreatureInfo\s*\[\s*(\d+)\s*\]", _clean(header))
    if not declared or len(infos) != int(declared[1]) or len(rows) != _integer(header, "AV_STATICCPLACE_MAX"):
        raise ValueError("AV static creature array counts changed incompatibly")
    if any(entry != int(entry) or entry < 1 for entry in infos):
        raise ValueError("AV static creature template identity is invalid")
    sites = {}
    for index, row in enumerate(rows):
        entry_index = int(row[4])
        if row[4] != entry_index or not 0 <= entry_index < len(infos):
            raise ValueError("AV static creature position index is invalid")
        entry = int(infos[entry_index])
        sites.setdefault(entry, []).append((index, row))
    return map_id, zone, sites


def collect_source_zones(source_root):
    """Keep AV's proven instance zones even without projected map markers."""
    root = Path(source_root)
    packet = {"version": 1, "entries": {}, "failures": []}
    try:
        map_id, zone, sites = _av_sites(root)
        entries = {}
        for entry, points in sites.items():
            origins = [f"cpp-zone:av:map:{map_id}:BG_AV_StaticCreaturePos:{i}:info:{int(row[4])}" for i, row in points]
            entries[str(entry)] = {"zones": [zone], "origins": {str(zone): origins}}
        packet["entries"] = entries
    except (OSError, ValueError) as error:
        packet["failures"].append({"source": "cpp-zone:av", "reasons": [str(error)]})
    return packet


FROZEN_HALLS = (
    (FOS, "forge_of_souls", "MAP_THE_FORGE_OF_SOULS", 632, 4809, 37596, 37597, "npc_fos_leader"),
    (POS, "pit_of_saron", "MAP_PIT_OF_SARON", 658, 4813, 36990, 36993, "npc_pos_leader"),
    (HOR, "halls_of_reflection", "MAP_HALLS_OF_REFLECTION", 668, 4820, 37223, 37221, "npc_hor_leader"),
)


def _alliance_swaps(instance, header):
    body = _function(instance, "OnCreatureCreate")
    switch = re.search(r"switch\s*\(\s*creature->GetEntry\(\)\s*\)\s*\{", body)
    if not switch:
        raise ValueError("Missing Frozen Halls creature entry switch")
    cases = body[switch.end():]
    labels = list(re.finditer(r"\b(?:case\s+(\w+)|default)\s*:", cases))
    for index, label in enumerate(labels):
        block = _compact(cases[label.end():labels[index + 1].start() if index + 1 < len(labels) else None])
        if "creature->UpdateEntry" not in block:
            continue
        prefix = cases[:label.start()]
        targets = re.findall(r"if\(GetTeamIdInInstance\(\)==TEAM_ALLIANCE\)creature->UpdateEntry\((NPC_\w+)\);", block)
        if (prefix.count("{") != prefix.count("}") or not (label[1] or "").startswith("NPC_")
                or len(targets) != 1 or block.count("creature->UpdateEntry") != 1):
            raise ValueError("Unsupported Frozen Halls creature replacement")
        yield _integer(header, label[1]), _integer(header, targets[0])


def npc_transformations(root, templates):
    result = {}
    for folder, name, *_ in FROZEN_HALLS:
        instance = (root / (folder + "instance_" + name + ".cpp")).read_text(encoding="utf-8")
        header = (root / (folder + name + ".h")).read_text(encoding="utf-8")
        for source, target in _alliance_swaps(instance, header):
            if source not in templates or target not in templates or source == target:
                raise ValueError(f"Invalid {name} creature replacement {source} -> {target}")
            result.setdefault(str(source), set()).add(target)
    return {key: sorted(values) for key, values in result.items()}


def _frozen_halls_sites(root, templates, spawns, paths, instances, accessories):
    areas = (root / SOURCE_FILES[-1]).read_text(encoding="utf-8")

    def read(path):
        return (root / path).read_text(encoding="utf-8")

    def check_actor(entry, script):
        if templates.get(entry, {}).get("ScriptName") != script:
            raise ValueError(f"Frozen Halls creature {entry} script binding changed")

    def spawn(entry, world):
        sites = spawns.get(entry, ())
        if (len(sites) != 1 or int(sites[0]["map"]) != world or int(sites[0]["phaseMask"]) != 1
                or sites[0].get("ScriptName")):
            raise ValueError(f"Expected one unphased Frozen Halls spawn for {entry}")
        return sites[0]

    for folder, name, map_name, world, zone, horde, alliance, script in FROZEN_HALLS:
        instance = read(folder + "instance_" + name + ".cpp")
        header = read(folder + name + ".h")
        if (_integer(areas, map_name) != world or instances.get(world, {}).get("script") != "instance_" + name
                or _integer(header, "NPC_SYLVANAS_PART1") != horde or _integer(header, "NPC_JAINA_PART1") != alliance):
            raise ValueError(f"Frozen Halls instance or leader identity changed for {name}")
        check_actor(horde, script)
        check_actor(alliance, script)
        marker = "case NPC_SYLVANAS_PART1:"
        _require(instance, marker)
        _require(_clean(instance).split(marker, 1)[1].split("break;", 1)[0],
                 "if (GetTeamIdInInstance() == TEAM_ALLIANCE) creature->UpdateEntry(NPC_JAINA_PART1);")
        site = spawn(horde, world)
        if folder == HOR:
            _require(instance, "RegisterInstanceScript(instance_halls_of_reflection, MAP_HALLS_OF_REFLECTION);")
            intro = read(HOR + "halls_of_reflection.cpp")
            _require(intro, "me->GetMotionMaster()->MovePoint(0, SpawnPos);")
            _require(intro, "case EVENT_PRE_INTRO_3: me->SetNpcFlag(UNIT_NPC_FLAG_GOSSIP | UNIT_NPC_FLAG_QUESTGIVER);")
            yield alliance, world, zone, _numbers(_body(header, "SpawnPos")), "hor:SpawnPos"
        else:
            binding = f'"instance_{name}"'
            symbol = "ForgeOfSoulsScriptName" if folder == FOS else "PitOfSaronScriptName"
            if symbol in _clean(instance):
                _require(header, f"constexpr char const* {symbol} = {binding};")
                binding = symbol
            _require(instance, f"InstanceMapScript({binding}, {map_name})")
            yield alliance, world, zone, _xyz(site), f"{name}:alliance:guid:{site['guid']}"

    boss = read(POS + "boss_scourgelord_tyrannus.cpp")
    header = read(POS + "pit_of_saron.h")
    instance = read(POS + "instance_pit_of_saron.cpp")
    check_actor(36658, "boss_tyrannus")
    spawn(36661, 658)
    if (_integer(header, "NPC_TYRANNUS") != 36658 or _integer(header, "NPC_RIMEFANG") != 36661
            or not any(int(r["entry"]) == 36661 and int(r["accessory_entry"]) == 36658
                       and int(r["seat_id"]) == 0 for r in accessories)):
        raise ValueError("Tyrannus vehicle binding changed")
    _require(boss, 'boss_tyrannus() : CreatureScript("boss_tyrannus")')
    _require(boss, "me->SetHomePosition(exitPos); me->GetMotionMaster()->MoveJump(exitPos, 10.0f, 2.0f);")
    yield 36658, 658, 4813, _numbers(_body(boss, "exitPos")), "pos:tyrannus:exitPos"

    outro = read(POS + "pit_of_saron.cpp")
    _require(instance, "if (data == DONE) instance->SummonCreature(NPC_SYLVANAS_PART2, TSLeaderSpawnPos);")
    _require(instance, "case NPC_SYLVANAS_PART2: if (GetTeamIdInInstance() == TEAM_ALLIANCE) creature->UpdateEntry(NPC_JAINA_PART2);")
    if "PATH_JAINA_OUTRO" in _clean(outro):
        if _integer(header, "PATH_BEGIN_VALUE") != 3000200 or _integer(outro, "POINT_OPEN_PORTCULLIS") != 7:
            raise ValueError("Pit of Saron questgiver route changed")
        _require(header, "PATH_JAINA_OUTRO = PATH_BEGIN_VALUE + 16,")
        _require(header, "PATH_SYLVANAS_OUTRO = PATH_BEGIN_VALUE + 17,")
        _require(outro, "me->GetMotionMaster()->MoveWaypoint(me->GetEntry() == NPC_JAINA_PART2 ? PATH_JAINA_OUTRO : PATH_SYLVANAS_OUTRO, false);")
        _require(outro, "case POINT_OPEN_PORTCULLIS: me->SetNpcFlag(UNIT_NPC_FLAG_QUESTGIVER);")
    else:
        _require(header, "#define PATH_BEGIN_VALUE 3000200")
        _require(outro, "me->GetMotionMaster()->MoveWaypoint(me->GetEntry() == NPC_JAINA_PART2 ? PATH_BEGIN_VALUE + 16 : PATH_BEGIN_VALUE + 17, false);")
        _require(outro, "case 7: me->SetNpcFlag(UNIT_NPC_FLAG_QUESTGIVER);")
    for entry, faction, path in ((38188, "JAINA", 3000216), (38189, "SYLVANAS", 3000217)):
        check_actor(entry, "npc_pos_leader_second")
        points = paths.get(path, ())
        if _integer(header, f"NPC_{faction}_PART2") != entry or [int(p["point"]) for p in points] != list(range(1, 8)):
            raise ValueError(f"Pit of Saron questgiver route changed for {entry}")
        yield entry, 658, 4813, _xyz(points[-1]), f"pos:waypoint:{path}:7"


def _xyz(row):
    return [float(row["position_" + axis]) for axis in "xyz"]


def _quest_actor_sites(root, templates, spawns, paths, instances, scripts, triggers):
    areas = (root / SOURCE_FILES[-1]).read_text(encoding="utf-8")

    def instance(folder, name, world):
        if (_integer(areas, "MAP_" + name.upper()) != world
                or instances.get(world, {}).get("script") != "instance_" + name):
            raise ValueError(f"Instance binding changed for {name}")
        return ((root / (folder + name + ".h")).read_text(encoding="utf-8"),
                (root / (folder + "instance_" + name + ".cpp")).read_text(encoding="utf-8"))

    def steps(actor, kind=0):
        if kind == 0 and (templates[actor].get("AIName") != "SmartAI" or templates[actor].get("ScriptName")):
            raise ValueError(f"Missing SmartAI binding for {actor}")
        return {int(r["id"]): r for r in scripts
                if int(r["source_type"]) == kind and int(r["entryorguid"]) == actor}

    def check(rows, index, action, param, **fields):
        row = rows.get(index, {})
        if any(int(row.get(key, -1)) != value for key, value in
               dict(action_type=action, action_param1=param, target_type=1, event_chance=100, **fields).items()):
            raise ValueError(f"Quest actor action {action} at step {index} changed")

    header, script = instance(SPIRE, "blackrock_spire", 229)
    actor = _integer(header, "NPC_SCARSHIELD_INFILTRATOR")
    sites = spawns.get(actor, ())
    if (_integer(header, "ITEM_UNADORNED_SEAL") != 12219
            or triggers.get(1946, {}).get("ScriptName") != "at_scarshield_infiltrator"
            or len(sites) != 1 or int(sites[0]["map"]) != 229 or int(sites[0]["phaseMask"]) != 1
            or sites[0].get("ScriptName") or int(sites[0]["MovementType"]) != 0):
        raise ValueError("Vaelan trigger or stationary actor changed")
    _require(script, "new at_scarshield_infiltrator();")
    _require(script, """if (Creature* creature = player->FindNearestCreature(NPC_SCARSHIELD_INFILTRATOR, 100.0f, true))
        { if (player->GetLevel() >= 57 && player->HasItemCount(ITEM_UNADORNED_SEAL))
        { creature->AI()->SetData(0, 1);""")
    rows = steps(actor)
    check(rows, 0, 80, 1029900, event_type=38, event_param1=0, event_param2=1)
    check(steps(1029900, 9), 2, 36, 10296)
    check(rows, 1, 80, 1029901, event_type=62, event_param1=12039, event_param2=1)
    check(steps(1029901, 9), 6, 82, 2)
    yield 10296, 229, 11253, _xyz(sites[0]), f"spire:smart:1029900:2:guid:{sites[0]['guid']}"

    header, script = instance(TERRACE, "magisters_terrace", 585)
    _require(script, "if (eventId == EVENT_SPAWN_KALECGOS)")
    _require(script, """if (Creature* kalecgos = instance->SummonCreature(NPC_KALECGOS, KalecgosSpawnPos))
        { kalecgos->GetMotionMaster()->MoveWaypoint(PATH_KALECGOS_FLIGHT, false);""")
    rows = steps(_integer(header, "NPC_KALECGOS"))
    check(rows, 0, 5, 293, event_type=34, event_param2=6, link=1)
    check(rows, 1, 207, 0, event_type=61, link=2)
    check(rows, 2, 67, 0, event_type=61)
    check(rows, 3, 11, 44762, event_type=59, event_param1=0, link=4)
    check(rows, 4, 227, 1, event_type=61, link=5)
    check(rows, 5, 67, 1, event_type=61)
    check(rows, 6, 11, 46307, event_type=59, event_param1=1, link=7)
    check(rows, 7, 11, 24085, event_type=61, link=8)
    check(rows, 8, 11, 44670, event_type=61, link=9)
    check(rows, 9, 36, 24848, event_type=61)
    path = _integer(header, "PATH_KALECGOS_FLIGHT")
    yield 24848, 585, (4131, 11349), _stationary_endpoint(paths.get(path, ()), 6), f"terrace:waypoint:{path}:6"

    header, script = instance(ICC, "icecrown_citadel", 631)
    _require(script, "InstanceMapScript(ICCScriptName, MAP_ICECROWN_CITADEL)")
    summons = (("LADY_JAINA_PROUDMOORE", "Jaina"), ("MURADIN_BRONZEBEARD", "Muradin"),
               ("UTHER_THE_LIGHTBRINGER", "Uther"), ("LADY_SYLVANAS_WINDRUNNER", "Sylvanas"))
    _require_lich_king_outro(script, "".join(
        f"instance->SummonCreature(NPC_{npc}_QUEST, {name}SpawnPos);" for npc, name in summons))
    for npc, name in summons:
        entry = _integer(header, f"NPC_{npc}_QUEST")
        yield entry, 631, 4812, _numbers(_body(script, name + "SpawnPos")), f"icc:{name}SpawnPos"


    yield from _raid_boss_sites(root, templates, spawns, paths, instances, areas)


def _require_lich_king_outro(script, calls):
    condition = "if (GetBossState(DATA_THE_LICH_KING) == DONE)"
    if "SummonLichKingOutroNpcs" in _clean(script):
        _require(script, condition + " SummonLichKingOutroNpcs();")
        _require(script, "void SummonLichKingOutroNpcs() {" + calls + "}")
    else:
        _require(script, condition + " {" + calls)


def _raid_boss_sites(root, templates, spawns, paths, instances, areas):
    def read(path):
        return (root / path).read_text(encoding="utf-8-sig")

    def boss(folder, name, world, symbol, entry):
        header = read(folder + name + ".h")
        map_name = "AHN_QIRAJ_TEMPLE" if world == 531 else name.upper()
        if (_integer(areas, "MAP_" + map_name) != world or instances.get(world, {}).get("script") != "instance_" + name
                or _integer(header, "NPC_" + symbol) != entry
                or templates.get(entry, {}).get("ScriptName") != "boss_" + symbol.lower()
                or spawns.get(entry)):
            raise ValueError(f"Raid boss binding or static placement changed for {entry}")
        return header

    boss(MC, "molten_core", 409, "RAGNAROS", 11502)
    script = read(MC + "boss_majordomo_executus.cpp")
    _require(script, "caster->SummonCreature(NPC_RAGNAROS, RagnarosSummonPos,")
    yield 11502, 409, 2717, _numbers(_body(script, "RagnarosSummonPos")), "molten_core:RagnarosSummonPos"

    boss(BWL, "blackwing_lair", 469, "NEFARIAN", 11583)
    script = read(BWL + "boss_nefarian.cpp")
    _require(script, "me->SummonCreature(NPC_NEFARIAN, NefarianSpawn)")
    _require(script, "nefarian->GetMotionMaster()->MoveWaypoint(NEFARIAN_PATH, false)")
    _require(script, "Position land = me->GetPosition(); me->GetMotionMaster()->MoveLand(0, land, 8.5f)")
    path = _integer(script, "NEFARIAN_PATH")
    points = paths.get(path, ())
    if [int(row["point"]) for row in points] != list(range(1, 10)):
        raise ValueError("Nefarian flight path changed")
    yield 11583, 469, (11290,), _xyz(points[-1]), f"blackwing_lair:waypoint:{path}:9"

    header = boss(AQ, "temple_of_ahnqiraj", 531, "OURO", 15517)
    script = read(AQ + "boss_ouro.cpp")
    actor = _integer(header, "NPC_OURO_SPAWNER")
    sites = spawns.get(actor, ())
    if (templates.get(actor, {}).get("ScriptName") != "npc_ouro_spawner" or _integer(script, "SPELL_SUMMON_OURO") != 26061
            or len(sites) != 1 or int(sites[0]["map"]) != 531 or int(sites[0]["phaseMask"]) != 1 or sites[0].get("ScriptName")):
        raise ValueError("Ouro summoning site changed")
    _require(script, "DoCastSelf(SPELL_SUMMON_OURO); hasSummoned = true;")
    _require(script, "if (creature->GetEntry() == NPC_OURO) { creature->SetInCombatWithZone();")
    yield 15517, 531, (3428,), _xyz(sites[0]), f"ahnqiraj:ouro-spawner:{sites[0]['guid']}"


def _stationary_endpoint(points, point):
    landing = [r for r in points if int(r["point"]) >= point]
    if not landing or int(landing[0]["point"]) != point or any(_xyz(r) != _xyz(landing[0]) for r in landing):
        raise ValueError(f"Quest actor no longer stationary from point {point}")
    return _xyz(landing[0])


def collect(source_root, zone_maps, *, frozen_halls=None, quest_actors=None):
    import acore_npc_source_reader as reader
    from acore_scripted_geometry import typed

    source_root = Path(source_root)
    entries = {}

    def packet_entry(entry, function, *args):
        data = {"spawns": {}, "waypoints": {}, "origins": {"spawns": {}, "waypoints": {}},
                "failures": {"spawns": [], "waypoints": []}}
        entries[str(entry)] = data
        try:
            function(data, *args)
        except (OSError, ValueError) as error:
            # A structural failure invalidates both fields. No stale fallback.
            for field in ("spawns", "waypoints"):
                data[field] = {}
                data["origins"][field] = {}
                data["failures"][field].append({"source": "cpp-geometry:" + str(entry),
                                               "reasons": [str(error)]})

    def read(relative):
        return (source_root / relative).read_text(encoding="utf-8")

    def project(xyz, map_id, zone):
        row = dict(map=map_id, zoneId=zone, position_x=xyz[0], position_y=xyz[1], position_z=xyz[2])
        actual, point = reader.resolve_coordinate_zone(row, zone_maps)
        if actual != zone or not point:
            raise ValueError(f"C++ position does not map to reviewed zone {zone}")
        return point

    def put(data, field, zone, values, identities):
        data[field] = typed({zone: values})
        data["origins"][field] = {f"n:{zone}": {f"n:{i}": [identity]
                                                   for i, identity in enumerate(identities, 1)}}

    def jaina(data):
        header, script, instance = (read(HOR + name) for name in
                                   ("halls_of_reflection.h", "halls_of_reflection.cpp", "instance_halls_of_reflection.cpp"))
        areas = read(SOURCE_FILES[-1])
        if _integer(header, "NPC_JAINA_PART2") != 36955 or _integer(header, "NPC_SYLVANAS_PART2") != 37554:
            raise ValueError("HoR leader entry identity changed")
        map_id, zone = _integer(areas, "MAP_HALLS_OF_REFLECTION"), _integer(areas, "AREA_HALLS_OF_REFLECTION")
        _require(instance, "RegisterInstanceScript(instance_halls_of_reflection, MAP_HALLS_OF_REFLECTION);")
        _require(instance, "case NPC_SYLVANAS_PART2:")
        _require(instance, "if (GetTeamIdInInstance() == TEAM_ALLIANCE) creature->UpdateEntry(NPC_JAINA_PART2);")
        _require(instance, "creature->UpdatePosition(LeaderEscapePos, true);")
        _require(instance, "else if (GetBossState(DATA_LICH_KING) != DONE)")
        _require(instance, "else { creature->UpdatePosition(PathWaypoints[PATH_WP_COUNT - 1], true); creature->StopMovingOnCurrentPos(); }")
        _require(script, 'npc_hor_leader_second() : CreatureScript("npc_hor_leader_second")')
        _require(script, "return GetHallsOfReflectionAI<npc_hor_leader_secondAI>(creature);")
        _require(script, "for (uint8 i = WP_STOP[currentStopPoint - 1] + (currentStopPoint == 1 ? 0 : 1); i <= WP_STOP[currentStopPoint]; ++i) path.emplace_back(PathWaypoints[i].GetPositionX(), PathWaypoints[i].GetPositionY(), PathWaypoints[i].GetPositionZ());")
        _require(script, "me->GetMotionMaster()->MoveSplinePath(&path, FORCED_MOVEMENT_RUN);")
        rows = _rows(header, "PathWaypoints", 4)
        count = re.search(r"(?:#define\s+PATH_WP_COUNT\s+|constexpr\s+uint8\s+PATH_WP_COUNT\s*=\s*)(\d+)\b", _clean(header))
        stops = _numbers(_body(header, "WP_STOP"))
        if not count or len(rows) != int(count[1]) or stops != sorted(set(stops)) or stops[0] != 0 or stops[-1] != len(rows) - 1:
            raise ValueError("HoR route count or stop indexes changed incompatibly")
        escape = _numbers(_body(header, "LeaderEscapePos"))
        if len(escape) != 4:
            raise ValueError("HoR escape position has unexpected width")
        # Both are possible event-state positions; this is not a claim that both
        # copies exist at once or that the addon knows the current boss state.
        put(data, "spawns", zone, [project(escape, map_id, zone), project(rows[-1], map_id, zone)],
            ["cpp-position:hor:LeaderEscapePos:entry:36955", "cpp-position:hor:PathWaypoints:last:entry:36955"])
        put(data, "waypoints", zone, [[project(row, map_id, zone) for row in rows]], ["cpp-path:hor:PathWaypoints:entry:36955"])

    def alterac_valley(data, entry):
        if av_error:
            raise ValueError(av_error)
        if entry not in sites:
            raise ValueError(f"AV static placements removed for {entry}")
        put(data, "spawns", av_zone, [project(row, av_map, av_zone) for _, row in sites[entry]],
            [f"cpp-position:av:BG_AV_StaticCreaturePos:{i}:entry:{entry}" for i, _ in sites[entry]])

    packet_entry(36955, jaina)
    av_error = None
    try:
        av_map, av_zone, sites = _av_sites(source_root)
    except (OSError, ValueError) as error:
        av_error = str(error)
    for entry in (10981, 10990, 12051, 12096, 12097, 13176, 13179, 13236, 13257, 13438,
                  13442, 13577, 13617, 13797, 13798, 14185, 14186, 14188, 14282):
        packet_entry(entry, alterac_valley, entry)
    def actor_site(data, entry, world, zone, xyz, origin):
        if isinstance(zone, tuple):
            actual, point = reader.resolve_wdm_instance_floor(xyz[1], xyz[0], xyz[2], world, zone_maps)
            if actual not in zone or not point:
                raise ValueError(f"Unmapped instance floor for {entry}")
            zone = actual
        else:
            point = project(xyz, world, zone)
        put(data, "spawns", zone, [point], [f"cpp-position:{origin}:entry:{entry}"])

    for sites_fn, args in ((_frozen_halls_sites, frozen_halls), (_quest_actor_sites, quest_actors)):
        if not args:
            continue
        for entry, world, zone, xyz, origin in sites_fn(source_root, *args):
            packet_entry(entry, actor_site, entry, world, zone, xyz, origin)
    return {"version": 1, "entries": entries}


def collect_objects(source_root, zone_maps, actor_spawns=None, actor_templates=None, spell_object_bindings=None):
    """Fixed boss-reward chest positions; mode expressions bind actual entries."""
    import acore_npc_source_reader as reader
    from acore_scripted_geometry import typed

    source_root = Path(source_root)
    entries = {}
    packet_failures = []

    def read(relative):
        return (source_root / relative).read_text(encoding="utf-8")

    def literal_summon(text, expression):
        pattern = r"SummonGameObject\(" + re.escape(_compact(expression)) + ","
        pattern += ",".join("(" + NUMBER + ")" for _ in range(3)) + ","
        matches = re.findall(pattern, _compact(text))
        if len(matches) != 1:
            raise ValueError("missing or ambiguous fixed chest SummonGameObject call")
        return [float(value.rstrip("fF")) for value in matches[0]]

    def add(entry, map_name, xyz, identity, zone_name=None, spawn_mask=None, phase_region=None):
        areas = read(SOURCE_FILES[-1])
        map_id = _integer(areas, map_name)
        zone = _integer(areas, zone_name) if zone_name else zone_maps.get("instance_to_zone", {}).get(map_id)
        if not zone:
            raise ValueError("chest instance lacks client map context")
        actual, point = reader.resolve_coordinate_zone(dict(map=map_id, zoneId=zone,
            position_x=xyz[0], position_y=xyz[1], position_z=xyz[2]), zone_maps)
        ui = reader.zone_to_ui(actual, zone_maps) if actual else None
        valid_zone = actual == zone if zone_name else ui in zone_maps.get("ui_by_instance", {}).get(map_id, ())
        if not point or not valid_zone:
            raise ValueError("fixed chest position does not map to its reviewed instance/floor")
        if spawn_mask is not None:
            # These are distinct AC difficulty variants, including when the
            # offline map display cannot know the eventual instance mode.
            point = [point[0], point[1], 0, spawn_mask, map_id]
        if phase_region is not None:
            phase, region = phase_region
            point = [point[0], point[1], 0, spawn_mask or 1, map_id, phase, region]
        return {"spawns": typed({actual: [point]}), "waypoints": {},
                "origins": {"spawns": {f"n:{actual}": {"n:1": [identity]}}, "waypoints": {}},
                "failures": {"spawns": [], "waypoints": []}}

    def group(ids, function):
        try:
            result = function()
            for entry in ids:
                entries[str(entry)] = result[entry]
        except (OSError, ValueError) as error:
            for entry in ids:
                failure = {"source": f"cpp-object:{entry}", "reasons": [str(error)]}
                entries[str(entry)] = {"spawns": {}, "waypoints": {}, "origins": {},
                    "failures": {"spawns": [failure], "waypoints": [failure]}}

    def ordinary_actor(entry, map_id):
        rows = (actor_spawns or {}).get(entry, ())
        if not rows or any(row.get("map") != map_id or row.get("phaseMask") != 1 for row in rows):
            raise ValueError(f"C++ summoned object actor {entry} lacks ordinary-phase map evidence")
        # The summon inherits phase, not the actor's area. An unverified child
        # area stays zero so the bridge cannot apply a fabricated area filter.
        return 1, 0

    def mode_semantics(raid=False):
        core = read("src/server/game/AI/ScriptedAI/ScriptedCreature.h")
        if raid:
            _require(core, "case RAID_DIFFICULTY_10MAN_NORMAL: return normal10;")
            _require(core, "case RAID_DIFFICULTY_25MAN_NORMAL: return normal25;")
        else:
            _require(core, "case DUNGEON_DIFFICULTY_NORMAL: return normal5;")
            _require(core, "case DUNGEON_DIFFICULTY_HEROIC: return heroic10;")

    def inherited_phase_semantics():
        _require(read("src/server/game/Entities/Object/Object.cpp"),
                 "go->Create(map->GenerateLowGuid<HighGuid::GameObject>(), entry, map, GetPhaseMask(),")

    def malganis():
        header, script = read(CULLING + "culling_of_stratholme.h"), read(CULLING + "boss_mal_ganis.cpp")
        if _integer(header, "GO_MALGANIS_CHEST_H") != 193597 or _integer(header, "GO_MALGANIS_CHEST_N") != 190663:
            raise ValueError("Malganis chest mode identities changed")
        xyz = literal_summon(script, "DUNGEON_MODE(GO_MALGANIS_CHEST_N, GO_MALGANIS_CHEST_H)")
        mode_semantics()
        _require(read("src/server/game/Entities/Object/Object.cpp"), "entry, this, PHASEMASK_NORMAL,")
        return {193597: add(193597, "MAP_THE_CULLING_OF_STRATHOLME", xyz, "cpp-object:malganis:GO_MALGANIS_CHEST_H", spawn_mask=2)}

    def thorim():
        header, script = read(ULDUAR + "ulduar.h"), read(ULDUAR + "boss_thorim.cpp")
        if _integer(header, "GO_THORIM_CHEST") != 194312 or _integer(header, "GO_THORIM_CHEST_HERO") != 194314:
            raise ValueError("Thorim chest mode identities changed")
        _require(script, "uint32 chestId = me->GetMap()->Is25ManRaid() ? GO_THORIM_CHEST_HERO : GO_THORIM_CHEST;")
        _require(script, "if (_hardMode) chestId += 1;")
        xyz = literal_summon(script, "chestId")
        _require(read("src/server/game/Entities/Object/Object.cpp"), "entry, this, PHASEMASK_NORMAL,")
        return {entry: add(entry, "MAP_ULDUAR", xyz, f"cpp-object:thorim:chestId:{entry}", spawn_mask=mask)
                for entry, mask in ((194313, 1), (194314, 2))}

    def mimiron():
        header, script = read(ULDUAR + "ulduar.h"), read(ULDUAR + "boss_mimiron.cpp")
        for name, entry in (("GO_MIMIRON_CHEST", 194789), ("GO_MIMIRON_CHEST_HARD", 194957),
                            ("GO_MIMIRON_CHEST_HERO", 194956), ("GO_MIMIRON_CHEST_HERO_HARD", 194958)):
            if _integer(header, name) != entry:
                raise ValueError("Mimiron chest mode identities changed")
        _require(script, "uint32 chestId = (_hardmode ? RAID_MODE(GO_MIMIRON_CHEST_HARD, GO_MIMIRON_CHEST_HERO_HARD) : RAID_MODE(GO_MIMIRON_CHEST, GO_MIMIRON_CHEST_HERO))")
        xyz = literal_summon(script, "chestId")
        mode_semantics(raid=True)
        _require(read("src/server/game/Entities/Object/Object.cpp"), "entry, this, PHASEMASK_NORMAL,")
        return {entry: add(entry, "MAP_ULDUAR", xyz, f"cpp-object:mimiron:chestId:{entry}", spawn_mask=mask)
                for entry, mask in ((194957, 1), (194958, 2))}

    def magic():
        header, script = read(EYE + "eye_of_eternity.h"), read(EYE + "boss_malygos.cpp")
        _require(header, "#define HEART_OF_MAGIC DUNGEON_MODE(194158, 194159)")
        _require(script, "me->SummonGameObject(HEART_OF_MAGIC, HeartOfMagicPos.GetPositionX(), HeartOfMagicPos.GetPositionY(), HeartOfMagicPos.GetPositionZ(),")
        xyz = _numbers(_body(header, "HeartOfMagicPos"))
        if len(xyz) != 4:
            raise ValueError("Heart of Magic position has unexpected width")
        mode_semantics()
        inherited_phase_semantics()
        ordinary_actor(28859, 616)
        if "SetPhaseMask(" in _compact(script):
            raise ValueError("Heart of Magic actor has an unsupported phase mutation")
        return {entry: add(entry, "MAP_THE_EYE_OF_ETERNITY", xyz, f"cpp-object:malygos:HeartOfMagicPos:{entry}", spawn_mask=mask)
                for entry, mask in ((194158, 1), (194159, 2))}

    def drakuru():
        script = read(ZULDRAK)
        if _integer(script, "GO_DRAKURUS_LAST_WISH") != 202357:
            raise ValueError("Drakuru object identity changed")
        _require(script, "struct npc_overlord_drakuru_betrayal : public ScriptedAI")
        _require(script, "RegisterCreatureAI(npc_overlord_drakuru_betrayal);")
        xyz = literal_summon(script, "GO_DRAKURUS_LAST_WISH")
        phase_region = ordinary_actor(28998, 571)
        inherited_phase_semantics()
        if "SetPhaseMask(" in _compact(script):
            raise ValueError("Drakuru actor has an unsupported phase mutation")
        return {202357: add(202357, "MAP_NORTHREND", xyz, "cpp-object:drakuru:GO_DRAKURUS_LAST_WISH", "AREA_ZUL_DRAK", phase_region=phase_region)}

    def av_objects():
        header, script = read(AV + "BattlegroundAV.h"), read(AV + "BattlegroundAV.cpp")
        result = {}

        def put_many(entry, positions, identities):
            merged = {"spawns": {}, "waypoints": {}, "origins": {"spawns": {}, "waypoints": {}},
                      "failures": {"spawns": [], "waypoints": []}}
            for xyz, identity in zip(positions, identities):
                data = add(entry, "MAP_ALTERAC_VALLEY", xyz, identity, "AREA_ALTERAC_VALLEY", spawn_mask=1)
                for zone, units in data["spawns"].items():
                    target = merged["spawns"].setdefault(zone, {})
                    origin = merged["origins"]["spawns"].setdefault(zone, {})
                    for key, value in units.items():
                        new_key = f"n:{len(target) + 1}"
                        target[new_key] = value
                        origin[new_key] = data["origins"]["spawns"][zone][key]
            result[entry] = merged

        rows = _rows(header, "BG_AV_ObjectPos", 4)
        for side, expected in (("N", 178785), ("S", 178784)):
            if _integer(header, "BG_AV_OBJECTID_MINE_" + side) != expected:
                raise ValueError("AV mine object identity changed")
            low = _integer(header, f"AV_OPLACE_MINE_SUPPLY_{side}_MIN")
            high = _integer(header, f"AV_OPLACE_MINE_SUPPLY_{side}_MAX")
            first = _integer(header, f"BG_AV_OBJECT_MINE_SUPPLY_{side}_MIN")
            last = _integer(header, f"BG_AV_OBJECT_MINE_SUPPLY_{side}_MAX")
            if high - low != last - first or not 0 <= low <= high < len(rows):
                raise ValueError("AV mine object position range changed incompatibly")
            _require(script, f"for (uint16 i = 0; i <= (BG_AV_OBJECT_MINE_SUPPLY_{side}_MAX - BG_AV_OBJECT_MINE_SUPPLY_{side}_MIN); i++)")
            _require(script, f"AddObject(BG_AV_OBJECT_MINE_SUPPLY_{side}_MIN + i, BG_AV_OBJECTID_MINE_{side}, BG_AV_ObjectPos[AV_OPLACE_MINE_SUPPLY_{side}_MIN + i][0], BG_AV_ObjectPos[AV_OPLACE_MINE_SUPPLY_{side}_MIN + i][1], BG_AV_ObjectPos[AV_OPLACE_MINE_SUPPLY_{side}_MIN + i][2], BG_AV_ObjectPos[AV_OPLACE_MINE_SUPPLY_{side}_MIN + i][3],")
            put_many(expected, rows[low:high + 1], [f"cpp-object:av:BG_AV_ObjectPos:{i}:entry:{expected}" for i in range(low, high + 1)])

        _require(script, "for (uint16 i = 0; i <= (BG_AV_OBJECT_GENERIC_MAX - BG_AV_OBJECT_GENERIC_MIN); i++)")
        _require(script, "AddObject(BG_AV_OBJECT_GENERIC_MIN + i, std::get<0>(BG_AV_GenericObjectPos[i]), std::get<1>(BG_AV_GenericObjectPos[i]).GetPositionX(), std::get<1>(BG_AV_GenericObjectPos[i]).GetPositionY(), std::get<1>(BG_AV_GenericObjectPos[i]).GetPositionZ(),")
        body = _body(header, "BG_AV_GenericObjectPos")
        pattern = r"\{\s*(\d+)\s*,\s*\{([^{}]+)\}\s*,\s*\{([^{}]+)\}\s*\}"
        matches = list(re.finditer(pattern, body))
        if re.sub(r"[\s,]", "", re.sub(pattern, "", body)):
            raise ValueError("unsupported AV generic object position contents")
        if len(matches) != _integer(header, "BG_AV_OBJECT_GENERIC_MAX") - _integer(header, "BG_AV_OBJECT_GENERIC_MIN") + 1:
            raise ValueError("AV generic object count changed incompatibly")
        selected = {}
        for index, match in enumerate(matches):
            xyz, rotation = _numbers(match[2]), _numbers(match[3])
            if len(xyz) != 4 or len(rotation) != 4:
                raise ValueError("AV generic object position or rotation has unexpected width")
            selected.setdefault(int(match[1]), []).append((index, xyz))
        for entry, values in selected.items():
            put_many(entry, [xyz for _, xyz in values], [f"cpp-object:av:BG_AV_GenericObjectPos:{i}:entry:{entry}" for i, _ in values])
        return result

    def lantern():
        script, areas = read(HALLOWS), read(SOURCE_FILES[-1])
        if _integer(script, "SPELL_SUMMON_LANTERN") != 44255 or _integer(script, "NPC_SHADE_OF_HORSEMAN") != 23543:
            raise ValueError("Hallows End lantern spell or shade identity changed")
        if (spell_object_bindings or {}).get(44255) != 186887:
            raise ValueError("Lantern spell lacks verified fixed-destination gameobject binding")
        # Runtime spell corrections override the exported DBC target fields.
        # Both stages must retain the explicit landing destination; the original
        # missile target alone is not proof of the actual server placement.
        _require(read(SPELL_FIXES), """
            ApplySpellFix({ 44255, 44231 }, [](SpellInfo* spellInfo) {
                spellInfo->Effects[EFFECT_0].TargetA = SpellImplicitTargetInfo(TARGET_DEST_DEST);
                spellInfo->Effects[EFFECT_0].TargetB = SpellImplicitTargetInfo();
            });
        """)
        _require(script, "struct npc_hallows_end_soh : public ScriptedAI")
        _require(script, "RegisterCreatureAI(npc_hallows_end_soh);")
        _require(script, "RegisterCreatureAI(npc_costumed_orphan_matron);")
        _require(script, "GetInitXYZ(x, y, z, o, path);")
        _require(script, "me->SummonCreature(NPC_SHADE_OF_HORSEMAN, x, y, z, o, TEMPSUMMON_CORPSE_TIMED_DESPAWN, 10000)")
        _require(script, "cr->AI()->DoAction(path);")
        _require(script, "void DoAction(int32 param) override { pos = param; }")
        died = _function(script, "JustDied")
        _require(died, "GetPosToLand(x, y, z); me->CastSpell(x, y, z, SPELL_SUMMON_LANTERN, true);")
        init, land = _function(script, "GetInitXYZ"), _function(script, "GetPosToLand")
        _require(init, "switch (me->GetAreaId())")
        _require(land, "switch (pos)")
        init_cases = re.findall(r"case\s+(AREA_\w+)\s*:(.*?)break\s*;", init, flags=re.S)
        land_cases = re.findall(r"case\s+(\d+)\s*:(.*?)break\s*;", land, flags=re.S)
        if len(init_cases) != 6 or len(land_cases) != 6:
            raise ValueError("Hallows End landing context count changed; review supported sites")
        paths = {}
        for area, body in init_cases:
            path = re.search(r"\bpath\s*=\s*(\d+)\s*;", body)
            if not path or int(path[1]) in paths:
                raise ValueError("ambiguous Hallows End landing path context")
            paths[int(path[1])] = _integer(areas, area)
        default = land.split("default:", 1)
        if len(default) != 2:
            raise ValueError("Hallows End unknown path behavior changed")
        _require(default[1], "x = 0; y = 0; z = 0; break;")
        matrons = {entry for entry, template in (actor_templates or {}).items()
                   if template.get("ScriptName") == "npc_costumed_orphan_matron"}
        if not matrons:
            raise ValueError("Lantern lacks static matron actor template context")
        data = {"spawns": {}, "waypoints": {}, "origins": {"spawns": {}, "waypoints": {}},
                "failures": {"spawns": [], "waypoints": []}}
        seen_paths = set()
        for path_text, body in land_cases:
            path = int(path_text)
            if path not in paths or path in seen_paths:
                raise ValueError("Hallows End landing path does not match matron context")
            seen_paths.add(path)
            context = [row for entry in matrons for row in (actor_spawns or {}).get(entry, ())
                       if row.get("areaId") == paths[path]]
            contexts = {(row.get("map"), row.get("zoneId"), row.get("phaseMask")) for row in context}
            if len(contexts) != 1:
                raise ValueError("Lantern landing map/zone/phase context is unavailable or ambiguous")
            map_id, zone, phase = next(iter(contexts))
            if map_id is None or not zone or phase != 1:
                raise ValueError("Lantern landing map or ordinary phase is unsupported")
            if any("SetPhaseMask(" in _compact(text) for text in (script,)):
                raise ValueError("Lantern actor has an unsupported phase mutation")
            match = re.fullmatch(";".join(axis + "=(" + NUMBER + ")" for axis in "xyz") + ";", _compact(body))
            if not match:
                raise ValueError("unsupported Hallows End landing coordinate expression")
            xyz = [float(value.rstrip("fF")) for value in match.groups()]
            actual, point = reader.resolve_coordinate_zone(dict(map=map_id, zoneId=zone,
                position_x=xyz[0], position_y=xyz[1], position_z=xyz[2]), zone_maps)
            if actual != zone or not point:
                raise ValueError("Lantern landing position does not map to its source context")
            key = f"n:{len(data['spawns'].setdefault(f'n:{actual}', {})) + 1}"
            data["spawns"][f"n:{actual}"][key] = typed([point[0], point[1], 0, 1, map_id, 1, 0])
            data["origins"]["spawns"].setdefault(f"n:{actual}", {})[key] = [f"cpp-object:hallows:GetPosToLand:{path}:map:{map_id}"]
        return {186887: data}

    group((193597,), malganis)
    group((194313, 194314), thorim)
    group((194957, 194958), mimiron)
    group((194158, 194159), magic)
    group((202357,), drakuru)
    group((186887,), lantern)
    try:
        entries.update({str(entry): value for entry, value in av_objects().items()})
    except (OSError, ValueError) as error:
        # Unlike a fixed chest, this table may introduce new entries on future
        # updates. A broken table/consumer proof invalidates the whole packet;
        # it must not masquerade as deletion of formerly collected objects.
        packet_failures.append({"source": "cpp-object:av-arrays", "reasons": [str(error)]})
    return {"version": 1, "entries": entries, "failures": packet_failures}
