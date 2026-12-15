"""Match reviewed AzerothCore VMAP placements to WDM dungeon floor rules."""

import math
import struct
from pathlib import Path


def inputs(difficulty):
    if not difficulty:
        return ()
    root = Path(difficulty).parent.parent / "vmaps"
    files = root / "585_31_32.vmtile", root / "Sunwell_5Man.wmo.vmo"
    return files if all(p.is_file() for p in files) else ()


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


def terrace_groups(difficulty):
    files = inputs(difficulty)
    if not files:
        return ()
    tile, model = files
    data = tile.read_bytes()
    name = b"Sunwell_5Man.wmo"
    key = struct.pack("<I", len(name)) + name
    start = data.find(key) - struct.calcsize("<IHI13f")
    if not data.startswith(b"VMAP_4.8") or start < 12 or data.count(key) != 1:
        return ()
    # Only the unrotated, unit-scale placement at the world origin is reviewed.
    flags, _, _, x, y, z, rx, ry, rz, scale = struct.unpack_from("<IHI7f", data, start)
    if (flags != 4 or (rx, ry, rz, scale) != (0, 0, 0, 1)
            or not all(abs(a - b) < 0.001 for a, b in zip((x, y, z), (51200 / 3, 51200 / 3, 0)))):
        return ()
    try:
        return tuple(_bounds(model.read_bytes()))
    except (ValueError, struct.error):
        return ()


def floor(groups, rules, x, y, z):
    # Map projection receives (world Y, world X). VMAP reverses both axes.
    hits = [group for group, box in groups if box[0] <= -y <= box[3]
            and box[1] <= -x <= box[4] and box[2] <= z <= box[5]]
    if len(hits) != 1:
        return None
    eligible = [(height, index) for height, index in rules.get(hits[0], ()) if height <= z]
    if eligible:
        height = max(h for h, _ in eligible)
        choices = {index for h, index in eligible if h == height}
        if len(choices) == 1:
            return choices.pop()
    return None
