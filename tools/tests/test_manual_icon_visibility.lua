-- Run from the addon root with Lua 5.1 or 5.2+.
local function equal(actual, expected, label)
    assert(actual == expected, label .. ": " .. tostring(actual) .. " ~= " .. tostring(expected))
end
local function noop() end
local env = setmetatable({}, {__index = _G})
env._G = env
local modules = {}
local function module(name)
    modules[name] = modules[name] or {private = {}}
    return modules[name]
end
env.QuestieLoader = {CreateModule = function(_, name) return module(name) end,
    ImportModule = function(_, name) return module(name) end}
local profile = {enabled = true, enableMapIcons = true, enableMiniMapIcons = true}
env.Questie = {db = {profile = profile, char = {hidden = {}}}, Debug = noop}
env.QuestieCompat = {HBD = {}, HBDPins = {}, C_Timer = {}}
module("ThreadLib").ThreadInstant = function(callback) coroutine.wrap(callback)() end
module("ThreadLib").Thread = module("ThreadLib").ThreadInstant
module("AvailableQuests").CalculateAndDrawAll = noop
local map = module("QuestieMap")
local function loadModule(path)
    if setfenv then setfenv(assert(loadfile(path)), env)()
    else assert(loadfile(path, "t", env))() end
end
loadModule("Modules/Map/QuestieMap.lua")
loadModule("Modules/Map/MapIconVisibility.lua")
loadModule("Modules/Map/QuestieMapUtils.lua")
loadModule("Modules/Quest/QuestieQuest.lua")
local quest = module("QuestieQuest")
local visibility = module("MapIconVisibility")
quest.GetAllQuestIds = noop
local function icon(minimap)
    local frame = {miniMapIcon = minimap, hidden = false, hides = 0, shows = 0}
    function frame:FakeHide() self.hidden = true; self.hides = self.hides + 1 end
    function frame:FakeShow() self.hidden = false; self.shows = self.shows + 1 end
    function frame:ShouldBeHidden() error("manual markers must not use quest-specific filters") end
    return frame
end

for _, category in ipairs({{group = "any", id = -31}, {group = "Repair", id = 2994},
    {group = "Riding Trainer", id = 7954}}) do
    local world, mini = icon(false), icon(true)
    env.ManualWorld, env.ManualMini = world, mini
    map.manualFrames = {[category.group] = {[category.id] = {"ManualWorld", "ManualMini", "MissingFrame"}}}
    profile.enabled, profile.enableMapIcons, profile.enableMiniMapIcons = true, true, true
    profile.enableMiniMapIcons = false
    quest:ToggleNotes(false)
    equal(world.hidden, false, "minimap off preserves world marker: " .. category.group)
    equal(mini.hidden, true, "minimap off hides minimap marker")
    quest:ToggleNotes(false)
    equal(mini.hides, 1, "unchanged visibility does not repeat hide")
    profile.enableMapIcons = false
    quest:ToggleNotes(false)
    profile.enableMapIcons = true
    quest:ToggleNotes(true)
    equal(world.hidden, false, "world map can be restored independently")
    equal(mini.hidden, true, "world map restoration does not restore disabled minimap")
    profile.enableMapIcons = false
    quest:ToggleNotes(false)
    profile.enableMiniMapIcons = true
    quest:ToggleNotes(true)
    equal(world.hidden, true, "minimap restoration does not restore disabled world map")
    equal(mini.hidden, false, "minimap restored independently")
    local shows = mini.shows
    quest:ToggleNotes(true)
    equal(mini.shows, shows, "unchanged visibility does not repeat show")
    profile.enabled = false
    quest:ToggleNotes(false)
    quest:ToggleNotes(true)
    equal(world.hidden, true, "global off keeps world marker hidden")
    equal(mini.hidden, true, "global off keeps minimap marker hidden")
    profile.enabled = true
    quest:ToggleNotes(true)
    equal(world.hidden, true, "global restoration preserves disabled world map")
    equal(mini.hidden, false, "global restoration restores enabled minimap")
    profile.enableMapIcons = true
    quest:ToggleNotes(true)
    profile.enableObjectives, profile.showAvailableQuests = false, false
    quest:ToggleNotes(false)
    equal(world.hidden, false, "quest filters leave manual world markers visible")
    equal(mini.hidden, false, "quest filters leave manual minimap markers visible")
