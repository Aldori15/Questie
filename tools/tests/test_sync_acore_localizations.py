"""Regression checks for the local lookup synchronization step."""
from io import StringIO
from pathlib import Path
import unittest
from unittest.mock import patch

from _test_paths import ADDON_ROOT
from sync_acore_localizations import locale_rows, merge, sync_text


class LookupTests(unittest.TestCase):
    def test_sql_updates_apply_in_order_and_respect_locale(self):
        dump = """CREATE TABLE `item_template_locale` (
  `ID` int,
  `locale` text,
  `Name` text
);
INSERT INTO `item_template_locale` VALUES
(1,'frFR','Ancien'),
(1,'deDE','Alt');
"""
        updates = {"item_template_locale": [
            ("1.sql", "DELETE FROM item_template_locale WHERE ID = 1 AND locale = 'frFR'"),
            ("2.sql", r"INSERT INTO item_template_locale VALUES (1,'frFR','L\'anneau')"),
            ("3.sql", "UPDATE item_template_locale SET Name = 'Ring' WHERE locale = 'deDE'"),
        ]}
        with patch.object(Path, "open", return_value=StringIO(dump)):
            rows = locale_rows(ADDON_ROOT, "Item", updates)
        self.assertEqual(rows, {("frFR", 1): ("L'anneau", ""), ("deDE", 1): ("Ring", "")})

    def test_incremental_sync_is_repeatable(self):
        original = '''l10n.itemLookup["deDE"] = {
[1] = "Sword",
[2] = "Handarbeit",
[3] = "Veraltet",
}
'''
        records = {1: ("Sword", ""), 2: ("Ring", ""), 4: ("Gem", ""), 5: ("Book", "")}
        translations = {("deDE", 1): ("Schwert", ""), ("deDE", 2): ("Ring aus Gold", ""),
                        ("deDE", 4): ('Stein "A"', ""), ("frFR", 5): ("Livre", "")}
        args = "Item", "deDE", records, translations
        result, report = sync_text(original, *args)
        self.assertEqual(report, {"added": [4], "updated": [1], "removed": [3], "conflicts": {2: ["name"]}})
        self.assertIn('[1] = "Schwert"', result)
        self.assertIn('[2] = "Handarbeit"', result)
        self.assertIn(r'[4] = "Stein \"A\""', result)
        self.assertNotIn("[3]", result)
        self.assertNotIn("[5]", result)
        self.assertEqual(sync_text(result, *args)[0], result)

    def test_independent_name_and_detail_fields(self):
        self.assertEqual(merge("Npc", ("Johann", ""), ("John", "Guard"), ("Hans", "Wache")),
                         (("Johann", "Wache"), ["name"]))
        self.assertEqual(merge("Quest", ("Feuer", "Speak  to Bob."), ("Fire", "Speak to Bob."),
                               ("Feuer", "Sprich mit Bob.")), (("Feuer", "Sprich mit Bob."), []))
        self.assertEqual(merge("Quest", ("", ""), ("Fire", "Speak to Bob."), ("Feuer", "Hello $N")),
                         (("Feuer", ""), []))

    def test_missing_or_placeholder_translations_use_base(self):
        for source in ("Rock", "TEMP", "???", "", "Unknown"):
            self.assertEqual(merge("Object", ("", ""), ("Rock", ""), (source, "")), (("", ""), []))

    def test_partial_catalog_cannot_purge_lookups(self):
        text = 'l10n.objectLookup["frFR"] = {\n[1] = "A",\n[2] = "B",\n[3] = "C",\n}\n'
        with self.assertRaisesRegex(ValueError, "refusing to remove"):
            sync_text(text, "Object", "frFR", {1: ("A", "")}, {})
        with self.assertRaisesRegex(ValueError, "duplicate"):
            sync_text(text.replace("[2]", "[1]"), "Object", "frFR", {}, {})


if __name__ == "__main__":
    unittest.main()
