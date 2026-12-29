import struct
import unittest
from unittest.mock import Mock

from _test_paths import ADDON_ROOT
from generate_acore_starting_reputation import DATA, quest_thresholds, starting_values


class StartingReputationTests(unittest.TestCase):
    def test_slot_order_and_signed_values(self):
        dbc = Mock()
        header = struct.pack("<4s4I", b"WDBC", 1, 57, 228, 1)
        row = struct.pack("<Ii8I4i", 42, 0, 1, 0, 3, 0, 0, 8, 0, 0, 0, -3500, 2000, 0)
        dbc.read_bytes.return_value = header + row.ljust(229, b"\0")
        self.assertEqual(starting_values(dbc, []), {42: [(1, 0, 0), (0, 8, -3500), (3, 0, 2000)]})
        override = {"ID": "42", "ReputationRaceMask_1": "3", "ReputationBase_1": "-500"}
        self.assertEqual(starting_values(dbc, [override]), {42: [(3, 0, -500)]})
        dbc.read_bytes.return_value = header + row
        with self.assertRaises(ValueError):
            starting_values(dbc, [])

    def test_thresholds_match_generated_quest_base(self):
        thresholds = quest_thresholds(ADDON_ROOT / DATA / "acoreQuestDB.lua")
        self.assertIn(1, thresholds[87])
        self.assertIn(-6001, thresholds[21])
        self.assertIn(1500, thresholds[589])
