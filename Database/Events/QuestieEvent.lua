---@class QuestieEvent
---@field public private QuestieEventPrivate
local QuestieEvent = QuestieLoader:CreateModule("QuestieEvent")
---@class QuestieEventPrivate
local _QuestieEvent = QuestieEvent.private

QuestieEvent.activeQuests = {}
_QuestieEvent.eventNamesForQuests = {}
_QuestieEvent.announcedEvents = {}
_QuestieEvent.announcedUpcomingEvents = {}
_QuestieEvent.timedEventLiveStartTimers = {}
_QuestieEvent.timedEventQuestStartTimers = {}
_QuestieEvent.timedEventQuestEndTimers = {}
_QuestieEvent.timedEventQuestIds = {}
_QuestieEvent.preEventQuestRefreshTimer = nil
_QuestieEvent.initializeTimer = nil
_QuestieEvent.initializeAttempts = 0

---@type QuestieEventQuests
local QuestieEventQuests = QuestieLoader:ImportModule("QuestieEventQuests")
---@type QuestieDB
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
local QuestieServer = QuestieLoader:ImportModule("QuestieServer")
---@type QuestieCorrections
local QuestieCorrections = QuestieLoader:ImportModule("QuestieCorrections")
---@type NPCRuntimeCorrections
local NPCRuntimeCorrections = QuestieLoader:ImportModule("NPCRuntimeCorrections")
---@type l10n
local l10n = QuestieLoader:ImportModule("l10n")

--- COMPATIBILITY ---
local C_DateAndTime = QuestieCompat.C_DateAndTime
local C_Timer = QuestieCompat.C_Timer

local type = type
local strlower = string.lower
local strfind = string.find
local _WithinDates, _LoadDarkmoonFaire, _GetDarkmoonFaireLocation,
    _GetDarkmoonFaireLocationForDate, _GetDarkmoonFaireLocationForMonth,
    _GetDarkmoonFaireLocationForCalendarEvent, _GetDarkmoonFaireEventName,
    _GetCalendarEventName, _GetActiveCalendarEvents,
    _GetNextCalendarDay,
    _IsCalendarEventMonthPlausible, _IsCalendarEventActiveNow,
    _IsCalendarEventLiveNow, _IsCalendarEventQuestActiveNow,
    _GetTimedEventLiveStartDelay, _GetTimedEventQuestStartDelay,
    _GetTimedEventQuestEndDelay, _AnnounceActiveEvent,
    _AnnounceUpcomingTimedEvent, _SetTimedEventQuestState,
    _SetPreEventQuestState, _SchedulePreEventQuestRefresh,
    _ScheduleTimedEventActiveAnnouncement, _ScheduleTimedEventQuestStart,
    _ScheduleTimedEventQuestEnd,
    _PrimeCalendar, _RefreshAvailableQuests, _ShouldAnnounceWorldEvents,
    _CancelInitializeTimer

local EVENT_INIT_INITIAL_DELAY = 1
local EVENT_INIT_RETRY_INTERVAL = 1
local EVENT_INIT_MAX_ATTEMPTS = 12

-- Calendar/manual results remain independent of optional live overrides.
local fallbackQuestStates, serverQuestStates = {}, {}
local serverDarkmoonLocationKey
local calendarDarkmoonNpcs = {}

QuestieEvent.eventQuests = QuestieEventQuests:Load()
-- Retain lightweight metadata after the calendar loader releases its input list.
local serverQuestRegistrations = {}
for _, data in ipairs(QuestieEvent.eventQuests) do
    serverQuestRegistrations[data[2]] = {
        name = data[1],
        startDate = data[3],
        endDate = data[4],
        eventId = data[5],
    }
end

local function CaptureFallback(questId)
    if not fallbackQuestStates[questId] then
        fallbackQuestStates[questId] = {
            active = QuestieEvent.activeQuests[questId],
            hidden = QuestieCorrections.hiddenQuests[questId],
        }
    end
    return fallbackQuestStates[questId]
end

local function ApplyQuestState(questId, active, hidden)
    local changed = QuestieEvent.activeQuests[questId] ~= active or QuestieCorrections.hiddenQuests[questId] ~= hidden
    QuestieEvent.activeQuests[questId], QuestieCorrections.hiddenQuests[questId] = active, hidden
    return changed
end

local function SetEventQuestState(questId, isActive)
    local fallback = CaptureFallback(questId)
    fallback.active, fallback.hidden = isActive or nil, (not isActive) or nil
    if serverQuestStates[questId] ~= nil then isActive = serverQuestStates[questId] end
    return ApplyQuestState(questId, isActive or nil, (not isActive) or nil)
end

-- A complete set of supported gates. Missing keys restore that quest's fallback.
function QuestieEvent.SetServerQuestStates(states)
    states = states or {}
    local changed = false
    for questId in pairs(serverQuestStates) do
        if states[questId] == nil then
            local fallback = CaptureFallback(questId)
            changed = ApplyQuestState(questId, fallback.active, fallback.hidden) or changed
            fallbackQuestStates[questId] = nil
            changed = true -- Phase filters also need to restore their manual fallback.
        end
    end
    for questId, active in pairs(states) do
        if serverQuestStates[questId] ~= active then changed = true end
    end
    serverQuestStates = states
    for questId, active in pairs(states) do
        local fallback = CaptureFallback(questId)
        local eventActive = fallback.active
        if serverQuestRegistrations[questId] or questId == 8194 then eventActive = active or nil end
        -- Non-holiday and world-progress quests retain ordinary quest classification/level filters.
        changed = ApplyQuestState(questId, eventActive, (not active) or nil) or changed
        if serverQuestRegistrations[questId] then
            _QuestieEvent.eventNamesForQuests[questId] = serverQuestRegistrations[questId].name
        end
    end
    if states[8194] ~= nil then
        _QuestieEvent.eventNamesForQuests[8194] = "Stranglethorn Fishing Extravaganza"
    else
        _QuestieEvent.eventNamesForQuests[8194] = nil
    end
    return changed
