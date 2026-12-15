-- Lua 5.1 and 5.2
local tips = {private = {}}
local modules = {
    QuestieTooltips = tips, QuestieDB = {}, QuestieServer = {},
    l10n = function(text) return text end, ZoneDB = {}, Phasing = {},
}
local profile = {enabled = true, enableTooltips = true, enableTooltipsNPCID = true}
local entry, name, rawGuid, key, label, line
local env = setmetatable({
    QuestieLoader = {ImportModule = function(_, module) return assert(modules[module]) end},
    Questie = {db = {profile = profile}},
    UnitGUID = function() return rawGuid end,
    QuestieCompat = {UnitGUID = function() return "Creature-0-4170-0-41-" .. entry .. "-1" end},
    strsplit = function(_, guid) return guid:match("^(%w+)%-(%d+)%-(%d+)%-(%d+)%-(%d+)%-(%d+)%-(%d+)$") end,
    GameTooltip = {
        GetUnit = function() return name, "mouseover" end,
        NumLines = function() return 0 end,
        AddDoubleLine = function(_, _, text) label = text end,
        AddLine = function(_, text) line = text end,
        Show = function() end,
    },
}, {__index = _G})
modules.QuestieDB.npcTransformations = {
    [10299] = {10296},
    [37596] = {37597}, [38161] = {38160}, [36990] = {36993}, [38189] = {38188},
    [37223] = {37221}, [37554] = {36955}, [37592] = {37591}, [36770] = {36764},
    [37779] = {37582, 37774}, [37583] = {37582},
}
local names = {
    [10296] = "Vaelan",
    [37597] = "Lady Jaina Proudmoore", [38160] = "Lady Jaina Proudmoore",
    [36993] = "Lady Jaina Proudmoore", [38188] = "Lady Jaina Proudmoore",
    [37221] = "Lady Jaina Proudmoore", [36955] = "Lady Jaina Proudmoore",
    [37591] = "Martin Victus", [36764] = "Alliance Slave",
    [37774] = "Archmage Elandra", [37582] = "Archmage Koreln",
}
function modules.QuestieDB.QueryNPCSingle(id, field)
    assert(field == "name")
    return names[id]
end
function modules.QuestieServer:GetNPCQuestgiverUnitState(id, guid)
    assert(id == entry and guid == rawGuid)
    return false
end
function tips:GetTooltip(lookup, _, state)
    assert(state == false)
    key = lookup
    if key == "m_37597" then return {"Inside the Frozen Citadel (24510)"} end
end

local path = "Modules/Tooltips/TooltipHandler.lua"
if setfenv then
    setfenv(assert(loadfile(path)), env)()
else
    assert(loadfile(path, "t", env))()
end

local function hover(id, displayed, expected)
    entry, name, rawGuid = id, displayed, string.format("0xF130%06X000001", id)
    key, label, line = nil, nil, nil
    tips.private.AddUnitDataToTooltip(env.GameTooltip)
    assert(key == "m_" .. expected, tostring(key))
    if profile.enableTooltipsNPCID then
        assert(label:find(tostring(expected), 1, true))
    else
        assert(not label)
    end
end

hover(10299, "Scarshield Infiltrator", 10299)
hover(10299, names[10296], 10296)
hover(37596, "Lady Sylvanas Windrunner", 37596)
hover(37596, names[37597], 37597)
assert(line == "Inside the Frozen Citadel (24510)")
hover(37596, "Lady Sylvanas Windrunner", 37596)
assert(not line)
profile.enableTooltipsNPCID = false
for id, replacement in pairs({[38161]=38160, [36990]=36993, [38189]=38188, [37223]=37221,
                              [37554]=36955, [37592]=37591, [36770]=36764, [37583]=37582}) do
    hover(id, names[replacement], replacement)
end
hover(37779, names[37774], 37774)
hover(37779, names[37582], 37582)
names[37774], names[37582] = "Archmage", "Archmage"
hover(37779, names[37582], 37779)
names[10299] = names[10296]
hover(10299, names[10296], 10299)
hover(1234, names[37597], 1234)
hover(37596, "Unexpected name", 37596)
names[37597] = "Dame Jaina Prachtmeer"
hover(37596, names[37597], 37597)
assert(line == "Inside the Frozen Citadel (24510)")
modules.QuestieDB.npcTransformations = nil
hover(36990, names[36993], 36990)
assert(not line)
print("PASS: transformed NPC tooltips preserve GUID identity and use the displayed quest actor")
