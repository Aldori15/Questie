"""Exercise source-derived travel and multi-location quest markers."""
from collections import defaultdict
import unittest
from unittest.mock import patch

from _test_paths import ADDON_ROOT
import acore_quest_routes as routes


class RouteTests(unittest.TestCase):
    def setUp(self):
        self.data = defaultdict(list)
        self.rows = self.data.__getitem__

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
