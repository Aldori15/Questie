-- Run from the addon root with Lua 5.1 or 5.2. Exercise real frame recycling and draw queues.
local function equal(actual, expected, label)
    assert(actual == expected, label .. ": " .. tostring(actual) .. " ~= " .. tostring(expected))
end
local function noop() end
local function harness(secondsPerDraw)
    local env = setmetatable({}, {__index = _G})
    env._G, env.unpack = env, unpack or table.unpack
    local modules, visible = {}, {}
    local function module(name)
        modules[name] = modules[name] or {private = {}}
        return modules[name]
    end
    env.QuestieLoader = {CreateModule = function(_, name) return module(name) end,
        ImportModule = function(_, name) return module(name) end}
    local now = 0
    if secondsPerDraw then
        env.QuestieLoader.GetProfilerTime = function() return now end
    end
    local function publish(_, _, frame)
        visible[frame] = true
        now = now + (secondsPerDraw or 0)
    end
    local pins = {
        AddWorldMapIconMap = publish,
        AddMinimapIconMap = publish,
        RemoveWorldMapIcon = function(_, _, frame) visible[frame] = nil end,
        RemoveMinimapIcon = function(_, _, frame) visible[frame] = nil end,
    }
    env.QuestieCompat = {HBD = {}, HBDPins = pins}
    env.CreateFrame, env.StaticPopupDialogs = function() return {} end, {}
    env.tremove, env.tinsert = table.remove, table.insert
    env.Questie = {db = {profile = {}, char = {}}, Debug = noop}
    setmetatable(module("l10n"), {__call = function(_, text) return text end})
    module("QuestieDBMIntegration").UnregisterHudQuestIcon = noop
    local function loadModule(path)
        if setfenv then setfenv(assert(loadfile(path)), env)()
        else assert(loadfile(path, "t", env))() end
    end
    loadModule("Modules/FramePool/QuestieFrame.lua")
    module("QuestieFrame").CreateIconFrame = function(id)
        return {frameId = id, texture = {SetVertexColor = noop, SetTexCoord = noop},
            glowTexture = {Hide = noop}, SetAlpha = noop, SetScript = noop, SetSize = noop, Hide = noop,
            GetName = function() return "QuestieFrame" .. id end,
            Unload = module("QuestieFrame").private.Unload}
    end
    loadModule("Modules/FramePool/QuestieFramePool.lua")
    loadModule("Modules/Map/QuestieMap.lua")
    local pool, map = modules.QuestieFramePool, modules.QuestieMap
    map.utils.SetDrawOrder = noop
    return {pool = pool, map = map, visible = visible, db = env.Questie.db, env = env, module = module, loadModule = loadModule, draw = function(frame, id, surface)
        frame.data = {Id = id}
        map:QueueDraw(surface, env.Questie, frame)
    end}
end

do
    local h = harness(0.001)
    local worldFrames = {}
    for index = 1, 30 do
        local frame = h.pool:GetFrame()
        worldFrames[index] = frame
        h.draw(frame, index, "MAP")
    end
    local minimapFrame = h.pool:GetFrame()
    h.draw(minimapFrame, 1, "MINIMAP")
    equal(h.map.GetDrawQueueSize(), 30, "queue size uses the longer surface")
    h.map.ProcessQueue()
    equal(h.visible[minimapFrame], true, "shorter queue draws in the same cycle")
    equal(h.visible[worldFrames[24]], true, "slow cycle makes minimum progress in order")
    equal(h.visible[worldFrames[25]], nil, "expired budget defers extra draws")
    equal(h.map.GetDrawQueueSize(), 6, "partly consumed queue reports remaining draws")
    h.map.ProcessQueue()
    equal(h.visible[worldFrames[30]], true, "remaining world pins draw after minimap drains")
    equal(h.map.GetDrawQueueSize(), 0, "both queues report empty")
end

local function checkDrawBudget(secondsPerDraw, queued, expected)
    local h = harness(secondsPerDraw)
    for index = 1, queued do
        h.draw(h.pool:GetFrame(), index, "MINIMAP")
    end
    h.map.ProcessQueue()
    equal(h.map.GetDrawQueueSize(), queued - expected, "budgeted minimap-only cycle")
end

checkDrawBudget(0.0003, 50, 27)
checkDrawBudget(0, 260, 250)
checkDrawBudget(nil, 50, 24)

