-- Lua 5.1 and 5.2. Exercise the Wrath world map path without the minimap event loop.
local file = assert(io.open("Compat/HBD.lua"))
local source = file:read("*a")
file:close()
local function section(first, last)
    local start = assert(source:find(first, 1, true))
    return source:sub(start, assert(source:find(last, start, true)) - 1)
end

local map, width, scale = 10, 800, 1
local profile, pins, ref = {}, {}, {}
local root = {GetWidth = function() return width end, GetHeight = function() return 600 end}
local hbd = {mapData = {
    [10] = {mapType = 3, instance = 0, parentMapID = 20},
    [11] = {mapType = 3, instance = 0, parentMapID = 10},
    [20] = {mapType = 2, instance = 0},
    [30] = {mapType = 3, instance = 1},
    [40] = {mapType = 4, instance = 585, wdmInstanceMap = true},
    [41] = {mapType = 4, instance = 585, wdmInstanceMap = true},
}}
function hbd:GetWorldCoordinatesFromZone(x, y, zone)
    return x, y, self.mapData[zone].instance
end
local projections = 0
function hbd:GetZoneCoordinatesFromWorld(x, y, zone)
    projections = projections + 1
    if x > 1 then return end
    return zone == 20 and x / 2 or x, y
end
function hbd:GetAzerothWorldMapCoordinatesFromWorld(x, y)
    return x / 4, y
end

local env = setmetatable({
    HBD = hbd, pins = pins, worldmapPins = {}, worldmapPinRegistry = {}, minimapPinRegistry = {},
    Questie = {db = {profile = profile}}, QuestieCompat = {GetCurrentUiMapID = function() return map end},
    QuestieMap = {GetScaleValue = function() return scale end,
        utils = {RescaleIcon = function(icon) icon.scale = scale end}},
    WorldMapButton = root, WorldMapFrame = {IsVisible = function() return true end},
    wipe = function(t) for k in pairs(t) do t[k] = nil end end,
    newCachedTable = function() return {} end, recycle = function() end,
}, {__index = _G})
local flags = assert(source:find("HBD_PINS_WORLDMAP_SHOW_CURRENT%s*=%s*%-1"))
local code = table.concat({
    "local WORLD_MAP_ID = 947",
    section("-- WorldMap data provider", "-- map event handling"),
    section("local function HideWorldMapPins", "local function QueueWorldMapRefresh"),
    source:sub(flags),
    "return HideWorldMapPins",
}, "\n")
local close
if setfenv then close = setfenv(assert(loadstring(code)), env)()
else close = assert(load(code, "world map pins", "t", env))() end

local icon = {shows = 0, hides = 0, clears = 0, moves = 0}
function icon:IsShown() return self.shown end
function icon:Show() self.shown = true; self.shows = self.shows + 1 end
function icon:Hide() self.shown = false; self.hides = self.hides + 1 end
function icon:SetParent(parent) self.parent = parent end
function icon:GetPoint() return self.point, self.parent, "TOPLEFT", self.x, self.y end
function icon:ClearAllPoints() self.point = nil; self.clears = self.clears + 1 end
function icon:SetPoint(point, parent, relative, x, y)
    assert(point == "CENTER" and parent == root and relative == "TOPLEFT")
    self.point, self.x, self.y = point, x, y
    self.moves = self.moves + 1
end
local function display(id, force)
    map = id
    pins.UpdateWorldMap(force)
end
display(10)
pins:AddWorldMapIconMap(ref, icon, 10, 0.5, 0.5, env.HBD_PINS_WORLDMAP_SHOW_WORLD)
display(10)
assert(icon.x == 400 and icon.y == -300 and icon.moves == 1)
display(20)
assert(icon.x == 200)
display(947)
assert(icon.x == 100 and icon.moves == 3)
display(947, true)
assert(icon.moves == 3 and icon.shows == 1 and icon.hides == 0 and icon.clears == 0)
width, scale = 400, 2
display(947)
assert(icon.x == 50 and icon.scale == 2)
display(20)
local otherRef = {}
local function addPin()
    local pin = setmetatable({}, {__index = icon})
    pins:AddWorldMapIconMap(otherRef, pin, 10, 0.25, 0.5, env.HBD_PINS_WORLDMAP_SHOW_WORLD)
    return pin
end
local single, bulk = addPin(), addPin()
display(20)
projections = 0
pins:RemoveWorldMapIcon(otherRef, single)
display(20)
assert(projections == 0 and not single.shown and bulk.shown, "single removal preserves layout")
pins:RemoveAllWorldMapIcons(otherRef)
display(20)
assert(projections == 0 and not bulk.shown and icon.shown, "bulk removal preserves layout")
display(20, true)
assert(projections == 1, "forced refresh reprojects the remaining icon")
profile.hideIconsOnContinents = true
display(20)
assert(not icon.shown, "continent preference applies without a map change")
display(947)
assert(not icon.shown and icon.hides == 1)
display(11)
assert(icon.shown and icon.x == 200, "ancestor pin projected onto starter zone")
display(30)
assert(not icon.shown, "different instance")

pins:RemoveWorldMapIcon(ref, icon)
assert(not icon.point)
display(40)
pins:AddWorldMapIconMap(ref, icon, 40, 0.5, 0.5, env.HBD_PINS_WORLDMAP_SHOW_CURRENT)
assert(icon.point and icon.shown, "reused icon reacquires its anchor")
display(41)
assert(not icon.shown, "adjacent WDM floor")
display(40)
assert(icon.shown)
icon:Hide()
icon._hidden_by_flash = true
display(40, true)
assert(not icon.shown)
icon._hidden_by_flash = nil
display(40, true)
assert(icon.shown)

local show, hide = icon.Show, icon.Hide
icon:Hide()
icon.hidden, icon.shouldBeShowing = true, true
function icon:Hide() self.shouldBeShowing = false end
function icon:Show() self.shouldBeShowing = true end
display(41)
assert(not icon.shouldBeShowing, "filtered icon forgets the old floor")
display(40)
assert(icon.shouldBeShowing and not icon.shown)
icon.hidden, icon.Show, icon.Hide = nil, show, hide
close()
display(40)
assert(icon.shown and icon.point)
assert(pins:MoveIconWorld(ref, icon, 585, 2, 0.5))
assert(not icon.shown, "moving outside projection hides the pin")
assert(pins:MoveIconWorld(ref, icon, 585, 0.25, 0.5))
assert(icon.shown and icon.x == 100)

icon.type = "line"
function icon:UpdateLineGeometry() self.updated = true end
display(41)
assert(icon.updated and not icon.shown)
print("World map pin retention, projection, filtering, reuse and movement passed")