end

function QuestieEvent.GetServerQuestRegistrations()
    return serverQuestRegistrations
end

function QuestieEvent.IsServerQuestActive(questId)
    return serverQuestStates[questId]
end

function QuestieEvent.RefreshAvailableQuests()
    _RefreshAvailableQuests()
end

local function DarkmoonNpcFixes(location)
    return NPCRuntimeCorrections:LoadDarkmoonFixes(location)
end

local function SameDarkmoonSpawnData(left, right)
    if left == right then return true end
    if type(left) ~= "table" or type(right) ~= "table" then return false end
    for key, value in pairs(left) do
        if not SameDarkmoonSpawnData(value, right[key]) then return false end
    end
    for key in pairs(right) do
        if left[key] == nil then return false end
    end
    return true
end

---@return boolean changed
---@return table<NpcId, boolean>? changedNpcs
function QuestieEvent.SetServerDarkmoonLocations(locations)
    local key = locations and table.concat(locations, ",") or nil
    if serverDarkmoonLocationKey == key then return false end
    serverDarkmoonLocationKey = key
    local npcFixes = {}
    if locations then
        local spawnsKey = QuestieDB.npcKeys.spawns
        for _, location in ipairs(locations) do
            for id, data in pairs(DarkmoonNpcFixes(location) or {}) do
                if not npcFixes[id] then
                    npcFixes[id] = {}
                    for field, value in pairs(data) do npcFixes[id][field] = value end
                    npcFixes[id][spawnsKey] = {}
                end
                for zone, spawns in pairs(data[spawnsKey] or {}) do
                    npcFixes[id][spawnsKey][zone] = spawns
                end
            end
        end
        for id in pairs(npcFixes) do
            if calendarDarkmoonNpcs[id] == nil then calendarDarkmoonNpcs[id] = QuestieDB.npcDataOverrides[id] or false end
        end
    end
    local changedNpcs = {}
    for id, fallback in pairs(calendarDarkmoonNpcs) do
        local oldSpawns = QuestieDB.QueryNPCSingle(id, "spawns")
        local oldWaypoints = QuestieDB.QueryNPCSingle(id, "waypoints")
        local oldZoneID = QuestieDB.QueryNPCSingle(id, "zoneID")
        QuestieDB.npcDataOverrides[id] = npcFixes[id] or fallback or nil
        if not SameDarkmoonSpawnData(oldSpawns, QuestieDB.QueryNPCSingle(id, "spawns")) or
            not SameDarkmoonSpawnData(oldWaypoints, QuestieDB.QueryNPCSingle(id, "waypoints")) or
            oldZoneID ~= QuestieDB.QueryNPCSingle(id, "zoneID") then
            QuestieDB.InvalidateNPC(id)
            changedNpcs[id] = true
        end
    end
    local changed = next(changedNpcs) ~= nil
    if changed and Questie.started then
        local available = QuestieLoader:ImportModule("AvailableQuests")
        for id, registration in pairs(serverQuestRegistrations) do
            if registration.name == "Darkmoon Faire" then available.RemoveAvailableQuest(id) end
        end
    end
    return changed, changedNpcs
end

_ShouldAnnounceWorldEvents = function()
    return (not Questie.db) or (not Questie.db.profile) or Questie.db.profile.announceWorldEvents ~= false
end

_CancelInitializeTimer = function()
    if _QuestieEvent.initializeTimer then
        _QuestieEvent.initializeTimer:Cancel()
        _QuestieEvent.initializeTimer = nil
    end
end

local CALENDAR_EVENT_NAME_ALIASES = {
    ["Brewfest"] = "Brewfest",
    ["Children's Week"] = "Children's Week",
    ["Darkmoon Faire"] = "Darkmoon Faire",
    ["Day of the Dead"] = "Day of the Dead",
    ["Feast of Winter Veil"] = "Winter Veil",
    ["Fireworks Spectacular"] = "Fireworks Spectacular",
    ["Harvest Festival"] = "Harvest Festival",
    ["Hallow's End"] = "Hallow's End",
    ["Kalu'ak Fishing Derby"] = "Kalu'ak Fishing Derby",
    ["Love is in the Air"] = "Love is in the Air",
    ["Lunar Festival"] = "Lunar Festival",
    ["설날"] = "Lunar Festival",
    ["Midsummer"] = "Midsummer",
    ["Midsummer Fire Festival"] = "Midsummer",
    ["Noblegarden"] = "Noblegarden",
    ["Pilgrim's Bounty"] = "Pilgrim's Bounty",
    ["Pirates' Day"] = "Pirates' Day",
    ["Stranglethorn Fishing Extravaganza"] = "Stranglethorn Fishing Extravaganza",
    ["Winter Veil"] = "Winter Veil",
}

local CALENDAR_EVENT_TEXTURE_ALIASES = {
    ["brewfest"] = "Brewfest",
    ["child"] = "Children's Week",
    ["darkmoon"] = "Darkmoon Faire",
    ["dead"] = "Day of the Dead",
    ["easter"] = "Noblegarden",
    ["hallows"] = "Hallow's End",
    ["halloween"] = "Hallow's End",
    ["harvest"] = "Harvest Festival",
    ["love"] = "Love is in the Air",
    ["lunar"] = "Lunar Festival",
    ["midsummer"] = "Midsummer",
    ["noblegarden"] = "Noblegarden",
    ["pilgrim"] = "Pilgrim's Bounty",
    ["thanksgiving"] = "Pilgrim's Bounty",
    ["valentine"] = "Love is in the Air",
    ["winterveil"] = "Winter Veil",
    ["christmas"] = "Winter Veil",
}