do
    local h = harness()
    h.loadModule("Modules/Map/MapIconVisibility.lua")
    h.loadModule("Modules/Quest/QuestieQuest.lua")
    local db, profile = h.module("QuestieDB"), h.db.profile
    profile.enabled, profile.enableMapIcons, profile.enableMiniMapIcons = true, true, true
    h.db.char.hidden = {}
    for _, method in ipairs({"IsRepeatable", "IsActiveEventQuest", "IsDungeonQuest", "IsRaidQuest", "IsPvPQuest"}) do
        db[method] = function() return false end
    end
    h.module("QuestieIconVisibility").IsEnabled = function(_, _, isMinimap) return not isMinimap or profile.enableMiniMapIcons end
    h.module("QuestiePlayer").currentQuestlog = {[844] = {}}
    h.module("CommsVisibility").ScheduleSnapshot = noop
    local removed, calculated = 0, 0
    h.module("AvailableQuests").RemoveAvailableQuest = function() removed = removed + 1 end
    h.module("AvailableQuests").CalculateAndDrawAll = function() calculated = calculated + 1 end

    local methods = h.module("QuestieFrame").private
    local function pin(kind, minimap)
        local frame = h.pool:GetFrame()
        frame.data = {Id = 844, Type = kind, QuestData = {}}
        frame.ShouldBeHidden, frame.FakeShow, frame.FakeHide = methods.ShouldBeHidden, methods.FakeShow, methods.FakeHide
        frame.Show = function(self) h.visible[self] = true end
        frame.Hide = function(self) h.visible[self] = false end
        frame.IsShown = function(self) return h.visible[self] end
        frame.FadeIn, frame.FadeOut = noop, noop
        frame.miniMapIcon = minimap
        local name = frame:GetName()
        h.env[name] = frame
        h.map.questIdFrames[844] = h.map.questIdFrames[844] or {}
        h.map.questIdFrames[844][name] = name
        frame:Show()
        return frame
    end
    local objective, finisher = pin("monster", false), pin("complete", true)
    local quest = h.module("QuestieQuest")
    quest:HideQuest(844)
    equal(h.visible[objective], false, "hiding a logged quest immediately hides its objective")
    equal(h.visible[finisher], false, "hiding a logged quest immediately hides its turn-in")
    equal(removed, 0, "hiding a logged quest keeps its existing pins for restoration")
    local redraw = pin("complete", false)
    equal(redraw:ShouldBeHidden(), true, "newly drawn pins honor the hidden quest preference")
    redraw:FakeHide()
    profile.enableMiniMapIcons = false
    quest:UnhideQuest(844)
    equal(h.visible[objective], true, "unhide immediately restores existing pins")
    equal(h.visible[redraw], true, "unhide restores pins drawn while hidden")
    equal(h.visible[finisher], false, "unhide respects the disabled minimap surface")
    equal(calculated, 1, "unhide still refreshes available quests")
    quest:HideQuest(868)
    equal(removed, 1, "hiding an unaccepted quest removes its available starter")
end

for _, surface in ipairs({"MAP", "MINIMAP"}) do
    local h = harness()
    local frame = h.pool:GetFrame()
    h.draw(frame, 844, surface)
    h.map.ProcessQueue()
    equal(h.visible[frame], true, surface .. " original icon draws")
    frame._hidden_by_flash = true
    h.pool:UnloadFrame(frame)
    equal(frame._hidden_by_flash, nil, surface .. " unloading clears the flash visibility marker")
    equal(h.visible[frame], nil, surface .. " original icon unloads")
    h.pool:UnloadFrame(frame)
    equal(frame._needsUnload, nil, surface .. " duplicate unload cannot flag a pooled frame")
    local reused = h.pool:GetFrame()
    equal(reused, frame, surface .. " released frame is reused")
    equal(reused._hidden_by_flash, nil, surface .. " reused frame cannot inherit temporary flash visibility")
    assert(h.pool:GetFrame() ~= reused, surface .. " duplicate unload cannot return a frame twice")
    h.draw(reused, 868, surface)
    h.map.ProcessQueue()
    equal(h.visible[reused], true, surface .. " replacement icon survives queue processing")
    equal(reused.data.Id, 868, surface .. " replacement data stays intact")
end

do
    local h = harness()
    local frame = h.pool:GetFrame()
    h.draw(frame, 844, "MAP")
    h.map.ProcessQueue()
    h.pool:UnloadFrame(frame)
    frame._needsUnload, frame._loaded = true, true
    local reused = h.pool:GetFrame()
    equal(reused, frame, "reinitialization uses the released frame")
    equal(reused._needsUnload, nil, "reinitialization clears stale unload state")
    equal(reused._loaded, nil, "reinitialization clears stale loaded state")