end

do
    local function questIcon(minimap)
        local frame = icon(minimap)
        frame.data = {Id = 15, QuestData = {}, Type = "monster", ObjectiveIndex = 1}
        frame.FadeIn = noop
        function frame:ShouldBeHidden()
            return not (profile.enabled and profile[self.miniMapIcon and "enableMiniMapIcons" or "enableMapIcons"])
        end
        return frame
    end
    env.QuestWorld, env.QuestMini = questIcon(false), questIcon(true)
    env.ManualWorld, env.ManualMini = icon(false), icon(true)
    map.questIdFrames = {[15] = {"QuestWorld", "QuestMini"}}
    map.manualFrames = {Repair = {[2994] = {"ManualWorld", "ManualMini"}}}
    local function expectPins(worldHidden, minimapHidden)
        equal(env.QuestWorld.hidden, worldHidden, "world quest icon")
        equal(env.ManualWorld.hidden, worldHidden, "world manual icon")
        equal(env.QuestMini.hidden, minimapHidden, "minimap quest icon")
        equal(env.ManualMini.hidden, minimapHidden, "minimap manual icon")
    end
    profile.enabled, profile.enableMapIcons, profile.enableMiniMapIcons = true, true, true
    visibility.ToggleMapIcons(true)
    expectPins(false, true)
    visibility.ToggleMapIcons(false)
    expectPins(true, true)
    visibility.ToggleMapIcons(true)
    expectPins(true, false)
    profile.enabled = false
    quest:ToggleNotes(false)
    expectPins(true, true)
    visibility.ToggleMapIcons(false)
    equal(profile.enabled, true, "map shortcut restores master icon switch")
    equal(profile.enableMiniMapIcons, false, "global restoration clears the other surface setting")
    expectPins(false, true)
    map.questIdFrames = {}
    profile.enableMiniMapIcons = true
end

local explored = false
local now, explorationChecks = 0, 0
local refresh
env.debugprofilestop = function() return now end
module("ThreadLib").ThreadCallbackInstant = function(callback, onComplete)
    local thread = coroutine.create(callback)
    local timer = {}
    function timer:Cancel()
        equal(refresh, self, "only the pending refresh is cancelled")
        refresh = nil
    end
    function timer:Tick()
        local ok, message = coroutine.resume(thread)
        assert(ok, message)
        if coroutine.status(thread) == "dead" then
            refresh = nil
            onComplete()
        end
    end
    refresh = timer
    return timer
end
local function finishRefresh()
    while refresh do refresh:Tick() end
end
map.utils.IsExplored = function(uiMapId, x, y)
    equal(uiMapId, 1433, "manual pin exploration map")
    equal(x, 27, "manual pin exploration x")
    equal(y, 45, "manual pin exploration y")
    explorationChecks = explorationChecks + 1
    now = now + 10
    return explored
end
module("ZoneDB").GetUiMapIdByAreaId = function() return 1433 end
map.QueueDraw, map.utils.RescaleIcon = noop, noop
map.manualFrames = {}

local function draw(category, id)
    local index = 0
    module("QuestieFramePool").GetFrame = function()
        index = index + 1
        local frame = icon()
        local name = "Manual" .. id .. "_" .. index
        frame.GetName = function() return name end
        frame.SetWidth, frame.SetHeight = noop, noop
        frame.texture = {SetTexture = noop, SetTexCoord = noop, SetVertexColor = noop}
        env[name] = frame
        return frame
    end
    return map:DrawManualIcon({id = id, Name = category, GetIconScale = function() return 1 end}, 44, 27, 45, category)
end

