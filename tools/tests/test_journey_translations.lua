-- Run from the addon root with Lua 5.1 or 5.2+.
-- Check the translation keys used by Journey and its shared detail helpers.
local env = setmetatable({}, {__index = _G})
env._G, env.unpack = env, unpack or table.unpack
local modules, warnings = {}, {}
local function module(name)
    if not modules[name] then modules[name] = {private = {}} end
    return modules[name]
end
env.QuestieLoader = {CreateModule = function(_, name) return module(name) end,
    ImportModule = function(_, name) return module(name) end}
env.debugstack = function() return "stack" end
env.Questie = {db = {profile = {debugEnabled = true}}, ShouldPrintDebug = function() return true end, Debug = function(_, message)
    warnings[#warnings + 1] = message
end}
local function read(path)
    local file = assert(io.open(path, "r"))
    local source = file:read("*a")
    file:close()
    return source
end
local function compile(source, name)
    if setfenv then return setfenv(assert(loadstring(source, name)), env) end
    return assert(load(source, name, "t", env))
end
compile(read("Localization/l10n.lua"), "@Localization/l10n.lua")()
for path in read("Localization/Translations/Translations.xml"):gmatch('file="([^"]+%.lua)"') do
    path = "Localization/Translations/" .. path:gsub("\\", "/")
    compile(read(path), "@" .. path)()
end
local l10n, keys, missing = module("l10n"), {}, {}
local function check(key, path)
    -- The inherited scenario branch is unreachable: 3.3.5 has no SCENARIOS category.
    if key == "Select Scenario" then return end
    keys[key] = true
    if not l10n.translations[key] or not l10n.translations[key].enUS then
        missing[key] = path
    end
end
local paths = {}
for path in read("Questie-335.toc"):gmatch("[^\r\n]+") do
    path = path:gsub("\\", "/")
    if path:match("^Modules/Journey/.*%.lua$") or path == "Database/QuestieDB.lua"
        or path == "Modules/Libs/QuestieLib.lua" or path == "Modules/Tooltips/TooltipHandler.lua" then
        paths[#paths + 1] = path
    end
end
assert(#paths > 10, "TOC should include Journey and its shared helpers")
for _, path in ipairs(paths) do
    local source, position = read(path), 1
    while true do
        local _, first = source:find("l10n%s*%(%s*['\"]", position)
        if not first then break end
        local quote, last = source:sub(first, first), first + 1
        while last <= #source do
            local char = source:sub(last, last)
            if char == "\\" then last = last + 2
            elseif char == quote then break
            else last = last + 1 end
        end
        if source:sub(last + 1):match("^%s*[,%)]") then
            check(compile("return " .. source:sub(first, last), "=translation key")(), path)
        end
        position = last + 1
    end
end
-- These keys are selected dynamically by quest race/faction requirements.
for _, key in ipairs({"Required Race", "Required Faction", "Race requirement", "Faction requirement"}) do
    check(key, "dynamic requirement label")
end
local failures = {}
for key, path in pairs(missing) do failures[#failures + 1] = string.format("%q (%s)", key, path) end
table.sort(failures)
assert(#failures == 0, "Missing translation keys:\n" .. table.concat(failures, "\n"))
l10n:SetUILocale("enUS")
for key in pairs(keys) do l10n(key, 1, 1, 1, 1, 1) end
for _, locale in ipairs({"enUS", "deDE", "esES", "esMX", "frFR", "koKR", "ptBR", "ruRU", "zhCN", "zhTW"}) do
    l10n:SetUILocale(locale)
    for _, key in ipairs({": ", "NPC ID", "Item ID", "Object ID", "Night Elf", "Level too low",
        "Player is on quest", "Requires all of these quests to be finished",
        "Requires one of these quests to be finished"}) do
        l10n(key)
    end
end
local xpExamples = {enUS = "110 XP", ruRU = "110 опыта", zhCN = "110经验", zhTW = "110經驗值"}
for locale, expected in pairs(xpExamples) do
    l10n:SetUILocale(locale)
    assert(l10n("%s XP", 110) == expected, "Incorrect XP format for " .. locale)
end
local trackerHelp = "Toggles the Tracker. Add 'show', 'hide', 'reset' to explicit show/hide or reset the Tracker"
for _, locale in ipairs({"esES", "esMX", "frFR"}) do
    l10n:SetUILocale(locale)
    local help = l10n(trackerHelp)
    for _, command in ipairs({"'show'", "'hide'", "'reset'"}) do
        assert(help:find(command, 1, true), "Missing tracker command " .. command .. " for " .. locale)
    end
end

env.LibStub = function() return {} end
env.QuestieCompat = {UiMapData = {[5] = {name = "Westfall"}}}
local dungeonAreaName
env.QuestieCompat.C_Map = {
    GetAreaInfo = function(id)
        if id == 1 then return "English compatibility name" end
        if id == 2 then return dungeonAreaName end
        if id == 3 then return "Nom de carte déjà traduit" end
    end,
    GetMapInfo = function(id) if id == 4 then return {name = "Westfall"} end end,
}
l10n.zoneLookup = {{[1] = "Westfall"}}
l10n.zoneCategoryLookup = {[5] = {[7] = "Blackrock Depths"}}
local zoneDB = module("ZoneDB")
zoneDB.private = {dungeons = {[2] = {"The Deadmines", 8}}, uiMapIdToAreaId = {[101] = 1}}
compile(read("Database/Zones/zoneDB.lua"), "@Database/Zones/zoneDB.lua")()
env.Questie.db.profile.debugEnabled = false
zoneDB:Initialize()
env.Questie.db.profile.debugEnabled = true
env.Questie.ShouldPrintDebug = function() return false end
module("QuestieJourney").zoneMap = {[1] = {}, [3] = {}, [6] = {}}
for _, file in ipairs({"QuestieJourneyUtils.lua", "JourneyBrowser.lua"}) do
    local path = "Modules/Journey/" .. file
    compile(read(path), "@" .. path)()
end
local zones, browser = module("QuestieJourneyUtils"), module("JourneyBrowser")
l10n:SetUILocale("frFR")
local westfall = l10n("Westfall")
assert(westfall ~= "Westfall", "Expected a translated zone name")
assert(zones:GetZoneName(1) == westfall and zones:GetZoneName(101) == westfall, "Area and UI map names localize")
assert(zones:GetZoneName(2) == l10n("The Deadmines"), "Dungeon names localize")
assert(zoneDB.GetZoneName(1) == westfall, "Area-only lookup also prefers Questie's translation")
assert(zoneDB.GetZoneName(7) == l10n("Blackrock Depths"), "Dungeon category names localize")
assert(zoneDB.GetZoneName(8) == l10n("The Deadmines"), "Alternative dungeon areas resolve")
local deadmines = l10n("The Deadmines")
assert(deadmines ~= "The Deadmines", "Dungeon fixture has a French translation")
assert(zoneDB:GetLocalizedDungeonName(2) == deadmines, "Dungeon names localize when the map API has no name")
dungeonAreaName = "The Deadmines"
assert(zoneDB:GetLocalizedDungeonName(8) == deadmines, "English map names localize for alternative dungeon areas")
dungeonAreaName = "Nom de donjon déjà traduit"
assert(zoneDB:GetLocalizedDungeonName(2) == dungeonAreaName, "Already localized map dungeon names are preserved")
assert(zoneDB:GetLocalizedDungeonName(1) == nil, "Non-dungeon areas return no dungeon name")
dungeonAreaName = "The Deadmines"
assert(zoneDB.GetZoneName(101, "Unknown Zone") == "Unknown Zone", "Tracker does not reinterpret area IDs")
assert(zones:GetZoneName(4) == westfall and zones:GetZoneName(5) == westfall, "Known map fallback names localize")
assert(zones:GetZoneName(6) == l10n("Unknown Zone"), "Unknown zones use the localized fallback")
assert(browser.Zone(6) == nil, "Unknown zones do not get a tab")
assert(browser.Zone(3).title == "Nom de carte déjà traduit", "Already localized map names display directly")
assert(browser.Zone(1).title == westfall, "Zone tabs display the translated name")
l10n:SetUILocale("enUS")
assert(browser.Zone(1).title == "Westfall", "Zone labels follow the selected Questie locale")
assert(zoneDB.GetZoneName(1) == "Westfall", "Cached area names follow the selected Questie locale")
assert(zoneDB:GetLocalizedDungeonName(2) == "The Deadmines", "Dungeon names follow the selected Questie locale")
assert(#warnings == 0, table.concat(warnings, "\n"))
local count = 0
for _ in pairs(keys) do count = count + 1 end
print("PASS: " .. count .. " Journey/shared translation keys resolve with elevated debug enabled")