end

-- A queued draw still owns its frame until ProcessQueue consumes that draw.
for _, surface in ipairs({"MAP", "MINIMAP"}) do
    local h = harness()
    local frame = h.pool:GetFrame()
    h.draw(frame, 844, surface)
    frame._hidden_by_flash = true
    h.pool:UnloadFrame(frame)
    equal(frame._hidden_by_flash, nil, surface .. " pending unload also clears flash visibility")
    h.pool:UnloadFrame(frame)
    equal(frame._needsUnload, true, surface .. " queued unload stays pending")
    equal(frame.data.Id, 844, surface .. " pending draw retains its data")
    assert(h.pool:GetFrame() ~= frame, surface .. " pending frame is not reused early")
    h.map.ProcessQueue()
    equal(h.visible[frame], nil, surface .. " queue removes the cancelled icon")
    equal(frame.data, nil, surface .. " cancelled draw releases its data")
    local reused = h.pool:GetFrame()
    equal(reused, frame, surface .. " cancelled frame is reusable after queue completion")
    assert(h.pool:GetFrame() ~= reused, surface .. " cancelled frame returns to pool once")
    h.draw(reused, 868, surface)
    h.map.ProcessQueue()
    equal(h.visible[reused], true, surface .. " cancelled frame can draw another icon")
end

do
    local h = harness()
    local profile, char = h.db.profile, h.db.char
    profile.enabled, profile.enableMapIcons, profile.enableMiniMapIcons = true, true, true
    local questDB = h.module("QuestieDB")
    for _, method in ipairs({"IsRepeatable", "IsActiveEventQuest", "IsDungeonQuest", "IsRaidQuest", "IsPvPQuest"}) do
        questDB[method] = function() return false end
    end
    h.module("QuestieIconVisibility").IsEnabled = function() return true end
    local player = h.module("QuestiePlayer")
    player.currentQuestlog = {[844] = true, [868] = true}
    local shouldHide = h.module("QuestieFrame").private.ShouldBeHidden
    h.module("QuestieQuest").ShouldShowQuestNotes = function() return false end

    for _, isMinimap in ipairs({false, true}) do
        local frame = {data = {Id = 868, Type = "monster"}, miniMapIcon = isMinimap}
        char.TrackerFocus = 844
        profile.hideUnfocusedQuestObjectiveIcons = false
        equal(shouldHide(frame), false, "default focus keeps other objectives visible")
        profile.hideUnfocusedQuestObjectiveIcons = true
        for _, iconType in ipairs({"monster", "object", "event", "item"}) do
            frame.data.Type = iconType
            equal(shouldHide(frame), true, "focused filter hides other " .. iconType .. " objectives")
        end
        for _, iconType in ipairs({"available", "complete"}) do
            frame.data.Type = iconType
            equal(shouldHide(frame), false, "focused filter leaves " .. iconType .. " visibility alone")
        end
        frame.data.Type = "object"
        char.TrackerFocus = "868 2"
        equal(shouldHide(frame), false, "objective focus retains its whole quest")
        char.TrackerFocus = "844 1"
        equal(shouldHide(frame), true, "objective focus hides other quests")
        char.TrackerFocus = nil
        equal(shouldHide(frame), false, "clearing focus restores visibility")
        char.TrackerFocus = "999 1"
        equal(shouldHide(frame), false, "stale focus does not hide active objectives")
        profile.hideUntrackedQuestsMapIcons, profile.showUntrackedTurnInIcons = true, true
        equal(shouldHide(frame), true, "untracked objectives remain hidden")
        frame.data.Type = "complete"
        equal(shouldHide(frame), false, "untracked turn-in stays visible")
        h.module("QuestieIconVisibility").IsEnabled = function(_, category) return category ~= "turnin" end
        equal(shouldHide(frame), true, "completed-quest switch takes precedence")
        h.module("QuestieIconVisibility").IsEnabled = function() return true end
        profile.showUntrackedTurnInIcons = false
        equal(shouldHide(frame), true, "disabling the exception hides the pin")
        profile.hideUntrackedQuestsMapIcons = false
    end
end

