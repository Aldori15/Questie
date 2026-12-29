-- Lua 5.1 and 5.2. Exercise the generated data and the live faction update path.
local race, class = 512, 1
local function matches(mask, flag)
    return mask == 0 or mask % (flag * 2) >= flag
end

local resets = 0
local modules = {
    QuestiePlayer = {
        HasRequiredRace = function(mask) return matches(mask, race) end,
        HasRequiredClass = function(mask) return matches(mask, class) end,
    },
    QuestieQuest = {ResetAutoblacklistCategory = function(category)
        assert(category == "rep")
        resets = resets + 1
    end},
}
QuestieLoader = {
    CreateModule = function(_, name) modules[name] = {}; return modules[name] end,
    ImportModule = function(_, name) return modules[name] end,
}
local faction, value, rank, header
function GetNumFactions() return faction and 1 or 0 end
function ExpandFactionHeader() end
QuestieCompat = {GetFactionInfo = function()
    return "Faction", nil, rank, nil, nil, value, nil, nil, header, nil, true, nil, nil, faction
end}
dofile("Database/AzerothCore/AzerothCoreStartingReputation.lua")
dofile("Modules/QuestieReputation.lua")
local rep = modules.QuestieReputation
local function check(id, expected, standing)
    assert(rep:HasReputation({id, expected}, {id, expected + 1}), "wrong value for " .. id)
    assert(not rep:HasReputation(nil, {id, expected}), "maximum must be exclusive")
    assert(rep:GetFactionStandingId(id) == standing, "wrong rank for " .. id)
end

rep:Update(true)
check(576, -3500, 2)
check(941, -500, 3)
check(978, -42000, 1)
check(932, -3500, 2)
check(934, 3500, 5)
race = 1024
check(932, 3500, 5)
check(934, -3500, 2)
check(978, -1200, 3)
race, class = 8, 1024
check(609, 2000, 4)
class = 1
check(609, 0, 4)

local function update(points, expectedChange, expectedDiscovery)
    value = points
    local before = resets
    local changed, discovered = rep:Update(false)
    assert(changed == expectedChange and discovered == expectedDiscovery, "unexpected update at " .. points)
    assert(resets == before + ((changed or discovered) and 1 or 0))
end

faction, rank = 932, 4
update(0, false, true)
update(1, true, false)
update(2, false, false)
update(0, true, false)
faction, header = 87, true
update(0, false, true)
check(87, 0, 4)
faction, header = 589, false
update(1499, false, true)
update(1500, true, false)
update(1499, true, false)
rank = 5
update(3000, true, false)
print("Starting reputation, discovery, rank and quest thresholds passed")