local CALENDAR_EVENT_PLAUSIBLE_MONTHS = {
    ["Brewfest"] = {9, 10},
    ["Children's Week"] = {4, 5},
    ["Day of the Dead"] = {11, 11},
    ["Harvest Festival"] = {9, 10},
    ["Hallow's End"] = {10, 11},
    ["Love is in the Air"] = {2, 2},
    ["Lunar Festival"] = {1, 3},
    ["Midsummer"] = {6, 7},
    ["Noblegarden"] = {3, 4},
    ["Pilgrim's Bounty"] = {11, 11},
    ["Winter Veil"] = {12, 1},
}

local CALENDAR_EVENT_TIME_WINDOWS = {
    -- QuestieEvent initializes once, so timed fishing events preload before their active windows.
    ["Kalu'ak Fishing Derby"] = {
        -- AzerothCore's turn-in event spans 13:00-16:00 while the contest runs from
        -- 14:00-15:00. Questie cannot remotely observe the winner-dependent NPC state.
        startHour = 2,
        questStartHour = 13,
        liveStartHour = 14,
        liveEndHour = 15,
        questEndHour = 16,
    },
    ["Stranglethorn Fishing Extravaganza"] = {
        startHour = 2,
        questStartHour = 14,
        liveStartHour = 14,
        liveEndHour = 17,
        questEndHour = 17,
    },
}

-- These promotional quests are offered on the day before the calendar event.
-- AzerothCore spawns their Ironforge and Orgrimmar questgivers during its
-- Saturday announcement event, while the calendar lists the contest on Sunday.
local PRE_EVENT_QUEST_IDS = {
    [8228] = true, -- Could I get a Fishing Flier? (Alliance)
    [8229] = true, -- Could I get a Fishing Flier? (Horde)
}

local DMF_LOCATIONS = {
    NONE = 0,
    MULGORE = 1,
    ELWYNN_FOREST = 2,
    TEROKKAR_FOREST = 3,
}

-- AzerothCore game_event IDs. Darkmoon setup events do not open the vendors.
local vendorHolidayEvents = {[2] = "Winter Veil", [10] = "Children's Week", [12] = "Hallow's End"}
local vendorFairLocations = {[3] = DMF_LOCATIONS.TEROKKAR_FOREST, [4] = DMF_LOCATIONS.ELWYNN_FOREST, [5] = DMF_LOCATIONS.MULGORE}
local vendorCalendarStates = {}
local vendorEventStates = {}

function QuestieEvent.RefreshSeasonalVendors()
    if not QuestieDB.seasonalVendorEvents then return end

    local changed = false
    local function update(eventId)
        local active = QuestieServer:IsEventActive(eventId)
        if active == nil then active = vendorCalendarStates[eventId] == true end
        changed = (vendorEventStates[eventId] ~= active) or changed
        vendorEventStates[eventId] = active
    end
    for eventId in pairs(vendorHolidayEvents) do update(eventId) end
    for eventId in pairs(vendorFairLocations) do update(eventId) end
    if changed and Questie.started then
        QuestieLoader:ImportModule("QuestieMap"):RefreshDynamicManualNotes(nil, true)
    end
end

function QuestieEvent.GetVendorGeometry(npcId, spawns, waypoints)
    local events = QuestieDB.seasonalVendorEvents and QuestieDB.seasonalVendorEvents[npcId]
    if not events then return spawns, waypoints end

    for _, eventId in ipairs(events) do
        if vendorEventStates[eventId] then
            local location = vendorFairLocations[eventId]
            if not location then return spawns, waypoints end
            local geometry = QuestieDB.darkmoonGeometry[location][npcId]
            return geometry[QuestieDB.npcKeys.spawns], geometry[QuestieDB.npcKeys.waypoints]
        end
    end
end

---@param texture string?
---@return number?
_GetDarkmoonFaireLocationForCalendarEvent = function(texture)
    if type(texture) ~= "string" then
        return nil
    end

    local normalizedTexture = strlower(texture)
    if strfind(normalizedTexture, "terokkar", 1, true) or strfind(normalizedTexture, "shattrath", 1, true) then
        return DMF_LOCATIONS.TEROKKAR_FOREST
    elseif strfind(normalizedTexture, "mulgore", 1, true) or strfind(normalizedTexture, "thunder", 1, true) then
        return DMF_LOCATIONS.MULGORE
    elseif strfind(normalizedTexture, "elwynn", 1, true) or strfind(normalizedTexture, "goldshire", 1, true) then
        return DMF_LOCATIONS.ELWYNN_FOREST
    end

    return nil
end

_GetCalendarEventName = function(name, texture)
    if type(name) == "string" then
        local exactMatch = CALENDAR_EVENT_NAME_ALIASES[name]
        if exactMatch then return exactMatch end

        for calendarName, eventName in pairs(CALENDAR_EVENT_NAME_ALIASES) do
            if l10n.translations[calendarName] and name == l10n(calendarName) then
                return eventName
            end
        end
    end

    if type(texture) == "string" then
        local normalizedTexture = strlower(texture)
        for keyword, eventName in pairs(CALENDAR_EVENT_TEXTURE_ALIASES) do
            if strfind(normalizedTexture, keyword, 1, true) then
                return eventName
            end
        end
    end

    return nil
end

