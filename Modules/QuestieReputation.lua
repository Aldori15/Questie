---@class QuestieReputation
local QuestieReputation = QuestieLoader:CreateModule("QuestieReputation")
---@type QuestiePlayer
local QuestiePlayer = QuestieLoader:ImportModule("QuestiePlayer")
---@type QuestieQuest
local QuestieQuest = QuestieLoader:ImportModule("QuestieQuest")
---@type QuestieDB
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
local QuestieServer = QuestieLoader:ImportModule("QuestieServer")
---@type l10n
local l10n = QuestieLoader:ImportModule("l10n")

--- COMPATIBILITY ---
local GetFactionInfo = QuestieCompat.GetFactionInfo

local playerReputations = {}
local factionNameCache = {}

local _ReachedNewStanding, _WinterSaberChanged, _FilterShaTarRewards, _GetRewardMultiplier, _GetFactionQuestRewardRate
local _GetQuestRewardRateIndex

-- Fast local references
local ExpandFactionHeader, GetNumFactions = ExpandFactionHeader, GetNumFactions
local tinsert, floor = table.insert, math.floor

--- Updates all factions a player already discovered and checks if any of these
--- reached a new reputation level
---@param isInit boolean? @
function QuestieReputation:Update(isInit)
    Questie.Debug(Questie.DEBUG_DEVELOP, "QuestieReputation: Update")
    ExpandFactionHeader(0) -- Expand all header

    local factionChanged = false
    local newFaction = false

    for i=1, GetNumFactions() do
        local name, _, standingId, _, _, barValue, _, _, isHeader, _, _, _, _, factionID, _, _ = GetFactionInfo(i)
        if not isHeader and factionID then
            local previousValues = playerReputations[factionID]
            if (not previousValues) then
                -- This is a faction the player encountered for the first time
                newFaction = true
            end

            playerReputations[factionID] = {standingId, barValue}

            if (not isInit) and (
                    _ReachedNewStanding(previousValues, standingId)
                    or _WinterSaberChanged(factionID, previousValues, barValue)) then
                Questie.Debug(Questie.DEBUG_DEVELOP, "QuestieReputation: Update - faction \"" .. name .. "\" (" .. factionID .. ") changed")
                factionChanged = true
            end
        end
    end

    -- The client may omit undiscovered Aldor and Scryer reputations from the
    -- reputation pane. Initialize their race specific base values so related
    -- quest conditions still match the server before either faction is shown.
    if isInit then
        local aldorFactionId = QuestieDB.factionIDs.THE_ALDOR
        local scryersFactionId = QuestieDB.factionIDs.THE_SCRYERS

        if not playerReputations[aldorFactionId] or not playerReputations[scryersFactionId] then
            local raceId = QuestiePlayer:GetRaceId()
            local aldorReputation = {4, 0}      -- standingID 4, 0 reputation (Neutral)
            local scryersReputation = {4, 0}    -- standingID 4, 0 reputation (Neutral)

            if raceId == 10 then -- Blood Elf
                aldorReputation = {2, -3500}    -- standingID 2, -3500 reputation (Hostile)
                scryersReputation = {5, 3500}   -- standingID 5, 3500 reputation (Friendly)
            elseif raceId == 11 then -- Draenei
                aldorReputation = {5, 3500}     -- standingID 5, 3500 reputation (Friendly)
                scryersReputation = {2, -3500}  -- standingID 2, -3500 reputation (Hostile)
            end

            if not playerReputations[aldorFactionId] then
                playerReputations[aldorFactionId] = aldorReputation
                newFaction = true
            end
            if not playerReputations[scryersFactionId] then
                playerReputations[scryersFactionId] = scryersReputation
                newFaction = true
            end
        end
    end

    if factionChanged or newFaction then
        -- Reset all autoBlacklisted quests, so availability is checked correctly again
        QuestieQuest.ResetAutoblacklistCategory("rep")
    end

    return factionChanged, newFaction
end

QuestieReputation.factionsStartingBelowNeutral = {
    [87] = true, -- Bloodsail Buccaneers
    [576] = true, -- Timbermaw Hold
    [910] = true, -- Brood of Nozdormu
    [941] = true, -- The Maghar
    [970] = true, -- Sporeggar
    [978] = true, -- Kurenai
    [1015] = true, -- Netherwing
    [1119] = true, -- The Sons of Hodir
}

