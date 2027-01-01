---@class QuestieJourney
local QuestieJourney = QuestieLoader:CreateModule("QuestieJourney")
local _QuestieJourney = QuestieJourney.private
QuestieJourneyFrame = nil
-------------------------
--Import modules.
-------------------------
---@type QuestiePlayer
local QuestiePlayer = QuestieLoader:ImportModule("QuestiePlayer")
---@type QuestieOptions
local QuestieOptions = QuestieLoader:ImportModule("QuestieOptions")
---@type ZoneDB
local ZoneDB = QuestieLoader:ImportModule("ZoneDB")
local InstanceLocations = QuestieLoader:ImportModule("InstanceLocations")
---@type l10n
local l10n = QuestieLoader:ImportModule("l10n")
---@type QuestieCombatQueue
local QuestieCombatQueue = QuestieLoader:ImportModule("QuestieCombatQueue")
local JourneyWindow = QuestieLoader:ImportModule("JourneyWindow")
local JourneyBrowser = QuestieLoader:ImportModule("JourneyBrowser")

local tinsert = table.insert

QuestieJourney.continents = {}
QuestieJourney.zones = {}
_QuestieJourney.lastZoneSelection = {}
_QuestieJourney.lastFactionSelection = {}
_QuestieJourney.questsByZone = {}

QuestieJourney.questCategoryKeys = {
    EASTERN_KINGDOMS = 1,
    KALIMDOR = 2,
    OUTLAND = 3,
    NORTHREND = 4,
    DUNGEONS = 5,
    BATTLEGROUNDS = 6,
    CLASS = 7,
    PROFESSIONS = 8,
    EVENTS = 9,
    RAIDS = 10,
}


function QuestieJourney:Initialize()
    local continents = {}
    for id, name in pairs(l10n.continentLookup) do
        continents[id] = l10n(name)
    end
    coroutine.yield()
    continents[QuestieJourney.questCategoryKeys.CLASS] = QuestiePlayer:GetLocalizedClassName()

    coroutine.yield()
    self.continents = continents
    self:RefreshQuestZoneData(true)
    coroutine.yield()

    -- Set up default keybinding for Journey window
    self:SetupKeybinding()
end

---@param yield boolean?
function QuestieJourney:RefreshQuestZoneData(yield)
    self.zoneMap = ZoneDB:RebuildZonesWithQuests(yield)
    self.zones = ZoneDB:GetRelevantZones()
    local keys = self.questCategoryKeys
    local dungeons, raids = self.zones[keys.DUNGEONS] or {}, {}
    for id, name in pairs(dungeons) do
        if InstanceLocations.IsRaidArea(id) then
            raids[id], dungeons[id] = name, nil
        end
    end
    self.zones[keys.RAIDS] = raids
    self.continents[keys.DUNGEONS] = next(dungeons) and l10n("Dungeons")
    self.continents[keys.RAIDS] = next(raids) and l10n("Raids")
end

function QuestieJourney:BuildMainFrame(initialSource)
    if not QuestieJourneyFrame then
        QuestieJourneyFrame = JourneyWindow.Create(initialSource)
    end
end

function QuestieJourney:IsShown()
    return QuestieJourneyFrame and QuestieJourneyFrame:IsShown()
end

function QuestieJourney:HideJourneyWindow()
    if self:IsShown() then QuestieJourneyFrame:Hide() end
end

function QuestieJourney:RefreshCompletionView()
    if self:IsShown() then QuestieJourneyFrame:RequestRefresh(true) end
end

function QuestieJourney:RefreshDisplay()
    if self:IsShown() then QuestieJourneyFrame:RequestRefresh() end
end

function QuestieJourney:Show(initialSource)
    if not Questie.started then
        Questie:Print(l10n("Please wait a moment for Questie to finish loading"))
        return
    end
    if InCombatLockdown() or UnitAffectingCombat("player") then
        Questie:Print(ERR_NOT_IN_COMBAT or ERR_AFFECTING_COMBAT or "You can't do that while in combat.")
        return
    end

    self:BuildMainFrame(initialSource)
    if not self:IsShown() then
        QuestieOptions:HideFrame()
        PlaySound("igPlayerInviteDecline")
        QuestieCompat.RequestCompletedQuestRefresh()
        QuestieJourneyFrame:Show()
    else
        QuestieJourneyFrame:Raise()
    end
    return QuestieJourneyFrame