_IsCalendarEventMonthPlausible = function(eventName, month)
    local plausibleMonths = CALENDAR_EVENT_PLAUSIBLE_MONTHS[eventName]
    if not plausibleMonths then
        return true
    end

    local startMonth = plausibleMonths[1]
    local endMonth = plausibleMonths[2]

    if startMonth <= endMonth then
        return month >= startMonth and month <= endMonth
    end

    return month >= startMonth or month <= endMonth
end

_GetNextCalendarDay = function(currentDate)
    if not CalendarGetMonth then
        return nil
    end

    local _, _, currentMonthDays = CalendarGetMonth(0)
    if not currentMonthDays then
        return nil
    end

    if currentDate.monthDay < currentMonthDays then
        return 0, currentDate.month, currentDate.monthDay + 1
    end

    local nextMonth = CalendarGetMonth(1)
    if not nextMonth then
        return nil
    end

    return 1, nextMonth, 1
end

_IsCalendarEventActiveNow = function(eventName, currentDate)
    local timeWindow = CALENDAR_EVENT_TIME_WINDOWS[eventName]
    if not timeWindow then
        return true
    end

    if not currentDate or not currentDate.hour then
        return true
    end

    return currentDate.hour >= timeWindow.startHour and currentDate.hour < timeWindow.questEndHour
end

_IsCalendarEventLiveNow = function(eventName, currentDate)
    local timeWindow = CALENDAR_EVENT_TIME_WINDOWS[eventName]
    if not timeWindow then
        return true
    end

    if not currentDate or not currentDate.hour then
        return true
    end

    return currentDate.hour >= timeWindow.liveStartHour and currentDate.hour < timeWindow.liveEndHour
end

_IsCalendarEventQuestActiveNow = function(eventName, currentDate)
    local timeWindow = CALENDAR_EVENT_TIME_WINDOWS[eventName]
    if not timeWindow then
        return true
    end

    if not currentDate or not currentDate.hour then
        return true
    end

    return currentDate.hour >= timeWindow.questStartHour and currentDate.hour < timeWindow.questEndHour
end

_GetTimedEventLiveStartDelay = function(eventName, currentDate)
    local timeWindow = CALENDAR_EVENT_TIME_WINDOWS[eventName]
    if (not timeWindow) or (not currentDate) or (not currentDate.hour) then
        return nil
    end

    local minutesUntilStart = ((timeWindow.liveStartHour - currentDate.hour) * 60) - (currentDate.minute or 0)
    if minutesUntilStart <= 0 then
        return nil
    end

    return minutesUntilStart * 60
end

_GetTimedEventQuestStartDelay = function(eventName, currentDate)
    local timeWindow = CALENDAR_EVENT_TIME_WINDOWS[eventName]
    if (not timeWindow) or (not currentDate) or (not currentDate.hour) then
        return nil
    end

    local minutesUntilStart = ((timeWindow.questStartHour - currentDate.hour) * 60) - (currentDate.minute or 0)
    if minutesUntilStart <= 0 then
        return nil
    end

    return minutesUntilStart * 60
end

_GetTimedEventQuestEndDelay = function(eventName, currentDate)
    local timeWindow = CALENDAR_EVENT_TIME_WINDOWS[eventName]
    if (not timeWindow) or (not currentDate) or (not currentDate.hour) then
        return nil
    end

    local minutesUntilEnd = ((timeWindow.questEndHour - currentDate.hour) * 60) - (currentDate.minute or 0)
    if minutesUntilEnd <= 0 then
        return nil
    end

    return minutesUntilEnd * 60
end

_AnnounceActiveEvent = function(eventName)
    if eventName == "Darkmoon Faire" then
        return
    end

    if _QuestieEvent.announcedEvents[eventName] then
        return
    end

    _QuestieEvent.announcedEvents[eventName] = true
    if not _ShouldAnnounceWorldEvents() then return end

    Questie:Print("|cFF6ce314" .. l10n("The \"%s\" world event is active!", l10n(eventName)))
end

_SetTimedEventQuestState = function(eventName, isActive)
    local questIds = _QuestieEvent.timedEventQuestIds[eventName]
    if not questIds then
        return
    end

    local changed = false
    for questId in pairs(questIds) do
        changed = SetEventQuestState(questId, isActive) or changed
    end

    if changed then
        _RefreshAvailableQuests()
    end
end

_SetPreEventQuestState = function(isActive)
    local changed = false
    for questId in pairs(PRE_EVENT_QUEST_IDS) do
        changed = SetEventQuestState(questId, isActive) or changed
    end

    if changed then
        _RefreshAvailableQuests()
    end
end

-- Both stock events repeat every 365 days, so leap days shift their dates.
-- The existing midnight refresh handles later days. Only arm a timer for
-- transitions remaining today. Both final windows close before the 2030 cutoff.
local function WinterWindow(now, schedule)
    if not now or not now.year or not now.monthDay or not now.hour or now.year < 2021 or now.year > 2030
        or (now.month ~= 12 and now.month ~= 1) then
        return false
    end

    -- Round noon-to-noon differences to ignore local DST, then use realm minutes.
    local anchor = time({year = 2021, month = schedule.month, day = schedule.day, hour = 12})
    local today = time({year = now.year, month = now.month, day = now.monthDay, hour = 12})
    local days = math.floor((today - anchor) / 86400 + 0.5)
    local minute = now.hour * 60 + (now.minute or 0)
    local elapsed = days * 1440 + minute - schedule.hour * 60
    local period = 365 * 1440
    local phase = elapsed % period
    local active = elapsed >= 0 and phase < schedule.durationMinutes
    local remaining = active and schedule.durationMinutes - phase or period - phase
    if minute + remaining < 1440 then return active, remaining * 60 + 1 end
    return active
end

