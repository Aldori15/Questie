local Questie = _G.Questie
---@class QuestieAnnounce
local QuestieAnnounce = QuestieLoader:CreateModule("QuestieAnnounce")
local _QuestieAnnounce = {}
---@type QuestieDB
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
---@type QuestieLib
local QuestieLib = QuestieLoader:ImportModule("QuestieLib")
---@type QuestieLink
local QuestieLink = QuestieLoader:ImportModule("QuestieLink")
---@type l10n
local l10n = QuestieLoader:ImportModule("l10n")
---@type Sounds
local Sounds = QuestieLoader:ImportModule("Sounds")

--- COMPATIBILITY ---
local IsInGroup = QuestieCompat.IsInGroup
local IsInRaid = QuestieCompat.IsInRaid
local LE_PARTY_CATEGORY_INSTANCE = QuestieCompat.LE_PARTY_CATEGORY_INSTANCE
local C_Timer = QuestieCompat.C_Timer

local strfind = string.find

local itemCache = {} -- cache data since this happens on item looted it could happen a lot with auto loot

local alreadySentBandaid = {} -- TODO: rewrite the entire thing its a lost cause

-- === Below code borrowed from ShutUp to implement Questie logo swapping for chat messages ===

-- Compatibility: 2.5.5+ uses ChatFrameUtil.AddMessageEventFilter/RemoveMessageEventFilter instead of ChatFrame_AddMessageEventFilter/RemoveMessageEventFilter
local ChatFrameAddMessageEventFilter = ChatFrameUtil and ChatFrameUtil.AddMessageEventFilter or ChatFrame_AddMessageEventFilter
local ChatFrameRemoveMessageEventFilter = ChatFrameUtil and ChatFrameUtil.RemoveMessageEventFilter or ChatFrame_RemoveMessageEventFilter

-- Safe wrapper for ChatFrameAddMessageEventFilter that handles initialization timing issues
local function SafeAddMessageEventFilter(event, filter)
    local success, err = pcall(function()
        ChatFrameAddMessageEventFilter(event, filter)
    end)
    if not success then
        -- If ChatFrameUtil isn't ready yet, retry after a short delay
        if err and strfind(err, "CreateSecureFiltersArray") then
            C_Timer.After(0.1, function()
                SafeAddMessageEventFilter(event, filter)
            end)
        else
            Questie.Error("Failed to register chat filter for", event, ":", err)
        end
    end
end

local pattern = ""
local chatIconSize = 16
local chatIconTag = "|T" .. QuestieLib.AddonPath .. "Icons\\questie.blp:" .. chatIconSize .. "|t "
local chatMarkerPattern = "^%b{} Questie%s?:%s?"

function QuestieAnnounce.LogoFilter(self, event, msg, author, ...)
    if msg:find(pattern) then
        return false, gsub(msg, pattern, chatIconTag, 1), author, ...
    end
end

function QuestieAnnounce:InitializeLogoFilter()
    pattern = chatMarkerPattern
    SafeAddMessageEventFilter("CHAT_MSG_PARTY", QuestieAnnounce.LogoFilter)
    SafeAddMessageEventFilter("CHAT_MSG_PARTY_LEADER", QuestieAnnounce.LogoFilter)
    SafeAddMessageEventFilter("CHAT_MSG_RAID", QuestieAnnounce.LogoFilter)
    SafeAddMessageEventFilter("CHAT_MSG_RAID_LEADER", QuestieAnnounce.LogoFilter)
    SafeAddMessageEventFilter("CHAT_MSG_INSTANCE_CHAT", QuestieAnnounce.LogoFilter)
    SafeAddMessageEventFilter("CHAT_MSG_INSTANCE_CHAT_LEADER", QuestieAnnounce.LogoFilter)
end

-- === End logo swapping code block ===

local _GetAnnounceMarker

---@return string
_GetAnnounceMarker = function()
    local locale = l10n:GetUILocale()
    if IsInRaid() or IsInGroup() then
        if locale == "ruRU" then
            return "{звезда} Questie: ";
        elseif locale == "frFR" then
            return "{rt1} Questie : ";
        else
            return "{rt1} Questie: "
        end
    else
        return ""
    end