do
    local h = harness()
    h.db.profile.alwaysGlowMap = true
    local methods = h.module("QuestieFrame").private
    local function texture()
        return {SetVertexColor = function(self, r, g, b, a) self.r, self.g, self.b, self.a = r, g, b, a end,
            GetVertexColor = function(self) return self.r, self.g, self.b, self.a end,
            SetSize = function(self, w, height) self.width, self.height = w, height end,
            ClearAllPoints = function(self) self.fillsFrame = false end, SetPoint = noop,
            SetAllPoints = function(self) self.fillsFrame = true end,
            SetTexture = function(self, path) self.path = path end, SetTexCoord = noop,
            SetAlpha = function(self, alpha) self.alpha = alpha end,
            Hide = function(self) self.shown = false end, Show = function(self) self.shown = true end}
    end
    local function pin(id, surface, mini)
        local frame = h.pool:GetFrame()
        frame.texture, frame.overlayTexture, frame.glowTexture = texture(), texture(), texture()
        frame.SetHoverHighlight = methods.SetHoverHighlight
        frame.GetWidth = function(self) return self.width or 16 end
        frame.GetHeight = frame.GetWidth
        frame.IsShown = function(self) return h.visible[self] == true end
        frame.miniMapIcon = mini
        h.draw(frame, id, surface)
        frame.data.Type = "monster"
        frame.data.ObjectiveData = {Color = {0.5, 0.25, 0.75}}
        local name = frame:GetName()
        h.env[name] = frame
        h.map.questIdFrames[id] = h.map.questIdFrames[id] or {}
        h.map.questIdFrames[id][name] = name
        return frame
    end
    local world, mini = pin(844, "MAP", false), pin(844, "MINIMAP", true)
    local other = pin(868, "MAP", false)
    h.map.ProcessQueue()
    local tracker, log = {}, {}
    h.map:SetHoveredQuest(tracker, 844)
    equal(world.glowTexture.r, 1, "hover makes world pin glow white")
    equal(mini.glowTexture.shown, true, "same quest's minimap pin glows")
    equal(other.questHovered, nil, "other quests do not highlight")
    world.width = 20
    methods.OnSizeChanged(world)
    equal(world.texture.width, 24, "hovered artwork follows the pin size")
    h.map:SetHoveredQuest(log, 844)
    h.map:SetHoveredQuest(tracker)
    equal(world.questHovered, true, "tracker leave cannot clear the quest log hover")
    h.map:SetHoveredQuest(log)
    equal(world.texture.fillsFrame, true, "leaving restores artwork anchors")
    equal(world.glowTexture.r, 0.5, "leaving restores the configured objective glow")
    equal(mini.glowTexture.shown, false, "leaving clears hover-only minimap glow")
    h.map:SetHoveredQuest(tracker, 844)
    h.pool:UnloadFrame(world)
    equal(world.questHovered, nil, "pool release clears hover")
    equal(world.overlayTexture.fillsFrame, true, "pool release restores overlay anchors")
    equal(h.pool:GetFrame(), world, "recycled frame is available")
    h.draw(world, 868, "MAP")
    h.map.ProcessQueue()
    h.map:SetHoveredQuest(tracker)
    equal(world.questHovered, nil, "old quest hover does not leak onto recycled pin")

    h.env.Questie.icons = {loot = "loot.blp", object = "object.blp"}
    mini.CreateTexture = texture
    mini.SetQuestIcon = methods.SetQuestIcon
    mini.texture.OLDSetVertexColor = mini.texture.SetVertexColor
    mini.texture.SetVertexColor = methods.SetVertexColor
    mini.texture.a = 0.4
    mini.data = {StarterType = "itemFromMonster"}
    methods.UpdateTexture(mini, "available_gray.blp")
    equal(mini.texture.path, "loot.blp", "item starter uses the bag")
    equal(mini.questBadge.path, "available_gray.blp", "item starter has gray quest badge")
    mini:SetQuestIcon("available.blp")
    equal(mini.questBadge.path, "available.blp", "live updates swap the badge")
    equal(mini.texture.path, "loot.blp", "live updates keep the bag")
    equal(mini.questBadge.alpha, 0.4, "badge preserves minimap alpha")
    mini.texture:SetVertexColor(1, 1, 1, 0.2)
    equal(mini.questBadge.alpha, 0.2, "badge fades with the pin")

    mini.data = {StarterType = "Object"}
    methods.UpdateTexture(mini, "available.blp")
    equal(mini.texture.path, "object.blp", "object starter uses the cogwheel")
    equal(mini.questBadge.path, "available.blp", "object starter has an availability badge")

    h.module("QuestieLib").AddonPath = ""
    mini.data = {StarterType = "Object", isDungeonQuest = true}
    methods.UpdateTexture(mini, "available.blp")
    equal(mini.overlayTexture.path, "Icons\\dungeon_overlay.blp", "dungeon starter keeps its overlay")
    mini.data = {FinisherType = "Object"}
    methods.UpdateTexture(mini, "complete.blp")
    equal(mini.texture.path, "complete.blp", "object finisher uses the full quest icon")
    equal(mini.questBadge.shown, false, "object finisher has no badge")
    mini.data = {StarterType = "Object"}
    methods.UpdateTexture(mini, "available.blp")
    h.pool:UnloadFrame(mini)
    equal(mini.questBadge.shown, false, "pool release hides the badge")
    equal(mini.texture.questBadge, nil, "pool release clears the texture's badge reference")
    mini.data = {}
    methods.UpdateTexture(mini, "complete.blp")
    equal(mini.texture.path, "complete.blp", "regular turn-in uses the full quest icon")
    equal(mini.questBadge.shown, false, "regular turn-in has no badge")