local winterQuests, winterTimers = {}, {}
local function UpdateWinterEvent(eventId, now, winterVeilActive)
    local schedule = QuestieEventQuests.winterSchedules[eventId]
    local active, delay = WinterWindow(now, schedule)
    if schedule.requiresWinterVeil and not winterVeilActive then
        active, delay = false, nil
    end
    local changed = false
    for id in pairs(winterQuests[eventId]) do
        changed = SetEventQuestState(id, active) or changed
    end
    if delay and not winterTimers[eventId] then
        winterTimers[eventId] = C_Timer.After(delay, function()
            winterTimers[eventId] = nil
            if UpdateWinterEvent(eventId, C_DateAndTime.GetCurrentCalendarTime(), winterVeilActive) then
                _RefreshAvailableQuests()
            end
        end)
    end
    return changed
end

local function UpdateWinterQuests(now, winterVeilActive)
    local changed = false
    for eventId in pairs(winterQuests) do
        changed = UpdateWinterEvent(eventId, now, winterVeilActive) or changed
    end
    return changed
end

_SchedulePreEventQuestRefresh = function(currentDate)
    if _QuestieEvent.preEventQuestRefreshTimer or (not currentDate) or (not currentDate.hour) then
        return
    end

    local minutesUntilMidnight = ((24 - currentDate.hour) * 60) - (currentDate.minute or 0)
    if minutesUntilMidnight <= 0 then
        return
    end

    -- Run just after midnight so CalendarGetDate has advanced to the new day.
    _QuestieEvent.preEventQuestRefreshTimer = C_Timer.After((minutesUntilMidnight * 60) + 1, function()
        _QuestieEvent.preEventQuestRefreshTimer = nil

        local activeEvents, upcomingEvents, _, calendarAvailable = _GetActiveCalendarEvents()
        if calendarAvailable then
            _SetPreEventQuestState(upcomingEvents["Stranglethorn Fishing Extravaganza"] == true)
        end

        local now = C_DateAndTime.GetCurrentCalendarTime()
        -- All stock event 6 dates fall within the static Winter Veil fallback.
        if UpdateWinterQuests(now, not calendarAvailable or activeEvents["Winter Veil"] == true) then
            _RefreshAvailableQuests()
        end
        _SchedulePreEventQuestRefresh(now)
    end)
end

_ScheduleTimedEventQuestEnd = function(eventName, currentDate)
    if _QuestieEvent.timedEventQuestEndTimers[eventName] then
        return
    end

    local delay = _GetTimedEventQuestEndDelay(eventName, currentDate)
    if not delay then
        return
    end

    _QuestieEvent.timedEventQuestEndTimers[eventName] = C_Timer.After(delay, function()
        _QuestieEvent.timedEventQuestEndTimers[eventName] = nil
        _SetTimedEventQuestState(eventName, false)
    end)
end

_ScheduleTimedEventQuestStart = function(eventName, currentDate)
    if _QuestieEvent.timedEventQuestStartTimers[eventName] then
        return
    end

    local delay = _GetTimedEventQuestStartDelay(eventName, currentDate)
    if not delay then
        return
    end

    _QuestieEvent.timedEventQuestStartTimers[eventName] = C_Timer.After(delay, function()
        _QuestieEvent.timedEventQuestStartTimers[eventName] = nil
        _SetTimedEventQuestState(eventName, true)
        _ScheduleTimedEventQuestEnd(eventName, C_DateAndTime.GetCurrentCalendarTime())
    end)
end

_ScheduleTimedEventActiveAnnouncement = function(eventName, currentDate)
    if _QuestieEvent.timedEventLiveStartTimers[eventName] then
        return
    end

    local delay = _GetTimedEventLiveStartDelay(eventName, currentDate)
    if not delay then
        return
    end

    _QuestieEvent.timedEventLiveStartTimers[eventName] = C_Timer.After(delay, function()
        _QuestieEvent.timedEventLiveStartTimers[eventName] = nil
        _AnnounceActiveEvent(eventName)
    end)
end

_AnnounceUpcomingTimedEvent = function(eventName, currentDate)
    if _QuestieEvent.announcedUpcomingEvents[eventName] then
        return
    end

    local delay = _GetTimedEventLiveStartDelay(eventName, currentDate)
    if not delay then
        return
    end

    _QuestieEvent.announcedUpcomingEvents[eventName] = true

    if _ShouldAnnounceWorldEvents() then
        local hoursUntilStart = math.ceil(delay / 3600)
        if hoursUntilStart > 1 then
            Questie:Print("|cFF6ce314" .. l10n("The \"%s\" world event starts in about %d hours.", l10n(eventName), hoursUntilStart))
        else
            Questie:Print("|cFF6ce314" .. l10n("The \"%s\" world event starts in less than an hour.", l10n(eventName)))
        end
    end

    _ScheduleTimedEventActiveAnnouncement(eventName, currentDate)
end

