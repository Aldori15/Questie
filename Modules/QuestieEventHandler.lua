---@class QuestieEventHandler
local QuestieEventHandler = QuestieLoader:CreateModule("QuestieEventHandler")
local _EventHandler = QuestieEventHandler.private

-------------------------
--Import modules.
-------------------------
---@type QuestieQuest
local QuestieQuest = QuestieLoader:ImportModule("QuestieQuest")
---@type MapIconVisibility
local MapIconVisibility = QuestieLoader:ImportModule("MapIconVisibility")
---@type QuestieJourney
local QuestieJourney = QuestieLoader:ImportModule("QuestieJourney")
---@type QuestieComms
local QuestieComms = QuestieLoader:ImportModule("QuestieComms")
---@type QuestieProfessions
local QuestieProfessions = QuestieLoader:ImportModule("QuestieProfessions")
---@type QuestieMenu
local QuestieMenu = QuestieLoader:ImportModule("QuestieMenu")
---@type QuestieTracker
local QuestieTracker = QuestieLoader:ImportModule("QuestieTracker")
---@type TrackerBaseFrame
local TrackerBaseFrame = QuestieLoader:ImportModule("TrackerBaseFrame")
---@type TrackerQuestFrame
local TrackerQuestFrame = QuestieLoader:ImportModule("TrackerQuestFrame")
---@type TrackerUtils
local TrackerUtils = QuestieLoader:ImportModule("TrackerUtils")
---@type AutoRoute
local AutoRoute = QuestieLoader:ImportModule("AutoRoute")
---@type QuestieReputation
local QuestieReputation = QuestieLoader:ImportModule("QuestieReputation")
---@type QuestieNameplate
local QuestieNameplate = QuestieLoader:ImportModule("QuestieNameplate")
---@type QuestieMap
local QuestieMap = QuestieLoader:ImportModule("QuestieMap")
---@type QuestiePlayer
local QuestiePlayer = QuestieLoader:ImportModule("QuestiePlayer")
---@type QuestieAuto
local QuestieAuto = QuestieLoader:ImportModule("QuestieAuto")
---@type QuestieAnnounce
local QuestieAnnounce = QuestieLoader:ImportModule("QuestieAnnounce")
---@type QuestieCombatQueue
local QuestieCombatQueue = QuestieLoader:ImportModule("QuestieCombatQueue")
---@type QuestieInit
local QuestieInit = QuestieLoader:ImportModule("QuestieInit")
---@type MinimapIcon
local MinimapIcon = QuestieLoader:ImportModule("MinimapIcon")
---@type QuestgiverFrame
local QuestgiverFrame = QuestieLoader:ImportModule("QuestgiverFrame")
---@type AvailableQuests
local AvailableQuests = QuestieLoader:ImportModule("AvailableQuests")
---@type QuestiePartyObjectives
local QuestiePartyObjectives = QuestieLoader:ImportModule("QuestiePartyObjectives")
---@type CommsVisibility
local CommsVisibility = QuestieLoader:ImportModule("CommsVisibility")
---@type DailyQuestComms
local DailyQuestComms = QuestieLoader:ImportModule("DailyQuestComms")

--- COMPATIBILITY ---
local C_Timer = QuestieCompat.C_Timer
local GetGroupUnitByName = QuestieCompat.GetGroupUnitByName
local GetNumGroupMembers = QuestieCompat.GetNumGroupMembers
local IsInGroup = QuestieCompat.IsInGroup
local UnitInParty = QuestieCompat.UnitInParty
local strfind = string.find

local questAcceptedMessage = string.gsub(ERR_QUEST_ACCEPTED_S, "(%%s)", "(.+)")
local questCompletedMessage = string.gsub(ERR_QUEST_COMPLETE_S, "(%%s)", "(.+)")
local criteriaUpdateQueued
local lastLevelRefreshAt = 0
local lastLevelRefreshed = nil
local lastPlayerEnteringWorldContext
local trackerGeometryUpdateQueued = false

local function RefreshTrackerGeometry()
    if trackerGeometryUpdateQueued then return end
    trackerGeometryUpdateQueued = true
    -- Wait for the client to apply its new dimensions, then honor combat lockdown.
    C_Timer.After(0, function()
        QuestieCombatQueue:Queue(function()
            trackerGeometryUpdateQueued = false
            QuestieTracker:Update(true)
        end)
    end)
end

