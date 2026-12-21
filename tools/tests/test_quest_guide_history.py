"""Regression coverage for recovered event objectives and migration inventory."""
import struct
import unittest
from unittest.mock import Mock

from _test_paths import ADDON_ROOT
import audit_acore_quest_sources as audit
import report_quest_guide_history as history


class GuideHistoryTests(unittest.TestCase):
    def test_separate_partial_later_restored_and_excluded_changes(self):
        event = {"triggerEnd": audit.typed(["Event", {1: [[10, 20]]}])}
        hint = {"extraObjectives": audit.typed([{4: 0, 5: [["monster", 22323]]}])}
        before = {q: {"Alliance1": {**event, **hint}} for q in range(1, 5)}
        merged = {3: before[3]}
        now = {1: {"Alliance1": event}, 2: before[2], 3: {"Alliance1": {"name": "Quest"}}}
        result = history.compare(before, merged, now, {4})
        cases = [q["cases"][0] for q in result["quests"]]
        self.assertEqual([c["status"] for c in cases], ["partial-or-alternate", "restored", "missing", "excluded"])
        self.assertEqual(cases[0]["missingSinceMerge"], ("hint:0:monster:22323",))
        self.assertEqual(cases[2]["missingLater"], ("event", "hint:0:monster:22323"))


