---@class MapIconVisibility
local MapIconVisibility = QuestieLoader:CreateModule("MapIconVisibility")

---@type QuestieMap
local QuestieMap = QuestieLoader:ImportModule("QuestieMap")
---@type QuestiePlayer
local QuestiePlayer = QuestieLoader:ImportModule("QuestiePlayer")
---@type QuestiePartyObjectives
local QuestiePartyObjectives = QuestieLoader:ImportModule("QuestiePartyObjectives")
---@type ThreadLib
local ThreadLib = QuestieLoader:ImportModule("ThreadLib")

local coYield = coroutine.yield
local coRunning = coroutine.running
local TICKS_PER_YIELD = 60

---Toggles icons on one map. When globally hidden, restore only the requested map.
function MapIconVisibility.ToggleMapIcons(minimap)
    local profile = Questie.db.profile
    local key = minimap and "enableMiniMapIcons" or "enableMapIcons"
    if not profile.enabled then
        local otherKey = minimap and "enableMapIcons" or "enableMiniMapIcons"
        profile[otherKey] = false
        profile[key] = true
        profile.enabled = true
    else
        profile[key] = not profile[key]
    end

    MapIconVisibility.RefreshQuestIconVisibility()
    MapIconVisibility.RefreshManualIconVisibility()
end

local function _GetValidQuestFrame(questId, frameList, frameName)
    local icon = _G[frameName]
    if icon and icon.data then
        return icon
    end

    if frameList then
        frameList[frameName] = nil
    end

    if QuestieMap.questIdFrames[questId] and not next(QuestieMap.questIdFrames[questId]) then
        QuestieMap.questIdFrames[questId] = nil
    end

    return nil
end