local vendorRefreshPending, refreshAllVendorLists, stableDietChanged
local function _QueueVendorRefresh(petOnly, stableChanged)
    if not Questie.started then return end
    refreshAllVendorLists = refreshAllVendorLists or not petOnly
    stableDietChanged = stableDietChanged or stableChanged
    if vendorRefreshPending then return end

    vendorRefreshPending = true
    QuestieCombatQueue:Queue(function()
        local onlyPet, stable = not refreshAllVendorLists, stableDietChanged
        vendorRefreshPending, refreshAllVendorLists, stableDietChanged = nil, nil, nil
        local ok, err = pcall(QuestieMenu.RefreshPlayerVendors, onlyPet, stable)
        if not ok then Questie.Error("Error refreshing vendor lists:", err) end
    end)
end

local function _RefreshAvailableAfterLevelChange(level)
    if (not level) or level <= 0 then return end

    local now = GetTime()
    if lastLevelRefreshed == level and (now - lastLevelRefreshAt) < 0.25 then return end

    lastLevelRefreshed = level
    lastLevelRefreshAt = now
    QuestiePlayer:SetPlayerLevel(level)
    _QueueVendorRefresh(false)

    AvailableQuests.RefreshVisibleAvailableIcons()
    AvailableQuests.ResetLevelRequirementCache()

    AvailableQuests.CalculateAndDrawAll()
    C_Timer.After(0.30, function()
        local stableLevel = UnitLevel("player")
        if stableLevel and stableLevel > 0 then
            QuestiePlayer:SetPlayerLevel(stableLevel)
        end
        AvailableQuests.ResetLevelRequirementCache()
        AvailableQuests.CalculateAndDrawAll()
    end)
end

local function _GetPlayerEnteringWorldContext()
    local isInInstance, instanceType = IsInInstance()
    if not isInInstance then
        return "world", false
    end

    local _, _, difficultyId, _, _, _, _, instanceMapId = GetInstanceInfo()
    return string.format("%s:%s:%s", tostring(instanceType or "instance"), tostring(instanceMapId or 0), tostring(difficultyId or 0)),
        (instanceType == "raid" or instanceType == "pvp" or instanceType == "arena")
end

local function _ShouldSmoothResetOnPlayerEnteringWorld()
    local currentContext, skipReset = _GetPlayerEnteringWorldContext()
    local shouldReset = false

    if not lastPlayerEnteringWorldContext then
        shouldReset = not skipReset
    elseif currentContext ~= lastPlayerEnteringWorldContext and not skipReset then
        shouldReset = true
    end

    lastPlayerEnteringWorldContext = currentContext
    return shouldReset
end

--* Calculated in _EventHandler:PlayerLogin()
---en/br/es/fr/gb/it/mx: "You are now %s with %s." (e.g. "You are now Honored with Stormwind."), all other languages are very alike
local FACTION_STANDING_CHANGED_PATTERN

local function _HasTrackedAchievements()
    return GetNumTrackedAchievements() > 0
end

function QuestieEventHandler:RegisterEarlyEvents()
    Questie:RegisterEvent("PLAYER_LOGIN", _EventHandler.PlayerLogin)
end

