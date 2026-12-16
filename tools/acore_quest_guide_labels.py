"""Preserve an English guide label and its name references for localization."""

import re


def describe_guide(pattern, *entities):
    """Each entity supplies its kind, ID and source template."""
    names = tuple(str(template.get("name") or entry) for _, entry, template in entities)
    references = [[kind, entry] for kind, entry, _ in entities]
    return {3: pattern % names, 6: [pattern, *references]}


_HELPER = re.compile(r"\b(?:bunny|credit|trigger|invis(?:ible|man)?|dummy|helper|quest target)\b|\[(?:DND|PH)\]", re.I)
_RESULT = re.compile(
    r" (?:destroyed|targeted|set ablaze|set afire|burned|burnt|marked|measured|collected|investigated|"
    r"neutralized|cleansed|disabled|diluted|bombarded|collapsed|sealed|reading taken|reading|information retrieved)$", re.I)


def _objective_target(quest, entry):
    texts = [quest.get(f"ObjectiveText{i}") for i in range(1, 5)
             if int(quest.get(f"RequiredNpcOrGo{i}") or 0) == entry]
    if len(texts) != 1 or not texts[0]:
        return ""
    text = texts[0].strip().rstrip(".")
    target = _RESULT.sub("", text)
    if target == text:
        target = re.sub(r"^(?:Activate |Contemplation at |Orb used beneath |Explosives set at )", "", text)
    if target != text and not _HELPER.search(target) and not re.search(r"[$|%]", target):
        return target
    return ""


def clean_guide_labels(guides, quest, items, npcs, objects):
    """Edit display text after sorting so objective indices and spawn references stay intact."""
    for guide in guides.values():
        label = guide.get("n:6", {})
        pattern = label.get("n:1")
        if pattern == "Complete the objective near %s":
            if _HELPER.search(guide["n:3"]):
                guide["n:3"] = "Complete the objective here"
                guide["n:6"] = {"n:1": guide["n:3"]}
            continue
        if pattern not in ("Use %s on %s", "Use %s at %s") or label["n:2"]["n:1"] != "item":
            continue
        ref = label["n:3"]
        entry = ref["n:2"]
        if ref["n:1"] == "monster":
            npc = npcs.get(entry, {})
            name = npc.get("name") or ""
            if not (_HELPER.search(name) or (int(npc.get("flags_extra") or 0) & 128
                                             and re.search(r" Target(?: \d+)?$", name))):
                continue
            target = _objective_target(quest, entry)
        elif ref["n:1"] == "object":
            obj = objects.get(entry, {})
            name = obj.get("name") or ""
            if int(obj.get("type") or 0) != 8:
                continue
            target = re.sub(r" (?:Spell|Credit) Focus(?: \(DND\))?$", "", name, flags=re.I)
            if name.startswith("[DND]"):
                target = target.removeprefix("[DND]").strip().removesuffix(" Focus")
            if target == name:
                continue
            if target.endswith("'s"):
                target = target[:-2]
                pattern = "Use %s near %s"
        else:
            continue
        item = items.get(label["n:2"]["n:2"], {}).get("name")
        if not item:
            continue
        guide["n:3"] = pattern % (item, target) if target and target != item else f"Use {item} here"
        # Localized clients can resolve the item, but the NPC lookup would restore the internal name.
        guide["n:6"] = {"n:1": "Use %s here", "n:2": label["n:2"]}