---@return boolean
_ReachedNewStanding = function(previousValues, standingId)
    return (not previousValues) -- New faction
        or (previousValues[1] ~= standingId) -- Standing changed
end

---@return boolean
_WinterSaberChanged = function(factionID, previousValues, barValue)
    return factionID == QuestieDB.factionIDs.WINTERSABER_TRAINERS
        and previousValues and ((previousValues[2] < 4500 and barValue >= 4500)
            or (previousValues[2] < 13000 and barValue >= 13000))
end

---@param requiredMinRep { [1]: number, [2]: number }? [1] = factionId, [2] = repValue
---@param requiredMaxRep { [1]: number, [2]: number }? [1] = factionId, [2] = repValue
---@return boolean AboveMinRep
---@return boolean HasMinFaction
---@return boolean BelowMaxRep
---@return boolean HasMaxFaction
function QuestieReputation:HasFactionAndReputationLevel(requiredMinRep, requiredMaxRep)
    local aboveMinRep, belowMaxRep, hasMinFaction, hasMaxFaction

    if requiredMinRep then
        local minFactionID = requiredMinRep[1]
        local reqMinValue = requiredMinRep[2]

        if playerReputations[minFactionID] then
            hasMinFaction = true
            aboveMinRep = playerReputations[minFactionID][2] >= reqMinValue
        -- Consider undiscovered factions to be at 0 reputation in this check unless they start below neutral
        elseif not QuestieReputation.factionsStartingBelowNeutral[minFactionID] then
            hasMinFaction = true
            aboveMinRep = 0 >= reqMinValue
        -- Consider undiscovered factions to be at -36000 reputation in this check when they start below neutral
        else
            hasMinFaction = true
            aboveMinRep = -36000 >= reqMinValue
        end
    else
        -- If requiredMinRep is nil, we don't care about the reputation aka it fullfils it
        aboveMinRep = true
        hasMinFaction = true
    end
    if requiredMaxRep then
        local maxFactionID = requiredMaxRep[1]
        local reqMaxValue = requiredMaxRep[2]

        if playerReputations[maxFactionID] then
            hasMaxFaction = true
            belowMaxRep = playerReputations[maxFactionID][2] < reqMaxValue
        -- Consider undiscovered factions to be at 0 reputation in this check unless they start below neutral
        elseif not QuestieReputation.factionsStartingBelowNeutral[maxFactionID] then
            hasMaxFaction = true
            belowMaxRep = 0 < reqMaxValue
        -- Consider undiscovered factions to be at -36000 reputation in this check when they start below neutral
        else
            hasMaxFaction = true
            belowMaxRep = -36000 < reqMaxValue
        end
    else
        -- If requiredMaxRep is nil, we don't care about the reputation aka it fullfils it
        belowMaxRep = true
        hasMaxFaction = true
    end
    return aboveMinRep, hasMinFaction, belowMaxRep, hasMaxFaction
end

---@param factionId number
---@return number standingId @Client standing IDs range from 1 (Hated) to 8 (Exalted).
function QuestieReputation:GetFactionStandingId(factionId)
    local reputation = playerReputations[factionId]
    if reputation then
        return reputation[1]
    end

    -- Match the defaults used by HasFactionAndReputationLevel for factions
    -- that have not appeared in the client's reputation pane yet.
    if QuestieReputation.factionsStartingBelowNeutral[factionId] then
        return 1
    end

    return 4
end

--- Checkout https://github.com/Questie/Questie/wiki/Corrections#reputation-levels for more information
---@return boolean HasReputation Is the player within the required reputation ranges specified by the parameters
function QuestieReputation:HasReputation(requiredMinRep, requiredMaxRep)
    local aboveMinRep, hasMinFaction, belowMaxRep, hasMaxFaction = QuestieReputation:HasFactionAndReputationLevel(requiredMinRep, requiredMaxRep)

    return ((aboveMinRep and hasMinFaction) and (belowMaxRep and hasMaxFaction))
end