profile.hideUnexploredMapIcons = true
local world, mini = draw("Inn", 6727)
equal(world.hidden, true, "world pin is hidden when drawn under fog")
equal(mini.hidden, true, "minimap pin is hidden when drawn under fog")
local exempt = {}
for index, category in ipairs({"any", "instanceDungeon", "instanceRaid"}) do
    local exemptWorld, exemptMini = draw(category, index)
    exempt[#exempt + 1] = exemptWorld
    exempt[#exempt + 1] = exemptMini
end

profile.hideUnexploredMapIcons = false
visibility.RefreshManualIconVisibility()
equal(world.hidden, false, "turning filter off shows world pin")
equal(mini.hidden, false, "turning filter off shows minimap pin")
profile.hideUnexploredMapIcons = true
visibility.RefreshManualIconVisibility()
equal(world.hidden, false, "enabling schedules the expensive scan")
local beforeTick = explorationChecks
refresh:Tick()
equal(explorationChecks, beforeTick + 1, "expensive lookups yield between frames")
equal(world.hidden, true, "first batch hides the world pin")
equal(mini.hidden, false, "next batch has not run yet")

profile.hideUnexploredMapIcons = false
visibility.RefreshManualIconVisibility()
equal(refresh, nil, "disabling cancels the partial refresh")
equal(world.hidden, false, "disabling immediately restores the first batch")
profile.hideUnexploredMapIcons = true
visibility.RefreshManualIconVisibility()
finishRefresh()
equal(world.hidden, true, "turning filter on hides existing world pin")
equal(mini.hidden, true, "turning filter on hides existing minimap pin")
for _, frame in ipairs(exempt) do
    equal(frame.hidden, false, "search and instance pins stay visible through fog")
end

explored = true
profile.enableMiniMapIcons = false
visibility.RefreshManualIconVisibility()
map.utils.MapExplorationUpdate()
finishRefresh()
equal(world.hidden, false, "discovery makes the world pin visible")
equal(mini.hidden, true, "discovery respects disabled minimap")
profile.enableMiniMapIcons = true
map.utils.MapExplorationUpdate()
finishRefresh()
equal(mini.hidden, false, "explored minimap pin can be shown")

explored = false
visibility.RefreshManualIconVisibility()
map.manualFrames.Inn[6727] = nil
local beforeRemoval = explorationChecks
finishRefresh()
equal(explorationChecks, beforeRemoval, "removed pins are skipped during a pending refresh")

do
    local char = env.Questie.db.char
    local pending
    module("ThreadLib").Thread = function(callback) pending = coroutine.create(callback) end
    module("QuestiePlayer").currentQuestlog = {[201] = true, [202] = true}
    local partyUpdates = 0
    module("QuestiePartyObjectives").ScheduleUpdate = function() partyUpdates = partyUpdates + 1 end

    local function questIcon(questId, label, minimap, hidden)
        local frame = icon(minimap)
        frame.data = {Id = questId, Type = "monster", QuestData = {}}
        frame.hidden = hidden
        frame.FadeIn, frame.FadeOut = noop, noop
        function frame:ShouldBeHidden()
            return profile.hideUnfocusedQuestObjectiveIcons and char.TrackerFocus ~= nil and questId ~= 202
        end
        env[label] = frame
        return frame
    end

    local oldWorld, oldMini = questIcon(201, "OldWorld", false, false), questIcon(201, "OldMini", true, false)
    local newWorld, newMini = questIcon(202, "NewWorld", false, true), questIcon(202, "NewMini", true, true)
    -- HBD has already dropped these pins from its displayed set while they were filtered.
    env.pins = env.QuestieCompat.HBDPins
    env.minimapPins, env.worldmapPins = {[newMini] = {}}, {[newWorld] = {}}
    env.WorldMapFrame = {IsVisible = function() return true end}
    env.WorldMapButton = {GetWidth = function() return 100 end, GetHeight = function() return 100 end}
    env.QuestieCompat.GetCurrentUiMapID = function() return 1433 end
    newWorld.Hide = function(self) self.visible = false end
    env.HandleWorldMapPin = function(frame, _, mapID)
        equal(frame, newWorld, "only restored world pin re-positioned")
        equal(mapID, 1433, "restored pin uses displayed map")
        frame.visible = true
    end
    local minimapTick
    env.C_Timer = {After = function(_, callback) minimapTick = callback end}
    env._StartMinimapOnUpdate = noop
    env.UpdateMinimapPins = function(force)
        equal(force, true, "restored minimap pin requests a forced sweep while stationary")
        newMini.visible = not newMini.hidden
    end
    local file = assert(io.open("Compat/HBD.lua", "r"))
    local source = file:read("*a")
    file:close()
    local refreshSource = assert(source:match("(local function QueueMinimapRefresh%(%).-)%s*local function ScheduleInitialMinimapZoomProbe"))
    if setfenv then setfenv(assert(loadstring(refreshSource)), env)()
    else assert(load(refreshSource, "HBD pin refresh", "t", env))() end

    map.questIdFrames = {[201] = {"OldWorld", "OldMini"}, [202] = {"NewWorld", "NewMini"}}
    for id = 1, 120 do
        local name = "Unrelated" .. id
        local frame = questIcon(id, name, false, true)
        frame.FadeIn = function() error("focus switch should skip unrelated frames") end
        map.questIdFrames[id] = {name}
    end

    profile.hideUnfocusedQuestObjectiveIcons = true
    char.TrackerFocus = "202 1"
    visibility.RefreshQuestIconVisibility(201)
    local ok, err = coroutine.resume(pending)
    assert(ok, err)
    equal(coroutine.status(pending), "dead", "focus switch finishes in one refresh tick")
    equal(oldWorld.hidden, true, "previous world pins hide in the focus switch")
    equal(oldMini.hidden, true, "previous minimap pins hide in the focus switch")
    equal(newWorld.hidden, false, "new world pins show in the same tick")
    equal(newMini.hidden, false, "new minimap pins show in the same tick")
    equal(newWorld.visible, true, "world pin is re-positioned during the focus refresh")
    assert(minimapTick, "restored minimap pin schedules a fresh placement")
    minimapTick()
    equal(newMini.visible, true, "minimap pin is visible without player movement")
    equal(partyUpdates, 1, "party notes are still refreshed")

    map.questIdFrames = {[201] = {"OldWorld", "OldMini"}, [202] = {"NewWorld", "NewMini"}}
    char.TrackerFocus = nil
    visibility.RefreshQuestIconVisibility()
    ok, err = coroutine.resume(pending)
    assert(ok, err)
    equal(oldWorld.hidden, false, "clearing focus restores other world pins")
    equal(oldMini.hidden, false, "clearing focus restores other minimap pins")

    -- With the minimap off, HBD clears the active pins and stops updating.
    -- Use real frame hide/show methods so a visibility-flag change alone cannot pass.
    loadModule("Modules/FramePool/QuestieFrame.lua")
    local frameMethods = module("QuestieFrame").private
    local function useRealVisibility(frame)
        frame.FakeHide, frame.FakeShow = frameMethods.FakeHide, frameMethods.FakeShow
        function frame:IsShown() return self.visible end
        function frame:Show() self.visible = true end
        function frame:Hide() self.visible = false end
        frame.visible = true
    end
    newMini.ShouldBeHidden = function() return not profile.enableMiniMapIcons end
    env.ManualMini = icon(true)
    useRealVisibility(newMini)
    useRealVisibility(env.ManualMini)
    env.minimapPins[env.ManualMini] = {}
    map.questIdFrames = {[202] = {"NewMini"}}
    map.manualFrames = {Repair = {[2994] = {"ManualMini"}}}
    profile.hideUnexploredMapIcons = false
    profile.enabled, profile.enableMiniMapIcons = true, true
    env._ShouldProcessQuestieMinimapPins = function() return profile.enabled and profile.enableMiniMapIcons end
    local queued = 0
    env.C_Timer.After = function(_, callback) queued = queued + 1; minimapTick = callback end
    env._StartMinimapOnUpdate = function() env.minimapUpdating = true end
    env.UpdateMinimapPins = function(force)
        equal(force, true, "visibility restore forces the minimap sweep")
        for pin in pairs(env.minimapPins) do
            if not pin.hidden then pin:Show() end
        end
    end
    local function toggleMinimap()
        visibility.ToggleMapIcons(true)
        local success, message = coroutine.resume(pending)
        assert(success, message)
    end
    toggleMinimap()
    env.minimapUpdating = false
    newMini:Hide()
    env.ManualMini:Hide()
    equal(queued, 0, "hiding minimap pins does not request a placement sweep")
    toggleMinimap()
    equal(env.minimapUpdating, true, "showing minimap pins restarts the updater")
    equal(queued, 1, "quest and manual pins share one placement sweep")
    equal(newMini.visible, false, "quest pin still needs HBD to place it")
    minimapTick()
    equal(newMini.visible, true, "stationary quest pin is restored")
    equal(env.ManualMini.visible, true, "stationary manual pin is restored")
end

print("Manual icon visibility: map toggles, quest-filter isolation, exploration and exemptions passed")
