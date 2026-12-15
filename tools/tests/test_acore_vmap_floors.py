"""Dungeon floors must follow the matching WMO group's own elevation rules."""

import struct
import unittest

from _test_paths import ADDON_ROOT
import acore_npc_source_reader as reader
import acore_vmap_floors as vmap
from db_snapshot import temporary_directory


class VmapFloorTests(unittest.TestCase):
    def test_group_specific_cutoffs_and_ambiguous_bounds(self):
        boxes = [(1, (-300, 230, -52, -122, 291, 56))]
        rules = {1: [(-10000, 1), (-12, 2)]}
        self.assertEqual(vmap.floor(boxes, rules, -274, 231, -12), 2)
        self.assertEqual(vmap.floor(boxes, rules, -274, 231, -13), 1)
        self.assertIsNone(vmap.floor(boxes, rules, -274, 231, 57))
        self.assertIsNone(vmap.floor(boxes * 2, rules, -274, 231, -7))
        self.assertIsNone(vmap.floor(boxes, {}, -274, 231, -7))
        rules[1].append((-12, 3))
        self.assertIsNone(vmap.floor(boxes, rules, -274, 231, -7))

    def test_terrace_balcony_uses_group_even_below_global_threshold(self):
        with temporary_directory(ADDON_ROOT / "tools/reports") as root:
            csv = root / "patch-enUS-M extracted/DBFilesClient"
            csv.mkdir(parents=True)
            (csv / "DungeonMap.csv").write_text("ID,MapID,FloorIndex\n236,585,1\n237,585,2\n")
            (csv / "DungeonMapChunk.csv").write_text(
                "MapID,WmoGroupID,DungeonMapID,MinZ\n585,23167,237,-10000\n585,23121,237,-3\n")
            dbc = root / "dbc/MapDifficulty.dbc"
            directory = root / "vmaps"
            directory.mkdir()
            tile = directory / "585_31_32.vmtile"
            model = directory / "Sunwell_5Man.wmo.vmo"
            name = b"Sunwell_5Man.wmo"
            tile.write_bytes(b"VMAP_4.8" + struct.pack("<IIHI13fI", 1, 4, 0, 7, 17066.666, 17066.666, 0,
                                                      0, 0, 0, 1, *([0] * 6), len(name)) + name)
            model.write_bytes(b"VMAP_4.8WMOD" + struct.pack("<II4sI", 8, 5005, b"GMOD", 1)
                              + struct.pack("<6fII", -300, 230, -52, -122, 291, 56, 2057, 23167)
                              + struct.pack("<4sII", b"VERT", 16, 1) + bytes(12)
                              + struct.pack("<4sII", b"TRIM", 4, 0) + b"MBIH" + bytes(32)
                              + b"LIQU" + bytes(4) + b"GBIH")
            maps = reader.parse_zone_maps(ADDON_ROOT, root, dbc)
            resolve = reader.resolve_wdm_instance_floor
            self.assertEqual(resolve(-274.873, 231.214, -7.39517, 585, maps), (11349, [94.47, 26.74]))
            self.assertEqual(resolve(-272.332, 199.748, -7.18668, 585, maps), (11349, [93.99, 35.64]))
            self.assertEqual(resolve(186.981, 148.549, -16, 585, maps)[0], 4131)
            model.write_bytes(model.read_bytes()[:-5])
            fallback = reader.parse_zone_maps(ADDON_ROOT, root, dbc)
            self.assertEqual(resolve(-274.873, 231.214, -7.39517, 585, fallback)[0], 4131)
