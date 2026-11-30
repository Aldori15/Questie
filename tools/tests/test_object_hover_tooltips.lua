local modules = {
    QuestieTooltips = {private = {}},
    l10n = {},
    QuestieDB = {},
    ZoneDB = {},
    Phasing = {},
}
local env = setmetatable({}, {__index = _G})
env.QuestieLoader = {ImportModule = function(_, name) return assert(modules[name]) end}
env.Questie = {db = {profile = {enabled = true, enableTooltips = true, enableTooltipsObjectID = true}}}
local lines, idText
env.GameTooltip = {
    AddLine = function(_, line) lines[#lines + 1] = line end,
    AddDoubleLine = function(_, _, text) idText = text end,
    Show = function() end,
}

local playerX, positionReads = 10, 0
local hbd = {}
function hbd:GetPlayerWorldPosition()
    positionReads = positionReads + 1
    if playerX then return playerX, 0, 1 end
end
function hbd:GetWorldCoordinatesFromZone(x, y, map)
    return x * 100, y * 100, map
end
function hbd:GetWorldDistance(_, x1, y1, x2, y2)
    return ((x1 - x2)^2 + (y1 - y2)^2)^0.5
end
env.QuestieCompat = {HBD = hbd}

local objects = {1, 2, 3}
local tooltips = {
    o_1 = {"Shared Object", "1/2 Collect the first item"},
    o_2 = {"Shared Object", "0/2 Collect the second item (Party member)"},
}
local spawns = {
    [1] = {[101] = {{12, 0}}},
    [2] = {[101] = {{40, 0}}},
}
local zoneFilters = {}
function modules.l10n:GetObjectNameLookup() return objects end
function modules.QuestieTooltips:GetTooltip(key, zone)
    zoneFilters[#zoneFilters + 1] = zone == 0 and "any" or "current"
    return tooltips[key]
end
function modules.QuestieDB.QueryObjectSingle(id, field)
    assert(field == "spawns")
    return spawns[id]
end
function modules.ZoneDB:GetUiMapIdByAreaId(area) return area - 100 end
function modules.Phasing.IsSpawnDataVisible(point) return point[3] ~= 99 end

local path = "Modules/Tooltips/TooltipHandler.lua"
local chunk
if setfenv then
    chunk = setfenv(assert(loadfile(path)), env)
else
    chunk = assert(loadfile(path, "t", env))
end
chunk()

local first, second = tooltips.o_1[2], tooltips.o_2[2]
local function hover(...)
    lines, zoneFilters, idText, positionReads = {}, {}, nil, 0
    modules.QuestieTooltips.private:AddObjectDataToTooltip("Shared Object")
    local expected = table.concat({"Shared Object", ...}, "\n")
    local actual = table.concat(lines, "\n")
    assert(actual == expected, "Expected:\n" .. expected .. "\nActual:\n" .. actual)
end

hover(first)
assert(idText:find("1 (3)", 1, true) and zoneFilters[1] == "current" and positionReads == 1)
playerX = 38
hover(second)
playerX = 26
hover(first, second)
playerX = nil
hover(first, second)
playerX = 10
spawns[2] = nil
hover(first, second)
spawns[2] = {[101] = {{-1, -1}, {40, 0}}}
hover(first, second)
spawns[2] = {[102] = {{10, 0}}}
hover(first, second)
spawns[2] = {[101] = {{10, 0, 99}, {40, 0}}}
hover(first)
tooltips.o_2 = {"Shared Object", first}
spawns[2] = nil
hover(first)
tooltips.o_2 = nil
hover(first)
assert(positionReads == 0, "A single quest candidate needs no distance lookup")
objects = 1
hover(first)
assert(zoneFilters[1] == "any" and positionReads == 0)
print("Object hover tooltips passed: nearest, ties, fallback, phase visibility, party data and deduplication")