function QuestieEventHandler:RegisterLateEvents()
    Questie:RegisterEvent("DISPLAY_SIZE_CHANGED", RefreshTrackerGeometry)
    -- Original 3.3.5 has CVAR_UPDATE, but no UI_SCALE_CHANGED event.
    Questie:RegisterEvent("CVAR_UPDATE", function(_, name)
        name = string.lower(name or "")
        if name == "uiscale" or name == "useuiscale" then
            RefreshTrackerGeometry()
        end
    end)
    Questie:RegisterEvent("PLAYER_LEVEL_UP", _EventHandler.PlayerLevelUp)
    Questie:RegisterEvent("UNIT_LEVEL", _EventHandler.UnitLevel)
    Questie:RegisterEvent("PLAYER_REGEN_DISABLED", _EventHandler.PlayerRegenDisabled)
    Questie:RegisterEvent("PLAYER_REGEN_ENABLED", _EventHandler.PlayerRegenEnabled)

    local _, class = UnitClass("player")
    if class == "HUNTER" then
        local function onPlayerPetChanged(_, unit)
            if unit == "player" then _QueueVendorRefresh(true) end
        end
        Questie:RegisterEvent("UNIT_PET", onPlayerPetChanged)
        Questie:RegisterEvent("UNIT_EXITED_VEHICLE", onPlayerPetChanged)
        Questie:RegisterEvent("PET_UI_UPDATE", function() _QueueVendorRefresh(true) end)
        Questie:RegisterEvent("PET_STABLE_UPDATE", function() _QueueVendorRefresh(true, true) end)
    end

    -- Miscellaneous Events
    Questie:RegisterEvent("MAP_EXPLORATION_UPDATED", _EventHandler.MapExplorationUpdated)
    Questie:RegisterEvent("MODIFIER_STATE_CHANGED", function(...)
        _EventHandler.ModifierStateChanged(...)
    end)
    Questie:RegisterEvent("PLAYER_ALIVE", function(...)
        QuestieTracker.HandleZoneChanged()
        QuestieTracker:UpdateDurabilityFrame()
        QuestieTracker:UpdateVoiceOverFrame()
    end)

    -- Events to update a players professions and reputations
    Questie:RegisterBucketEvent({"CHAT_MSG_SKILL", "SKILL_LINES_CHANGED"}, 2, _EventHandler.ChatMsgSkill)
    Questie:RegisterBucketEvent("CHAT_MSG_COMBAT_FACTION_CHANGE", 2, _EventHandler.ChatMsgCompatFactionChange)
    Questie:RegisterEvent("CHAT_MSG_SYSTEM", _EventHandler.ChatMsgSystem)

    -- UI Quest Events
    Questie:RegisterEvent("UI_INFO_MESSAGE", _EventHandler.UiInfoMessage)
    Questie:RegisterEvent("QUEST_FINISHED", QuestieAuto.QUEST_FINISHED)
    Questie:RegisterEvent("QUEST_DETAIL", function(...) -- When the quest is presented!
        AvailableQuests.ValidateAvailableQuestsFromQuestDetail()
        QuestieAuto.QUEST_DETAIL(...)
    end)
    Questie:RegisterEvent("QUEST_PROGRESS", QuestieAuto.QUEST_PROGRESS)
    Questie:RegisterEvent("GOSSIP_SHOW", function(...)
        AvailableQuests.ValidateAvailableQuestsFromGossipShow()
        QuestieAuto.GOSSIP_SHOW(...)
        QuestgiverFrame.GossipMark(...)
    end)
    Questie:RegisterEvent("QUEST_GREETING", function(...)
        AvailableQuests.ValidateAvailableQuestsFromQuestGreeting(...)
        QuestieAuto.QUEST_GREETING(...)
        QuestgiverFrame.GreetingMark(...)
    end)
    Questie:RegisterEvent("QUEST_ACCEPT_CONFIRM", QuestieAuto.QUEST_ACCEPT_CONFIRM) -- If an escort quest is taken by people close by
    Questie:RegisterEvent("GOSSIP_CLOSED", QuestieAuto.GOSSIP_CLOSED)               -- Called twice when the stopping to talk to an NPC
    Questie:RegisterEvent("QUEST_COMPLETE", function(...)                           -- When complete window shows
        QuestieAuto.QUEST_COMPLETE(...)
    end)

    -- UI Achievement Events
    -- Earned Achievement update
    Questie:RegisterEvent("ACHIEVEMENT_EARNED", function(index, achieveId, alreadyEarned)
        Questie.Debug(Questie.DEBUG_DEVELOP, "[EVENT] ACHIEVEMENT_EARNED")
        QuestieTracker:UntrackAchieveId(achieveId)
        QuestieTracker:UpdateAchieveTrackerCache(achieveId)

        if (not AchievementFrame) then
            AchievementFrame_LoadUI()
        end

        AchievementFrameAchievements_ForceUpdate()

        -- AzerothCore can gate quest availability directly on earned
        -- achievements, so refresh quest markers immediately.
        AvailableQuests.CalculateAndDrawAll()
    end)

    -- Track/Untrack Achievement updates
    Questie:RegisterEvent("TRACKED_ACHIEVEMENT_LIST_CHANGED", function(index, achieveId, added)
        Questie.Debug(Questie.DEBUG_DEVELOP, "[EVENT] TRACKED_ACHIEVEMENT_LIST_CHANGED")
        QuestieTracker:UpdateAchieveTrackerCache(achieveId)
    end)

    -- Timed based Achievement updates
    -- TODO: Fired when a timed event for an achievement begins or ends. The achievement does not have to be actively tracked for this to trigger.
    Questie:RegisterEvent("TRACKED_ACHIEVEMENT_UPDATE", function(self, achieveId)
        Questie.Debug(Questie.DEBUG_DEVELOP, "[EVENT] TRACKED_ACHIEVEMENT_UPDATE")
        QuestieTracker:UpdateAchieveTrackerCache(achieveId)
    end)

    Questie:RegisterEvent("CRITERIA_UPDATE", function()
        Questie.Debug(Questie.DEBUG_DEVELOP, "[EVENT] CRITERIA_UPDATE")
        if (not Questie.db.profile.trackerEnabled) or (not _HasTrackedAchievements()) then
            return
        end

        -- This event can fire rapidly while criteria are being evaluated. Queue one delayed update so
        -- tracker objectives refresh once criteria state has settled.
        if criteriaUpdateQueued then
            return
        end

        criteriaUpdateQueued = true
        C_Timer.After(0.1, function()
            criteriaUpdateQueued = nil
            QuestieTracker:UpdateAchieveTrackerCache()
        end)
    end)
    -- Money based Achievement updates
    Questie:RegisterEvent("CHAT_MSG_MONEY", function()
        Questie.Debug(Questie.DEBUG_DEVELOP, "[EVENT] CHAT_MSG_MONEY")
        QuestieCombatQueue:Queue(function()
            QuestieTracker:Update()
        end)
    end)

    -- Emote based Achievement updates
    Questie:RegisterEvent("CHAT_MSG_TEXT_EMOTE", function()
        Questie.Debug(Questie.DEBUG_DEVELOP, "[EVENT] CHAT_MSG_TEXT_EMOTE")
        QuestieCombatQueue:Queue(function()
            QuestieTracker:Update()
        end)
    end)

    -- Player equipment changed based Achievement updates
    Questie:RegisterEvent("PLAYER_EQUIPMENT_CHANGED", function()
        Questie.Debug(Questie.DEBUG_DEVELOP, "[EVENT] PLAYER_EQUIPMENT_CHANGED")
        QuestieCombatQueue:Queue(function()
            QuestieTracker:Update()
        end)
    end)

    -- Questie Comms Events

    -- Party join event for QuestieComms, Use bucket to hinder this from spamming (Ex someone using a raid invite addon etc)
    Questie:RegisterBucketEvent("GROUP_ROSTER_UPDATE", 1, _EventHandler.GroupRosterUpdate)
    Questie:RegisterEvent("GROUP_JOINED", _EventHandler.GroupJoined)
    Questie:RegisterEvent("GROUP_LEFT", _EventHandler.GroupLeft)

    -- On a /reload (or login) while already in a group, GROUP_JOINED does not fire, so request party quest logs now;
    -- otherwise we never receive party members' objectives until the group changes.
    if IsInGroup() then
        _EventHandler:GroupJoined()
    end

    -- Nameplate / Target Frame Objective Events
    QuestieNameplate:Initialize()
    Questie:RegisterEvent("PLAYER_TARGET_CHANGED", function(...)
        QuestieNameplate:UpdateNameplate()
        QuestieNameplate:DrawTargetFrame()
        C_Timer.After(0.05, function()
            QuestieNameplate:UpdateNameplate()
        end)
    end)

    -- quest announce
    Questie:RegisterEvent("CHAT_MSG_LOOT", function(_, text, notPlayerName, _, _, playerName)
        playerName = QuestieCompat.ChatMessageLoot(text)
        QuestieTracker:QuestItemLooted(text, playerName ~= "")
        QuestieAnnounce.ItemLooted(_, text, notPlayerName, _, _, playerName)
    end)

    -- Loading screens can leave quest state stale around instance transitions, but a full
    -- reset on every world-to-world teleport is unnecessary.
    Questie:RegisterEvent("PLAYER_ENTERING_WORLD", function()
        if Questie.started then
            QuestieMap:InitializeQueue()
            if _ShouldSmoothResetOnPlayerEnteringWorld() then
                QuestieQuest:SmoothReset()
            else
                MapIconVisibility.RefreshQuestIconVisibility()
                AvailableQuests.CalculateAndDrawAll(nil, true)
                QuestieCombatQueue:Queue(function()
                    QuestieTracker:Update()
                end)
            end
        end
    end)