end

function QuestieJourney:ToggleJourneyWindow()
    if self:IsShown() then self:HideJourneyWindow() else self:Show() end
end

function QuestieJourney:OpenTab(tab)
    local window = self:Show()
    if not window then return end
    if tab == "journey" then
        window:OpenHistory()
    elseif tab == "search" then
        window:FocusSearch()
    elseif tab == "faction" then
        window:OpenSource({kind = "reputation", id = 0, title = REPUTATION or l10n("Quests by Faction")}, true)
    elseif tab == "zone" then
        window:OpenSource({kind = "overview", title = OVERVIEW or "Overview"}, true)
    end
end

function QuestieJourney:OpenZone(areaId)
    local source = JourneyBrowser.Zone(areaId)
    local window = self:Show(source)
    if window and source then window:OpenSource(source, true) end
end

function QuestieJourney:OpenEntity(kind, id)
    local window = self:Show()
    if window then window:OpenEntity(kind, id) end
end

function QuestieJourney:SetupKeybinding()
    _G.BINDING_NAME_QUESTIE_TOGGLE_JOURNEY = l10n("Toggle My Journey")

    -- Only ever attempt to set the default keybind once, so we never fight a user who later changes or removes their bindings
    if Questie.db.global.journeyKeybindDefaultApplied then
        return
    end

    if InCombatLockdown() then
        QuestieCombatQueue:Queue(function() self:SetupKeybinding() end)
        return
    end

    local currentBinding = GetBindingKey("QUESTIE_TOGGLE_JOURNEY")
    local semicolonBinding = GetBindingAction("SEMICOLON")
    if currentBinding or (semicolonBinding and semicolonBinding ~= "") then
        Questie.db.global.journeyKeybindDefaultApplied = true
        return
    end

    local bindingSet = GetCurrentBindingSet()
    if SetBinding("SEMICOLON", "QUESTIE_TOGGLE_JOURNEY") then
        SaveBindings(bindingSet)
        Questie.db.global.journeyKeybindDefaultApplied = true
        Questie.Debug(Questie.DEBUG_INFO, "Set default keybind ';' for Questie Journey")
    end
end

function QuestieJourney:PlayerLevelUp(level)
    -- Complete Quest added to Journey
    ---@type JourneyEntry
    local entry = {
        Event = "Level",
        NewLevel = level,
        Timestamp = time()
    }

    tinsert(Questie.db.char.journey, entry)
    self:RefreshCompletionView()
end

function QuestieJourney:AcceptQuest(questId)
    -- Add quest accept journey note.
    ---@type JourneyEntry
    local entry = {
        Event = "Quest",
        SubType = "Accept",
        Quest = questId,
        Level = QuestiePlayer.GetPlayerLevel(),
        Timestamp = time()
    }

    tinsert(Questie.db.char.journey, entry)
    self:RefreshCompletionView()
end

function QuestieJourney:AbandonQuest(questId)
    -- Abandon Quest added to Journey
    -- first check to see if the quest has been completed already or not
    local skipAbandon = false
    for i in ipairs(Questie.db.char.journey) do

        local entry = Questie.db.char.journey[i]
        if entry.Event == "Quest" then
            if entry.Quest == questId then
                if entry.SubType == "Complete" then
                    skipAbandon = true
                end
            end
        end
    end

    if not skipAbandon then
        ---@type JourneyEntry
        local entry = {
            Event = "Quest",
            SubType = "Abandon",
            Quest = questId,
            Level = QuestiePlayer.GetPlayerLevel(),
            Timestamp = time()
        }

        tinsert(Questie.db.char.journey, entry)
        self:RefreshCompletionView()
    end
end

function QuestieJourney:CompleteQuest(questId)
    -- Complete Quest added to Journey
    ---@class JourneyEntry
    local entry = {
        Event = "Quest",
        SubType = "Complete",
        Quest = questId,
        Level = QuestiePlayer.GetPlayerLevel(),
        Timestamp = time()
    }

    tinsert(Questie.db.char.journey, entry)
    self:RefreshCompletionView()
end