end

---@param questId QuestId
---@param objectiveText string
---@param objectiveProgress string
---@param isProgressUpdate boolean
function QuestieAnnounce:AnnounceObjectiveToChannel(questId, objectiveText, objectiveProgress, isProgressUpdate)
    local announceToggle = isProgressUpdate and Questie.db.profile.questAnnounceObjectiveProgress or Questie.db.profile.questAnnounceObjectives
    if _QuestieAnnounce:AnnounceEnabledAndPlayerInChannel() and announceToggle then
        local questLink = QuestieLink:GetQuestLinkStringById(questId);
        local objective = objectiveProgress .. " " .. objectiveText
        local message = l10n("%s for %s!", objective, questLink)

        local localMessage
        if Questie.db.profile.questAnnounceLocally == true then
            localMessage = l10n("%s for %s!", objective, QuestieLink:GetQuestHyperLink(questId) or questLink)
        end

        _QuestieAnnounce:AnnounceToChannel(message, localMessage)
    end
end

-- Resolve WoW's singular/plural markup before sending objective text to chat.
local function _ResolveGrammarEscapes(text, count)
    if type(text) ~= "string" then
        return text
    end

    return (text:gsub("|4([^;]*);", function(forms)
        local candidates = {}
        for form in (forms .. ":"):gmatch("([^:]*):") do
            candidates[#candidates + 1] = form
        end

        local index = 1
        if type(count) == "number" then
            if #candidates == 2 then
                index = count == 1 and 1 or 2
            elseif #candidates == 3 then
                local lastDigit, lastTwoDigits = count % 10, count % 100
                if lastDigit == 1 and lastTwoDigits ~= 11 then
                    index = 1
                elseif lastDigit >= 2 and lastDigit <= 4 and (lastTwoDigits < 12 or lastTwoDigits > 14) then
                    index = 2
                else
                    index = 3
                end
            end
        end
        -- Unrecognized layouts use their first form, matching upstream's fallback.
        return candidates[index]
    end))
end

local _has_seen_incomplete = {}
local _has_sent_announce = {}
local _announced_progress = {}

---@param objectiveStateKey string
---@param numFulfilled number
---@param numRequired number
local function _PrimeObjectiveState(objectiveStateKey, numFulfilled, numRequired)
    if numRequired ~= numFulfilled then
        _has_seen_incomplete[objectiveStateKey] = true
        _announced_progress[objectiveStateKey] = numFulfilled
    else
        _has_seen_incomplete[objectiveStateKey] = nil
        if numRequired and numRequired > 0 then
            _announced_progress[objectiveStateKey] = numFulfilled
        end
    end
end

---@param questId number
---@param objectiveIndex number
---@return string
local function _GetObjectiveStateKey(questId, objectiveIndex)
    return tostring(questId) .. "\001" .. tostring(objectiveIndex)
end

---@param questId number
local function _ClearObjectiveStateForQuest(questId)
    local prefix = tostring(questId) .. "\001"

    for key in pairs(_has_seen_incomplete) do
        if strfind(key, prefix, 1, true) == 1 then
            _has_seen_incomplete[key] = nil
        end
    end

    for key in pairs(_has_sent_announce) do
        if strfind(key, prefix, 1, true) == 1 then
            _has_sent_announce[key] = nil
        end
    end

    for key in pairs(_announced_progress) do
        if strfind(key, prefix, 1, true) == 1 then
            _announced_progress[key] = nil
        end
    end
end

---@param questId QuestId
---@param text string
---@param numFulfilled number
---@param numRequired number
function QuestieAnnounce:ObjectiveChanged(questId, objectiveIndex, text, numFulfilled, numRequired)
    local objectiveStateKey = _GetObjectiveStateKey(questId, objectiveIndex)
    local objectiveProgress = tostring(numFulfilled) .. "/" .. tostring(numRequired)

    -- Reload/login quest log hydration should establish baseline progress without re-announcing old objectives.
    if not Questie.started then
        _PrimeObjectiveState(objectiveStateKey, numFulfilled, numRequired)
        return
    end

    -- Announce objective progress (1/10, 2/10, ...) without duplicate spam.
    if numRequired ~= numFulfilled then
        if numFulfilled > 0 and Questie.db.profile.questAnnounceObjectiveProgress then
            if _announced_progress[objectiveStateKey] ~= numFulfilled then
                _announced_progress[objectiveStateKey] = numFulfilled
                QuestieAnnounce:AnnounceObjectiveToChannel(questId, _ResolveGrammarEscapes(text, numFulfilled), objectiveProgress, true)
            end
        end
    end

    -- Announce completed objective
    if (numRequired ~= numFulfilled) then
        _has_seen_incomplete[objectiveStateKey] = true
    elseif _has_seen_incomplete[objectiveStateKey] and not _has_sent_announce[objectiveStateKey] then
        _has_seen_incomplete[objectiveStateKey] = nil
        _has_sent_announce[objectiveStateKey] = true
        _announced_progress[objectiveStateKey] = numFulfilled
        QuestieAnnounce:AnnounceObjectiveToChannel(questId, _ResolveGrammarEscapes(text, numFulfilled), objectiveProgress)
    end
end

---@param questId QuestId
---@param itemId ItemId
function QuestieAnnounce:AnnounceQuestItemLootedToChannel(questId, itemId)
    if _QuestieAnnounce:AnnounceEnabledAndPlayerInChannel() and Questie.db.profile.questAnnounceItems then
        local questLink = QuestieLink:GetQuestLinkStringById(questId);
        local itemLink = select(2, GetItemInfo(itemId))
        local message = l10n("Picked up %s which starts %s!", itemLink, questLink)

        local localMessage
        if Questie.db.profile.questAnnounceLocally == true then
            localMessage = l10n("Picked up %s which starts %s!", itemLink, QuestieLink:GetQuestHyperLink(questId) or questLink)
        end

        _QuestieAnnounce:AnnounceToChannel(message, localMessage)
        return true
    else
        return false
    end
end

---@param questId QuestId
---@param itemId ItemId
function _QuestieAnnounce:AnnounceSelf(questId, itemId)
    if Questie.db.profile.questieShutUp or Questie.db.profile.questAnnounceItems ~= true then
        return
    end

    local questHyperLink = QuestieLink:GetQuestHyperLink(questId) or QuestieLink:GetQuestLinkStringById(questId);
    local itemLink = select(2, GetItemInfo(itemId));

    Questie:Print(l10n("You picked up %s which starts %s!", itemLink, questHyperLink));
end

---@return boolean
local function _ShouldAnnounceToGroup()
    local channel = Questie.db.profile.questAnnounceChannel
    if channel == "both" then
        return IsInRaid() or IsInGroup()
    elseif channel == "raid" then
        return IsInRaid()
    elseif channel == "party" then
        return IsInGroup() and not IsInRaid()
    else
        return false
    end
end

---@return boolean
function _QuestieAnnounce:AnnounceEnabledAndPlayerInChannel()
    if Questie.db.profile.questAnnounceLocally == true then
        return true -- we always want to print if this option is enabled
    end
    return _ShouldAnnounceToGroup()
end

function _QuestieAnnounce.GetChatMessageChannel()
    if IsInRaid() then
        return "RAID"
    elseif IsInGroup(LE_PARTY_CATEGORY_INSTANCE) then
        return "INSTANCE_CHAT"
    else
        return "PARTY"
    end
end

---@param message string
---@param localMessage? string
function _QuestieAnnounce:AnnounceToChannel(message, localMessage)
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieAnnounce] raw msg: ", message)
    if (not message) or alreadySentBandaid[message] or Questie.db.profile.questieShutUp then
        return
    end

    alreadySentBandaid[message] = true

    if Questie.db.profile.questAnnounceLocally == true then
        Questie:Print(localMessage)
    end

    if _ShouldAnnounceToGroup() then
        SendChatMessage(_GetAnnounceMarker() .. message, _QuestieAnnounce.GetChatMessageChannel())
    end
