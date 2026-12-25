"""Sync Questie lookup gaps from AzerothCore. --check reports pending edits without writing them."""
import argparse
from contextlib import closing
import json
import os
from pathlib import Path
import re
import sqlite3
import subprocess
import sys

from acore_item_source_reader import split_sql_statements, strip_sql_comments
from questie_base import LuaTableParser


ROOT = Path(__file__).resolve().parents[1]
# SQL table prefix, primary key, name, optional secondary text, Lua lookup
CATALOGS = {
    "Item": ("item", "ID", "Name", None, "itemLookup"),
    "Npc": ("creature", "entry", "Name", "Title", "npcNameLookup"),
    "Object": ("gameobject", "entry", "name", None, "objectLookup"),
    "Quest": ("quest", "ID", "Title", "Objectives", "questLookup"),
}
PLACEHOLDER = re.compile(
    r"\b(?:NYI|DNT|UNUSED|DEPRECAT?ED|DEBUG|PLACEHOLDER|TEMP|REUSE ME|TEST MOB|TEST NPC|"
    r"TEST QUEST|TEST ITEM|TEST MONSTER|zzOLD)\b|\(test\)|^\s*test\b", re.I)
ROW = re.compile(r"^\[(\d+)\]\s*=\s*(.+),[ \t]*$", re.M)


def mysql_escapes(text):
    escapes = {"'": "''", '"': '"', "\\": "\\", "n": "\n", "r": "\r", "t": "\t"}
    return re.sub(r"\\(.)", lambda m: escapes.get(m[1], m[0]), text)


def read_updates(sql_root):
    updates = {spec[0] + "_template_locale": [] for spec in CATALOGS.values()}
    directory = sql_root / "updates/db_world"
    if not directory.is_dir():
        raise FileNotFoundError(directory)
    targets = re.compile(r"\b(" + "|".join(updates) + r")\b", re.I)
    for path in sorted(directory.rglob("*.sql")):
        text = path.read_text(encoding="utf-8-sig")
        if "_template_locale" not in text.lower():
            continue
        for statement in split_sql_statements(strip_sql_comments(text)):
            match = targets.search(statement)
            if match:
                table = match[1].lower()
                if not re.match(rf"(?:DELETE FROM|INSERT INTO|REPLACE INTO|UPDATE)\s+`?{table}\b",
                                statement, re.I):
                    raise ValueError(f"{path}: unsupported {table} update")
                updates[table].append((path, statement))
    return updates


def locale_rows(sql_root, kind, updates):
    prefix, key, name, secondary, _ = CATALOGS[kind]
    table = prefix + "_template_locale"
    path = sql_root / "base/db_world" / (table + ".sql")
    # Replay the dump and ordered mutations locally. No running MySQL server is required.
    with closing(sqlite3.connect(":memory:")) as db, path.open(encoding="utf-8-sig") as stream:
        columns = []
        rows = []
        for line in stream:
            if line.startswith("  `"):
                columns.append(line.split("`")[1])
            elif line.startswith("INSERT INTO "):
                if not line.startswith(f"INSERT INTO `{table}` VALUES"):
                    raise ValueError(f"{path}: unexpected insert format")
                db.execute(f"CREATE TABLE IF NOT EXISTS {table} ({','.join(columns)}, PRIMARY KEY({key},locale))")
            elif line.startswith("("):
                line = line.rstrip()
                if not line.endswith(("),", ");")):
                    raise ValueError(f"{path}: malformed locale row")
                rows.append(line[:-1])
                if len(rows) == 500 or line.endswith(";"):
                    db.execute(f"INSERT INTO {table} VALUES " + mysql_escapes(",".join(rows)))
                    rows.clear()
        if rows or not db.execute(f"SELECT 1 FROM {table} LIMIT 1").fetchone():
            raise ValueError(f"{path}: incomplete locale dump")
        for source, statement in updates[table]:
            try:
                db.execute(mysql_escapes(statement))
            except sqlite3.Error as error:
                raise ValueError(f"{source}: cannot replay {table}: {error}") from error
        query = f"SELECT locale,{key},{name},{secondary or 'NULL'} FROM {table}"
        return {(lang, entry): (title or "", detail or "")
                for lang, entry, title, detail in db.execute(query)}


