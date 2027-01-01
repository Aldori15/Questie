---@class QuestieServerIntegrations
local Integrations = QuestieLoader:CreateModule("QuestieServerIntegrations")
local Server = QuestieLoader:ImportModule("QuestieServer")
local Event = QuestieLoader:ImportModule("QuestieEvent")
local Blacklist = QuestieLoader:ImportModule("QuestieQuestBlacklist")

local previousQuestStateKey = "unknown"
local previousMinLevels
local previousQuestgiverStateKeys = {}
local previousSpawnStateKey = "unknown"
local previousPhaseStateKey = "unknown"
local previousPhaseState

local function RefreshPhaseSpawns()
    local key = Server:GetPhaseVisibilityKey()
    if key == previousPhaseStateKey then return false end
    previousPhaseStateKey = key
    local previous = previousPhaseState
    local current = Server.GetPhaseVisibilityState and Server:GetPhaseVisibilityState()
    previousPhaseState = current
    local changed = false
    if Questie.started then
        local phasing = QuestieLoader:ImportModule("Phasing")
        local visibilityChanges = {}
        local function affected(spawns)
            if not spawns then return false end
            local result = visibilityChanges[spawns]
            if result == nil then
                result = phasing.HasSpawnVisibilityChanges(spawns, previous, current)
                visibilityChanges[spawns] = result
            end
            if result then changed = true end
            return result
        end
        QuestieLoader:ImportModule("AvailableQuests").InvalidateSpawnVisibility(affected)
        local map = QuestieLoader:ImportModule("QuestieMap")
        map:RefreshDynamicStarterLocations(affected)
        map:RefreshDynamicManualNotes(affected)
        QuestieLoader:ImportModule("QuestieQuest"):RefreshSpawnVisibility(affected)
    end
    return changed
end

local function RefreshWintergraspSpawns()
    local state = Server:GetWintergraspState()
    local key = state and state.loaded and tostring(state.defender) or "unknown"
    if key == previousSpawnStateKey then return false end
    previousSpawnStateKey = key
    if Questie.started then
        QuestieLoader:ImportModule("AvailableQuests").InvalidateWintergraspSpawnVisibility()
        local map = QuestieLoader:ImportModule("QuestieMap")
        map:RefreshWintergraspStarterLocations()
        map:RefreshWintergraspManualNotes()
        QuestieLoader:ImportModule("QuestieQuest"):RefreshWintergraspSpawnVisibility()
    end
    return true
end

local function RefreshQuestgivers()
    local available = QuestieLoader:ImportModule("AvailableQuests")
    local changed = Questie.started and available.PruneRestrictedQuestgiverObservations
        and available.PruneRestrictedQuestgiverObservations() or false
    local keys, changedNpcs = Server:GetQuestgiverStateKeys(), {}
    for npcId, key in pairs(keys) do
        if key ~= previousQuestgiverStateKeys[npcId] then changedNpcs[npcId] = true end
    end
    for npcId in pairs(previousQuestgiverStateKeys) do
        if not keys[npcId] then changedNpcs[npcId] = true end
    end
    previousQuestgiverStateKeys = keys
    if not next(changedNpcs) then return changed end
    if Questie.started then
        return available.InvalidateQuestgiverAvailability(changedNpcs) or changed
    end
    return true
end

local function RefreshQuestStates()
    local key = Server:GetQuestStateKey()
    local changed = key ~= previousQuestStateKey
    previousQuestStateKey = key
    return changed
end

-- Stable HolidayIds; server descriptions and localized calendar names are not protocol identifiers.
local holidays = {
    ["Midsummer"] = 341, ["Winter Veil"] = 141, ["Lunar Festival"] = 327,
    ["Love is in the Air"] = 423, ["Noblegarden"] = 181, ["Children's Week"] = 201,
    ["Harvest Festival"] = 321, ["Hallow's End"] = 324, ["Brewfest"] = 372,
    ["Pilgrim's Bounty"] = 404, ["Pirates' Day"] = 398, ["Day of the Dead"] = 409,
    ["Fireworks Spectacular"] = 62,
}

-- AC game_event_creature_quest: Zalazane's Fall has no HolidayId/calendar entry.
-- These remain ordinary quests, so their usual visibility and character filters apply.
Integrations.nonHolidayQuestEvents = {
    [25444] = 61, -- Da Perfect Spies
    [25445] = 61, -- Zalazane's Fall
    [25446] = 61, -- Frogs Away!
    [25461] = 61, -- Trollin' For Volunteers
    [25470] = 61, -- Lady Of Da Tigers
    [25480] = 61, -- Dance Of De Spirits
    [25495] = 61, -- Preparin' For Battle
}

-- AC game_event_creature_quest: permanent unlocks and construction projects are
-- separate events, not nine mutually exclusive linear phases.
Integrations.quelDanasQuestEvents = {
    [11496] = 101, [11524] = 101, [11523] = 103, [11525] = 103,
    [11513] = 104, [11517] = 104, [11514] = 105, [11534] = 105, [11547] = 105,
    [11532] = 102, [11538] = 102, [11533] = 107, [11537] = 107,
    [11535] = 108, [11536] = 109, [11544] = 109,
    [11539] = 106, [11542] = 106, [11540] = 110, [11541] = 110,
    [11543] = 110, [11549] = 110, [11545] = 111, [11548] = 112,
    [11520] = 113, [11521] = 114, [11546] = 114,
}

