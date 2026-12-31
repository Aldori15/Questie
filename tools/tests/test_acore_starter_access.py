import unittest

from _test_paths import ADDON_ROOT
from generate_acore_starter_access import ALL, loot_mask, starter_access


class StarterAccessTests(unittest.TestCase):
    def setUp(self):
        self.condition = dict(SourceTypeOrReferenceId=1, SourceGroup=10184, SourceEntry=49644,
                              SourceId=0, ElseGroup=0, ConditionTypeOrReference=6,
                              ConditionTarget=0, ConditionValue1=469, NegativeCondition=0)
        self.tables = dict(conditions=[self.condition], mail_level_reward=[], mail_loot_template=[],
                           creature_loot_template=[dict(Entry=10184, Item=49644, Reference=0)],
                           gameobject_loot_template=[], reference_loot_template=[], item_loot_template=[],
                           item_template=[dict(entry=49644, startquest=24428)])

    def test_team_and_alternate_conditions(self):
        self.assertEqual(list(starter_access(self.tables)), [(24428, 49644, 1101)])
        self.assertEqual(loot_mask([dict(self.condition, NegativeCondition=1)]), 690)
        other = dict(self.condition, ConditionTypeOrReference=8)
        self.assertEqual(loot_mask([self.condition, other]), 1101)
        self.assertEqual(loot_mask([self.condition, dict(other, ElseGroup=1)]), ALL)

    def test_other_sources(self):
        self.tables["gameobject_loot_template"].append(dict(Entry=17, Item=49644, Reference=0))
        self.assertEqual(list(starter_access(self.tables)), [])
        self.tables["gameobject_loot_template"].clear()
        self.tables["item_template"].append(dict(entry=1, startquest=24428))
        self.assertEqual(list(starter_access(self.tables)), [])

    def test_multiple_mail_recipients(self):
        self.tables["mail_level_reward"] = [dict(mailTemplateId=231, raceMask=race) for race in (2, 4)]
        self.tables["mail_loot_template"].append(dict(Entry=231, Item=46880, Reference=0))
        self.tables["item_template"].append(dict(entry=46880, startquest=14086))
        self.assertIn((14086, 46880, 6), list(starter_access(self.tables)))
