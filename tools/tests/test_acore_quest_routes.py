"""Exercise source-derived travel and multi-location quest markers."""
from collections import defaultdict
import unittest
from unittest.mock import patch

from _test_paths import ADDON_ROOT
import acore_quest_routes as routes


class RouteTests(unittest.TestCase):
    def test_child_rewards_require_an_active_parent_and_unique_shared_actor(self):
        quests = {338: {}, 339: dict(RewardItem1=2756, RewardAmount1=1),
                  340: dict(RewardItem1=2757, RewardAmount1=1)}
        addons = {339: dict(PrevQuestID=-338), 340: dict(PrevQuestID=-338)}
        metadata = {338: dict(objectives=((), (), ((2756,), (2757,))))}
        links = {q: {"start": {"creature": {716}, "item": set()}, "end": {"creature": {716}}}
                 for q in addons}

        def run(covered=()):
            return list(routes._reward_steps(quests, addons, metadata, links, {716: {"name": "Barnil"}}, {}, covered))

        parent, hints, proof = run()[0]
        self.assertEqual((parent, len(hints), len(proof)), (338, 1, 2))
        self.assertEqual((hints[0][2], hints[0][4], hints[0][5]), (5, 0, [["monster", 716]]))
        self.assertFalse(run({338}))
        quests[340]["RewardItem1"] = 2756
        self.assertFalse(run())
        quests[340]["RewardItem1"] = 2757
        addons[339]["PrevQuestID"] = 338
        self.assertEqual(run()[0][1][0][4], 2)
        links[340]["end"]["creature"].add(717)
        self.assertFalse(run())

    def test_cauldron_uses_the_displayed_item_slot(self):
        result = list(routes._reward_steps(
            {1712: {}, 1714: dict(RewardItem1=6851, RewardAmount1=1)}, {1714: dict(PrevQuestID=-1712)},
            {1712: dict(objectives=((), (), ((3357,), (3901,), (6851,))))},
            {1714: {"start": {"object": {89931}}, "end": {"object": {89931}}}},
            {}, {89931: {"name": "Cauldron"}}, set()))
        hint = result[0][1][0]
        self.assertEqual((hint[2], hint[4], hint[5]), (3, 3, [["object", 89931]]))

    def test_horn_uses_only_the_encounter_poi_and_verified_spell_chain(self):
        self.data["smart_scripts"] = [
            dict(entryorguid=30474, event_type=2, event_chance=100, action_type=80, action_param1=3047400, target_type=1),
            dict(entryorguid=3047400, source_type=9, event_chance=100, action_type=11, action_param1=56892, target_type=1)]
        self.data["quest_poi"] = [dict(QuestID=13058, ObjectiveIndex=i, MapID=571, id=-i) for i in (0, -1)]
        points = self.data["quest_poi_points"] = [dict(QuestID=13058, Idx1=i, X=60+i) for i in (0, 1)]
        spells = {56892: dict(Effect1=32, EffectTriggerSpell1=56890), 56890: dict(Effect1=76, EffectMiscValue1=194123)}

        def run():
            return routes._horn_encounter(self.rows, {30474: dict(AIName="SmartAI")}, spells,
                                          lambda marker, p: (67, [p["X"], 45]))

        self.assertEqual(run(), [60, 45])
        points.append(points[0])
        self.assertIsNone(run())
        points.pop()
        spells.pop(56890)
        self.assertIsNone(run())

    def test_scrying_orb_requires_matching_event_and_credit(self):
        self.data["smart_scripts"] = [dict(entryorguid=24844, event_type=59, event_param1=1,
                                            action_type=11, action_param1=46307, target_type=1)]
        orb = dict(entry=187578, type=13, Data2=16547)
        self.data["gameobject_template"] = [orb]
        spells = {46307: dict(Effect1=134, EffectMiscValue1=25042)}
        with patch.object(routes, "_code", return_value="EVENT_SPAWN_KALECGOS=16547}NPC_KALECGOS=24844}"
                          "if(eventId==EVENT_SPAWN_KALECGOS)instance->SummonCreature(NPC_KALECGOS,KalecgosSpawnPos)"):
            self.assertIs(routes._scrying_orb(None, self.rows, spells), orb)
            self.assertIsNone(routes._scrying_orb(None, self.rows, {}))
            orb["Data2"] += 1
            self.assertIsNone(routes._scrying_orb(None, self.rows, spells))

    def setUp(self):
        self.data = defaultdict(list)
        self.rows = self.data.__getitem__

    def test_summoned_finishers_require_a_single_bound_death_source(self):
        self.data["smart_scripts"] = [dict(entryorguid=7728, id=2, event_type=6, event_chance=100,
                                            action_type=11, action_param1=10853, action_param2=7, target_type=1)]
        npcs = {7728: dict(AIName="SmartAI"), 7729: {}}
        spells = {10853: dict(Effect1=28, EffectMiscValue1=7729, EffectImplicitTargetA1=32)}
        spawn = dict(guid=3049, id1=7728, phaseMask=1)

        def run(*points):
            return list(routes._summoned_finishers(self.rows, npcs, spells, points))

        self.assertEqual(run(spawn), [(7729, 7728, 10853)])
        self.assertFalse(run(spawn, dict(spawn, id1=7729)))
        self.assertFalse(run(spawn, dict(spawn, guid=3050)))
        self.data["conditions"] = [dict(SourceTypeOrReferenceId=22, SourceEntry=7728, SourceGroup=3)]
        self.assertFalse(run(spawn))

    def test_gossip_summon_requires_matching_complete_quest_and_option(self):
        self.data["smart_scripts"] = [dict(entryorguid=10, source_type=1, event_type=62, event_chance=100,
                                           event_param1=42, action_type=50, action_param1=20, target_type=8)]
        self.data["gameobject_template"] = [dict(entry=10, AIName="SmartGameObjectAI", type=2, Data3=42)]
        self.data["gameobject"] = [dict(id=10, phaseMask=1)]
        self.data["gossip_menu_option"] = [dict(MenuID=42, OptionID=0)]
        condition = dict(SourceTypeOrReferenceId=15, SourceGroup=42, SourceEntry=0,
                         ConditionTypeOrReference=28, ConditionValue1=5902)
        self.data["conditions"] = [condition, dict(condition, SourceEntry=1, ConditionValue1=5904)]
        self.assertEqual([r[:3] for r in routes._gossip_finishers(self.rows)], [(5902, 20, 10)])
        condition["NegativeCondition"] = 1
        self.assertFalse(list(routes._gossip_finishers(self.rows)))

    def test_whitebark_requires_a_single_focus_in_range_of_the_summon(self):
        self.data["event_scripts"] = [dict(id=12530, command=10, datalong=19456, x=12, y=0, z=0)]
        self.data["gameobject_template"] = [dict(entry=10, type=8, Data0=1401, Data1=15)]
        site = dict(id=10, map=530, phaseMask=1, position_x=0, position_y=0, position_z=0)
        self.data["gameobject"] = [site]
        args = self.rows, dict(StartItem=1), {1: dict(spellid1=2)}, {
            2: dict(Effect2=61, EffectMiscValue2=12530, RequiresSpellFocus=1401)}
        self.assertEqual(routes._runestone(*args)[0], 10)
        site["position_x"] = 100
        self.assertIsNone(routes._runestone(*args))
        self.data["gameobject"].append(dict(site, position_x=0))
        self.assertIsNone(routes._runestone(*args))

    def test_skorn_requires_the_restricted_summon_and_single_turn_in_point(self):
        self.data["quest_poi"] = [dict(QuestID=11248, ObjectiveIndex=-1, MapID=571)]
        self.data["quest_poi_points"] = [dict(QuestID=11248, X=1, Y=2)]
        self.data["spell_script_names"] = [dict(spell_id=43042, ScriptName="spell_item_summon_or_dismiss")]
        args = (self.rows, {11248: dict(StartItem=33311, QuestSortID=495)}, {33311: dict(spellid1=43042)},
                {43042: dict(Effect1=28, EffectMiscValue1=24060, EffectImplicitTargetA1=32, AreaGroupId=32)},
                {24060: {}}, lambda m, p: (495, [45, 32]))
        self.assertFalse(list(routes._item_destinations(*args, {})))
        self.assertEqual(len(list(routes._item_destinations(*args, {32: [4002]}))), 1)
        self.data["quest_poi_points"].append(dict(QuestID=11248, X=2, Y=3))
        self.assertFalse(list(routes._item_destinations(*args, {32: [4002]})))

    def test_mechaton_event_must_match_the_item_point(self):
        self.data["quest_poi"] = [dict(QuestID=12872, ObjectiveIndex=4, MapID=571)]
        self.data["quest_poi_points"] = [dict(QuestID=12872, X=7992, Y=-828)]
        self.data["event_scripts"] = [dict(id=19410, command=10, datalong=29775, x=7991.81, y=-827.6)]
        args = (self.rows, {12872: dict(StartItem=44704, QuestSortID=67, RequiredItemId1=41258, RequiredItemCount1=1)},
                {44704: dict(spellid1=55197)}, {55197: dict(Effect1=61, EffectMiscValue1=19410)},
                {29775: {}}, lambda m, p: (67, [37, 46]), {})
        self.assertEqual(len(list(routes._item_destinations(*args))), 1)
        self.data["event_scripts"][0]["x"] = 8000
        self.assertFalse(list(routes._item_destinations(*args)))

    def test_jokkum_requires_phased_spawn_at_objective_and_active_quest_gossip(self):
        self.data["quest_poi"] = [dict(QuestID=13010, ObjectiveIndex=0, MapID=571)]
        self.data["quest_poi_points"] = [dict(QuestID=13010, X=7346, Y=-2813)]
        self.data["conditions"] = [dict(SourceTypeOrReferenceId=15, SourceGroup=9900,
                                        ConditionTypeOrReference=9, ConditionValue1=13010)]
        self.data["gossip_menu_option"] = [dict(MenuID=9900, ActionMenuID=9899)]
        self.data["smart_scripts"] = [dict(entryorguid=30105, event_type=62, event_param1=9899, link=1),
                                      dict(entryorguid=30105, id=1, event_type=61, action_type=134, action_param1=56541)]
        spawn = dict(id1=30105, phaseMask=4, map=571, position_x=7345.9, position_y=-2812.95)
        args = self.rows, {30105: dict(AIName="SmartAI", gossip_menu_id=9900)}, [spawn]
        self.assertTrue(routes._jokkum(*args))
        spawn["phaseMask"] = 1
        self.assertFalse(routes._jokkum(*args))
        spawn["phaseMask"] = 4
        self.data["conditions"].clear()
        self.assertFalse(routes._jokkum(*args))

    def test_waygate_uses_departure_and_checks_opposite_endpoint(self):
        self.data["areatrigger"] = [dict(entry=5046, map=571, x=10, y=20, z=0),
                                    dict(entry=5047, map=1, x=500, y=600, z=0)]
        self.data["areatrigger_scripts"] = [dict(entry=5046, ScriptName="SmartTrigger")]
        action = dict(entryorguid=5046, source_type=2, event_type=46, event_param1=5046,
                      event_chance=100, action_type=134, action_param1=52056, target_type=7)
        self.data["smart_scripts"] = [action]
        self.data["conditions"] = [dict(SourceTypeOrReferenceId=22, SourceId=2, SourceEntry=5046,
                                        SourceGroup=1, ElseGroup=1, ConditionTypeOrReference=8, ConditionValue1=q)
                                   for q in (12559, 12613)]
        dest = dict(ID=52056, MapID=1, PositionX=501, PositionY=602, PositionZ=0)
        self.data["spell_target_position"] = [dest]
        spells = {52056: dict(Effect1=5, EffectImplicitTargetA1=1, EffectImplicitTargetB1=17)}

        def run():
            return list(routes._waygates(self.rows, spells, lambda m, p: (3711, [p["X"], p["Y"]])))

        self.assertEqual(run()[0][-1], {3711: [[10, 20]]})
        for row, key, value in ((dest, "PositionX", 900), (dest, "MapID", 571), (action, "target_type", 1)):
            old, row[key] = row[key], value
            self.assertFalse(run())
            row[key] = old
        self.data["conditions"].pop()
        self.assertFalse(run())

    def test_only_separate_spell_focus_sites_for_the_two_villages(self):
        self.data["quest_poi"] = [dict(QuestID=2932, ObjectiveIndex=16, id=i, MapID=0, WorldMapAreaId=26)
                                  for i in (1, 2)]
        self.data["quest_poi_points"] = [dict(QuestID=2932, Idx1=i, X=i * 100, Y=50) for i in (1, 2)]
        self.data["gameobject_template"] = [dict(entry=142698, type=8, Data0=303, Data1=10)]
        self.data["gameobject"] = [dict(id=142698, phaseMask=1, position_x=x, position_y=50) for x in (101, 202)]
        spells = {18887: dict(Effect1=24, EffectItemType1=9319),
                  11547: dict(RequiresSpellFocus=303, Effect2=16, EffectMiscValue2=2932)}

        def run():
            return list(routes._item_sites(self.rows, {2932: dict(StartItem=15002)},
                                           {15002: dict(spellid_1=18887), 9319: dict(spellid_1=11547)}, spells, []))

        self.assertEqual(run()[0][-1], [(101, 50), (202, 50)])
        self.data["gameobject"][1]["position_x"] = 102
        self.assertFalse(run())
        self.data["gameobject"][1]["position_x"] = 202
        spells[11547]["EffectMiscValue2"] = 1
        self.assertFalse(run())

    def test_bloodgem_requires_credit_and_filters_unrelated_crystals(self):
        self.data["quest_poi"] = [dict(QuestID=10204, ObjectiveIndex=16, id=1, MapID=530, WorldMapAreaId=479)]
        self.data["quest_poi_points"] = [dict(QuestID=10204, Idx1=1, Idx2=i, X=x, Y=y)
                                         for i, (x, y) in enumerate([(0, 0), (5, -2), (10, 0), (9, 9), (1, 9)])]
        self.data["conditions"] = [dict(SourceTypeOrReferenceId=13, SourceGroup=1, SourceEntry=34367,
                                        ConditionTypeOrReference=31, ConditionValue1=3, ConditionValue2=19421)]
        spells = {34367: dict(EffectApplyAuraName3=23, EffectTriggerSpell3=34379),
                  34379: dict(Effect3=16, EffectMiscValue3=10204)}
        spawns = [dict(id1=19421, map=530, phaseMask=1, position_x=x, position_y=4) for x in (2, 3, 15)]

        def run():
            return list(routes._item_sites(self.rows, {}, {28452: dict(spellid_1=34367)}, spells, spawns))

        self.assertEqual(run()[0][-1], [(2, 4), (3, 4)])
        spells[34379]["EffectMiscValue3"] = 0
        self.assertFalse(run())

    def test_death_knight_departures_require_spellclick_and_direction(self):
        self.data["npc_spellclick_spells"] = [dict(npc_entry=29488, spell_id=54568, cast_flags=3)]
        self.data["conditions"] = [dict(SourceTypeOrReferenceId=18, SourceGroup=29488, SourceEntry=54568,
                                        ConditionTypeOrReference=k, ConditionValue1=12670) for k in (8, 28)]
        spell = dict(Effect1=123, EffectMiscValue1=1053, EffectImplicitTargetA1=1)

        def run():
            with patch.object(routes, "_code", return_value=""):
                return {r[0] for r in routes._departures(ADDON_ROOT, self.rows, {29488: dict(npcflag=16777216)},
                                                         {54568: spell})}

        self.assertEqual(run(), {12670, 12714, 12778})
        spell["EffectMiscValue1"] = 1054
        self.assertFalse(run())
        spell["EffectMiscValue1"] = 1053
        self.data["npc_spellclick_spells"].clear()
        self.assertFalse(run())

    def test_kurzel_requires_the_scripted_spawn_and_preserves_existing_guides(self):
        self.data["smart_scripts"] = [dict(entryorguid=-127420, event_type=6, event_chance=100,
                                          action_type=11, action_param1=49952, target_type=1)]
        npcs = {27909: dict(AIName="SmartAI", name="Darkweb Victim"), 26664: dict(name="Kurzel")}
        spells = {49952: dict(Effect1=28, EffectMiscValue1=26664)}
        relations = {12037: {"start": {"creature": {26604}}, "end": {"creature": {26664}}}}
        spawn = dict(guid=127420, id1=27909, phaseMask=1, map=600)

        def run(points, existing=None):
            extra = dict(guides=existing or {}, optional={}, flights=dict(guides={}, evidence=[]))
            routes.extend(ADDON_ROOT, self.rows, {12037: {}}, {}, relations, npcs, {}, spells, points,
                          None, lambda s, q: (4196, [71.45, 17.73]), set(), extra, dict(guides={}, omissions=[]))
            return extra

        self.assertFalse(run([dict(spawn, guid=1)])["guides"])
        self.assertFalse(run([spawn], {12037: {"n:1": {}}})["optional"])
        valid = run([spawn])
        self.assertEqual(valid["optional"], {"12037": [1]})
        self.assertEqual(valid["guides"][12037]["n:1"]["n:3"], "Defeat Darkweb Victim to find Kurzel")
        spells[49952]["EffectMiscValue1"] = 1
        self.assertFalse(run([spawn])["guides"])
