"""Prove optional quest travel hints from bound gossip actions and portals.

Gossip text is not destination evidence: some AC options have swapped labels.
Only follow reviewed transport actions and quest-state conditions.
"""

from collections import defaultdict
import hashlib
import re

from acore_item_compatibility import number
from acore_cpp_geometry import _clean
from acore_quest_guide_labels import describe_guide


TAXI_SOURCE = "src/server/scripts/World/npc_taxi.cpp"
TAXI_DIGEST = "6dbf2ff9711c4c7bab0a38d21d7762f2e83aa569800e6e6e883df9dbb32f0a56"
CORE_SOURCE_FILES = (
    TAXI_SOURCE,
    "src/server/game/Conditions/ConditionMgr.cpp",
    "src/server/game/Conditions/ConditionMgr.h",
    "src/server/game/Quests/QuestDef.h",
    "src/server/game/Entities/Player/PlayerGossip.cpp",
    "src/server/game/AI/SmartScripts/SmartScript.cpp",
    "src/server/game/AI/SmartScripts/SmartScriptMgr.h",
    "src/server/game/Spells/SpellEffects.cpp",
)

# ConditionMgr::Meets and QuestStatus: none, complete, incomplete, failed, rewarded.
QUEST_STATE_MASK = 1 | 2 | 8 | 32 | 64
ACTIVE_QUEST_STATES = 2 | 8


def quest_state_mask(row):
    """Interpret only built-in quest-state predicates with valid parameters."""
    kind = number(row, "ConditionTypeOrReference")
    if number(row, "ConditionValue3"):
        return None
    value = number(row, "ConditionValue2")
    if kind in (9, 28):
        return (8 if kind == 9 else 2) if not value else None
    if kind == 47 and value > 0 and not value & ~QUEST_STATE_MASK:
        return value
    return None


def _vehicle_trip(npc, spell_id, spells, creatures, custom):
    # Reviewed player force-casts. Other vehicle summons can be combat objectives.
    trips = {(25459, 45600): (11636, 45601, 25460),
             (29428, 58061): (12862, 56859, 30477),
             (29428, 58062): (13060, 56899, 30487),
             (31081, 58349): (13418, 56839, 30470),
             (31085, 58352): (13419, 57418, 30585)}
    if (npc, spell_id) not in trips:
        return None
    quest, trigger, vehicle = trips[npc, spell_id]
    spell, summon = spells[spell_id], spells.get(trigger, {})
    if (number(spell, "Effect1") == 140 and number(spell, "EffectImplicitTargetA1") == 25
            and not number(spell, "EffectImplicitTargetB1") and number(spell, "EffectTriggerSpell1") == trigger
            and trigger not in custom and number(summon, "Effect1") == 28
            and number(summon, "EffectMiscValue1") == vehicle and number(creatures.get(vehicle, {}), "VehicleId")):
        return {"questId": quest, "triggerSpell": trigger, "vehicleId": vehicle}


def _portal(objects, spells, bindings, entry, spell_id, quest, teleport, script=None):
    obj, spell = objects.get(entry, {}), spells.get(spell_id, {})
    # SpellEffects.cpp reads the teleport and quest from the two fixed effect values.
    return (number(obj, "type") == 22 and number(obj, "Data0") == spell_id
            and not obj.get("ScriptName") and not obj.get("AIName")
            and bindings.get(spell_id, set()) == ({script} if script else set())
            and number(spell, "Effect1") == 77 and number(spell, "EffectImplicitTargetA1") == 25
            and number(spell, "EffectDieSides1") == number(spell, "EffectDieSides2") == 1
            and number(spell, "EffectBasePoints1") + 1 == teleport
            and number(spell, "EffectBasePoints2") + 1 == quest
            and number(spells.get(teleport, {}), "Effect1") == 5)