end

local playerNameCache
---@return string
local function _GetPlayerName()
    playerNameCache = UnitName("player")
    return playerNameCache
end

---@param text string
---@param notPlayerName string
---@param playerName string
function QuestieAnnounce:ItemLooted(text, notPlayerName, _, _, playerName)
    if (playerNameCache or _GetPlayerName()) == playerName or (string.len(playerName) == 0 and playerNameCache == notPlayerName) then
        local itemId = tonumber(string.match(text, "item:(%d+)"))
        if not itemId then return end
        local startQuestId = itemCache[itemId]
        -- startQuestId can have boolean false as value, need to compare to nil
        -- check QueryItemSingle because this event can fire before db init is complete
        if (startQuestId == nil) and QuestieDB.QueryItemSingle then
            startQuestId = QuestieDB.QueryItemSingle(itemId, "startQuest")
            -- filter 0 values away so itemCache value is a valid questId if it evaluates to true
            -- we do "or false" here because nil would mean not cached
            startQuestId = (startQuestId and startQuestId > 0) and startQuestId or false
            itemCache[itemId] = startQuestId
        end

        if startQuestId then
            Sounds.PlayQuestItemLooted()
            if not QuestieAnnounce:AnnounceQuestItemLootedToChannel(startQuestId, itemId) then
                _QuestieAnnounce:AnnounceSelf(startQuestId, itemId)
            end
        end
    end