---@param factionId FactionId
---@return string|nil name @Name of the faction
function QuestieReputation.GetFactionName(factionId)
    if type(factionId) ~= "number" then
        return nil
    end

    local cachedName = factionNameCache[factionId]
    if cachedName then
        return cachedName
    end

    if C_GossipInfo and C_GossipInfo.GetFriendshipReputation then
        local friendReputation = C_GossipInfo.GetFriendshipReputation(factionId)
        if friendReputation and friendReputation.name and friendReputation.name ~= "" then
            factionNameCache[factionId] = friendReputation.name
            return friendReputation.name
        end
    end

    if GetFactionInfoByID then
        local factionName = select(1, GetFactionInfoByID(factionId))
        if factionName and factionName ~= "" then
            factionNameCache[factionId] = factionName
            return factionName
        end
    end

    ExpandFactionHeader(0) -- Expand all header
    for i = 1, GetNumFactions() do
        local factionName, _, _, _, _, _, _, _, isHeader, _, _, _, _, lFactionId = GetFactionInfo(i)
        if not isHeader and lFactionId == factionId and factionName and factionName ~= "" then
            factionNameCache[factionId] = factionName
            return factionName
        end
    end

    -- Keep fallback names out of the cache so live names and locale changes still take effect.
    local names = l10n.factionLookup and l10n.factionLookup[factionId]
    return names and (names[l10n:GetUILocale()] or names.enUS)
end

-- Match CalculateReputationGain's float operations before applying the global
-- rate. Final faction rounding can alternate between truncation and ceil on AC;
-- these previews use truncation and can differ by one point at that boundary.
local function float32(value)
    if value == 0 then return 0 end
    local sign = value < 0 and -1 or 1
    value = math.abs(value)
    local _, exponent = math.frexp(value)
    local shift = exponent < -125 and 149 or 24 - exponent
    local scaled = math.ldexp(value, shift)
    local rounded = floor(scaled)
    local fraction = scaled - rounded
    if fraction > 0.5 or (fraction == 0.5 and rounded % 2 ~= 0) then rounded = rounded + 1 end
    return sign * math.ldexp(rounded, -shift)
end

local function finishLiveReward(value, live)
    value = float32(value * live.gain)
    return value < 0 and math.ceil(value) or floor(value)
end

local function liveReward(questId, rewardPair, live)
    local base = rewardPair[2]
    local percent = 100 + (base > 0 and live.auraModifier or -live.auraModifier)
    local questLevel = QuestieDB.QueryQuestSingle(questId, "questLevel")
    if not questLevel or questLevel <= 0 then questLevel = UnitLevel("player") end
    if questLevel <= live.grayLevel then percent = float32(percent * live.lowLevel) end
    if percent <= 0 then return 0 end
    local factionRates = live.factions[rewardPair[1]]
    local factionRate = factionRates and factionRates[_GetQuestRewardRateIndex(questId)] or 1
    if factionRate <= 0 then return 0 end
    percent = float32(percent * factionRate)
    percent = float32(percent * live.recruitAFriend)
    local value = float32(float32(float32(base) * percent) / 100)
    local scaled = float32(value * live.gain)
    if scaled < -2147483648 or scaled > 2147483647 then return nil end
    return value
end