def _timed_departure(npc, row, lists, predicates, objects, creatures, spells, bindings):
    reviewed = {
        28160: (2816000, 0, [(72, 0, 7), (134, 50860, 1), (1, 0, 1), (50, 190488, 8)]),
        28914: (2891400, 2, [(1, 0, 7), (11, 53097, 1)]),
        32346: (3234600, 2, [(81, 0, 1), (1, 0, 21), (11, 60904, 1), (1, 1, 1),
                           (50, 193948, 8), (81, 1, 1)]),
    }
    if npc not in reviewed or number(row, "target_type") != 1:
        return None
    key, mode, expected = reviewed[npc]
    steps = lists.get(key, {})
    if (number(row, "action_param1") != key or number(row, "action_param2") != mode
            or len(steps) != len(expected)):
        return None
    for index, action in enumerate(expected):
        step = steps.get(index, {})
        if ((key, 9, index) in predicates or number(step, "event_chance") != 100
                or any(number(step, field) for field in ("event_type", "event_phase_mask", "event_flags", "link"))
                or tuple(number(step, field) for field in ("action_type", "action_param1", "target_type")) != action):
            return None
    proof = {"rule": "timedDeparture", "actionListId": key}
    if npc == 28160:
        spell = spells.get(50860, {})
        if (50860 not in bindings and number(spell, "Effect1") == 28
                and number(spell, "EffectMiscValue1") == 28192 and number(creatures.get(28192, {}), "VehicleId")
                and number(objects.get(190488, {}), "Data5") == 12521):
            return {**proof, "questId": 12521, "spellId": 50860, "vehicleId": 28192}
    elif npc == 28914:
        spell = spells.get(53097, {})
        if (53097 not in bindings and number(spell, "Effect1") == 50 and number(spell, "EffectMiscValue1") == 191155
                and _portal(objects, spells, bindings, 191155, 53099, 12757, 53098, "spell_portal_effect_acherus")):
            return {**proof, "questId": 12757, "spellId": 53097, "portalId": 191155}
    elif _portal(objects, spells, bindings, 193948, 60900, 13369, 60901, "spell_q13369_fate_up_against_your_will"):
        return {**proof, "questId": 13369, "spellId": 60900, "portalId": 193948}


def _moonglade_portal(row, spells, creatures, bindings, clicks):
    force, summon, teleport = (spells.get(i, {}) for i in (57536, 57535, 57654))
    return (number(row, "action_type") == 134 and number(row, "action_param1") == 57536
            and number(row, "target_type") == 19 and number(row, "target_param1") == 30630
            and not bindings.keys() & {57536, 57535, 57654}
            and number(force, "Effect1") == 140 and number(force, "EffectTriggerSpell1") == 57535
            and number(summon, "Effect1") == 28 and number(summon, "EffectMiscValue1") == 32790
            and number(creatures.get(32790, {}), "npcflag") & 16777216
            and any(number(c, "npc_entry") == 32790 and number(c, "spell_id") == 57654
                    and number(c, "cast_flags") == 1 and not number(c, "user_type") for c in clicks)
            and number(teleport, "Effect1") == 5 and number(teleport, "EffectImplicitTargetA1") == 1)