def catalog(kind, lua):
    code = r"""
local db = {}
QuestieLoader = {ImportModule = function() return db end}
function UnitFactionGroup() return "Alliance" end
dofile("Database/AzerothCore/acore%sDB.lua")
local keys = db["%sKeys"]
local function field(value)
    if type(value) == "table" then value = table.concat(value, " ") end
    return (value or ""):gsub("[\r\n\t]", " ")
end
for _, chunk in ipairs(db["%sData"]) do
    for id, row in pairs(assert(load(chunk))()) do
        local detail = row[keys.subName or keys.objectivesText]
        io.write(id, "\t", field(row[keys.name]), "\t", field(detail), "\n")
    end
end
""" % (kind, kind.lower(), kind.lower())
    output = subprocess.check_output([lua, "-"], cwd=ROOT, input=code.encode()).decode("utf-8")
    records = {}
    for line in output.replace("\r\n", "\n").split("\n"):
        if line:
            entry, name, secondary = line.split("\t")
            if int(entry) in records:
                raise ValueError(f"Duplicate {kind} ID {entry}")
            records[int(entry)] = (name, secondary)
    if not records:
        raise ValueError(f"Empty generated {kind} database")
    return dict(sorted(records.items()))


def clean(text):
    return " ".join(text.replace("''", "'").split())


def merge(kind, current, english, source):
    values = list(current)
    conflicts = []
    for index, (old, base, candidate) in enumerate(zip(current, english, source)):
        candidate = clean(candidate)
        if not candidate or not base or candidate.casefold() in (clean(base).casefold(), clean(old).casefold()):
            continue
        if re.search(r"\ufffd|[\x00-\x1f]|\?{3}|^(NULL|N/A|UNKNOWN|not used|test)$", candidate, re.I):
            continue
        if index and kind == "Quest" and re.search(r"\$[A-Za-z]|%[sd]", candidate):
            continue
        if PLACEHOLDER.search(" ".join((*english, candidate))):
            continue
        if old and clean(old).casefold() != clean(base).casefold():
            conflicts.append("name" if not index else "detail")
        else:
            values[index] = candidate
    if values[1] and not values[0]:
        values[0] = english[0]
    return tuple(values), conflicts


def render(kind, entry, name, detail):
    if not name or len(name.encode()) > 255 or len(detail.encode()) > (65535 if kind == "Quest" else 255):
        raise ValueError(f"{kind} {entry}: invalid localized field length")
    value = json.dumps(name, ensure_ascii=False)
    extra = json.dumps(detail, ensure_ascii=False) if detail else "nil"
    if kind == "Npc":
        value = "{" + value + "," + extra + "}"
    elif kind == "Quest":
        value = "{" + value + ", nil, " + ("{" + extra + "}" if detail else "nil") + "}"
    return f"[{entry}] = {value},"


