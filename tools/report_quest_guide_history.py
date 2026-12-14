"""Compare effective quest guidance across the #166 migration. Never import old coordinates."""
import io
import json
from collections import Counter
from pathlib import Path
import subprocess
import zipfile

import db_snapshot as snapshot
from report_quest_location_gaps import _at, _points, _values
from report_acore_quest_blacklist import parse_blacklist_entries, is_fully_blacklisted_in_wotlk

ROOT = snapshot.ROOT
MERGE = "ede7fc2431e024307415ed8eb625ce7e3f975f33"
REPORT = ROOT / "tools/reports/quest-guide-audit.json"

CAPTURE = """
local snapshot = dofile("tools/db_snapshot.lua")
for _, faction in ipairs({"Alliance", "Horde"}) do
    for _, phase in ipairs({1, 9}) do
        local env = snapshot.loadFresh(root, files, {faction=faction, islePhase=phase})
        local db = env.QuestieDB
        for id, row in pairs(db.questData) do
            local override = db.questDataOverrides[id] or {}
            local fields = {}
            for _, name in ipairs({"name", "triggerEnd", "extraObjectives", "objectives"}) do
                local slot = db.questKeys[name]
                local value = override[slot]
                if value == nil then value = row[slot] end
                fields[name] = value
            end
            io.write(faction, phase, " ", id, " ", snapshot.encode(fields), "\\n")
        end
    end
end
"""


def capture(root, lua):
    paths, _ = snapshot.source_files(root)
    source = "local root = " + snapshot.lua_string(root.as_posix()) + "\nlocal files = {" + ",".join(
        map(snapshot.lua_string, paths)) + "}\n" + CAPTURE
    output = subprocess.check_output([lua, "-"], cwd=ROOT, input=source.encode())
    result = {}
    for line in output.decode().splitlines():
        context, quest, record = line.split(" ", 2)
        result.setdefault(int(quest), {})[context] = {k[2:]: v for k, v in json.loads(record).items()}
    return result


def historical(revision, lua):
    archive = subprocess.check_output(["git", "archive", "--format=zip", revision, "--",
                                       "*.toc", "*.xml", "*.lua"], cwd=ROOT)
    with snapshot.temporary_directory(REPORT.parent) as root:
        with zipfile.ZipFile(io.BytesIO(archive)) as files:
            files.extractall(root)
        return capture(root, lua)


def stages(row):
    result = set()
    if _points(_at(row.get("triggerEnd"), 2)):
        result.add("event")
    for hint in _values(row.get("extraObjectives")):
        index = _at(hint, 4) or 0
        if _points(_at(hint, 1)):
            result.add(f"hint:{index}:coordinates")
        for ref in _values(_at(hint, 5)):
            kind, entry = _at(ref, 1), _at(ref, 2)
            if kind and entry:
                result.add(f"hint:{index}:{kind}:{entry}")
    return result


def compare(before, merged, current, hidden):
    records = []
    for quest, contexts in sorted(before.items()):
        changes = {}
        for context, old in contexts.items():
            initial = stages(old)
            if not initial:
                continue
            at_merge = stages(merged.get(quest, {}).get(context, {}))
            now = current.get(quest, {}).get(context, {})
            kept = stages(now)
            lost = initial - kept
            if not lost:
                status = "restored" if initial - at_merge else "retained"
            elif quest in hidden or not now:
                status = "excluded"
            elif kept or now.get("objectives"):
                status = "partial-or-alternate"
            else:
                status = "missing"
            key = (status, tuple(sorted(lost - at_merge)), tuple(sorted(lost & at_merge)))
            changes.setdefault(key, []).append(context)
        if changes:
            name = next(iter(contexts.values())).get("name")
            records.append({"questId": quest, "name": name, "cases": [
                {"status": status, "missingSinceMerge": earlier, "missingLater": later, "contexts": names}
                for (status, earlier, later), names in changes.items()]})
    counts = Counter(case["status"] for row in records for case in row["cases"])
    return {"merge": MERGE, "questsReviewedWithHistoricalGuidance": len(records),
            "caseCounts": counts, "quests": records}


def main():
    lua = snapshot.lua_executable()
    blacklist = parse_blacklist_entries((ROOT / "Database/Corrections/QuestieQuestBlacklist.lua").read_text(
        encoding="utf-8-sig"))
    hidden = {int(q) for q, v in blacklist.items() if v is True or
              isinstance(v, str) and is_fully_blacklisted_in_wotlk(v)}
    packet = compare(historical(MERGE + "^1", lua), historical(MERGE, lua), capture(ROOT, lua), hidden)
    REPORT.write_text(json.dumps(packet, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")
    print(REPORT, packet["caseCounts"])


if __name__ == "__main__":
    main()

