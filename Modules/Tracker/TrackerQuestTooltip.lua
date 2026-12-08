---@class TrackerQuestTooltip
local TrackerQuestTooltip = QuestieLoader:CreateModule("TrackerQuestTooltip")
local TrackerData = QuestieLoader:ImportModule("TrackerData")
local TrackerLinePool = QuestieLoader:ImportModule("TrackerLinePool")
local QuestLogCache = QuestieLoader:ImportModule("QuestLogCache")
local QuestieComms = QuestieLoader:ImportModule("QuestieComms")
local QuestieLib = QuestieLoader:ImportModule("QuestieLib")
local QuestiePlayer = QuestieLoader:ImportModule("QuestiePlayer")
local TrackerUtils = QuestieLoader:ImportModule("TrackerUtils")
local l10n = QuestieLoader:ImportModule("l10n")
local C_Timer = QuestieCompat.C_Timer

local tooltip, hoveredLine, refreshTicker
local layoutInitialized = false

function TrackerQuestTooltip.Hide(line)
    if line and hoveredLine ~= line then return end
    hoveredLine = nil
    if refreshTicker then
        refreshTicker:Cancel()
        refreshTicker = nil
    end
    if tooltip then tooltip:Hide() end
end

local function _GetQuest(line)
    if not line or not line:IsVisible() or not MouseIsOver(line)
        or (line.mode ~= "quest" and line.mode ~= "objective") then return end
    for _, key in ipairs({"statusIcon", "playButton", "expandQuest", "button", "altButton"}) do
        local button = line[key]
        if button and button:GetParent() == line and button:IsVisible() and MouseIsOver(button) then return end
    end
    local quest = line.Quest
    -- Achievement objectives share the row mode and can collide with quest IDs.
    if quest and TrackerData.GetQuest(quest.Id) == quest and TrackerData.ContainsQuest(quest.Id) then
        return quest
    end
end

local function _CanShow()
    return Questie.db.profile.enableTooltips and Questie.db.profile.trackerEnabled
        and (QuestieCompat.IsInGroup() or QuestieCompat.IsInRaid())
end

local function _GetTitleLine(line)
    if line.mode == "quest" then return line end
    for index = 1, TrackerLinePool.GetHighestIndex() do
        local candidate = TrackerLinePool.GetLine(index)
        if candidate and candidate.mode == "quest" and candidate.Quest == line.Quest and candidate:IsVisible() then
            return candidate
        end
    end
    return line
end

