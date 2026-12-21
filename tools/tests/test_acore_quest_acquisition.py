"""Acquisition guides must retain evidence for the interaction and the item."""
from collections import defaultdict
from pathlib import Path
import unittest
from unittest.mock import patch

from _test_paths import ADDON_ROOT
import acore_quest_acquisition as acquisition
from acore_scripted_geometry import typed


def loot(entry, item):
    return dict(Entry=entry, Item=item, Chance=25, LootMode=1)


class AcquisitionTests(unittest.TestCase):
    def setUp(self):
        self.tables = defaultdict(list)
        self.npcs, self.objects, self.spells = {}, {}, {}

    def generate(self, q, item, prior=None, **quest):
        extra = {"guides": {q: prior} if prior else {}, "evidence": []}
        acquisition.extend(ADDON_ROOT, self.tables.__getitem__, {q: quest},
                           {q: {"objectives": ((), (), ((item,),))}}, {}, self.npcs, self.objects,
                           {item: {"name": "Item"}}, self.spells, [], None, set(), extra)
        return extra["guides"].get(q)

    def test_wind_stones_require_matching_gossip_summons_and_loot(self):
        script = """
            GOSSIPID_WS = 6542, SPELL_DUKE_RANDOM = 24762, SPELL_DUKE_FIRE = 24766,
            NPC_DUKE_WATER = 15207, NPC_DUKE_FIRE = 15206, NPC_DUKE_EARTH = 15208, NPC_DUKE_AIR = 15220,
            if (sender == GOSSIPID_WS) {
                SummonNPC(me, player, RAND(NPC_DUKE_WATER, NPC_DUKE_FIRE, NPC_DUKE_EARTH, NPC_DUKE_AIR), SPELL_DUKE_RANDOM);
                SummonNPC(me, player, NPC_DUKE_FIRE, SPELL_DUKE_FIRE);
            }
            go->SummonCreature(npc, go->GetPositionX(), go->GetPositionY(), go->GetPositionZ(), player->GetOrientation());
        """
        self.npcs = {i: dict(lootid=i) for i in (15206, 15207, 15208, 15220)}
        self.spells = {24762: dict(EffectTriggerSpell1=24763), 24766: dict(EffectTriggerSpell1=24765)}
        self.objects = {i: dict(type=2, Data3=menu, ScriptName="go_wind_stone")
                        for i, menu in ((1, 6540), (2, 6542), (3, 6543), (4, 6542))}
        self.tables["gameobject"] = [dict(id=i, map=1, phaseMask=1) for i in (1, 2, 3)]
        self.tables["creature_loot_template"] = [loot(i, 20514) for i in self.npcs] + [loot(15206, 21989)]
        with patch.object(Path, "is_file", return_value=True), patch.object(Path, "read_text", return_value=script):
            self.assertEqual(self.generate(8363, 20514)["n:1"]["n:5"], typed([["object", 2]]))
            self.assertEqual(self.generate(8961, 21989)["n:1"]["n:5"], typed([["object", 2]]))
            self.tables["creature_loot_template"].pop()
            self.assertIsNone(self.generate(8961, 21989))
            self.tables["creature_loot_template"].pop()
            self.assertIsNone(self.generate(8363, 20514))

    def test_interactions_require_matching_loot_type_and_direct_items(self):
        self.tables["skinning_loot_template"] = [loot(7125, 11512), loot(10147, 11512)]
        self.npcs = {7125: dict(skinloot=7125), 11871: dict(skinloot=10147), 6188: dict(lootid=6188)}
        guide = self.generate(4106, 11512)["n:1"]
        self.assertEqual(guide["n:5"], typed([["monster", 7125]]))
        self.assertEqual(guide["n:3"], "Skin creatures for Item")
        self.tables["pickpocketing_loot_template"] = [loot(6188, 19775)]
        self.assertIsNone(self.generate(8234, 19775))
        self.npcs[6188].update(pickpocketloot=6188, name="Timbermaw Shaman")
        self.assertEqual(self.generate(8234, 19775)["n:1"]["n:3"], "Pickpocket Timbermaw Shaman")
        for change in (dict(Reference=1), dict(Chance=0), dict(LootMode=2)):
            with patch.dict(self.tables["pickpocketing_loot_template"][0], change):
                self.assertIsNone(self.generate(8234, 19775))

    def test_spellclick_container_needs_both_the_cast_and_contents(self):
        self.npcs[26477] = dict(AIName="SmartAI")
        self.tables["npc_spellclick_spells"] = [dict(npc_entry=26477, spell_id=61832, cast_flags=1)]
        self.tables["smart_scripts"] = [dict(entryorguid=26477, event_type=8, event_param1=61832,
                                            action_type=11, action_param1=47096, target_type=7)]
        self.spells[47096] = dict(Effect1=24, EffectItemType1=35792)
        self.assertIsNone(self.generate(11999, 35783))
        self.tables["item_loot_template"] = [loot(35792, 35783)]
        for q in (11999, 12000):
            self.assertEqual(self.generate(q, 35783)["n:1"]["n:5"], typed([["monster", 26477]]))
        self.spells.clear()
        self.assertIsNone(self.generate(12000, 35783))

    def test_testing_equipment_requires_unique_site_near_chemist(self):
        chemist = dict(id=10136, phaseMask=1, zoneId=1497, map=0, position_x=1, position_y=2, position_z=3)
        site = dict(chemist, id=174848)
        self.tables["gameobject"] = [site, dict(site, position_x=500)]
        self.tables["item_loot_template"] = [loot(15103, 12234)]
        quests = {4293: dict(QuestSortID=1497, ItemDrop2=12230, RequiredItemId1=12234),
                  4661: dict(RequiredItemId1=12230, RewardItem1=15103, RewardAmount1=1)}
        links = {4661: {side: {"object": {174848}} for side in ("start", "end")}}
        def sites():
            return list(acquisition._testing_sites(self.tables.__getitem__, quests, links, [chemist]))
        self.assertEqual(sites(), [(4293, 12234, 174848, site)])
        self.tables["gameobject"].append(site)
        self.assertFalse(sites())
        self.tables["gameobject"].pop()
        quests[4661]["RewardItem1"] += 1
        self.assertFalse(sites())

    def test_lords_require_unique_area_and_correct_loot_owner(self):
        self.npcs = {11152: dict(ScriptName="npc_the_scourge_cauldron"), 11075: dict(lootid=11075)}
        self.tables["creature_loot_template"] = [loot(11075, 13194)]
        actor = dict(id=11152, map=0, zoneId=28, areaId=199, phaseMask=1)
        script = ("switch(me->GetAreaId()){caseAREA_FELSTONE_FIELD:if(player->GetQuestStatus(5216)==QUEST_STATUS_INCOMPLETE"
                  "||player->GetQuestStatus(5229)==QUEST_STATUS_INCOMPLETE){me->SummonCreature(11075,0.0f,0.0f,0.0f,0.0f,")
        def sites(*actors):
            return list(acquisition._cauldrons(ADDON_ROOT, self.tables.__getitem__, self.npcs, actors))
        with patch.object(acquisition, "_code", return_value=script), patch.object(Path, "is_file", return_value=True), \
                patch.object(Path, "read_text", return_value="AREA_FELSTONE_FIELD = 199,"):
            self.assertEqual([r[:3] for r in sites(actor)], [(5216, 13194, 11075), (5229, 13194, 11075)])
            self.assertFalse(sites(actor, actor))
            self.assertFalse(sites(dict(actor, areaId=200)))
            self.npcs[11075]["lootid"] += 1
            self.assertFalse(sites(actor))

    def test_kaliri_nest_preserves_capture_instruction(self):
        self.npcs[19656] = dict(AIName="SmartAI")
        self.objects[181582] = dict(AIName="SmartGameObjectAI")
        self.tables["smart_scripts"] = [
            dict(source_type=1, entryorguid=181582, event_type=70, event_param1=2, action_type=12, action_param1=19656, target_type=1),
            dict(entryorguid=19656, event_type=11, action_type=87, action_param1=1965600, target_type=1),
            dict(source_type=9, entryorguid=1965600, action_type=11, action_param1=29396, target_type=1)]
        first = typed({5: [["monster", 17034]]})
        def run():
            return self.generate(9397, 23486, {"n:1": first}, RequiredItemId1=23486, StartItem=23485)
        self.assertEqual(run(), {"n:1": first})
        self.spells[29396] = dict(Effect1=28, EffectMiscValue1=17034)
        self.assertEqual(run()["n:2"]["n:5"], typed([["object", 181582]]))
        self.assertEqual(run()["n:1"], first)