end

function _EventHandler:PlayerLogin()
    -- Check config exists
    if not Questie.db or not QuestieConfig then
        -- Did you move Questie.db = LibStub("AceDB-3.0"):New("QuestieConfig",.......) out of Questie:OnInitialize() ?
        Questie.Error("Config DB from saved variables is not loaded and initialized. Please report this issue on Questie github or discord.")
        error("Config DB from saved variables is not loaded and initialized. Please report this issue on Questie github or discord.")
    end

    do
        -- All this information was researched here: https://www.townlong-yak.com/framexml/live/GlobalStrings.lua

        local locale = GetLocale()
        local FACTION_STANDING_CHANGED_LOCAL = FACTION_STANDING_CHANGED or "You are now %s with %s."
        local replaceCount -- Just init it with an impossible value
        local replaceString = ".+"

        --! Has to got from least likely to work to most, otherwise you will get false positives
        local replaceTypes = {
            ruRU = "%(%%%d$s%)", --ruRU "|3-6(%2$s) |3-6(%1$s)." ("Ваша репутация с %2$s теперь %1$s.
            zhTW = "%%s%(%%s%)", --zhTW "你在%2$s中的聲望達到了%1$s。"")
            deDE = "%%%d$s",     --deDE  "Die Fraktion '%2$s' ist Euch gegenüber jetzt '%1$s' eingestellt." or "Die Fraktion %2$s ist Euch gegenüber jetzt '%1$s' eingestellt."
            zhCNkoKR = "%%%d$s", --zhCN(zhTW?)/koKR "你在%2$s中的声望达到了%1$s。" / "%2$s에 대해 %1$s 평판이 되었습니다."
            enPlus = "%%s",      -- European languages except (deDE)
        }

        if locale == "zhCN" or locale == "koKR" then                                                                                       --CN/KR "你在%2$s中的声望达到了%1$s。" / "%2$s에 대해 %1$s 평판이 되었습니다."
            FACTION_STANDING_CHANGED_PATTERN, replaceCount = string.gsub(FACTION_STANDING_CHANGED_LOCAL, replaceTypes.zhCNkoKR, replaceString)
        elseif locale == "deDE" then                                                                                                       --DE  "Die Fraktion '%2$s' ist Euch gegenüber jetzt '%1$s' eingestellt." or "Die Fraktion %2$s ist Euch gegenüber jetzt '%1$s' eingestellt."
            FACTION_STANDING_CHANGED_PATTERN, replaceCount = string.gsub(FACTION_STANDING_CHANGED_LOCAL, replaceTypes.deDE, replaceString) -- Germans are always special
        elseif locale == "zhTW" then                                                                                                       --TW "你的聲望已達到%s(%s)。", should we remove the parentheses?
            FACTION_STANDING_CHANGED_PATTERN, replaceCount = string.gsub(FACTION_STANDING_CHANGED_LOCAL, replaceTypes.zhTW, replaceString)
        elseif locale == "ruRU" then                                                                                                       --RU "|3-6(%2$s) |3-6(%1$s).", should we remove the parentheses?
            FACTION_STANDING_CHANGED_PATTERN, replaceCount = string.gsub(FACTION_STANDING_CHANGED_LOCAL, replaceTypes.ruRU, replaceString)
        else
            FACTION_STANDING_CHANGED_PATTERN, replaceCount = string.gsub(FACTION_STANDING_CHANGED_LOCAL, replaceTypes.enPlus, replaceString)
        end

        --? A fallback to try everything if the replaceCount is still -1 or 0
        if replaceCount and replaceCount < 1 then
            for _, replaceType in pairs(replaceTypes) do
                FACTION_STANDING_CHANGED_PATTERN, replaceCount = string.gsub(FACTION_STANDING_CHANGED_LOCAL, replaceType, replaceString)
                if replaceCount > 0 then
                    break
                end
            end
        end

        --? Nothing worked :(
        if replaceCount and replaceCount < 1 then --- Error: Default to match EVERYTHING, because it's better that it works
            FACTION_STANDING_CHANGED_PATTERN = ".+"
            Questie.Error("Something went wrong with the FACTION_STANDING_CHANGED_PATTERN!")
            Questie.Error("FACTION_STANDING_CHANGED is set to " .. tostring(FACTION_STANDING_CHANGED) .. ", please report this on GitHub!")
        end
    end

    -- Start real Questie init
    QuestieInit:Init()
end

--- Fires when a System Message (yellow text) is output to the main chat window
---@param message string The message value from the CHAT_MSG_SYSTEM event
function _EventHandler:ChatMsgSystem(message)
    -- When a new quest is accepted or completed quest is turned in, update the LibDataBroker text with the appropriate message
    if strfind(message, questCompletedMessage) == 1 or strfind(message, questAcceptedMessage) == 1 then
        MinimapIcon:UpdateText(message)
    elseif strfind(message, FACTION_STANDING_CHANGED_PATTERN) then -- When you discover a new faction or increase standing eg. Neutral -> Friendly
        local factionChanged, newFaction = QuestieReputation:Update(false)
        if factionChanged or newFaction then
            QuestieMenu.RefreshPortalTrainers()
            QuestieCombatQueue:Queue(function()
                QuestieTracker:Update()
            end)

            AvailableQuests.CalculateAndDrawAll()
        end
    end
end

local _QuestProgressMessages = {
    ["ERR_QUEST_OBJECTIVE_COMPLETE_S"] = true,
    ["ERR_QUEST_UNKNOWN_COMPLETE"] = true,
    ["ERR_QUEST_ADD_KILL_SII"] = true,
    ["ERR_QUEST_ADD_FOUND_SII"] = true,
    ["ERR_QUEST_ADD_ITEM_SII"] = true,
    ["ERR_QUEST_ADD_PLAYER_KILL_SII"] = true,
    ["ERR_QUEST_FAILED_S"] = true,
}

--- Fires when a UI Info Message (yellow text) appears near the top of the screen
---@param errorType number The error type value from the UI_INFO_MESSAGE event
---@param message string The message value from the UI_INFO_MESSAGE event
function _EventHandler:UiInfoMessage(errorType, message)
    if _QuestProgressMessages[GetGameMessageInfo(errorType)] then
        MinimapIcon:UpdateText(message)
    end
end

--- Fires on MAP_EXPLORATION_UPDATED.
function _EventHandler:MapExplorationUpdated()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[EVENT] MAP_EXPLORATION_UPDATED")
    if Questie.db.profile.hideUnexploredMapIcons then
        QuestieMap.utils.MapExplorationUpdate()
    end

    -- Exploratory based Achievement updates
    QuestieCombatQueue:Queue(function()
        QuestieTracker:Update()
    end)
end

--- Fires when the player levels up
---@param level number
function _EventHandler:PlayerLevelUp(level)
    Questie.Debug(Questie.DEBUG_DEVELOP, "[EVENT] PLAYER_LEVEL_UP", level)

    _RefreshAvailableAfterLevelChange(level)
    QuestieJourney:PlayerLevelUp(level)
    AutoRoute.ScheduleUpdate()

    -- Quest difficulty colors might have changed with the new level
    QuestieCombatQueue:Queue(function()
        QuestieTracker:Update()
    end)

end

--- Fires when a unit level changed
---@param unit string
function _EventHandler:UnitLevel(unit)
    if unit == "pet" then
        local _, class = UnitClass("player")
        if class == "HUNTER" then _QueueVendorRefresh(true) end
        return
    end
    if unit ~= "player" then return end

    local level = UnitLevel("player")
    if (not level) or level <= 0 then return end

    Questie.Debug(Questie.DEBUG_DEVELOP, "[EVENT] UNIT_LEVEL", level)
    _RefreshAvailableAfterLevelChange(level)
end

--- Fires when a modifier key changed
function _EventHandler:ModifierStateChanged(key, down)
    if key == "LSHIFT" or key == "RSHIFT" then
        -- Unless the Shift Key is down, don't run this code. We've recieved reports that our tooltips
        -- are apperearing when using the Shift Modifier for other areas of the UI and other addons.
        -- Since we're hooking into Blizzards GameTooltip, it's possible that certain edge cases would
        -- cause our Tooltips to appear instead and since the mouse isn't over "our" frame, it's not
        -- getting reset properly and getting stuck to the Mouse Cursor.

        -- Questie Map Icons
        if MouseIsOver(WorldMapFrame) and WorldMapFrame:IsShown() or MouseIsOver(Minimap) then
            local GameTooltip = QuestieCompat.Tooltip
            if GameTooltip and GameTooltip:IsShown() and GameTooltip._Rebuild then
                GameTooltip:Hide()
                GameTooltip:ClearLines()
                GameTooltip:SetOwner(GameTooltip._owner, "ANCHOR_CURSOR")
                GameTooltip:_Rebuild() -- rebuild the tooltip
                GameTooltip:SetFrameStrata("TOOLTIP")
                GameTooltip:Show()
            end
        end

        -- Questie Tracker Sizer
        if QuestieTracker.started then
            if MouseIsOver(Questie_BaseFrame.sizer) then
                if down == 1 then
                    if GameTooltip and GameTooltip:IsShown() and GameTooltip._SizerToolTip then
                        GameTooltip:Hide()
                        GameTooltip:ClearLines()
                        GameTooltip:SetOwner(GameTooltip._owner, "ANCHOR_CURSOR")
                        GameTooltip._SizerToolTip()
                        GameTooltip:SetFrameStrata("TOOLTIP")
                        GameTooltip:Show()
                    end
                else
                    if GameTooltip:IsShown() then
                        GameTooltip:Hide()
                        GameTooltip._SizerToolTip = nil
                    end
                end
            end
        end
    end

    if Questie.db.profile.trackerLocked then
        if QuestieTracker.started then
            -- This is a safety catch for race conditions to prevent the Tracker Sizer
            -- from becoming stuck to the mouse pointer when the player releases the
            -- CTRL key first before releasing the Left Mouse Button.
            if (key == "LCTRL" or key == "RCTRL") and down == 0 then
                if IsMouseButtonDown("LeftButton") then
                    -- Tracker is being sized
                    if TrackerBaseFrame.isSizing ~= false and TrackerBaseFrame.isMoving ~= true then
                        TrackerBaseFrame.OnResizeStop(self, "LeftButton")
                        return
                    end
                    -- Tracker is being moved
                    if TrackerBaseFrame.isMoving ~= false and TrackerBaseFrame.isSizing ~= true then
                        TrackerBaseFrame.OnDragStop(self, "LeftButton")
                        return
                    end
                end
            end
            QuestieCombatQueue:Queue(function()
                TrackerBaseFrame:Update()
                TrackerQuestFrame:Update()
            end)
        end
    end
end

--- Refreshes professions after skill chat or skill-line changes.
function _EventHandler:ChatMsgSkill()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[EVENT] Profession skills changed")

    -- This needs to be done to draw new quests that just came available
    local isProfUpdate, isNewProfession = QuestieProfessions:Update()
    QuestieMenu.RefreshProfessionStations()
    if isProfUpdate or isNewProfession then
        AvailableQuests.CalculateAndDrawAll()
    end

    -- Skill based Achievement updates
    QuestieCombatQueue:Queue(function()
        QuestieTracker:Update()
    end)
end

--- Fires when some chat messages about reputations are displayed
function _EventHandler:ChatMsgCompatFactionChange()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[EVENT] CHAT_MSG_COMBAT_FACTION_CHANGE")
    local factionChanged, newFaction = QuestieReputation:Update(false)
    if factionChanged or newFaction then
        QuestieMenu.RefreshPortalTrainers()
        QuestieCombatQueue:Queue(function()
            QuestieTracker:Update()
        end)

        AvailableQuests.CalculateAndDrawAll()
    end
end

-- Snapshot of online/offline state for party members who have shared quests, used to decide
-- whether a GROUP_ROSTER_UPDATE actually requires a party-objective redraw.
local previousOnlineStatus = {}
local previousGroupRoster = {}

local function _PruneDepartedGroupMembers()
    -- GROUP_LEFT handles complete disbanding separately.
    if GetNumGroupMembers() == 0 then
        return
    end

    local currentRoster = {}

    if QuestieCompat.IsInRaid() then
        for i = 1, GetNumRaidMembers() do
            local name = UnitName("raid" .. i)
            if name then
                currentRoster[name] = true
            end
        end
    elseif IsInGroup() then
        local playerName = UnitName("player")
        if playerName then
            currentRoster[playerName] = true
        end

        for i = 1, GetNumPartyMembers() do
            local name = UnitName("party" .. i)
            if name then
                currentRoster[name] = true
            end
        end
    end

    for name in pairs(previousGroupRoster) do
        if not currentRoster[name] then
            QuestieComms:RemoveRemotePlayer(name)
        end
    end

    previousGroupRoster = currentRoster
end

-- GROUP_ROSTER_UPDATE fires for many reasons, including party members crossing zone boundaries.
-- Party objectives only need redrawing when a quest-sharing member goes online/offline or leaves,
-- so this prevents a constant full redraw while a group travels.
---@return boolean
local function _OnlineStatusChanged()
    local changed = false
    local current = {}
    for _, players in pairs(QuestieComms.remoteQuestLogs) do
        for name in pairs(players) do
            if current[name] == nil then
                local unit = GetGroupUnitByName(name)
                local online = unit and UnitIsConnected(unit) and true or false
                current[name] = online
                if previousOnlineStatus[name] ~= online then
                    changed = true
                end
            end
        end
    end
    for name in pairs(previousOnlineStatus) do
        if current[name] == nil then
            changed = true -- a member who previously shared quests no longer does
        end
    end
    previousOnlineStatus = current
    return changed
end

function _EventHandler.GroupRosterUpdate()
    local previousMembers = QuestiePlayer.numberOfGroupMembers or 0
    local currentMembers = GetNumGroupMembers()
    local sizeChanged = currentMembers ~= previousMembers
    QuestiePlayer.numberOfGroupMembers = currentMembers

    _PruneDepartedGroupMembers()

    -- Covers full Name-Realm keys and data received before the first roster snapshot.
    local groupMembersChanged = QuestieComms:PruneRemoteGroupPlayers()

    -- An existing party gained a member. Request quest logs so
    -- current members receive the newcomer's objectives too.
    if previousMembers >= 2 and currentMembers > previousMembers then
        Questie:SendMessage("QC_ID_REQUEST_FULL_QUESTLIST")
    end

    -- Evaluate unconditionally so the online snapshot stays current even when the size also changed.
    local onlineChanged = _OnlineStatusChanged()

    -- Prune on every roster update because a same-size group replacement can leave stale
    -- visibility snapshots even when the size and online-state counts do not change.
    CommsVisibility:PruneRemotePlayers()

    -- Only redraw/resync when the group size changed (crossing the draw threshold / members
    -- joining or leaving) or a quest-sharing member changed online status. Pure zone changes also
    -- fire GROUP_ROSTER_UPDATE and must NOT trigger a redraw.
    if sizeChanged or onlineChanged or groupMembersChanged then
        CommsVisibility:ScheduleSnapshot("GROUP_ROSTER_UPDATE")
        QuestiePartyObjectives:ScheduleUpdate()
    end
end

function _EventHandler:GroupJoined()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[EVENT] GROUP_JOINED")
    local checkTimer
    --We want this to be fairly quick.
    checkTimer = C_Timer.NewTicker(0.2, function()
        local partyPending = UnitInParty("player")
        local isInParty = UnitInParty("party1")
        local isInRaid = UnitInRaid("raid1")
        if partyPending then
            if (isInParty or isInRaid) then
                _PruneDepartedGroupMembers()
                Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieEventHandler] Player joined party/raid, ask for questlogs")
                --Request other players log.
                Questie:SendMessage("QC_ID_REQUEST_FULL_QUESTLIST")
                CommsVisibility:ScheduleSnapshot("GROUP_JOINED")
                -- Ask only the newly joined party/raid for unavailable daily and weekly quests.
                DailyQuestComms.RequestUnavailableQuestState(false, true)
                checkTimer:Cancel()
            end
        else
            Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieEventHandler] Player no longer in a party or pending invite. Cancel timer")
            checkTimer:Cancel()
        end
    end)