end

do
    local h = harness()
    local updates = 0
    h.module("QuestiePartyObjectives").ScheduleUpdate = function() updates = updates + 1 end
    local function register(data)
        local frame = h.pool:GetFrame()
        frame.data, frame._loaded = data, true
        local name = frame:GetName()
        h.env[name] = frame
        h.map.questIdFrames[55] = h.map.questIdFrames[55] or {}
        h.map.questIdFrames[55][name] = name
        return frame
    end
    local party = register({Id = 55, ObjectiveData = {IsPartyObjective = true}})
    local own = register({Id = 55})
    coroutine.wrap(function() h.map:UnloadQuestFrames(55, nil, nil, nil, true) end)()
    equal(own.data, nil, "completion releases local pin")
    assert(party.data, "completion keeps party pin")
    coroutine.wrap(function() h.map:UnloadQuestFrames(99, nil, nil, nil, true) end)()
    equal(updates, 2, "completion checks party needs even with no frames")

    for _, filtered in ipairs({true, false}) do
        local data = {Id = 55, Icon = "sword"}
        local a, b = register(data), register(data)
        local replacement
        coroutine.wrap(function()
            h.map:UnloadQuestFrames(55, filtered and "sword" or nil, nil, function()
                if not replacement and (a.data == nil or b.data == nil) then
                    local other = a.data and a or b
                    h.pool:UnloadFrame(other)
                    replacement = register(data)
                    equal(replacement, other, "same button and data reused during cleanup")
                end
            end)
        end)()
        equal(replacement.data, data, "recycled pin survives delayed cleanup")
        assert(h.map.questIdFrames[55][replacement:GetName()], "new registration survives")
        h.pool:UnloadFrame(replacement)
    end
    equal(party.data, nil, "full cleanup still releases party pins")
end

for _, method in ipairs({"ShowQuestIcons", "HideQuestIcons"}) do
    local h = harness()
    h.loadModule("Modules/Map/MapIconVisibility.lua")
    local frames, visited = h.map.questIdFrames, {}
    local function register(id, name)
        frames[id] = {[name] = name}
        h.env[name] = {data = {QuestData = {}}, ShouldBeHidden = function() return false end,
            FadeIn = function()
                assert(not visited[id], "quest visited twice")
                visited[id] = name
            end}
    end
    for id = 10001, 10075 do register(id, "pin" .. id) end
    local thread = coroutine.create(h.module("MapIconVisibility")[method])
    assert(coroutine.resume(thread))
    equal(coroutine.status(thread), "suspended", method .. " yields between batches")

    -- Remove the iteration key and force a rehash without assuming pairs order.
    local removed, replaced
    for id = 10001, 10075 do
        if visited[id] then
            frames[id] = nil
        elseif not removed then
            removed = id
            frames[id] = nil
        elseif not replaced then
            replaced = id
            register(id, "replacement")
        end
    end
    assert(removed and replaced)
    for id = 20001, 20100 do register(id, "pin" .. id) end
    while coroutine.status(thread) == "suspended" do assert(coroutine.resume(thread)) end
    equal(visited[removed], nil, method .. " skips removed quests")
    equal(visited[replaced], "replacement", method .. " uses the current frame list")
    for id = 10001, 10075 do
        assert(id == removed or visited[id], method .. " skipped an unchanged quest")
    end
    for id = 20001, 20100 do assert(not visited[id], "new quests wait for the next pass") end
end

print("Frame pool regressions passed (reuse, deferred draws, focused visibility and quest hover)")
