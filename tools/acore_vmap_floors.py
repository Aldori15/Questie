"""Match AzerothCore VMAP placements to WDM dungeon floor rules."""

import math
import struct
from pathlib import Path


def _placements(data, tiled):
    if not data.startswith(b"VMAP_4.8"):
        raise ValueError("Unsupported VMAP placement")
    if tiled:
        count, = struct.unpack_from("<I", data, 8)
        offset = 12
    else:
        # Global maps store one world spawn after the map tree (MapTree.cpp).
        offset = data.index(b"GOBJ", 13) + 4
        count = 1
    for _ in range(count):
        flags, _, _, *transform = struct.unpack_from("<IHI7f", data, offset)
        offset += 38 + (24 if flags & 4 else 0)
        size, = struct.unpack_from("<I", data, offset)
        offset += 4
        name = data[offset:offset + size]
        offset += size + (4 if tiled else 0)
        if not size or size > 500 or offset > len(data):
            raise ValueError("Invalid VMAP spawn")
        if flags & 1:
            continue
        name = name.decode("ascii")
        if (not name.lower().endswith(".wmo") or Path(name).name != name
                or not all(map(math.isfinite, transform)) or transform[-1] <= 0):
            raise ValueError("Invalid WMO placement")
        yield name, tuple(transform)


def _models(root, instance, files):
    tree = root / f"{instance:03}.vmtree"
    if not tree.is_file():
        return ()
    files.add(tree)
    header = tree.read_bytes()
    if not header.startswith(b"VMAP_4.8") or header[9:13] != b"NODE":
        return ()
    if header[8]:
        tiles = sorted(root.glob(f"{instance:03}_*.vmtile"))
        files.update(tiles)
        placements = {p for tile in tiles for p in _placements(tile.read_bytes(), True)}
    else:
        placements = set(_placements(header, False))
    models = [(root / (name + ".vmo"), transform) for name, transform in sorted(placements)]
    files.update(path for path, _ in models if path.is_file())
    return models


def _rotate(a, b, angle):
    if not angle:
        return a, b
    radians = math.radians(angle)
    s, c = math.sin(radians), math.cos(radians)
    return c * a + s * b, c * b - s * a


def _local(transform, x, y, z):
    # Map projection receives (world Y, world X). Invert ModelInstance's ZYX rotation.
    px, py, pz, rx, ry, rz, scale = transform
    x, y, z = 51200 / 3 - y - px, 51200 / 3 - x - py, z - pz
    x, y = _rotate(x, y, ry)
    z, x = _rotate(z, x, rx)
    y, z = _rotate(y, z, rz)
    return x / scale, y / scale, z / scale


def load(difficulty, instances, *, files_only=False):
    files, result, cache = set(), {}, {}
    if difficulty:
        root = Path(difficulty).parent.parent / "vmaps"
        for instance in instances:
            try:
                models = _models(root, instance, files)
                if files_only or not models:
                    continue
                placements = []
                for path, transform in models:
                    if path not in cache:
                        cache[path] = tuple(_bounds(path.read_bytes()))
                    placements.append((transform, cache[path]))
                result[instance] = placements
            except (OSError, ValueError, struct.error):
                continue
    return sorted(files) if files_only else result


def _bounds(model):
    if not model.startswith(b"VMAP_4.8WMOD") or model[20:24] != b"GMOD":
        raise ValueError("Unsupported VMAP model")
    offset = 28
    for _ in range(struct.unpack_from("<I", model, 24)[0]):
        *box, _, group = struct.unpack_from("<6fII", model, offset)
        offset += 32
        if not all(map(math.isfinite, box)) or any(box[i] > box[i + 3] for i in range(3)):
            raise ValueError("Invalid WMO bounds")
        yield group, box
        for tag in (b"VERT", b"TRIM"):
            name, size, count = struct.unpack_from("<4sII", model, offset)
            if name != tag or size != 4 + count * 12:
                raise ValueError("Invalid WMO mesh")
            offset += 8 + size
            if tag == b"VERT" and not count:
                break
        else:
            if model[offset:offset + 4] != b"MBIH":
                raise ValueError("Missing mesh tree")
            offset += 28  # tag and bounding box
            for _ in range(2):
                offset += 4 + 4 * struct.unpack_from("<I", model, offset)[0]
            tag, size = struct.unpack_from("<4sI", model, offset)
            if tag != b"LIQU":
                raise ValueError("Missing liquid chunk")
            offset += 8 + size
    if model[offset:offset + 4] != b"GBIH":
        raise ValueError("Missing group tree")


def floor_zones(instance, rectangles, ui_ids, maps, zones):
    result = {}
    for (world, index), bounds in rectangles.items():
        if world != instance:
            continue
        candidates = []
        for ui in ui_ids:
            data = maps[ui]
            rect = data[3] - data[1], data[3], data[4] - data[2], data[4]
            if all(abs(a - b) < 0.1 for a, b in zip(bounds, rect)):
                candidates.append(ui)
        # Stacked floors can share the exact same client rectangle.
        if len(candidates) > 1:
            base = min(round(maps[ui]["mapID"] * 10) for ui in ui_ids)
            candidates = [ui for ui in candidates if round(maps[ui]["mapID"] * 10) == base + index - 1]
        if len(candidates) == 1 and candidates[0] in zones:
            result[index] = zones[candidates[0]]
    return result


def floor(placements, rules, x, y, z):
    hits = set()
    for transform, groups in placements:
        a, b, c = _local(transform, x, y, z)
        for group, box in groups:
            if box[0] <= a <= box[3] and box[1] <= b <= box[4] and box[2] <= c <= box[5]:
                eligible = [(h, index) for h, index in rules.get(group, ()) if h <= z]
                if not eligible:
                    return None
                height = max(h for h, _ in eligible)
                hits.update(index for h, index in eligible if h == height)
    return hits.pop() if len(hits) == 1 else None