def derive(quests, creatures, spells, conditions, scripts, gossip_options,
           spell_scripts=(), source_root=None, objects=None, clicks=(), linked_spells=()):
    """Return optional departure hints, proof paths and explicitly unsupported candidates.

    Conditions 9/28/47 identify accepted quest states. Rewarded-only
    prerequisites and arbitrary gossip labels do not establish a quest flight.
    Other visibility conditions remain server-controlled; these are possible
    interaction locations, not a promise that an option is available right now.
    """
    menus = {(number(row, "MenuID"), number(row, "OptionID")): row for row in gossip_options}
    predicates, action_predicates = defaultdict(list), set()
    for row in conditions:
        source = number(row, "SourceTypeOrReferenceId")
        if source == 15:
            predicates[number(row, "SourceGroup"), number(row, "SourceEntry")].append(row)
        elif source == 22:
            action_predicates.add((number(row, "SourceEntry"), number(row, "SourceId"),
                                   number(row, "SourceGroup") - 1))
    objects = objects or {}
    custom_spells = defaultdict(set)
    for row in spell_scripts:
        if row.get("ScriptName"):
            custom_spells[abs(number(row, "spell_id"))].add(row["ScriptName"])
    actions, lists = defaultdict(dict), defaultdict(dict)
    for row in scripts:
        if number(row, "source_type") == 0:
            actions[number(row, "entryorguid")][number(row, "id")] = row
        elif number(row, "source_type") == 9:
            lists[number(row, "entryorguid")][number(row, "id")] = row
    guides, evidence, omissions = defaultdict(dict), [], []

    def add_hint(quest, npc):
        description = describe_guide("Speak with %s", ("monster", npc, creatures[npc]))
        guides[quest][npc] = {**description, 2: 5, 4: 0, 5: [["monster", npc]]}

    for quest, entry, spell, teleport in ((13188, 193053, 58420, 58421), (13189, 193052, 58418, 58419)):
        if quest not in quests:
            continue
        if not _portal(objects, spells, custom_spells, entry, spell, quest, teleport):
            omissions.append({"questIds": [quest], "reason": "unprovedQuestPortal"})
            continue
        description = describe_guide("Interact with %s", ("object", entry, objects[entry]))
        guides[quest][entry] = {**description, 2: 3, 4: 0, 5: [["object", entry]]}
        evidence.append({"questId": quest, "rule": "questPortal", "objectId": entry,
                         "spellId": spell, "teleportSpellId": teleport})

    # npc_taxi's quest gates and corresponding OnGossipSelect actions +5 and +15.
    if source_root and (10340 in quests or 10652 in quests):
        source = (source_root / TAXI_SOURCE).read_text(encoding="utf-8-sig")
        code = _clean(source)
        digest = hashlib.sha256(re.sub(r"\s+", "", code).encode()).hexdigest()
        for quest, npc, spell_id, path in ((10340, 19409, 35069, 612), (10652, 20162, 34905, 606)):
            if quest not in quests:
                continue
            actor, spell = creatures.get(npc, {}), spells.get(spell_id, {})
            if (digest != TAXI_DIGEST or actor.get("ScriptName") != "npc_taxi" or not number(actor, "npcflag") & 1
                    or spell_id in custom_spells or number(spell, "Effect1") != 123
                    or number(spell, "EffectMiscValue1") != path):
                omissions.append({"questIds": [quest], "reason": "unprovedScriptedTaxi"})
                continue
            add_hint(quest, npc)
            evidence.append({"questId": quest, "rule": "scriptedTaxi", "creatureId": npc,
                             "spellId": spell_id, "taxiPathId": path})

    for npc, rows in sorted(actions.items()):
        actor = creatures.get(npc, {})
        for root in sorted(rows.values(), key=lambda row: number(row, "id")):
            if number(root, "event_type") != 62:
                continue
            menu, option = number(root, "event_param1"), number(root, "event_param2")
            groups = defaultdict(list)
            for condition in predicates[menu, option]:
                groups[number(condition, "ElseGroup")].append(condition)
            candidates, unsupported_groups = [], []
            for group, members in sorted(groups.items()):
                recognizable = sorted({number(row, "ConditionValue1") for row in members
                                       if number(row, "ConditionTypeOrReference") in (9, 28, 47)
                                       and number(row, "ConditionValue1") in quests
                                       and not number(row, "NegativeCondition")})
                # References/custom predicates need their own source interpreter.
                if any(number(row, "ConditionTypeOrReference") <= 0 or row.get("ScriptName")
                       or number(row, "ConditionTarget") != 0
                       or (number(row, "ConditionTypeOrReference") in (9, 28, 47)
                           and quest_state_mask(row) is None) for row in members):
                    if recognizable:
                        unsupported_groups.append({"creatureId": npc, "menuId": menu,
                                                   "optionId": option, "elseGroup": group,
                                                   "questIds": recognizable,
                                                   "reason": "unsupportedFlightCondition"})
                    continue
                states, positive = {}, defaultdict(set)
                for row in members:
                    kind, quest = number(row, "ConditionTypeOrReference"), number(row, "ConditionValue1")
                    if kind not in (9, 28, 47) or quest not in quests:
                        continue
                    mask = quest_state_mask(row)
                    if number(row, "NegativeCondition"):
                        mask = QUEST_STATE_MASK & ~mask
                    elif mask & ACTIVE_QUEST_STATES:
                        positive[quest].add(kind)
                    states[quest] = states.get(quest, QUEST_STATE_MASK) & mask
                for quest, kinds in sorted(positive.items()):
                    if states[quest] & ACTIVE_QUEST_STATES:
                        candidates.append((quest, group, min(kinds), states[quest]))
            omissions.extend(unsupported_groups)
            if not candidates:
                continue
            context = {"creatureId": npc, "menuId": menu, "optionId": option,
                       "questIds": sorted({quest for quest, _, _, _ in candidates})}

            def omit(reason):
                omissions.append({**context, "reason": reason})

            if (npc <= 0 or actor.get("AIName") != "SmartAI" or actor.get("ScriptName")
                    or number(actor, "gossip_menu_id") != menu or not number(actor, "npcflag") & 1):
                omit("unprovedFlightGossipBinding")
                continue
            selected = menus.get((menu, option))
            moonglade = (npc, menu, option) == (30630, 9991, 0)
            if (not selected or number(selected, "OptionType") != 1
                    or not number(selected, "OptionNpcFlag") & number(actor, "npcflag")
                    or number(selected, "ActionMenuID") != (9992 if moonglade else 0) or number(selected, "BoxCoded")
                    or number(selected, "BoxMoney")):
                omit("unsupportedFlightGossipOption")
                continue
            if (number(root, "event_phase_mask") or number(root, "event_chance") != 100
                    or number(root, "event_flags") & ~512):
                omit("conditionalFlightEvent")
                continue
            flights, visited, row, reason = [], set(), root, None
            while row is not None:
                identity = number(row, "id")
                if identity in visited:
                    reason = "cyclicFlightActionLink"
                    break
                visited.add(identity)
                if ((npc, 0, identity) in action_predicates or number(row, "event_phase_mask")
                        or row is not root and (number(row, "event_type") != 61
                                               or number(row, "event_chance") != 100
                                               or number(row, "event_flags") & ~512)):
                    reason = "conditionalFlightAction"
                    break
                action = number(row, "action_type")
                if action == 80:
                    trip = _timed_departure(npc, row, lists, action_predicates, objects, creatures, spells, custom_spells)
                    if not trip:
                        reason = "unsupportedFlightActionChain"
                        break
                    flights.append({"actionId": identity, "actionType": action, **trip})
                elif moonglade and _moonglade_portal(row, spells, creatures, custom_spells, clicks):
                    flights.append({"actionId": identity, "actionType": action, "questId": 13073,
                                    "rule": "summonedPortal", "spellId": 57536, "portalCreatureId": 32790,
                                    "teleportSpellId": 57654})
                elif action in (11, 52):
                    if number(row, "target_type") != 7:
                        reason = "flightDoesNotTargetInvoker"
                        break
                    spell_id = number(row, "action_param1") if action == 11 else 0
                    spell = spells.get(spell_id)
                    if action == 11 and (not spell or spell_id in custom_spells):
                        reason = "missingOrScriptedFlightSpell"
                        break
                    paths = ([number(row, "action_param1")] if action == 52 else
                             [number(spell, "EffectMiscValue" + str(i)) for i in range(1, 4)
                              if number(spell, "Effect" + str(i)) == 123
                              and number(spell, "EffectImplicitTargetA" + str(i)) == 25
                              and not number(spell, "EffectImplicitTargetB" + str(i))])
                    trip = _vehicle_trip(npc, spell_id, spells, creatures, custom_spells)
                    if (npc, spell_id) == (24040, 51221):
                        taxi = spells.get(44280, {})
                        links = [number(r, "spell_effect") for r in linked_spells
                                 if number(r, "spell_trigger") == -51221 and not number(r, "type")]
                        if (links == [44280] and 44280 not in custom_spells and number(spell, "Effect1") == 6
                                and number(spell, "EffectImplicitTargetA1") == 25
                                and number(taxi, "Effect1") == 123 and number(taxi, "EffectMiscValue1") == 760
                                and number(taxi, "EffectImplicitTargetA1") == 25):
                            trip = {"rule": "taxiOnAuraRemoval", "questId": 11448, "triggerSpell": 44280, "taxiPathId": 760}
                    if trip:
                        flights.append({"actionId": identity, "actionType": action, "spellId": spell_id, **trip})
                    elif len(paths) != 1 or paths[0] <= 0:
                        reason = "unprovedTaxiPath"
                        break
                    else:
                        flights.append({"actionId": identity, "actionType": action,
                                        "spellId": spell_id, "taxiPathId": paths[0]})
                elif action not in (0, 1, 72):
                    reason = "unsupportedFlightActionChain"
                    break
                link = number(row, "link")
                if link and link not in rows:
                    reason = "missingFlightActionLink"
                    break
                row = rows.get(link) if link else None
            if reason or len(flights) != 1:
                omit(reason or "ambiguousOrMissingFlightAction")
                continue
            for quest, group, kind, state_mask in candidates:
                if flights[0].get("questId", quest) != quest:
                    continue
                add_hint(quest, npc)
                evidence.append({**context, "questId": quest, "elseGroup": group,
                                 "conditionType": kind, "allowedQuestStateMask": state_mask,
                                 "rule": "vehicleDeparture" if "vehicleId" in flights[0] else "questConditionedGossipTaxi",
                                 "proofScope": "departure interaction only",
                                 **flights[0]})
    return {"guides": {quest: [hints[npc] for npc in sorted(hints)]
                       for quest, hints in sorted(guides.items())},
            "evidence": evidence, "omissions": omissions}