def sync_text(text, kind, lang, records, translations):
    matches = list(ROW.finditer(text))
    rows = {int(m[1]): m for m in matches}
    if not rows or len(rows) != len(matches) or list(rows) != sorted(rows):
        raise ValueError(f"{kind}/{lang}: empty, duplicate or unsorted lookup")
    start, end = matches[0].start(), matches[-1].end()
    if (f'l10n.{CATALOGS[kind][4]}["{lang}"]' not in text[:start]
            or text[start:end] != "\n".join(m[0] for m in matches) or text[end:].strip() != "}"):
        raise ValueError(f"{kind}/{lang}: unexpected lookup format")
    removed = sorted(rows.keys() - records.keys())
    if len(removed) > max(1, len(rows) // 20) or len(removed) == len(rows):
        raise ValueError(f"{kind}/{lang}: refusing to remove {len(removed)} of {len(rows)} rows")
    changes = {"added": [], "updated": [], "removed": removed, "conflicts": {}}
    lines = []
    for entry, base in records.items():
        match = rows.get(entry)
        source = translations.get((lang, entry))
        if not source:
            if match:
                lines.append(match[0])
            continue
        current = ("", "")
        if match:
            parser = LuaTableParser(match[2])
            value = parser.parse()
            if parser.index != len(match[2]):
                raise ValueError(f"{kind}/{lang} {entry}: unexpected Lua expression")
            if isinstance(value, list):
                if kind == "Quest" and (len(value) != 3 or value[1] is not None):
                    raise ValueError(f"{kind}/{lang} {entry}: unexpected quest fields")
                name, *rest = value
                detail = rest[-1] if rest else None
                if isinstance(detail, list):
                    detail = " ".join(detail)
                current = (name or "", detail or "")
            else:
                current = (value, "")
        result, conflicts = merge(kind, current, base, source)
        if conflicts:
            changes["conflicts"][entry] = conflicts
        if result != current:
            if match and kind == "Quest" and isinstance(value[2], list) and len(value[2]) > 1:
                raise ValueError(f"{lang} {entry}: review multi-line objectives before replacing")
            lines.append(render(kind, entry, *result))
            changes["updated" if match else "added"].append(entry)
        elif match:
            lines.append(match[0])
    return text[:start] + "\n".join(lines) + text[end:], changes


def sync(source, lua, check=False):
    sql_root = source / "data/sql"
    updates = read_updates(sql_root)
    pending = {}
    report = {}
    for kind in CATALOGS:
        records = catalog(kind, lua)
        translations = locale_rows(sql_root, kind, updates)
        folder = ROOT / "Localization/lookups" / f"lookup{kind}s"
        manifest = (folder / (folder.name + ".xml")).read_text(encoding="utf-8")
        languages = re.findall(r'file="(\w+)\.lua"', manifest)
        if not languages or len(set(languages)) != len(languages):
            raise ValueError(f"Invalid {folder.name} manifest")
        report[kind] = {}
        for lang in languages:
            path = folder / (lang + ".lua")
            raw = path.read_bytes()
            newline = "\r\n" if b"\r\n" in raw else "\n"
            old = raw.decode("utf-8").replace("\r\n", "\n")
            new, changes = sync_text(old, kind, lang, records, translations)
            report[kind][lang] = changes
            if new != old:
                subprocess.run([lua, "-e", "assert(load(io.read('*a')))"], input=new.encode(), check=True)
                pending[path] = new.replace("\n", newline).encode()
        counts = {key: sum(len(info[key]) for info in report[kind].values())
                  for key in ("added", "updated", "removed", "conflicts")}
        print(f"{kind}: {counts}", flush=True)
    if not check:
        for path, content in pending.items():
            path.write_bytes(content)
    return {"changedFiles": [p.relative_to(ROOT).as_posix() for p in pending], "lookups": report}


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--acore-source", required=True, type=Path)
    parser.add_argument("--report", type=Path)
    parser.add_argument("--check", action="store_true", help="Exit 1 if updates are pending")
    args = parser.parse_args()
    try:
        report = sync(args.acore_source, os.environ.get("QUESTIE_TEST_LUA", "lua5.2"), args.check)
    except (OSError, ValueError, sqlite3.Error, subprocess.CalledProcessError) as error:
        parser.error(str(error))
    if args.report:
        args.report.write_text(json.dumps(report, indent=2) + "\n", encoding="utf-8")
    print(f"Lookup files {'pending' if args.check else 'updated'}: {len(report['changedFiles'])}")
    return int(args.check and bool(report["changedFiles"]))


if __name__ == "__main__":
    sys.exit(main())
