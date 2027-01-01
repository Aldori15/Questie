"""Quest generation preserves helpers and baseline shape while refreshing source data."""
import contextlib
import copy
import io
import json
import subprocess
import unittest
from unittest.mock import patch

from _test_paths import ADDON_ROOT
import db_snapshot
import generate_acore_quest_base as exporter


def quest(**fields):
    reader = exporter.audit.metadata_reader
    row = {"s:" + field: exporter.audit.typed(reader.default_field_value(field)) for field in reader.FIELD_ORDER}
    row.update({"s:name": "Quest", "s:requiredLevel": 1, "s:questLevel": 2,
                "s:objectives": {}, "s:startedBy": {}, "s:finishedBy": {}, "s:zoneOrSort": 0, "s:childQuests": {},
                "s:inGroupWith": {}, "s:availableUntilCompleted": 0})
    row.update({"s:" + field: value for field, value in fields.items()})
    return row


def typed(value):
    return exporter.audit.typed(value)


def bootstrap(before, source):
    return exporter.make_manifest(before, source, {}, "snapshot-sha", {"sourceRevision": "source-sha"})


class QuestBaseTests(unittest.TestCase):
    def test_quest_source_revision(self):
        for revision in ("D808764BBEBE" + "a" * 28, "f" * 64, None, 'bad"code'):
            stream = io.StringIO()
            exporter.write_stream(stream, {}, source_revision=revision)
            text = stream.getvalue()
            self.assertEqual(len(text.encode()), exporter.candidate_size({}, source_revision=revision))
            if revision and len(revision) >= 40:
                self.assertIn(f'QuestieDB.questSourceRevision = "{revision.lower()}"', text)
            else:
                self.assertNotIn("questSourceRevision", text)

    def test_grouped_credit_order_uses_source_slots(self):
        credit = [[[11, 12], 12]]
        source = {
            1: quest(objectives=typed([[[12], [22]]])),
            2: quest(objectives=typed([[[22], [12]]])),
            3: quest(objectives=typed([[[12]], None, [[33]]])),
            4: quest(objectives=typed([[[12]], [[44]]])),
            5: quest(objectives=typed([[[12], [22]]])),
        }
        mixed = quest(objectives=typed({1: [[22]], 5: credit}))
        records = {
            1: mixed, 2: mixed, 3: quest(objectives=typed({3: [[33]], 5: credit})),
            4: quest(objectives=typed({2: [[44]], 5: credit})),
            5: quest(objectives=typed({5: credit + [[[22], 22]]})),
        }
        first = exporter.build_kill_credit_first(source, records)
        self.assertEqual(first, [1, 3])
        stream = io.StringIO()
        exporter.write_stream(stream, records, kill_credit_first=first)
        self.assertIn("QuestieDB.killCreditObjectiveFirst = {\n    [1] = true,\n    [3] = true,", stream.getvalue())
        self.assertEqual(len(stream.getvalue().encode()), exporter.candidate_size(records, kill_credit_first=first))

    def test_direct_gem_objectives_survive_auxiliary_material_filter(self):
        gems = {item: {"class": 3} for item in (36923, 36926, 36929, 36932)}
        source = {}
        for quest_id, objectives in ((13041, [36923]), (12918, [36929, 36932, 36926])):
            template = {f"RequiredItemId{i}": item for i, item in enumerate(objectives, 1)}
            helpers = exporter.audit.compatibility.derive_required_tool_items(template, gems, {})
            self.assertEqual(helpers, [])
            source[quest_id] = quest(objectives=typed({3: [[item] for item in objectives]}),
                                     requiredSourceItems=typed(helpers))
        result = exporter.build_records(source, bootstrap(source, source))
        for quest_id in source:
            self.assertEqual(result[quest_id]["s:objectives"], source[quest_id]["s:objectives"])
            self.assertEqual(result[quest_id]["s:requiredSourceItems"], {})

    def test_optional_travel_footer_requires_exact_generated_guide(self):
        hint = typed({2: 5, 3: "Speak with Pilot", 4: 0, 5: [["monster", 20]]})
        records = {1: quest(extraObjectives={"n:1": hint})}
        packet = {"guides": {"1": {"n:1": hint}}, "optional": {"1": [1], "99": [1]}}
        self.assertEqual(exporter.build_optional_extra_objectives(records, packet), {1: {1: True}})
        stream = io.StringIO()
        exporter.write_stream(stream, records, optional_objectives={1: {1: True}})
        self.assertIn("QuestieDB.questOptionalExtraObjectives = {\n    [1] = {[1]=true},\n}", stream.getvalue())
        records[1]["s:extraObjectives"]["n:1"] = typed({2: 3, 3: "Required interaction", 4: 0})
        with self.assertRaisesRegex(ValueError, "differs from its source proof"):
            exporter.build_optional_extra_objectives(records, packet)
        records[1]["s:extraObjectives"]["n:1"] = hint
        packet["optional"]["1"] = [False]
        with self.assertRaisesRegex(ValueError, "invalid optional"):
            exporter.build_optional_extra_objectives(records, packet)

    def test_generated_guide_keeps_english_and_compact_name_references(self):
        hint = typed({2: 3, 3: "Use Bane on Target", 4: 0, 5: [["monster", 1200]],
                      6: ["Use %s on %s", ["item", 7297], ["monster", 1200]]})
        records = {55: quest(extraObjectives={"n:1": hint})}
        stream = io.StringIO()
        exporter.write_stream(stream, records)
        self.assertIn('[3]="Use Bane on Target"', stream.getvalue())
        self.assertIn('[6]="Use %s on %s|i7297|n1200"', stream.getvalue())
        self.assertEqual(hint["n:6"]["n:2"], typed(["item", 7297]))

    def test_real_objective_link_cannot_be_marked_optional(self):
        hint = typed({2: 5, 3: "Linked objective", 4: 1, 5: [["monster", 20]]})
        records = {1: quest(extraObjectives={"n:1": hint})}
        packet = {"guides": {1: {"n:1": hint}}, "optional": {"1": [1]}}
        with self.assertRaisesRegex(ValueError, "differs from its source proof"):
            exporter.build_optional_extra_objectives(records, packet)

    def test_verified_objective_views_require_current_credit_sources(self):
        source = {1: quest(objectives=typed({1: [[10]]}))}
        before = {1: quest(objectives=typed({1: [[20]]}))}
        manifest = bootstrap(before, source)
        manifest["accuracyPolicy"] = "verified-source-fields-v1"
        proof = {"10": [["monster", 20]]}
        self.assertEqual(exporter.build_records(source, manifest, proof)[1]["s:objectives"], before[1]["s:objectives"])
        with self.assertRaisesRegex(ValueError, "objective display proof changed"):
            exporter.build_records(source, manifest, {})
        manifest["legacyFields"] = {"1": {"extraObjectives": {}}}
        with self.assertRaisesRegex(ValueError, "inherited helpers"):
            exporter.validate_manifest(manifest)


    def test_cauldron_views_keep_three_alternatives_in_one_verified_objective(self):
        ids = (13279, 13281, 13295, 13297)
        source = {quest_id: quest(objectives=typed({1: [[31767]]})) for quest_id in ids}
        manifest = bootstrap(source, source)
        manifest["accuracyPolicy"] = "verified-source-fields-v1"
        production = json.loads((ADDON_ROOT / "tools/data/acore_quest_compatibility.json").read_text(encoding="utf-8"))
        manifest["overrides"] = {str(quest_id): production["overrides"][str(quest_id)] for quest_id in ids}
        proof = {"31767": [["monster", entry] for entry in (31773, 32427, 32442)]}
        expected = typed({5: [{1: [31773, 32427, 32442], 2: 31767, 4: 3}]})
        records = exporter.build_records(source, manifest, proof)
        for quest_id in ids:
            self.assertEqual(records[quest_id]["s:objectives"], expected)
            self.assertEqual(source[quest_id]["s:objectives"], typed({1: [[31767]]}))
        for missing in (31773, 32427, 32442):
            with self.subTest(missing=missing):
                incomplete = {"31767": [actor for actor in proof["31767"] if actor[1] != missing]}
                with self.assertRaisesRegex(ValueError, "objective display proof changed"):
                    exporter.build_records(source, manifest, incomplete)

    def test_child_relations_follow_source_without_baseline_exceptions(self):
        def source(rows):
            for key, children in exporter.audit.derive_child_quests(rows).items():
                rows[int(key)]["s:childQuests"] = children
            return rows

        raw = source({1: quest(), 2: quest(parentQuest=1), 3: quest(parentQuest=1), 4: quest(parentQuest=1)})
        before = copy.deepcopy(raw)
        before[1]["s:childQuests"] = typed([3, 2, 90])
        manifest = bootstrap(before, raw)
        self.assertEqual(exporter.build_records(raw, manifest)[1]["s:childQuests"], typed([2, 3, 4]))
        self.assertNotIn("childQuests", manifest["legacyFields"].get("1", {}))
        self.assertNotIn("childQuests", manifest["lists"].get("1", {}))
        fresh = source({1: quest(), 2: quest(), 3: quest(parentQuest=1),
                        4: quest(parentQuest=1), 5: quest(parentQuest=1)})
        fresh[1]["s:childQuests"] = typed([90])  # Do not trust stale cached reverse links.
        result = exporter.build_records(fresh, manifest)
        self.assertEqual(result[1]["s:childQuests"], typed([3, 4, 5]))

    def test_child_relations_reject_compatibility_overrides(self):
        raw = {1: quest()}
        manifest = bootstrap(raw, raw)
        manifest["lists"]["1"] = {"childQuests": exporter.make_list_policy(typed([90]), {})}
        with self.assertRaisesRegex(ValueError, "Invalid lists fields"):
            exporter.build_records(raw, manifest)

    def test_absent_child_lists_stay_absent_until_source_children_exist(self):
        raw = {1: quest()}
        before = copy.deepcopy(raw)
        del before[1]["s:childQuests"]
        manifest = bootstrap(before, raw)
        self.assertEqual(exporter.build_records(raw, manifest), before)
        raw[1]["s:childQuests"] = typed([2])
        raw[2] = quest(parentQuest=1)
        self.assertEqual(exporter.build_records(raw, manifest)[1]["s:childQuests"], typed([2]))

    def test_chain_routing_infers_same_actor_faction_handoffs(self):
        for parent, actors in ((652, typed({2: [2688]})), (10000, typed({1: [500]}))):
            with self.subTest(parent=parent):
                source = {
                    parent: quest(finishedBy=actors),
                    parent + 1: quest(requiredRaces=1101, preQuestSingle=typed([parent]), startedBy=actors),
                    parent + 2: quest(requiredRaces=690, preQuestSingle=typed([parent]), startedBy=actors),
                }
                self.assertEqual(exporter.build_chain_selections(source, source), {
                    "Alliance": {parent: {"s:nextQuestInChain": parent + 1}},
                    "Horde": {parent: {"s:nextQuestInChain": parent + 2}},
                })

    def test_chain_routing_leaves_ambiguous_or_incomplete_evidence_alone(self):
        source = {
            1: quest(finishedBy=typed({2: [10]})),
            2: quest(requiredRaces=1101, preQuestSingle=typed([1]), startedBy=typed({2: [10]})),
            3: quest(requiredRaces=690, preQuestSingle=typed([1]), startedBy=typed({2: [10]})),
        }
        empty = {"Alliance": {}, "Horde": {}}
        for quest_id, field, value in (
            (1, "nextQuestInChain", 2),
            (2, "requiredRaces", 1),
            (2, "requiredClasses", 32),
            (2, "startedBy", typed({1: [10]})),
            (2, "preQuestSingle", typed([1, 8])),
            (2, "preQuestGroup", typed([8])),
        ):
            with self.subTest(field=field):
                changed = copy.deepcopy(source)
                changed[quest_id]["s:" + field] = value
                self.assertEqual(exporter.build_chain_selections(changed, changed), empty)
        source[4] = quest(preQuestGroup=typed([1, 8]))
        self.assertEqual(exporter.build_chain_selections(source, source), empty)
        self.assertEqual(exporter.build_chain_selections(source, {1: source[1], 2: source[2]}, {4}), empty)
        self.assertEqual(exporter.build_chain_selections(source, source, {3, 4}), empty)

    def test_addon_handoff_is_display_only_and_requires_matching_prerequisites(self):
        source = {
            112: quest(finishedBy=typed({1: [1]})),
            114: quest(startedBy=typed({1: [2]}), preQuestSingle=typed([112])),
            116: quest(startedBy=typed({1: [1]}), preQuestSingle=typed([112, 114])),
        }
        addon = [{"ID": 112, "NextQuestID": 114}, {"ID": 114, "PrevQuestID": 112},
                 {"ID": 116, "NextQuestID": 114}]
        handoffs = exporter.audit.derive_addon_quest_handoffs(addon)
        self.assertEqual(handoffs, {"112": 114})
        links = exporter.build_display_chain_links(source, source, handoffs, {})
        self.assertEqual(links, {112: 114})
        self.assertFalse(source[112]["s:nextQuestInChain"])
        stream = io.StringIO()
        exporter.write_stream(stream, source, display_chain_links=links)
        self.assertIn("QuestieDB.questDisplayChainLinks = {\n    [112] = 114,\n}", stream.getvalue())
        self.assertEqual(exporter.build_display_chain_links(source, source, handoffs, {"Alliance": {112: {}}}, {116}), {})
        self.assertEqual(exporter.build_display_chain_links(source, source, handoffs, {}, {114}), {})
        source[114]["s:preQuestSingle"] = typed([116])
        self.assertEqual(exporter.build_display_chain_links(source, source, handoffs, {}), {})

    def test_mutual_handoff_can_point_to_a_grouped_followup(self):
        source = {
            1: quest(),
            2: quest(),
            3: quest(preQuestGroup=typed([1, 2]), requiredClasses=32),
        }
        handoffs = exporter.audit.derive_addon_quest_handoffs([
            {"ID": 1, "NextQuestID": 3, "ExclusiveGroup": -1},
            {"ID": 2, "NextQuestID": 3, "ExclusiveGroup": -1},
            {"ID": 3, "PrevQuestID": 1},
        ])
        self.assertEqual(exporter.build_display_chain_links(source, source, handoffs, {}), {1: 3})
        self.assertEqual(source[3]["s:preQuestGroup"], typed([1, 2]))
        source[1]["s:requiredClasses"] = 1
        self.assertEqual(exporter.build_display_chain_links(source, source, handoffs, {}), {})

    def test_prev_quest_handoffs_require_corroboration_and_preserve_explicit_routes(self):
        source = {
            21: quest(name="Skirmish at Echo Ridge"),
            54: quest(name="Report to Goldshire", preQuestSingle=typed([21])),
            60: quest(name="A series"),
            61: quest(name="A series", preQuestSingle=typed([60])),
            70: quest(name="A different quest"),
            71: quest(name="An optional unlock", preQuestSingle=typed([70])),
        }
        addon = [
            {"ID": 21}, {"ID": 54, "PrevQuestID": 21},
            {"ID": 60}, {"ID": 61, "PrevQuestID": 60},
            {"ID": 70}, {"ID": 71, "PrevQuestID": 70}, {"ID": 72, "PrevQuestID": -70},
        ]
        candidates = exporter.audit.derive_prev_quest_candidates(addon)
        self.assertEqual(candidates, {"54": 21, "61": 60, "71": 70})
        handoffs = exporter.build_prev_quest_handoffs(source, source, candidates)
        self.assertEqual(handoffs, {"21": 54, "60": 61})
        self.assertEqual(exporter.build_display_chain_links(source, source, handoffs, {}), {21: 54, 60: 61})
        source[21]["s:nextQuestInChain"] = 71
        self.assertEqual(exporter.build_display_chain_links(source, source, handoffs, {}), {60: 61})
        source[61]["s:specialFlags"] = 1
        self.assertEqual(exporter.build_prev_quest_handoffs(source, source, candidates), {"21": 54})
        addon[0]["NextQuestID"] = 71
        self.assertNotIn("54", exporter.audit.derive_prev_quest_candidates(addon))

    def test_prev_quest_handoffs_recognize_reviewed_series_with_different_subtitles(self):
        source = {
            1: quest(name="Test Flight: The Singing Ridge"),
            2: quest(name="Test Flight: Razaan's Landing", preQuestSingle=typed([1])),
            3: quest(name="Heroic: Archivum Data Disc"),
            4: quest(name="Heroic: The Celestial Planetarium", preQuestSingle=typed([3])),
        }
        candidates = {"2": 1, "4": 3}
        self.assertEqual(exporter.build_prev_quest_handoffs(source, source, candidates), {"1": 2})
        source[5] = quest(preQuestSingle=typed([1]))
        self.assertEqual(exporter.build_prev_quest_handoffs(source, source, candidates), {})

    def test_script_letter_starters_refresh_and_preserve_item_starter(self):
        source = {6681: quest(startedBy=typed({3: [17126]}))}
        selections = exporter.build_starter_selections(source, source,
                                                       {"918": 1, "3327": 2, "900001": 3},
                                                       {"6681": [918, 3327, 900001]})
        self.assertEqual(selections["Alliance"][6681]["s:startedBy"], typed({1: [918, 900001], 3: [17126]}))
        self.assertEqual(selections["Horde"][6681]["s:startedBy"], typed({1: [3327, 900001], 3: [17126]}))
        self.assertEqual(source[6681]["s:startedBy"], typed({3: [17126]}))

    def test_audited_trainer_quests_keep_neutral_starters_and_source_race_mask(self):
        source = {7562: quest(requiredRaces=595, startedBy=typed({1: [5520, 5753, 23535]})),
                  8254: quest(startedBy=typed({1: [4090, 5489]}))}
        records = exporter.build_records(source, bootstrap(source, source))
        selections = exporter.build_starter_selections(source, records,
                                                       {"5520": 1, "5753": 2, "23535": 3, "4090": 2, "5489": 1})
        self.assertEqual(records[7562]["s:requiredRaces"], 595)
        self.assertEqual(selections["Alliance"][7562], {"s:startedBy": typed({1: [5520, 23535]})})
        self.assertEqual(selections["Horde"][7562], {"s:startedBy": typed({1: [5753, 23535]})})
        self.assertEqual(selections["Alliance"][8254], {"s:startedBy": typed({1: [5489]})})
        self.assertEqual(selections["Horde"][8254], {"s:startedBy": typed({1: [4090]})})

    def test_faction_starters_refresh_without_inherited_trainer_lists(self):
        source = {1947: quest(startedBy=typed({1: [5497, 5885], 2: [123], 3: [456]})),
                  6681: quest(startedBy=typed({3: [17126]}))}
        result = exporter.build_starter_selections(source, source, {"5497": 1, "5885": 2})
        self.assertEqual(result["Alliance"][1947]["s:startedBy"], typed({1: [5497], 2: [123], 3: [456]}))
        self.assertEqual(result["Horde"][1947]["s:startedBy"], typed({1: [5885], 2: [123], 3: [456]}))
        self.assertNotIn(6681, result["Alliance"])
        fresh = {1947: quest(startedBy=typed({1: [5885, 900001]}))}
        result = exporter.build_starter_selections(fresh, fresh, {"5885": 2, "900001": 3})
        self.assertEqual(result["Alliance"][1947]["s:startedBy"], typed({1: [900001]}))
        self.assertEqual(result["Horde"][1947]["s:startedBy"], typed({1: [5885, 900001]}))
        with self.assertRaisesRegex(ValueError, "NPC 900001: missing"):
            exporter.build_starter_selections(fresh, fresh, {"5885": 2})

    def test_empty_faction_starters_suppress_opposite_team_without_affecting_shared_row(self):
        source = {1947: quest(startedBy=typed({1: [5497]}))}
        selections = exporter.build_starter_selections(source, source, {"5497": 1})
        self.assertEqual(selections["Horde"][1947]["s:startedBy"], {})
        self.assertEqual(source[1947]["s:startedBy"], typed({1: [5497]}))
        output = io.StringIO()
        exporter.write_stream(output, source, selections)
        self.assertEqual(len(output.getvalue().encode()), exporter.candidate_size(source, selections))

    def test_generated_base_selects_correct_faction_in_lua(self):
        try:
            lua = db_snapshot.lua_executable()
        except ValueError:
            self.skipTest("Lua unavailable")
        source = {1947: quest(startedBy=typed({1: [5497, 5885]}))}
        selections = exporter.build_starter_selections(source, source, {"5497": 1, "5885": 2})
        output = io.StringIO()
        exporter.write_stream(output, source, selections)
        for faction, npc in (("Alliance", 5497), ("Horde", 5885)):
            script = ('local db = {}\nQuestieLoader = {ImportModule = function() return db end}\n'
                      f'UnitFactionGroup = function() return "{faction}" end\n' + output.getvalue()
                      + f'\nassert(db.questFactionSelections[1947][db.questKeys.startedBy][1][1] == {npc})\n'
                      + 'assert(db.questData.__questieSourceChunks)\n')
            result = subprocess.run([lua, "-"], input=script, capture_output=True, text=True, encoding="utf-8")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_exact_parity_retains_all_schema_slots_and_unsupported_helpers(self):
        source = {1: quest()}
        before = copy.deepcopy(source)
        for field in exporter.LEGACY_FIELDS:
            before[1]["s:" + field] = typed({2: "Display helper", 5: [10, 20]})
        before[1]["s:triggerEnd"] = typed(["Explore", {12: [[10, 20]]}])
        before[1]["s:extraObjectives"] = typed([{2: 3, 3: "Guide", 5: [["object", 10]]}])
        manifest = bootstrap(before, source)
        result = exporter.build_records(source, manifest)
        self.assertEqual(result, before)
        self.assertEqual(set(result[1]), set(exporter.KEYS))
        self.assertTrue(exporter.compare_records(before, result)["exactParity"])

    def test_absent_default_fields_stay_absent_but_fresh_nondefaults_appear(self):
        source = {1: quest()}
        before = {1: {"s:name": "Quest", "s:requiredLevel": 1, "s:questLevel": 2}}
        manifest = bootstrap(before, source)
        self.assertEqual(exporter.build_records(source, manifest), before)
        fresh = {1: quest(sourceItemId=123, requiredSpell=-456, requiredItemConditions=typed([(-10, 2)]))}
        result = exporter.build_records(fresh, manifest)
        self.assertEqual(result[1]["s:sourceItemId"], 123)
        self.assertEqual(result[1]["s:requiredSpell"], -456)
        self.assertEqual(result[1]["s:requiredItemConditions"], typed([(-10, 2)]))

    def test_false_prerequisite_clears_remain_false_until_new_source_members_appear(self):
        source = {1: quest(preQuestGroup=typed([10]), preQuestSingle=typed([20]))}
        before = {1: quest(preQuestGroup=False, preQuestSingle=False)}
        manifest = bootstrap(before, source)
        self.assertEqual(exporter.build_records(source, manifest), before)
        fresh = {1: quest(preQuestGroup=typed([10, 30]), preQuestSingle=typed([20, 40]))}
        result = exporter.build_records(fresh, manifest)
        self.assertEqual(result[1]["s:preQuestGroup"], typed([30]))
        self.assertEqual(result[1]["s:preQuestSingle"], typed([40]))

    def test_source_lists_refresh_membership_keep_supplements_and_preserve_order(self):
        source = {1: quest(requiredSourceItems=typed([10, 20, 30]))}
        before = {1: quest(requiredSourceItems=typed([20, 10, 99]))}
        manifest = bootstrap(before, source)
        self.assertEqual(exporter.build_records(source, manifest), before)
        fresh = {1: quest(requiredSourceItems=typed([20, 30, 40]))}
        self.assertEqual(exporter.build_records(fresh, manifest)[1]["s:requiredSourceItems"], typed([20, 99, 40]))

    def test_sparse_duplicate_list_slots_remain_explicit(self):
        source = {1: quest(preQuestSingle=typed([10, 20]))}
        before = {1: quest(preQuestSingle={"n:2": 20, "n:7": 10, "n:9": 20})}
        manifest = bootstrap(before, source)
        self.assertEqual(exporter.build_records(source, manifest), before)
        fresh = {1: quest(preQuestSingle=typed([20, 30]))}
        self.assertEqual(exporter.build_records(fresh, manifest)[1]["s:preQuestSingle"], {"n:2": 20, "n:9": 20, "n:10": 30})

    def test_and_prerequisites_and_or_prerequisites_keep_separate_slots(self):
        source = {1: quest(preQuestGroup=typed([10, 20]), preQuestSingle=typed([30, 40]))}
        manifest = bootstrap(source, source)
        result = exporter.build_records(source, manifest)
        self.assertEqual(result[1]["s:preQuestGroup"], typed([10, 20]))
        self.assertEqual(result[1]["s:preQuestSingle"], typed([30, 40]))
        self.assertEqual(exporter.KEYS["s:preQuestGroup"], 12)
        self.assertEqual(exporter.KEYS["s:preQuestSingle"], 13)

    def test_signed_prerequisites_are_preserved_without_becoming_positive_ids(self):
        source = {4964: quest(preQuestGroup=typed([4976]))}
        before = {4964: quest(preQuestGroup=typed([4976, -4962]))}
        manifest = bootstrap(before, source)
        self.assertEqual(exporter.build_records(source, manifest), before)
        fresh = {4964: quest(preQuestGroup=typed([4976, 5000]))}
        self.assertEqual(exporter.build_records(fresh, manifest)[4964]["s:preQuestGroup"], typed([4976, -4962, 5000]))

    def test_scripted_starter_exceptions_preserve_source_categories_and_emptiness(self):
        source = {1: quest(startedBy=typed({1: [14871]})), 2: quest(startedBy=typed({2: [187236]}))}
        before = {1: quest(startedBy={}), 2: quest(startedBy=typed({3: [46740]}))}
        manifest = bootstrap(before, source)
        self.assertEqual(exporter.build_records(source, manifest), before)
        fresh = copy.deepcopy(source)
        fresh[2]["s:startedBy"] = typed({1: [100], 2: [187236]})
        result = exporter.build_records(fresh, manifest)
        self.assertEqual(result[2]["s:startedBy"], typed({1: [100], 3: [46740]}))

    def test_reputation_defaults_false_values_and_fresh_rewards_are_distinct(self):
        source = {1: quest(reputationReward=typed([(81, 250)]))}
        before = {1: quest(reputationReward=typed([(81, 250)]), requiredMinRep=False)}
        manifest = bootstrap(before, source)
        self.assertEqual(exporter.build_records(source, manifest), before)
        fresh = {1: quest(reputationReward=typed([(81, -350)]), requiredMinRep=typed([72, 3000]))}
        self.assertEqual(exporter.build_records(fresh, manifest)[1]["s:reputationReward"], typed([(81, -350)]))
        self.assertEqual(exporter.build_records(fresh, manifest)[1]["s:requiredMinRep"], typed([72, 3000]))

    def test_titles_follow_source_without_legacy_renames(self):
        source = {1: quest(name=" AC title ")}
        manifest = bootstrap({1: quest(name="Later retail rename")}, source)
        self.assertNotIn("name", manifest["overrides"].get("1", {}))
        self.assertEqual(exporter.build_records(source, manifest)[1]["s:name"], "AC title")
        source[1]["s:name"] = "Updated AC title"
        self.assertEqual(exporter.build_records(source, manifest)[1]["s:name"], "Updated AC title")
        manifest["overrides"]["1"] = {"name": {"value": "Stale title", "expectedSource": "hash"}}
        with self.assertRaisesRegex(ValueError, "Invalid overrides fields"):
            exporter.build_records(source, manifest)

    def test_conditional_race_and_zone_exceptions_refresh_when_source_changes(self):
        source = {1: quest(name="Source name", requiredRaces=0, zoneOrSort=-81)}
        before = {1: quest(name="Source name", requiredRaces=690, zoneOrSort=210)}
        manifest = bootstrap(before, source)
        self.assertEqual(exporter.build_records(source, manifest), before)
        fresh = {1: quest(name="New source name", requiredRaces=1101, zoneOrSort=12)}
        self.assertEqual(exporter.build_records(fresh, manifest), fresh)

    def test_omitted_nondefault_scalar_is_conditional(self):
        source = {1: quest(zoneOrSort=209)}
        before = copy.deepcopy(source)
        del before[1]["s:zoneOrSort"]
        manifest = bootstrap(before, source)
        self.assertEqual(exporter.build_records(source, manifest), before)
        fresh = {1: quest(zoneOrSort=210)}
        self.assertEqual(exporter.build_records(fresh, manifest), fresh)

    def test_objective_helpers_retain_sparse_slots_and_block_changed_source_assumptions(self):
        source = {1: quest(objectives=typed({1: [[6]]}))}
        before = {1: quest(objectives=typed({1: [[6, "Creature helper", 3]], 5: [[[6, 7], 6, "Credit helper"]]}))}
        manifest = bootstrap(before, source)
        self.assertEqual(exporter.build_records(source, manifest), before)
        fresh = copy.deepcopy(source)
        fresh[1]["s:requiredLevel"] = 20
        self.assertEqual(exporter.build_records(fresh, manifest)[1]["s:objectives"], before[1]["s:objectives"])
        fresh[1]["s:objectives"] = typed({1: [[7]]})
        with self.assertRaisesRegex(ValueError, "Quest 1 objectives:.*source targets changed"):
            exporter.build_records(fresh, manifest)

    def test_source_objectives_without_compatibility_changes_refresh_directly(self):
        source = {1: quest(objectives=typed({1: [[6]]}))}
        manifest = bootstrap(source, source)
        fresh = {1: quest(objectives=typed({2: [[19017]], 3: [[182]]}))}
        self.assertEqual(exporter.build_records(fresh, manifest), fresh)

    def test_empty_objective_representation_can_refresh_to_new_objectives(self):
        source = {1: quest()}
        before = {1: quest(objectives=typed({1: {}}))}
        manifest = bootstrap(before, source)
        self.assertEqual(exporter.build_records(source, manifest), before)
        fresh = {1: quest(objectives=typed({3: [[182]]}))}
        self.assertEqual(exporter.build_records(fresh, manifest), fresh)

    def test_known_exclusions_new_templates_and_missing_template_supplement(self):
        source = {1: quest(), 2: quest(name="Excluded")}
        before = {1: quest(), 14330: {"s:name": "Supplemental quest", "s:triggerEnd": typed(["Helper"])}}
        manifest = bootstrap(before, source)
        fresh = {**source, 3: quest(name="New quest")}
        result = exporter.build_records(fresh, manifest)
        self.assertNotIn(2, result)
        self.assertEqual(result[3], fresh[3])
        self.assertEqual(result[14330], before[14330])
        with self.assertRaisesRegex(ValueError, "ID collision"):
            exporter.build_records({**source, 14330: quest()}, manifest)
        with self.assertRaisesRegex(ValueError, "removal"):
            exporter.build_records({}, manifest)

    def test_bad_scope_list_policies_and_output_paths_are_rejected(self):
        source = {1: quest()}
        manifest = bootstrap(source, source)
        invalid = copy.deepcopy(manifest)
        invalid["scope"]["1"] = True
        with self.assertRaisesRegex(ValueError, "field mask"):
            exporter.build_records(source, invalid)
        invalid = copy.deepcopy(manifest)
        invalid["lists"]["1"] = {"preQuestGroup": {"selected": {}, "supplements": [], "excluded": [False]}}
        with self.assertRaisesRegex(ValueError, "list policy"):
            exporter.build_records(source, invalid)
        for name in ("Database/AzerothCore/acoreObjectDB.lua", "tools/reports/../../Questie.lua"):
            with self.assertRaises(ValueError):
                exporter.local_path(name, "tools/reports", ".lua")

    def test_direct_generation_repeats_without_archive_snapshot_or_force(self):
        with db_snapshot.temporary_directory(ADDON_ROOT / "tools/reports") as directory:
            (directory / "tools/data").mkdir(parents=True)
            source = {1: quest()}
            manifest = bootstrap(source, source)
            (directory / "tools/data/acore_quest_compatibility.json").write_text(json.dumps(manifest), encoding="utf-8")
            saved = {"quests": {str(k): v for k, v in source.items()}, "diagnostics": {}, "tableCoverage": {},
                     "addonQuestHandoffs": {}}
            with patch.object(exporter, "ROOT", directory), \
                 patch.object(exporter.audit, "source_signature", return_value={}), \
                 patch.object(exporter.audit, "load_source", return_value=saved), \
                 contextlib.redirect_stdout(io.StringIO()):
                for _ in range(2):
                    creature_sql = directory / "creature.sql"
                    area_group_dbc = directory / "AreaGroup.dbc"
                    self.assertEqual(exporter.main([
                        "--spell-sql", str(directory / "spell.sql"),
                        "--creature-sql", str(creature_sql),
                        "--area-group-dbc", str(area_group_dbc),
                    ]), 0)
                    signature_calls = exporter.audit.source_signature.call_args_list
                    self.assertGreaterEqual(len(signature_calls), 2)
                    for call in signature_calls:
                        self.assertEqual(call.args[4:], (creature_sql.resolve(), area_group_dbc.resolve()))
            output = (directory / "Database/AzerothCore/acoreQuestDB.lua").read_text()
            self.assertIn('QuestieDB.questKeys', output)
            self.assertIn('QuestieDB.questData', output)
            self.assertIn('requiredItemConditions', output)
            report = json.loads((directory / "tools/reports/acore_quest_base_candidate.json").read_text())
            self.assertIsNone(report["comparison"])

    def test_diagnostics_stop_generation_before_replacing_existing_output(self):
        with db_snapshot.temporary_directory(ADDON_ROOT / "tools/reports") as directory:
            manifest_path = directory / "tools/data/acore_quest_compatibility.json"
            manifest_path.parent.mkdir(parents=True)
            source = {1: quest()}
            manifest_path.write_text(json.dumps(bootstrap(source, source)), encoding="utf-8")
            output = directory / "Database/AzerothCore/acoreQuestDB.lua"
            output.parent.mkdir(parents=True)
            output.write_text("unchanged", encoding="utf-8")
            saved = {"diagnostics": {"missingRequiredSourceItemSpellIds": [128]}, "tableCoverage": {}}
            with patch.object(exporter, "ROOT", directory), \
                 patch.object(exporter.audit, "source_signature", return_value={}), \
                 patch.object(exporter.audit, "load_source", return_value=saved):
                with self.assertRaisesRegex(ValueError, "diagnostics"):
                    exporter.main(["--spell-sql", str(directory / "spell.sql")])
            self.assertEqual(output.read_text(), "unchanged")


if __name__ == "__main__":
    unittest.main()