_GetActiveCalendarEvents = function()
    local activeEvents = {}
    local upcomingEvents = {}
    local darkmoonLocation = nil

    if not CalendarGetNumDayEvents or not CalendarGetHolidayInfo then
        return activeEvents, upcomingEvents, darkmoonLocation, false
    end

    local currentDate = C_DateAndTime.GetCurrentCalendarTime()
    if not currentDate or not currentDate.month or not currentDate.monthDay then
        return activeEvents, upcomingEvents, darkmoonLocation, false
    end

    local numDayEvents = CalendarGetNumDayEvents(0, currentDate.monthDay) or 0
    for index = 1, numDayEvents do
        local name, description, texture = CalendarGetHolidayInfo(0, currentDate.monthDay, index)
        if name then
            local eventName = _GetCalendarEventName(name, texture)
            if eventName and _IsCalendarEventMonthPlausible(eventName, currentDate.month) and _IsCalendarEventActiveNow(eventName, currentDate) then
                activeEvents[eventName] = true
                if eventName == "Darkmoon Faire" then
                    -- Unlike the localized event name, the calendar texture identifies the active faire zone.
                    darkmoonLocation = _GetDarkmoonFaireLocationForCalendarEvent(texture)
                end
            end
        end
    end

    local nextMonthOffset, nextMonth, nextMonthDay = _GetNextCalendarDay(currentDate)
    if nextMonthOffset ~= nil then
        local numNextDayEvents = CalendarGetNumDayEvents(nextMonthOffset, nextMonthDay) or 0
        for index = 1, numNextDayEvents do
            local name, _, texture = CalendarGetHolidayInfo(nextMonthOffset, nextMonthDay, index)
            if name then
                local eventName = _GetCalendarEventName(name, texture)
                if eventName and _IsCalendarEventMonthPlausible(eventName, nextMonth) then
                    upcomingEvents[eventName] = true
                end
            end
        end
    end

    return activeEvents, upcomingEvents, darkmoonLocation, true
end

_PrimeCalendar = function()
    if OpenCalendar then
        OpenCalendar()
    elseif ToggleCalendar then
        -- since this actually opens the calendar, we need to toggle it twice
        ToggleCalendar()
        ToggleCalendar()
    end

    if CalendarSetMonth then
        CalendarSetMonth(0)
    end
end

_RefreshAvailableQuests = function()
    if not Questie.started then
        return
    end

    local QuestieJourney = QuestieLoader:ImportModule("QuestieJourney")
    QuestieJourney:RefreshQuestZoneData()

    local AvailableQuests = QuestieLoader:ImportModule("AvailableQuests")
    AvailableQuests.CalculateAndDrawAll()
end

function QuestieEvent.Initialize()
    if not Questie.db.profile.showEventQuests then
        return
    end

    if not Questie.started then
        return
    end

    _CancelInitializeTimer()
    _QuestieEvent.initializeAttempts = 0

    local function TryInitialize()
        if not QuestieEvent.eventQuests then
            _CancelInitializeTimer()
            return true
        end

        _QuestieEvent.initializeAttempts = _QuestieEvent.initializeAttempts + 1

        _PrimeCalendar()

        local isFinalAttempt = _QuestieEvent.initializeAttempts >= EVENT_INIT_MAX_ATTEMPTS
        QuestieEvent:Load(isFinalAttempt)

        if isFinalAttempt then
            _CancelInitializeTimer()
            return true
        end

        return false
    end

    C_Timer.After(EVENT_INIT_INITIAL_DELAY, function()
        if not QuestieEvent.eventQuests then
            return
        end

        local finished = TryInitialize()
        if finished or _QuestieEvent.initializeTimer then
            return
        end

        if QuestieEvent.eventQuests and _QuestieEvent.initializeAttempts > 0 and _QuestieEvent.initializeAttempts < EVENT_INIT_MAX_ATTEMPTS then
            _QuestieEvent.initializeTimer = C_Timer.NewTicker(EVENT_INIT_RETRY_INTERVAL, TryInitialize)
        end
    end)
end