class EventGuideTests(unittest.TestCase):
    def test_alterac_generals_require_the_valley_map_and_one_event_point(self):
        zones = audit.coordinates.parse_zone_maps(ADDON_ROOT)
        for quest, x, y, expected in ((7141, -1387, -208, [46.94, 87.52]), (7142, 705, -2, [42.08, 13.47])):
            marker = {"QuestID": quest, "ObjectiveIndex": 16, "MapID": 30, "WorldMapAreaId": 401}
            points = [{"QuestID": quest, "X": x, "Y": y}]

            def run(**changes):
                return audit.guides.event_pois(
                    {quest: {"AreaDescription": "Defeat general", "QuestSortID": 2597}}, {quest: {"specialFlags": 2}},
                    [{**marker, **changes}], points, set(),
                    lambda m, p: audit.project_event_poi(m, p, zones, {401: (30, 2597)}))["guides"]

            self.assertEqual(run()[quest], audit.typed(["Defeat general", {2597: [expected]}]))
            self.assertFalse(run(Floor=1))
            self.assertFalse(run(MapID=530))
            self.assertFalse(run(WorldMapAreaId=0))
            points.append(dict(points[0], Idx2=1))
            self.assertFalse(run())

    def test_linked_summon_needs_matching_credit_and_an_interior_point(self):
        accept = dict(entryorguid=164954, source_type=1, event_type=19, event_param1=4265,
                      event_chance=100, action_type=64, link=1)
        summon = dict(entryorguid=164954, source_type=1, event_type=61, id=1, event_chance=100,
                      action_type=12, action_param1=9546, target_type=8, target_x=-5314.81, target_y=430.89)
        pod = dict(id=164954, map=1, phaseMask=1)
        actors = {"4265": [["monster", 9546]]}
        marker = dict(QuestID=4265, ObjectiveIndex=16, MapID=1)
        points = [dict(QuestID=4265, Idx2=i, X=x, Y=y) for i, (x, y) in enumerate(
            [(-5323, 360), (-5319, 361), (-5247, 433), (-5319, 505), (-5323, 504), (-5395, 432)])]

        def run():
            sites = audit.guides.scripted_event_sites(
                None, {4265: {"start": {"object": {164954}}}}, actors, {9546: {"AIName": "SmartAI"}},
                {164954: {"AIName": "SmartGameObjectAI"}}, [accept, summon], [], [pod])
            return audit.guides.event_pois(
                {4265: {"AreaDescription": "Free Raschal."}}, {4265: {"specialFlags": 2}},
                [marker], points, set(), lambda m, p: (357, [72.1, 63.63]), sites=sites)["guides"]

        self.assertIn(4265, run())
        for row, field, value in ((accept, "link", 2), (summon, "target_type", 1), (summon, "target_x", -6000),
                                  (pod, "map", 0), (pod, "phaseMask", 2), (actors, "4265", [["monster", 1]])):
            old, row[field] = row[field], value
            self.assertFalse(run())
            row[field] = old

    def test_skettis_uses_the_avatars_move_destination_only_after_a_proved_summon(self):
        accept = dict(entryorguid=22373, event_type=19, event_param1=10879, event_chance=100,
                      action_type=80, action_param1=2237300, target_type=1)
        summon = dict(entryorguid=2237300, source_type=9, id=11, event_chance=100, action_type=12,
                      action_param1=22375, target_type=8, target_x=-1626.12, target_y=5402.47)
        move = dict(entryorguid=22375, event_type=54, event_chance=100, action_type=69,
                    target_type=8, target_x=-1641.12, target_y=5436.65)

        def run(*rows):
            return audit.guides.scripted_event_sites(
                None, {10879: {"start": {"creature": {22373}}}}, {"10879": [["monster", 22375]]},
                {entry: {"AIName": "SmartAI"} for entry in (22373, 22375)}, {}, rows,
                [dict(id1=22373, map=530, phaseMask=1)], [])

        self.assertEqual(run(accept, summon, move)[10879]["X"], move["target_x"])
        self.assertFalse(run(accept, summon))
        self.assertFalse(run(accept, summon, move, move))
        self.assertFalse(run(accept, dict(summon, action_param1=22376), move))
        self.assertFalse(run(dict(accept, action_param1=1), summon, move))

    def test_world_map_area_uses_server_map_and_zone(self):
        path = Mock()
        data = struct.pack("<4s4I11I", b"WDBC", 1, 11, 44, 1, 465, 530, 3483, *([0] * 8)) + b"\0"
        path.read_bytes.return_value = data
        self.assertEqual(audit.load_world_map_areas(path), {465: (530, 3483)})
        path.read_bytes.return_value = data[:-1]
        with self.assertRaisesRegex(ValueError, "layout"):
            audit.load_world_map_areas(path)

    def test_only_single_explicit_outdoor_events_fill_gaps(self):
        zones = audit.coordinates.parse_zone_maps(ADDON_ROOT)
        quest = {"AreaDescription": "Escort OOX-17/TN to safety", "QuestSortID": 440}
        marker = {"QuestID": 648, "ObjectiveIndex": 16, "id": 2, "MapID": 1, "WorldMapAreaId": 161}
        point = {"QuestID": 648, "Idx1": 2, "Idx2": 0, "X": -8339, "Y": -4315}
        fields = {"specialFlags": 2, "objectives": ((), (), ())}

        def run(markers=(marker,), points=(point,), metadata=fields, covered=()):
            return audit.guides.event_pois({648: quest}, {648: metadata}, markers, points, covered,
                lambda m, p: audit.project_event_poi(m, p, zones, {161: (1, 440)}))["guides"]

        self.assertEqual(run(), {648: audit.typed([quest["AreaDescription"], {440: [[59.37, 53.57]]}])})
        for change in ({"ObjectiveIndex": -1}, {"MapID": 530}, {"Floor": 1}, {"id": 1}, {"WorldMapAreaId": 0}):
            self.assertFalse(run(markers=[{**marker, **change}]))
        self.assertFalse(run(points=[point, {**point, "Idx2": 1}]))
        self.assertFalse(run(markers=[marker, marker]))
        self.assertFalse(run(metadata={"specialFlags": 0}))
        self.assertFalse(run(metadata={**fields, "objectives": (((123,),), (), ())}))
        self.assertFalse(run(covered={648}))

    def test_living_flare_credit_and_zone_are_required(self):
        quest = {"StartItem": 34253, "QuestSortID": 3483, "AreaDescription": "Legion Gateway Destroyed"}
        creatures = {k: {"AIName": "SmartAI"} for k in (22323, 24916)}
        spells = {key: {"Effect1": effect, "EffectMiscValue1": entry, "EffectImplicitTargetA1": target}
                  for key, effect, entry, target in [(44879, 28, 24916, 32), (44948, 3, 0, 7), (44947, 16, 11516, 27)]}
        conditions = [{"SourceTypeOrReferenceId": 13, "SourceEntry": spell, "SourceGroup": 1,
                       "ConditionTypeOrReference": 31, "ConditionValue1": 3, "ConditionValue2": entry}
                      for spell, entry in ((44877, 24916), (44948, 24959))]
        scripts = [{"entryorguid": 22323 if event == 6 else 24916, "event_type": event,
                    "action_type": action, "action_param1": value, "target_type": 1, **options}
                   for event, action, value, options in [
                       (6, 11, 44877, {}), (8, 11, 44944, {"event_param1": 44877}),
                       (23, 28, 44880, {"event_param1": 44944, "event_param2": 8, "link": 2}),
                       (61, 11, 46196, {"id": 2, "link": 3}), (61, 36, 24958, {"id": 3, "link": 4}),
                       (61, 22, 1, {"id": 4}), (60, 11, 44948, {"event_phase_mask": 1}),
                       (31, 11, 44947, {"event_phase_mask": 1, "event_param1": 44948})]]
        gateway = {"id": 24959, "guid": 97064, "zoneId": 3483, "map": 530, "phaseMask": 1,
                   "position_x": 828.737, "position_y": 2509.1, "position_z": 294}
        north = {**gateway, "map": 571, "zoneId": 3537}
        zones = audit.coordinates.parse_zone_maps(ADDON_ROOT)

        def run(spawns):
            return audit.summon_guides.living_flare(quest, {"spellid_1": 44879}, creatures, spells,
                scripts, conditions, spawns, lambda s, q: audit.project_escort_endpoint(s, s, q, zones))

        event, hint, proof = run([north, gateway])
        self.assertEqual(event, audit.typed([quest["AreaDescription"], {3483: [[58.68, 18.95]]}]))
        self.assertEqual(hint["n:5"], audit.typed([["monster", 22323]]))
        self.assertEqual(proof["triggerGuid"], 97064)
        for spawns in ([north], [gateway, gateway]):
            with self.assertRaisesRegex(ValueError, "gateway"):
                run(spawns)
        spells[44947]["EffectMiscValue1"] = 1
        with self.assertRaisesRegex(ValueError, "credit"):
            run([gateway])

    def test_event_region_needs_a_unique_credit_actor_inside_the_marker(self):
        marker = {"QuestID": 12427, "ObjectiveIndex": 16, "MapID": 571}
        points = [{"QuestID": 12427, "Idx2": i, "X": x, "Y": y} for i, (x, y) in enumerate(
            [(3281, -2344), (3336, -2289), (3281, -2234), (3226, -2289)])]
        spawn = {"id": 27719, "map": 571, "position_x": 3281.3, "position_y": -2289.1,
                 "phaseMask": 1, "guid": 102451}

        def run(spawns, actors=(("monster", 27719),)):
            return audit.guides.event_pois(
                {12427: {"AreaDescription": "Bear Wrestling!"}}, {12427: {"specialFlags": 2}},
                [marker], points, set(), lambda m, p: (394, [p["X"] - 3280, -p["Y"] - 2280]),
                {"12427": actors}, spawns)

        result = run([spawn])
        self.assertEqual(result["evidence"][0]["guid"], 102451)
        self.assertAlmostEqual(result["guides"][12427]["n:2"]["n:394"]["n:1"]["n:1"], 1.3)
        for change in ({"id": 1}, {"map": 0}, {"phaseMask": 2}, {"position_x": 3400}):
            self.assertFalse(run([{**spawn, **change}])["guides"])
        self.assertFalse(run([spawn, spawn])["guides"])
        self.assertFalse(run([spawn], [("monster", 27719), ("monster", 1)])["guides"])
        points[0]["Y"] += 1
        self.assertFalse(run([spawn])["guides"])
