"""Dungeon floors must follow the matching WMO group's own elevation rules."""

import struct
import unittest

from _test_paths import ADDON_ROOT
import acore_npc_source_reader as reader
import acore_vmap_floors as vmap
from db_snapshot import temporary_directory


class VmapFloorTests(unittest.TestCase):
    origin = (51200 / 3, 51200 / 3, 0, 0, 0, 0, 1)

    def test_group_specific_cutoffs_and_ambiguous_bounds(self):
        bounds = (-300, 230, -52, -122, 291, 56)
        boxes = [(self.origin, [(1, bounds)])]
        rules = {1: [(-10000, 1), (-12, 2)]}
        self.assertEqual(vmap.floor(boxes, rules, -274, 231, -12), 2)
        self.assertEqual(vmap.floor(boxes, rules, -274, 231, -13), 1)
        self.assertIsNone(vmap.floor(boxes, rules, -274, 231, 57))
        self.assertEqual(vmap.floor(boxes * 2, rules, -274, 231, -7), 2)
        overlap = boxes + [(self.origin, [(2, bounds)])]
        self.assertIsNone(vmap.floor(overlap, rules, -274, 231, -7))
        rules[2] = [(-10000, 1)]
        self.assertIsNone(vmap.floor(overlap, rules, -274, 231, -7))
        self.assertIsNone(vmap.floor(boxes, {}, -274, 231, -7))
        rules[1].append((-12, 3))
        self.assertIsNone(vmap.floor(boxes, rules, -274, 231, -7))

    def test_model_transform_uses_world_elevation_for_floor_rules(self):
        mid = 51200 / 3
        transform = (mid - 10, mid - 50, 100, 0, 90, 0, 2)
        groups = [(5, (1, 2, 3, 3, 4, 5))]
        self.assertEqual(vmap.floor([(transform, groups)], {5: [(105, 3)]}, 46, 16, 108), 3)
        self.assertIsNone(vmap.floor([(self.origin, groups)], {5: [(105, 3)]}, 46, 16, 108))
        for actual, expected in zip(vmap._local((mid, mid, 0, 90, 0, 90, 1), -2, -1, 3), (-3, 1, -2)):
            self.assertAlmostEqual(actual, expected)

    def test_rectangles_match_shifted_and_stacked_client_floors(self):
        maps = {i: {1: 30, 2: 20, 3: 10, 4: 5, "mapID": 800 + i / 10} for i in range(1, 12)}
        zones = {i: 100 + i for i in maps}
        self.assertEqual(vmap.floor_zones(1, {(1, 11): (-20, 10, -15, 5)}, maps, maps, zones), {11: 111})
        maps[2][3] = 20
        self.assertEqual(vmap.floor_zones(1, {(1, 1): (-10, 20, -15, 5)}, maps, maps, zones), {1: 102})
        self.assertFalse(vmap.floor_zones(1, {(1, 1): (0, 1, 2, 3)}, maps, maps, zones))

    def test_terrace_balcony_uses_group_even_below_global_threshold(self):
        with temporary_directory(ADDON_ROOT / "tools/reports") as root:
            csv = root / "patch-enUS-M extracted/DBFilesClient"
            csv.mkdir(parents=True)
            (csv / "DungeonMap.csv").write_text(
                "ID,MapID,FloorIndex,MinX,MaxX,MinY,MaxY\n"
                "236,585,1,-304.226,226.108,-27.79584,325.7601\n237,585,2,-304.226,226.108,-27.79589,325.7601\n")
            (csv / "DungeonMapChunk.csv").write_text(
                "MapID,WmoGroupID,DungeonMapID,MinZ\n585,23167,237,-10000\n585,23121,237,-3\n585,23121,236,-10000\n")
            dbc = root / "dbc/MapDifficulty.dbc"
            directory = root / "vmaps"
            directory.mkdir()
            tile = directory / "585_31_32.vmtile"
            tree = directory / "585.vmtree"
            tree.write_bytes(b"VMAP_4.8\x01NODE")
            model = directory / "Sunwell_5Man.wmo.vmo"
            name = b"Sunwell_5Man.wmo"
            tile.write_bytes(b"VMAP_4.8" + struct.pack("<IIHI13fI", 1, 4, 0, 7, 17066.666, 17066.666, 0,
                                                      0, 0, 0, 1, *([0] * 6), len(name)) + name + bytes(4))
            model.write_bytes(b"VMAP_4.8WMOD" + struct.pack("<II4sI", 8, 5005, b"GMOD", 1)
                              + struct.pack("<6fII", -300, 230, -52, -122, 291, 56, 2057, 23167)
                              + struct.pack("<4sII", b"VERT", 16, 1) + bytes(12)
                              + struct.pack("<4sII", b"TRIM", 4, 0) + b"MBIH" + bytes(32)
                              + b"LIQU" + bytes(4) + b"GBIH")
            maps = reader.parse_zone_maps(ADDON_ROOT, root, dbc)
            self.assertEqual(set(reader.vmap_inputs(root, dbc)), {tile, tree, model})
            resolve = reader.resolve_wdm_instance_floor
            self.assertEqual(resolve(-274.873, 231.214, -7.39517, 585, maps), (11349, [94.47, 26.74]))
            self.assertEqual(resolve(-272.332, 199.748, -7.18668, 585, maps), (11349, [93.99, 35.64]))
            self.assertEqual(resolve(186.981, 148.549, -16, 585, maps)[0], 4131)
            tree.write_bytes(b"VMAP_4.8\x00NODEGOBJ" + tile.read_bytes()[12:-4])
            self.assertEqual(reader.parse_zone_maps(ADDON_ROOT, root, dbc)["wmo_floors"], maps["wmo_floors"])
            model.write_bytes(model.read_bytes()[:-5])
            fallback = reader.parse_zone_maps(ADDON_ROOT, root, dbc)
            self.assertEqual(resolve(-274.873, 231.214, -7.39517, 585, fallback)[0], 4131)