end

function _EventHandler:GroupLeft()
    QuestieComms:RemoveAllRemoteGroupPlayers()
    CommsVisibility:ResetAll()
    DailyQuestComms.CancelPendingUnavailableQuestGroupResponses()
    QuestiePartyObjectives:Clear()
    previousOnlineStatus = {}
    previousGroupRoster = {}
end

local journeyHiddenByCombat = false

function QuestieEventHandler:CancelWindowRestores()
    journeyHiddenByCombat = false
end

function _EventHandler:PlayerRegenDisabled()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[EVENT] PLAYER_REGEN_DISABLED")

    -- Let's make sure the frame exists - might be nil if player is in combat upon login
    if QuestieTracker then
        QuestieTracker.HandleCombatStarted()
    end

    -- Let's make sure the frame exists - might be nil if player is in combat upon login
    if QuestieJourney then
        if QuestieJourney:IsShown() then
            journeyHiddenByCombat = true
            QuestieJourney:ToggleJourneyWindow()
        end
    end
end

function _EventHandler:PlayerRegenEnabled()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[EVENT] PLAYER_REGEN_ENABLED")
    if QuestieTracker then
        QuestieTracker.HandleCombatEnded()
    end

    if journeyHiddenByCombat then
        QuestieJourney:ToggleJourneyWindow()
        journeyHiddenByCombat = false
    end
end
