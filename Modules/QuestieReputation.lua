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

local _FilterShaTarRewards, _GetRewardMultiplier, _GetFactionQuestRewardRate
local _GetQuestRewardRateIndex

-- Fast local references
local ExpandFactionHeader, GetNumFactions = ExpandFactionHeader, GetNumFactions
local tinsert, floor = table.insert, math.floor

local function GetReputationValue(factionId)
    local tracked = playerReputations[factionId]
    if tracked then return tracked[2] end

    local slots = QuestieCompat.AzerothCoreStartingReputation[factionId]
    if slots then
        for _, slot in ipairs(slots) do
            if QuestiePlayer.HasRequiredRace(slot[1]) and QuestiePlayer.HasRequiredClass(slot[2]) then
                return slot[3]
            end
        end
    end
    return 0
end

local function CrossedQuestThreshold(factionId, oldValue, newValue)
    if oldValue == newValue then return false end
    local thresholds = QuestieCompat.AzerothCoreReputationThresholds[factionId]
    if thresholds then
        for _, value in ipairs(thresholds) do
            if (oldValue < value) ~= (newValue < value) then return true end
        end
    end
    return false
end

---@param isInit boolean?
function QuestieReputation:Update(isInit)
    ExpandFactionHeader(0)
    local factionChanged, newFaction = false, false

    for i = 1, GetNumFactions() do
        local _, _, standingId, _, _, barValue, _, _, isHeader, _, hasRep, _, _, factionID = GetFactionInfo(i)
        if (not isHeader or hasRep) and factionID then
            local previous = playerReputations[factionID]
            if not previous then
                newFaction = true
            elseif not isInit and (previous[1] ~= standingId or CrossedQuestThreshold(factionID, previous[2], barValue)) then
                factionChanged = true
            end
            playerReputations[factionID] = {standingId, barValue}
        end
    end

    if factionChanged or newFaction then
        -- Reset all autoBlacklisted quests, so availability is checked correctly again
        QuestieQuest.ResetAutoblacklistCategory("rep")
    end

    return factionChanged, newFaction
end

---@param requiredMinRep { [1]: number, [2]: number }? [1] = factionId, [2] = repValue
---@param requiredMaxRep { [1]: number, [2]: number }? [1] = factionId, [2] = repValue
---@return boolean AboveMinRep
---@return boolean HasMinFaction
---@return boolean BelowMaxRep
---@return boolean HasMaxFaction
function QuestieReputation:HasFactionAndReputationLevel(requiredMinRep, requiredMaxRep)
    local aboveMin = not requiredMinRep or GetReputationValue(requiredMinRep[1]) >= requiredMinRep[2]
    local belowMax = not requiredMaxRep or GetReputationValue(requiredMaxRep[1]) < requiredMaxRep[2]
    return aboveMin, true, belowMax, true
end

local standingMinimums = {-42000, -6000, -3000, 0, 3000, 9000, 21000, 42000}

---@param factionId number
---@return number standingId @Client standing IDs range from 1 (Hated) to 8 (Exalted).
function QuestieReputation:GetFactionStandingId(factionId)
    local tracked = playerReputations[factionId]
    if tracked then return tracked[1] end

    local value = GetReputationValue(factionId)
    for rank = #standingMinimums, 2, -1 do
        if value >= standingMinimums[rank] then return rank end
    end
    return 1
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