function Integrations:GetQuelDanasQuestState(questId)
    local eventId = self.quelDanasQuestEvents[questId]
    if eventId then return Server:IsEventActive(eventId) end
end

local function FishingState(states)
    local crew, turnIns = Server:IsEventActive(62), Server:IsEventActive(90)
    if crew ~= nil and turnIns ~= nil then
        local offered = crew and turnIns
        for _, id in ipairs({8221, 8224, 8225}) do states[id] = offered end
        local winner = Server:GetWorldState(198)
        if not offered then
            states[8193], states[8194] = false, false
        elseif winner ~= nil then
            states[8193], states[8194] = winner == 0, winner == 1
        end
    end
    local announce = Server:IsEventActive(14)
    if announce ~= nil then states[8228], states[8229] = announce, announce end
    local kaluak = Server:IsEventActive(63)
    if kaluak == false then
        states[24803], states[24806] = false, false
    elseif kaluak == true then
        local finished = Server:IsKaluakDerbyFinished()
        if finished ~= nil then states[24803], states[24806] = not finished, finished end
    end
end

local function DarkmoonState(states, registrations, holidayActive)
    -- The announcers spawn during setup, before the main Faire opens.
    states[7905], states[7926] = Server:IsEventActive(23), Server:IsEventActive(71)
    local locations = {{375, 1}, {374, 2}, {376, 3}}
    local activeLocations = {}
    for _, pair in ipairs(locations) do
        local active = holidayActive(pair[1])
        if active == nil then return nil end
        if active then activeLocations[#activeLocations + 1] = pair[2] end
    end
    for id, registration in pairs(registrations) do
        if registration.name == "Darkmoon Faire" then
            states[id] = #activeLocations > 0
        end
    end
    if states[7905] == nil then states[7905] = holidayActive(374) end
    if states[7926] == nil then states[7926] = holidayActive(375) end
    return activeLocations
end

function Integrations:Refresh()
    if QuestieCompat.RefreshServerQuestResets then QuestieCompat.RefreshServerQuestResets() end
    local states = {}
    local registrations = Event.GetServerQuestRegistrations()
    for id, eventId in pairs(self.nonHolidayQuestEvents) do
        states[id] = Server:IsEventActive(eventId)
    end
    -- Respect the user's content visibility choices; live state changes availability only.
    local profile = Questie.db.profile
    local locations
    if profile.showEventQuests then
        local holidayStates = {}
        local function holidayActive(id)
            local cached = holidayStates[id]
            if not cached then
                cached = {Server:IsHolidayActive(id)}
                holidayStates[id] = cached
            end
            return cached[1]
        end
        for id, registration in pairs(registrations) do
            local holiday = holidays[registration.name]
            if holiday then
                if registration.eventId then
                    states[id] = Server:IsEventActive(registration.eventId)
                elseif registration.startDate or registration.endDate then
                    if holidayActive(holiday) == false then
                        states[id] = false
                    end
                else
                    states[id] = holidayActive(holiday)
                end
            end
        end
        FishingState(states)
        locations = DarkmoonState(states, registrations, holidayActive)
    end
    local scourge = Server:IsScourgeInvasionActive()
    if profile.showScourgeInvasionQuests and scourge ~= nil then
        for id in pairs(Blacklist.ScourgeInvasionQuests) do states[id] = scourge end
    end
    if profile.showSunsReachQuests then
        for id in pairs(self.quelDanasQuestEvents) do states[id] = self:GetQuelDanasQuestState(id) end
    end
    local available = QuestieLoader:ImportModule("AvailableQuests")
    for id, active in pairs(states) do
        if active and Event.IsServerQuestActive(id) == false then
            available.ClearUnavailableQuestForLiveTransition(id)
        end
    end
    local changed = Event.SetServerQuestStates(states)
    local darkmoonChanged, changedNpcs = Event.SetServerDarkmoonLocations(locations)
    if darkmoonChanged and Questie.started then
        QuestieLoader:ImportModule("QuestieQuest"):RefreshNPCSpawns(changedNpcs)
    end
    Event.RefreshSeasonalVendors()
    changed = darkmoonChanged or changed
    local minLevels = Server:GetQuestMinLevelKey()
    if minLevels ~= previousMinLevels then
        local available = QuestieLoader:ImportModule("AvailableQuests")
        available.ResetLevelRequirementCache()
        QuestieLoader:ImportModule("QuestieDB").RefreshQuestMinLevels(previousMinLevels, minLevels)
        if Questie.started then available.RefreshVisibleAvailableIcons() end
        previousMinLevels = minLevels
        changed = true
    end
    changed = RefreshQuestStates() or changed
    changed = RefreshQuestgivers() or changed
    changed = RefreshWintergraspSpawns() or changed
    changed = RefreshPhaseSpawns() or changed
    if changed then Event.RefreshAvailableQuests() end
end

function Integrations:Initialize()
    Server:WatchWorldState(198)
end