local function _ShowQuestIcons(frames, restored)
    local trackerHiddenQuests = Questie.db.char.TrackerHiddenQuests
    local yieldCount = 0
    for questId, frameList in pairs(frames or QuestieMap.questIdFrames) do
        if (not trackerHiddenQuests) or (not trackerHiddenQuests[questId]) then -- Skip quests which are completely hidden from the Tracker menu
            for _, frameName in pairs(frameList) do -- this may seem a bit expensive, but its actually really fast due to the order things are checked
                ---@type IconFrame
                local icon = _GetValidQuestFrame(questId, frameList, frameName)
                if icon then
                    local objectiveString = tostring(questId) .. " " .. tostring(icon.data.ObjectiveIndex)
                    if (not Questie.db.char.TrackerHiddenObjectives) or (not Questie.db.char.TrackerHiddenObjectives[objectiveString]) then
                        if icon.hidden and (not icon:ShouldBeHidden()) then
                            icon:FakeShow()
                            if restored then restored[#restored + 1] = icon end
                        end
                        if (icon.data.QuestData.FadeIcons or (icon.data.ObjectiveData and icon.data.ObjectiveData.FadeIcons)) and icon.data.Type ~= "complete" then
                            icon:FadeOut()
                        else
                            icon:FadeIn()
                        end
                    end
                end
            end
        end

        yieldCount = yieldCount + 1
        if yieldCount >= TICKS_PER_YIELD and coRunning() then
            yieldCount = 0
            coYield()
        end
    end
end

-- Manual markers follow map visibility and exploration without quest-specific filters.
local function _ShouldShowManualIcon(icon, category)
    local profile = Questie.db.profile
    if not profile.enabled then return false end
    if icon.miniMapIcon then
        if not profile.enableMiniMapIcons then return false end
    elseif not profile.enableMapIcons then
        return false
    end
    return not QuestieMap.utils.IsManualIconUnexplored(category, icon.UiMapID, icon.x, icon.y)
end

function MapIconVisibility.ShowManualIcons()
    for category, townsfolk in pairs(QuestieMap.manualFrames) do
        for _, frameList in pairs(townsfolk) do
            for _, frameName in pairs(frameList) do
                local icon = _G[frameName];
                if icon ~= nil and icon.hidden and _ShouldShowManualIcon(icon, category) then
                    icon:FakeShow()
                end
            end
        end
    end
end

local function _HideQuestIcons(frames)
    local yieldCount = 0
    for questId, frameList in pairs(frames or QuestieMap.questIdFrames) do
        for _, frameName in pairs(frameList) do -- this may seem a bit expensive, but its actually really fast due to the order things are checked
            local icon = _GetValidQuestFrame(questId, frameList, frameName)
            if icon and (not icon.hidden) and icon:ShouldBeHidden() then -- check for function to make sure its a frame
                -- Hides Objective Icons
                icon:FakeHide()
            end
            if icon then
                if (icon.data.QuestData.FadeIcons or (icon.data.ObjectiveData and icon.data.ObjectiveData.FadeIcons)) and icon.data.Type ~= "complete" then
                    icon:FadeOut()
                else
                    icon:FadeIn()
                end
            end
        end

        yieldCount = yieldCount + 1
        if yieldCount >= TICKS_PER_YIELD and coRunning() then
            yieldCount = 0
            coYield()
        end
    end
end

--- Shows all quest icons asynchronously.
function MapIconVisibility.ShowQuestIcons()
    assert(coRunning(), "ShowQuestIcons must be called from a coroutine")
    _ShowQuestIcons()
end

--- Hides all quest icons asynchronously.
function MapIconVisibility.HideQuestIcons()
    assert(coRunning(), "HideQuestIcons must be called from a coroutine")
    _HideQuestIcons()
end

function MapIconVisibility.RefreshQuestPins(questId)
    local frames = {[questId] = QuestieMap.questIdFrames[questId]}
    if Questie.db.char.hidden[questId] then
        _HideQuestIcons(frames)
    else
        _ShowQuestIcons(frames)
    end
end

function MapIconVisibility.HideManualIcons()
    for category, townsfolk in pairs(QuestieMap.manualFrames) do
        for _, frameList in pairs(townsfolk) do
            for _, frameName in pairs(frameList) do
                local icon = _G[frameName];
                if icon ~= nil and (not icon.hidden) and not _ShouldShowManualIcon(icon, category) then
                    icon:FakeHide()
                end
            end
        end
    end
end

local function _GetFocusQuestId(focus)
    if type(focus) == "number" then return focus end
    if type(focus) == "string" then return tonumber(focus:match("^(%d+)%s+%d+$")) end
end

---Refreshes visibility for existing quest icons without rebuilding quest notes.
---@param previousFocus number|string|nil @The tracker focus before a focus change, if supplied
function MapIconVisibility.RefreshQuestIconVisibility(previousFocus)
    ThreadLib.Thread(function()
        local frames
        if Questie.db.profile.hideUnfocusedQuestObjectiveIcons and previousFocus then
            local previousId = _GetFocusQuestId(previousFocus)
            local focusedId = _GetFocusQuestId(Questie.db.char.TrackerFocus)
            local questLog = QuestiePlayer.currentQuestlog
            if previousId and focusedId and questLog[previousId] and questLog[focusedId] then
                -- Other quests stay filtered. Swap the two affected groups before either pass can yield.
                frames = {
                    [previousId] = QuestieMap.questIdFrames[previousId],
                    [focusedId] = QuestieMap.questIdFrames[focusedId],
                }
            end
        end
        local restored = frames and {}
        _HideQuestIcons(frames)
        _ShowQuestIcons(frames, restored)
        if restored and #restored > 0 then
            QuestieCompat.HBDPins:RefreshRestoredPins(restored)
        end
        if QuestiePartyObjectives.ScheduleUpdate then QuestiePartyObjectives:ScheduleUpdate() end
    end, 0, "Error in MapIconVisibility.RefreshQuestIconVisibility")
end

local manualVisibilityRefresh
local MANUAL_VISIBILITY_SLICE_MS = 4

function MapIconVisibility.RefreshManualIconVisibility()
    if manualVisibilityRefresh then
        manualVisibilityRefresh:Cancel()
        manualVisibilityRefresh = nil
    end

    if not Questie.db.profile.hideUnexploredMapIcons then
        MapIconVisibility.HideManualIcons()
        MapIconVisibility.ShowManualIcons()
        return
    end

    -- An uncached legacy overlay lookup can redraw the open world map. Spread
    -- the scan across frames and recheck each list in case its pins were removed.
    local lists = {}
    for category, groups in pairs(QuestieMap.manualFrames) do
        for id, frames in pairs(groups) do
            lists[#lists + 1] = {category = category, id = id, frames = frames}
        end
    end
    if #lists == 0 then return end

    manualVisibilityRefresh = ThreadLib.ThreadCallbackInstant(function()
        local sliceStart = debugprofilestop()
        for _, list in ipairs(lists) do
            for _, frameName in ipairs(list.frames) do
                local groups = QuestieMap.manualFrames[list.category]
                if not groups or groups[list.id] ~= list.frames then break end

                local icon = _G[frameName]
                if icon then
                    if _ShouldShowManualIcon(icon, list.category) then
                        if icon.hidden then icon:FakeShow() end
                    elseif not icon.hidden then
                        icon:FakeHide()
                    end
                end

                if debugprofilestop() - sliceStart >= MANUAL_VISIBILITY_SLICE_MS then
                    coYield()
                    sliceStart = debugprofilestop()
                end
            end
        end
    end, function()
        manualVisibilityRefresh = nil
    end, "MapIconVisibility.RefreshManualIconVisibility")
end