local function _SortedIndices(objectives)
    local indices = {}
    for index in pairs(objectives) do
        if type(index) == "number" then indices[#indices + 1] = index end
    end
    table.sort(indices)
    return indices
end

local function _FormatObjective(text, collected, needed, finished)
    local counted = type(collected) == "number" and type(needed) == "number" and needed > 0
    local color = QuestieLib:GetRGBForObjective(counted and {Collected = collected, Needed = needed} or {})
    if counted then
        text = tostring(collected) .. "/" .. tostring(needed) .. " " .. text
    end
    if finished then text = text .. " |cFF28FF28(" .. l10n("Complete") .. ")|r" end
    return color .. text .. "|r"
end

local function _AddMember(rowsByIndex, name, status, objectives, localObjectives)
    local player = QuestiePlayer:GetPartyMemberByName(name)
    local playerName = player and ("|c" .. player.colorHex .. name .. "|r") or name
    local suffix = " (" .. playerName .. ")"
    if status == -1 or status == "F" then
        tooltip:AddLine("  |cFFFF4444" .. l10n("Failed") .. "|r" .. suffix, 1, 1, 1, false)
        return
    elseif status == 1 or status == "C" then
        tooltip:AddLine("  |cFF28FF28" .. l10n("Quest Complete!") .. "|r" .. suffix, 1, 1, 1, false)
        return
    end

    local hasObjectives = false
    for index, objective in pairs(objectives) do
        if type(index) == "number" then
            local label = localObjectives[index]
            local text = _FormatObjective(label and label.text or l10n("Unknown"),
                objective.numFulfilled or objective.fulfilled, objective.numRequired or objective.required, objective.finished)
            local rows = rowsByIndex[index]
            if not rows then
                rows = {}
                rowsByIndex[index] = rows
            end
            rows[#rows + 1] = "  " .. text .. suffix
            hasObjectives = true
        end
    end
    if not hasObjectives then tooltip:AddLine("  " .. l10n("Player is on quest") .. suffix, 1, 1, 1, false) end
end

local function _AddShareHint(quest)
    local bind = Questie.db.profile.trackerbindShareQuest
    if not bind or bind == "disabled"
        or (not quest.NativeOnly and bind == Questie.db.profile.trackerbindSetTomTom and TrackerUtils.IsTomTomAvailable()) then return end
    local modifier, button = bind:match("^(%a-)(left)$")
    if not button then modifier, button = bind:match("^(%a-)(right)$") end
    local modifiers = {shift = "Shift", ctrl = "Control", alt = "Alt"}
    if not button or (modifier ~= "" and not modifiers[modifier]) then return end
    if not TrackerUtils.CanShareQuest(quest.Id) then
        tooltip:AddLine(l10n("(") .. l10n("Quest can't be shared") .. l10n(")"), 0.6, 0.6, 0.6)
        return
    end
    local text = l10n(button == "left" and "Left Click" or "Right Click")
    if modifiers[modifier] then text = l10n(modifiers[modifier]) .. " + " .. text end
    tooltip:AddLine("(" .. text .. l10n(": ") .. l10n("Share Quest") .. ")", 0.6, 0.6, 0.6)
end

local function _Refresh()
    local line = hoveredLine
    local quest = _CanShow() and _GetQuest(line)
    if not quest then
        TrackerQuestTooltip.Hide()
        return
    end
    local cached = QuestLogCache.questLog_DO_NOT_MODIFY[quest.Id]
    if not cached then
        -- Keep the hover timer so a temporarily unavailable snapshot can recover.
        tooltip:Hide()
        return
    end
    local titleLine = _GetTitleLine(line)
    tooltip:SetOwner(titleLine, "ANCHOR_NONE")
    tooltip:ClearAllPoints()
    tooltip:SetPoint("BOTTOMLEFT", titleLine, "TOPLEFT")
    tooltip:ClearLines()
    tooltip:AddLine(TrackerData.GetColoredQuestName(quest, Questie.db.profile.enableTooltipsQuestLevel, false, nil,
        Questie.db.profile.showTooltipQuestID == true), 1, 1, 1, true)
    local rowsByIndex = {}
    local objectives = cached.objectives or {}
    local status = quest:IsComplete()
    -- Match the tracker title's completion fallback for quests without native objectives.
    if status == 0 and quest.isComplete == true then status = 1 end
    _AddMember(rowsByIndex, UnitName("player"), status, objectives, objectives)

    -- Read the existing cache only: hovering never requests or broadcasts progress.
    local remote = QuestieComms:GetQuest(quest.Id) or {}
    local names = {}
    for name in pairs(remote) do
        local unit = QuestieCompat.GetGroupUnitByName(name)
        if unit and unit ~= "player" and UnitIsConnected(unit) then names[#names + 1] = name end
    end
    table.sort(names)
    for _, name in ipairs(names) do
        local progress = remote[name]
        local indices = _SortedIndices(progress)
        local status
        for _, index in ipairs(indices) do
            status = progress[index].status or status
            if status == "F" then break end
        end
        _AddMember(rowsByIndex, name, status, progress, objectives)
    end
    for _, index in ipairs(_SortedIndices(rowsByIndex)) do
        for _, text in ipairs(rowsByIndex[index]) do
            tooltip:AddLine(text, 1, 1, 1, false)
        end
    end
    _AddShareHint(quest)
    tooltip:Show()
    if not layoutInitialized then
        -- Settle wrapped-line height on the first display before the next hover refresh.
        tooltip:Show()
        layoutInitialized = true
    end
end

function TrackerQuestTooltip.Show(line)
    TrackerQuestTooltip.Hide()
    if not _CanShow() or not _GetQuest(line) then return end
    if not tooltip then
        tooltip = CreateFrame("GameTooltip", "QuestieTrackerQuestTooltip", UIParent, "GameTooltipTemplate")
    end
    hoveredLine = line
    _Refresh()
    if hoveredLine then refreshTicker = C_Timer.NewTicker(0.5, _Refresh) end
end