function QuestieEvent:Load(isFinalPass)
    if not QuestieEvent.eventQuests then
        return
    end

    local addedActiveQuest = false

    local activeEvents, upcomingEvents, darkmoonLocation, calendarAvailable = _GetActiveCalendarEvents()

    if not calendarAvailable then
        -- The static dates are only a fallback for clients/servers without calendar data.
        -- When the calendar is available, its absence of an event is authoritative because
        -- several events (notably Harvest Festival) have dates that vary from year to year.
        for eventName, eventData in pairs(QuestieEvent.eventDates) do
            if eventName == "Lunar Festival" then
                eventData = QuestieEvent.lunarFestival[date("%y")] or eventData
            end
            local startDay, startMonth = strsplit("/", eventData.startDate)
            local endDay, endMonth = strsplit("/", eventData.endDate)

            startDay = tonumber(startDay)
            startMonth = tonumber(startMonth)
            endDay = tonumber(endDay)
            endMonth = tonumber(endMonth)

            if (not activeEvents[eventName]) and _WithinDates(startDay, startMonth, endDay, endMonth) then
                activeEvents[eventName] = true
            end
        end
    end

    local currentDate = C_DateAndTime.GetCurrentCalendarTime()
    for eventName, isActive in pairs(activeEvents) do
        if isActive and not _QuestieEvent.announcedEvents[eventName] then
            if CALENDAR_EVENT_TIME_WINDOWS[eventName] and not _IsCalendarEventLiveNow(eventName, currentDate) then
                _AnnounceUpcomingTimedEvent(eventName, currentDate)
            else
                _AnnounceActiveEvent(eventName)
            end
        end
    end

    for _, questData in pairs(QuestieEvent.eventQuests) do
        local eventName = questData[1]
        local questId = questData[2]
        local startDay, startMonth = nil, nil
        local endDay, endMonth = nil, nil

        if questData[3] and questData[4] then
            startDay, startMonth = strsplit("/", questData[3])
            endDay, endMonth = strsplit("/", questData[4])
            startDay = tonumber(startDay)
            startMonth = tonumber(startMonth)
            endDay = tonumber(endDay)
            endMonth = tonumber(endMonth)
        end

        _QuestieEvent.eventNamesForQuests[questId] = eventName

        local isPreEventQuest = PRE_EVENT_QUEST_IDS[questId] == true
        if CALENDAR_EVENT_TIME_WINDOWS[eventName] and not isPreEventQuest then
            _QuestieEvent.timedEventQuestIds[eventName] = _QuestieEvent.timedEventQuestIds[eventName] or {}
            _QuestieEvent.timedEventQuestIds[eventName][questId] = true
        end

        local isActiveEvent
        if isPreEventQuest then
            isActiveEvent = upcomingEvents[eventName] == true
        else
            isActiveEvent = activeEvents[eventName] == true
        end
        local isActiveTimedQuest = isPreEventQuest
            or (not CALENDAR_EVENT_TIME_WINDOWS[eventName])
            or _IsCalendarEventQuestActiveNow(eventName, currentDate)
        local eventId = questData[5]
        if QuestieEventQuests.winterSchedules[eventId] then
            winterQuests[eventId] = winterQuests[eventId] or {}
            winterQuests[eventId][questId] = true
        elseif isActiveEvent
            and isActiveTimedQuest
            and _WithinDates(startDay, startMonth, endDay, endMonth) then
            addedActiveQuest = SetEventQuestState(questId, true) or addedActiveQuest
        end
    end

    addedActiveQuest = UpdateWinterQuests(currentDate, activeEvents["Winter Veil"] == true) or addedActiveQuest
    _SchedulePreEventQuestRefresh(currentDate)

    for eventName, isActive in pairs(activeEvents) do
        if isActive and CALENDAR_EVENT_TIME_WINDOWS[eventName] then
            if _IsCalendarEventQuestActiveNow(eventName, currentDate) then
                _ScheduleTimedEventQuestEnd(eventName, currentDate)
            else
                _ScheduleTimedEventQuestStart(eventName, currentDate)
            end
        end
    end

    if activeEvents["Darkmoon Faire"] then
        -- The calendar determines whether the Faire is active. The month rotation is only
        -- a location fallback when a server omits the zone from the active event texture.
        darkmoonLocation = darkmoonLocation or _GetDarkmoonFaireLocationForMonth(currentDate)
        addedActiveQuest = _LoadDarkmoonFaire(darkmoonLocation) or addedActiveQuest
    elseif not calendarAvailable then
        darkmoonLocation = _GetDarkmoonFaireLocation()
        addedActiveQuest = _LoadDarkmoonFaire(darkmoonLocation) or addedActiveQuest
    end
    for eventId, name in pairs(vendorHolidayEvents) do
        vendorCalendarStates[eventId] = activeEvents[name] == true
    end
    for eventId, location in pairs(vendorFairLocations) do
        vendorCalendarStates[eventId] = darkmoonLocation == location
    end
    QuestieEvent.RefreshSeasonalVendors()

    if isFinalPass then
        -- Clear the quests to save memory once initialization has settled.
        QuestieEvent.eventQuests = nil
    end

    if addedActiveQuest then
        _RefreshAvailableQuests()
    end
end

--- Date-based fallback for servers without a location-specific Darkmoon calendar texture.
--- Darkmoon Faire starts its setup the first Friday of the month and begins the following Monday.
---@return number
_GetDarkmoonFaireLocation = function()
    if not CalendarGetMonth then
        return DMF_LOCATIONS.NONE
    end

    local currentDate = C_DateAndTime.GetCurrentCalendarTime()

    return _GetDarkmoonFaireLocationForDate(currentDate)
end

_GetDarkmoonFaireLocationForDate = function(currentDate)
    local baseMonth, baseYear = CalendarGetMonth(0)
    -- Calculate the offset in months so CalendarGetMonth returns the current month.
    local monthOffset = (currentDate.year - baseYear) * 12 + (currentDate.month - baseMonth)
    local _, _, _, firstWeekday = CalendarGetMonth(monthOffset)

    local eventLocation = _GetDarkmoonFaireLocationForMonth(currentDate)

    local dayOfMonth = currentDate.monthDay
    if firstWeekday == 1 then
        -- The 1st is a Sunday
        if dayOfMonth >= 9 and dayOfMonth < 15 then
            return eventLocation
        end
    elseif firstWeekday == 2 then
        -- The 1st is a Monday
        if dayOfMonth >= 8 and dayOfMonth < 14 then
            return eventLocation
        end
    elseif firstWeekday == 3 then
        -- The 1st is a Tuesday
        if dayOfMonth >= 7 and dayOfMonth < 13 then
            return eventLocation
        end
    elseif firstWeekday == 4 then
        -- The 1st is a Wednesday
        if dayOfMonth >= 6 and dayOfMonth < 12 then
            return eventLocation
        end
    elseif firstWeekday == 5 then
        -- The 1st is a Thursday
        if dayOfMonth >= 5 and dayOfMonth < 11 then
            return eventLocation
        end
    elseif firstWeekday == 6 then
        -- The 1st is a Friday
        if dayOfMonth >= 4 and dayOfMonth < 10 then
            return eventLocation
        end
    elseif firstWeekday == 7 then
        -- The 1st is a Saturday
        if dayOfMonth >= 10 and dayOfMonth < 16 then
            return eventLocation
        end
    end

    return DMF_LOCATIONS.NONE
end

---@param currentDate table
---@return number
_GetDarkmoonFaireLocationForMonth = function(currentDate)
    local monthModulo = currentDate.month % 3
    local eventLocation = DMF_LOCATIONS.ELWYNN_FOREST

    if monthModulo == 1 then
        eventLocation = DMF_LOCATIONS.MULGORE
    elseif monthModulo == 2 then
        eventLocation = DMF_LOCATIONS.TEROKKAR_FOREST
    end

    return eventLocation
end