end

---@param questId QuestId
function QuestieAnnounce:AcceptedQuest(questId)
    _ClearObjectiveStateForQuest(questId)

    if (_QuestieAnnounce:AnnounceEnabledAndPlayerInChannel()) and Questie.db.profile.questAnnounceAccepted then
        local questLink = QuestieLink:GetQuestLinkStringById(questId)
        local message = l10n("Quest %s: %s", l10n('Accepted'), questLink or "no quest name")

        local localMessage
        if Questie.db.profile.questAnnounceLocally == true then
            localMessage = l10n("Quest %s: %s", l10n('Accepted'), QuestieLink:GetQuestHyperLink(questId) or questLink)
        end

        _QuestieAnnounce:AnnounceToChannel(message, localMessage)
    end
end

---@param questId QuestId
function QuestieAnnounce:AbandonedQuest(questId)
    _ClearObjectiveStateForQuest(questId)

    if (_QuestieAnnounce:AnnounceEnabledAndPlayerInChannel()) and Questie.db.profile.questAnnounceAbandoned then
        local questLink = QuestieLink:GetQuestLinkStringById(questId)
        local message = l10n("Quest %s: %s", l10n('Abandoned'), questLink or "no quest name")

        local localMessage
        if Questie.db.profile.questAnnounceLocally == true then
            localMessage = l10n("Quest %s: %s", l10n('Abandoned'), QuestieLink:GetQuestHyperLink(questId) or questLink)
        end

        _QuestieAnnounce:AnnounceToChannel(message, localMessage)
    end
end

---@param questId QuestId
function QuestieAnnounce:CompletedQuest(questId)
    _ClearObjectiveStateForQuest(questId)

    if (_QuestieAnnounce:AnnounceEnabledAndPlayerInChannel()) and Questie.db.profile.questAnnounceCompleted then
        local questLink = QuestieLink:GetQuestLinkStringById(questId)
        local message = l10n("Quest %s: %s", l10n('Completed'), questLink or "no quest name")

        local localMessage
        if Questie.db.profile.questAnnounceLocally == true then
            localMessage = l10n("Quest %s: %s", l10n('Completed'), QuestieLink:GetQuestHyperLink(questId) or questLink)
        end

        _QuestieAnnounce:AnnounceToChannel(message, localMessage)
    end
end

---@param questId QuestId
---@param breadcrumbQuestId QuestId
function QuestieAnnounce.IncompleteBreadcrumbQuest(questId, breadcrumbQuestId)
    local questLink = QuestieLink:GetQuestHyperLink(questId) or QuestieLink:GetQuestLinkStringById(questId)
    local breadcrumbQuestLink = QuestieLink:GetQuestHyperLink(breadcrumbQuestId) or QuestieLink:GetQuestLinkStringById(breadcrumbQuestId)

    local message = l10n("You have accepted %s without completing its breadcrumb quest %s", questLink, breadcrumbQuestLink)
    Questie:Print(message)
end