---@param questId QuestId
---@return ReputationPair[]|nil
function QuestieReputation.GetReputationReward(questId)
    if not questId then
        return nil
    end

    local baseRewards = QuestieDB.QueryQuestSingle(questId, "reputationReward")
    if not baseRewards or not next(baseRewards) then
        return nil
    end

    local rewards = {}
    for _, rewardPair in pairs(baseRewards) do
        rewards[#rewards + 1] = {rewardPair[1], rewardPair[2]}
    end

    local factionIDs = QuestieDB.factionIDs
    rewards = _FilterShaTarRewards(rewards, factionIDs)

    local reputationMultiplier = _GetRewardMultiplier()
    local live = QuestieServer.GetQuestReputationRates and QuestieServer:GetQuestReputationRates()
    local liveValues = {}
    if live then
        for index, rewardPair in ipairs(rewards) do
            liveValues[index] = liveReward(questId, rewardPair, live)
            if liveValues[index] and (rewardPair[1] == factionIDs.THE_ALDOR or rewardPair[1] == factionIDs.THE_SCRYERS) then
                local penalty = float32(float32(liveValues[index] * float32(-1.1)) * live.gain)
                if penalty < -2147483648 or penalty > 2147483647 then liveValues[index] = nil end
            end
            if liveValues[index] == nil then live = nil; break end
        end
    end
    local aldorPenalty, scryersPenalty
    local adjustedRewards = {}

    for index, rewardPair in ipairs(rewards) do
        local factionId = rewardPair[1]
        local rawValue = live and liveValues[index]
        local rewardValue = live and finishLiveReward(rawValue, live)
            or rewardPair[2] * _GetFactionQuestRewardRate(questId, factionId)

        if not live and rewardValue > 0 and reputationMultiplier ~= 1 then
            rewardValue = floor(rewardValue * reputationMultiplier)
        end

        rewardValue = floor(rewardValue)
        if rewardValue ~= 0 then
            rewardPair[2] = rewardValue
            adjustedRewards[#adjustedRewards + 1] = rewardPair

            if factionId == factionIDs.THE_ALDOR then
                scryersPenalty = {factionIDs.THE_SCRYERS, live
                    and finishLiveReward(float32(rawValue * float32(-1.1)), live) or 0 - floor(rewardValue * 1.1)}
            elseif factionId == factionIDs.THE_SCRYERS then
                aldorPenalty = {factionIDs.THE_ALDOR, live
                    and finishLiveReward(float32(rawValue * float32(-1.1)), live) or 0 - floor(rewardValue * 1.1)}
            end
        end
    end
    rewards = adjustedRewards

    if aldorPenalty then
        tinsert(rewards, aldorPenalty)
    elseif scryersPenalty then
        tinsert(rewards, scryersPenalty)
    end

    return rewards
end

---@param questId QuestId
---@param factionId number
---@return number
_GetFactionQuestRewardRate = function(questId, factionId)
    local factionRates = QuestieCompat.AzerothCoreReputationRates
    local rates = factionRates and factionRates[factionId]
    if not rates then
        return 1
    end

    return rates[_GetQuestRewardRateIndex(questId)]
end

_GetQuestRewardRateIndex = function(questId)
    if QuestieDB.IsDailyQuest(questId) then return 2 end
    if QuestieDB.IsWeeklyQuest(questId) then return 3 end
    if QuestieDB.IsMonthlyQuest(questId) then return 4 end
    if QuestieDB.IsRepeatable(questId) then return 5 end
    return 1
end

---@return number
_GetRewardMultiplier = function()
    if QuestiePlayer.HasRequiredRace(QuestieDB.raceKeys.HUMAN) then
        return 1.1 -- 10% bonus reputation from Human racial
    end

    return 1
end

---@param reputationReward ReputationPair[]
---@param factionIDs table
---@return ReputationPair[]
_FilterShaTarRewards = function(reputationReward, factionIDs)
    local playerIsHonoredWithShaTar = QuestieReputation:HasReputation({ factionIDs.THE_SHATAR, 9000 }, nil)
    if not playerIsHonoredWithShaTar then
        return reputationReward
    end

    local hasAldorOrScryer = false
    for _, rewardPair in pairs(reputationReward) do
        local factionId = rewardPair[1]
        if factionId == factionIDs.THE_ALDOR or factionId == factionIDs.THE_SCRYERS then
            hasAldorOrScryer = true
            break
        end
    end

    if not hasAldorOrScryer then
        return reputationReward
    end

    local filteredRewards = {}
    for _, rewardPair in pairs(reputationReward) do
        if rewardPair[1] ~= factionIDs.THE_SHATAR then
            filteredRewards[#filteredRewards + 1] = rewardPair
        end
    end

    return filteredRewards
end

---@param reputationReward ReputationPair[]
---@return string @Formatted reputation reward string
function QuestieReputation.GetReputationRewardString(reputationReward)
    local rewardTable = {}

    for _, rewardPair in pairs(reputationReward) do
        local factionId = rewardPair[1]
        local rewardValue = rewardPair[2]
        local factionName = QuestieReputation.GetFactionName(factionId)
        if factionName then
            rewardTable[#rewardTable + 1] = (rewardValue > 0 and "+" or "") .. rewardValue .. " " .. factionName
        end
    end

    return table.concat(rewardTable, " / ")
end