_GetDarkmoonFaireEventName = function(eventLocation)
    if eventLocation == DMF_LOCATIONS.MULGORE then
        return string.format("%s (%s)", l10n("Darkmoon Faire"), l10n("Mulgore"))
    elseif eventLocation == DMF_LOCATIONS.TEROKKAR_FOREST then
        return string.format("%s (%s)", l10n("Darkmoon Faire"), l10n("Terokkar Forest"))
    elseif eventLocation == DMF_LOCATIONS.ELWYNN_FOREST then
        return string.format("%s (%s)", l10n("Darkmoon Faire"), l10n("Elwynn Forest"))
    end

    return l10n("Darkmoon Faire")
end

---@param eventLocation number?
---@return boolean
_LoadDarkmoonFaire = function(eventLocation)
    eventLocation = eventLocation or _GetDarkmoonFaireLocation()
    if (eventLocation == DMF_LOCATIONS.NONE) then
        return false
    end

    local addedActiveQuest = false
    local isInMulgore = eventLocation == DMF_LOCATIONS.MULGORE
    local isInTerokkar = eventLocation == DMF_LOCATIONS.TEROKKAR_FOREST
    local darkmoonNpcFixes = DarkmoonNpcFixes(eventLocation)

    -- The faire is setting up right now or is already up
    local allianceAnnouncingQuestId = 7905 -- Alliance announcement quest
    local hordeAnnouncingQuestId = 7926 -- Horde announcement quest

    addedActiveQuest = SetEventQuestState(allianceAnnouncingQuestId, not isInMulgore and not isInTerokkar) or addedActiveQuest
    addedActiveQuest = SetEventQuestState(hordeAnnouncingQuestId, isInMulgore) or addedActiveQuest

    for _, questData in pairs(QuestieEvent.eventQuests) do
        if questData[1] == "Darkmoon Faire" then
            local questId = questData[2]
            addedActiveQuest = SetEventQuestState(questId, true) or addedActiveQuest
        end
    end

    if darkmoonNpcFixes then
        for id, data in pairs(darkmoonNpcFixes) do
            calendarDarkmoonNpcs[id] = data
            if serverDarkmoonLocationKey == nil then QuestieDB.npcDataOverrides[id] = data end
        end
    end

    if not _QuestieEvent.announcedEvents["Darkmoon Faire"] then
        _QuestieEvent.announcedEvents["Darkmoon Faire"] = true

        if _ShouldAnnounceWorldEvents() then
            Questie:Print("|cFF6ce314" .. l10n("The \"%s\" world event is active!", _GetDarkmoonFaireEventName(eventLocation)))
        end
    end

    return addedActiveQuest
end

--- Checks whether the current date is within the given date range
---@param startDay number?
---@param startMonth number?
---@param endDay number?
---@param endMonth number?
---@return boolean @True if the current date is between the given, false otherwise
_WithinDates = function(startDay, startMonth, endDay, endMonth)
    if (not startDay) and (not startMonth) and (not endDay) and (not endMonth) then
        return true
    end
    local date = (C_DateAndTime.GetTodaysDate or C_DateAndTime.GetCurrentCalendarTime)()
    local day = date.day or date.monthDay
    local month = date.month
    if (startMonth <= endMonth) -- Event start and end during same year
        and ((month < startMonth) or (month > endMonth)) -- Too early or late in the year
        or ((month < startMonth) and (month > endMonth)) -- Event span across year change
        or (month == startMonth and day < startDay) -- Too early in the correct month
        or (month == endMonth and day > endDay) then -- Too late in the correct month
        return false
    else
        return true
    end
end

---@return string
function QuestieEvent:GetEventNameFor(questId)
    return _QuestieEvent.eventNamesForQuests[questId] or ""
end

function QuestieEvent:IsEventQuest(questId)
    return _QuestieEvent.eventNamesForQuests[questId] ~= nil
end

---@param questId QuestId
---@return boolean @True if the quest is part of an event and the event is currently active, false otherwise
function QuestieEvent:IsEventActiveForQuest(questId)
    return QuestieEvent.activeQuests[questId] == true
end

-- Calendar fallback dates use day/month.
QuestieEvent.eventDates = {
    ["Lunar Festival"] = {startDate = "3/2", endDate = "24/2"},
    ["Love is in the Air"] = {startDate = "04/2", endDate = "18/2"},
    ["Noblegarden"] = {startDate = "5/4", endDate = "11/4"},
    ["Children's Week"] = {startDate = "29/4", endDate = "6/5"},
    ["Midsummer"] = {startDate = "21/6", endDate = "4/7"},
    ["Brewfest"] = {startDate = "20/9", endDate = "5/10"},
    ["Harvest Festival"] = {startDate = "26/9", endDate = "2/10"},
    ["Pilgrim's Bounty"] = {startDate = "21/11", endDate = "27/11"},
    ["Hallow's End"] = {startDate = "18/10", endDate = "31/10"},
    ["Day of the Dead"] = {startDate = "1/11", endDate = "2/11"},
    ["Winter Veil"] = {startDate = "15/12", endDate = "2/1"}
}

QuestieEvent.lunarFestival = {
    ["19"] = {startDate = "5/2", endDate = "19/2"},
    ["20"] = {startDate = "23/1", endDate = "10/2"},
    ["21"] = {startDate = "5/2", endDate = "19/2"},
    ["22"] = {startDate = "30/1", endDate = "18/2"},
    ["23"] = {startDate = "20/1", endDate = "10/2"},
    ["24"] = {startDate = "3/2", endDate = "23/2"},
    ["25"] = {startDate = "28/1", endDate = "17/2"},
    ["26"] = {startDate = "16/2", endDate = "9/3"},
    ["27"] = {startDate = "5/2", endDate = "19/2"},
    ["28"] = {startDate = "24/1", endDate = "14/2"}
}
