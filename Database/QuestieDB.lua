---@class QuestieDB
local QuestieDB = QuestieLoader:CreateModule("QuestieDB")

---@type QuestieDBPrivate
QuestieDB.private = QuestieDB.private or {}

---@class QuestieDBPrivate
local _QuestieDB = QuestieDB.private

-------------------------
--Import modules.
-------------------------
---@type QuestieLib
local QuestieLib = QuestieLoader:ImportModule("QuestieLib")
---@type QuestiePlayer
local QuestiePlayer = QuestieLoader:ImportModule("QuestiePlayer")
---@type QuestieCorrections
local QuestieCorrections = QuestieLoader:ImportModule("QuestieCorrections")
---@type QuestieQuestBlacklist
local QuestieQuestBlacklist = QuestieLoader:ImportModule("QuestieQuestBlacklist")
---@type QuestieProfessions
local QuestieProfessions = QuestieLoader:ImportModule("QuestieProfessions")
---@type DailyQuests
local DailyQuests = QuestieLoader:ImportModule("DailyQuests")
---@type QuestieReputation
local QuestieReputation = QuestieLoader:ImportModule("QuestieReputation")
---@type QuestieEvent
local QuestieEvent = QuestieLoader:ImportModule("QuestieEvent")
---@type QuestieServer
local QuestieServer = QuestieLoader:ImportModule("QuestieServer")
---@type DBCompiler
local QuestieDBCompiler = QuestieLoader:ImportModule("DBCompiler")
---@type ZoneDB
local ZoneDB = QuestieLoader:ImportModule("ZoneDB")
---@type l10n
local l10n = QuestieLoader:ImportModule("l10n")
---@type QuestLogCache
local QuestLogCache = QuestieLoader:ImportModule("QuestLogCache")
---@type DropDB
local DropDB = QuestieLoader:ImportModule("DropDB")

---@type QuestieQuest
local QuestieQuest = QuestieLoader:ImportModule("QuestieQuest")
---@type QuestieQuestPrivate
local _QuestieQuest = QuestieQuest.private

--- A list of quests that will never be available, used to quickly skip quests.
---@alias AutoBlacklistString "rep"|"skill"|"race"|"class"|"rank"
---@type table<number, AutoBlacklistString>
QuestieDB.autoBlacklist = {}

--- Quests whose availability depends on items currently in the player's bags.
---@type table<number, boolean>
QuestieDB.requiredItemConditionQuestIds = {}

--- Quests whose AzerothCore availability expression depends on player auras.
---@type table<number, boolean>
QuestieDB.acoreAuraConditionQuestIds = {}

--- Quests whose AzerothCore availability expression depends on player location.
---@type table<number, boolean>
QuestieDB.acoreLocationConditionQuestIds = {}

local tinsert = table.insert
local bitband = bit.band

-- questFlags https://github.com/cmangos/issues/wiki/Quest_template#questflags
local QUEST_FLAGS_DAILY = 4096
local QUEST_FLAGS_WEEKLY = 32768
-- Pre calculated 2 * QUEST_FLAGS, for testing a bit flag
local QUEST_FLAGS_DAILY_X2 = 2 * QUEST_FLAGS_DAILY
local QUEST_FLAGS_WEEKLY_X2 = 2 * QUEST_FLAGS_WEEKLY
local ACORE_QUEST_AVAILABILITY_CONDITIONS = QuestieCompat.AzerothCoreQuestAvailabilityConditions or {}
local starterAccess = QuestieCompat.AzerothCoreStarterAccess or {}
local ACORE_CONDITION_AURA = 1
local ACORE_CONDITION_ITEM = 2
local ACORE_CONDITION_ZONE_ID = 4
local ACORE_CONDITION_REPUTATION_RANK = 5
local ACORE_CONDITION_QUEST_REWARDED = 8
local ACORE_CONDITION_QUEST_TAKEN = 9
local ACORE_CONDITION_QUEST_NONE = 14
local ACORE_CONDITION_CLASS = 15
local ACORE_CONDITION_ACHIEVEMENT = 17
local ACORE_CONDITION_SPAWNMASK = 19
local ACORE_CONDITION_AREA_ID = 23
local ACORE_CONDITION_SPELL = 25
local ACORE_CONDITION_QUEST_COMPLETE = 28
local ACORE_CONDITION_DAILY_QUEST_DONE = 43
local ACORE_CONDITION_QUEST_STATE = 47
local ACORE_QUEST_STATUS_NONE = 1
local ACORE_QUEST_STATUS_COMPLETE = 2
local ACORE_QUEST_STATUS_IN_PROGRESS = 8
local ACORE_QUEST_STATUS_FAILED = 32
local ACORE_QUEST_STATUS_REWARDED = 64

---@type fun(questId: QuestId): boolean|nil
local unavailableQuestChecker

---@enum QuestTagIds
QuestieDB.questTagIds = {
    ELITE = 1,
    CLASS = 21,
    PVP = 41,
    RAID = 62,
    DUNGEON = 81,
    WORLD_EVENT = 82,
    LEGENDARY = 83,
    ESCORT = 84,
    HEROIC = 85,
    RAID_10 = 88,
    RAID_25 = 89,
}
---@enum DoableStates
QuestieDB.DoableStates = {
    AVAILABLE = 0,
    COMPLETED = 1,
    QUEST_LOG = 2,
    BLACKLISTED = 3,
    EXCEED_REPUTATION = 4,
    PARENT_ACTIVE = 5,
    WRONG_RACE = 6,
    NO_PREQUESTSINGLE = 7,
    WRONG_CLASS = 8,
    MISSING_REPUTATION = 9,
    PROFESSION_SKILL = 10,
    NO_PREQUESTGROUP = 11,
    PARENT_INACTIVE = 12,
    NEXTQUESTINCHAIN_ACTIVE_OR_COMPLETED = 13,
    EXCLUSIVE_COMPLETED = 14,
    EXCLUSIVE_IN_QUEST_LOG = 15,
    MISSING_DAILY = 16,
    PROFESSION_SPECIALIZATION = 17,
    SPELL_MISSING = 18,
    SPELL_KNOWN = 19,
    MISSING_ACHIEVEMENT = 20,
    BREADCRUMB_FOLLOWUP = 21,
    EVENT_INACTIVE = 22,
    BREADCRUMB_ACTIVE = 23,
    INACTIVE_DAILY = 24,
    LEVEL_TOO_HIGH = 25,
    LEVEL_TOO_LOW = 26,
    DISABLING_QUEST_COMPLETED = 27,
    ENABLING_QUEST_MISSING = 28,
    PROFESSION_MISSING = 29,
    PROFESSION_RANK = 30,
    DISABLED_BY = 31,
    MISSING_START_ITEM = 32,
    ACORE_CONDITION = 33,
    SERVER_DISABLED = 34,
    INACCESSIBLE_SOURCE = 35,
}

---@param checker fun(questId: QuestId): boolean
function QuestieDB.SetUnavailableQuestChecker(checker)
    unavailableQuestChecker = checker
end

--- COMPATIBILITY ---
local C_QuestLog = QuestieCompat.C_QuestLog
local GetQuestTagInfo = QuestieCompat.GetQuestTagInfo
local IsSpellKnown = IsSpellKnown
local IsQuestFlaggedCompleted = QuestieCompat.IsQuestFlaggedCompleted or C_QuestLog.IsQuestFlaggedCompleted
local IsQuestCompletedOnServer = QuestieCompat.IsQuestCompletedOnServer or IsQuestFlaggedCompleted
local IsAzerothCoreDailyQuestComplete = QuestieCompat.IsAzerothCoreDailyQuestComplete

-- Group battleground, arena and Grizzly Hills PvP content under the PvP filter.
local pvpQuestTagOverrides = {
    [6741] = true, -- More Booty!
    [6846] = true, -- Begin the Attack!
    [7001] = true, -- Empty Stables
    [7027] = true, -- Empty Stables
    [7161] = true, -- Proving Grounds
    [7162] = true, -- Proving Grounds
    [7163] = true, -- Rise and Be Recognized
    [7164] = true, -- Honored Amongst the Clan
    [7165] = true, -- Earned Reverence
    [7166] = true, -- Legendary Heroes
    [7167] = true, -- The Eye of Command
    [7168] = true, -- Rise and Be Recognized
    [7169] = true, -- Honored Amongst the Guard
    [7170] = true, -- Earned Reverence
    [7171] = true, -- Legendary Heroes
    [7172] = true, -- The Eye of Command
    [7181] = true, -- The Legend of Korrak
    [7202] = true, -- Korrak the Bloodrager
    [7381] = true, -- The Return of Korrak
    [7382] = true, -- Korrak the Everliving
    [7838] = true, -- Arena Grandmaster
    [8260] = true, -- Arathor Basic Care Package
    [8261] = true, -- Arathor Standard Care Package
    [8262] = true, -- Arathor Advanced Care Package
    [8263] = true, -- Defiler's Basic Care Package
    [8264] = true, -- Defiler's Standard Care Package
    [8265] = true, -- Defiler's Advanced Care Package
    [8266] = true, -- Ribbons of Sacrifice
    [8267] = true, -- Ribbons of Sacrifice
    [8268] = true, -- Ribbons of Sacrifice
    [8269] = true, -- Ribbons of Sacrifice
    [8404] = true, -- Fight for Warsong Gulch
    [8405] = true, -- Fight for Warsong Gulch
    [8406] = true, -- Fight for Warsong Gulch
    [8408] = true, -- Fight for Warsong Gulch
    [12170] = true, -- Blackriver Brawl
    [12244] = true, -- Shredder Repair
    [12268] = true, -- Pieces Parts
    [12270] = true, -- Shred the Alliance
    [12280] = true, -- Making Repairs
    [12284] = true, -- Keep 'Em on Their Heels
    [12288] = true, -- Overwhelmed!
    [12289] = true, -- Kick 'Em While They're Down
    [12296] = true, -- Life or Death
    [12314] = true, -- Down With Captain Zorna!
    [12315] = true, -- Crush Captain Brightwater!
    [12316] = true, -- Keep Them at Bay!
    [12317] = true, -- Keep Them at Bay
    [12323] = true, -- Smoke 'Em Out
    [12324] = true, -- Smoke 'Em Out
    [12432] = true, -- Riding the Red Rocket
    [12433] = true, -- Seeking Solvent
    [12434] = true, -- Always Seeking Solvent
    [12437] = true, -- Riding the Red Rocket
    [12443] = true, -- Seeking Solvent
    [12446] = true, -- Always Seeking Solvent
}

-- race bitmask data, for easy access
QuestieDB.raceKeys = {
    ALL_ALLIANCE = 1101,
    ALL_HORDE = 690,
    NONE = 0,

    HUMAN = 1,
    ORC = 2,
    DWARF = 4,
    NIGHT_ELF = 8,
    UNDEAD = 16,
    TAUREN = 32,
    GNOME = 64,
    TROLL = 128,
    --GOBLIN = 256,
    BLOOD_ELF = 512,
    DRAENEI = 1024
}

-- Combining these with "and" makes the order matter
-- 1 and 2 ~= 2 and 1
QuestieDB.classKeys = {
    ALL_CLASSES = 1535,

    NONE = 0,
    WARRIOR = 1,
    PALADIN = 2,
    HUNTER = 4,
    ROGUE = 8,
    PRIEST = 16,
    DEATH_KNIGHT = 32,
    SHAMAN = 64,
    MAGE = 128,
    WARLOCK = 256,
    DRUID = 1024
}

QuestieDB.specialFlags = {
    NONE = 0,
    REPEATABLE = 1,
    EXPLORATION_OR_EVENT = 2,
    AUTO_ACCEPT = 4,
    DUNGEON_FINDER_QUEST = 8,
    MONTHLY = 16,
    SPELL_CAST = 32,
    NO_REP_SPILLOVER = 64,
    CAN_FAIL_IN_ANY_STATE = 128,
    NO_LOREMASTER_COUNT = 256,
}

_QuestieDB.questCache = {}; -- stores quest objects so they dont need to be regenerated
_QuestieDB.npcCache = {};
_QuestieDB.questStartCache = {};

-- Keep character-specific levels out of the generated database and requirement cache.
function QuestieDB.GetQuestMinLevel(questId, query)
    local override = QuestieServer.GetQuestMinLevel and QuestieServer:GetQuestMinLevel(questId)
    if override then return override end
    return (query or QuestieDB.QueryQuestSingle)(questId, "requiredLevel")
end

function QuestieDB.RefreshQuestMinLevels(previous, current)
    -- Existing pins and tracked quests hold references to these objects.
    local function refresh(cache)
        for id, quest in pairs(cache) do
            if (previous and previous[id]) ~= (current and current[id]) then
                quest.level, quest.requiredLevel = QuestieLib.GetEffectiveQuestLevel(id)
            end
        end
    end
    refresh(_QuestieDB.questCache)
    refresh(_QuestieDB.questStartCache)
end

-- Event NPCs can move when a live holiday overrides the calendar location.
function QuestieDB.InvalidateNPC(npcId)
    _QuestieDB.npcCache[npcId] = nil
    _QuestieDB.questStartCache = {}
    -- Quests in the log own mutable objective state and queued draw work.
    -- Refresh previews without replacing those live quest objects.
    local activeQuests = QuestiePlayer.currentQuestlog or {}
    for questId in pairs(_QuestieDB.questCache) do
        _QuestieDB.questCache[questId] = activeQuests[questId]
    end
end

---A Memoized table for function Quest:CheckRace
---
---Usage: checkRace[requiredRaces]
---@type table<number, boolean>
local checkRace
---A Memoized table for function Quest:CheckClass
---
---Usage: checkRace[requiredClasses]
---@type table<number, boolean>
local checkClass

---QuestieCorrections.hiddenQuests
local QuestieCorrectionshiddenQuests
---Questie.db.char.hidden
local Questiedbcharhidden

local questRequirementQuery
local questRequirementQuerySource
local questUnlocks

local function CreateQuestRequirementQuery(querySingle, questKeys, overrides)
    local cache = {}
    -- Compact slots avoid a string-keyed hash table for every queried quest.
    -- Schema indexes are sparse here because only requirement fields are read.
    local fieldIndices, fieldCount = {}, 0
    local missing = {}
    return function(questId, field)
        -- Corrections remain live, including false/zero values and edited lists.
        -- Only unmodified compiled fields are cached; consumers must not mutate them.
        local override = overrides[questId]
        if override then
            local index = questKeys[field]
            if index and override[index] ~= nil then return override[index] end
        end

        local fieldIndex = fieldIndices[field]
        if not fieldIndex then
            fieldCount = fieldCount + 1
            fieldIndex = fieldCount
            fieldIndices[field] = fieldIndex
        end
        local requirements = cache[questId]
        if not requirements then
            requirements = {}
            cache[questId] = requirements
        end
        local value = requirements[fieldIndex]
        if value == nil then
            value = querySingle(questId, field)
            if value == nil then value = missing end
            requirements[fieldIndex] = value
        end
        if value ~= missing then return value end
    end
end

QuestieDB.itemDataOverrides = {}
QuestieDB.npcDataOverrides = {}
QuestieDB.objectDataOverrides = {}
QuestieDB.questDataOverrides = {}

QuestieDB.activeChildQuests = {}


function QuestieDB:Initialize()

    StaticPopupDialogs["QUESTIE_DATABASE_ERROR"] = { -- /run StaticPopup_Show ("QUESTIE_DATABASE_ERROR")
        text = l10n("There was a problem initializing Questie's database. This can usually be fixed by recompiling the database."),
        button1 = l10n("Recompile Database"),
        button2 = l10n("Don't show again"),
        OnAccept = function()
            Questie.db.global.dbIsCompiled = false
            ReloadUI()
        end,
        OnDecline = function()
            Questie.db.profile.disableDatabaseWarnings = true
        end,
        OnShow = function(self)
            self:SetFrameStrata("TOOLTIP")
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = false,
        preferredIndex = 3
    }

    -- Read the compiled AzerothCore database streams and pointer maps.
    local npcBin, npcPtrs, questBin, questPtrs, objBin, objPtrs, itemBin, itemPtrs

    npcBin = Questie.db.global.npcBin
    npcPtrs = Questie.db.global.npcPtrs
    questBin = Questie.db.global.questBin
    questPtrs = Questie.db.global.questPtrs
    objBin = Questie.db.global.objBin
    objPtrs = Questie.db.global.objPtrs
    itemBin = Questie.db.global.itemBin
    itemPtrs = Questie.db.global.itemPtrs

    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieDB:Init] Begin GetDBHandles.")
    local npcSkipMap = QuestieDBCompiler:BuildSkipMap(QuestieDB.npcCompilerTypes, QuestieDB.npcCompilerOrder)
    QuestieDB.QueryNPC = QuestieDBCompiler:GetDBHandle(npcBin, npcPtrs, npcSkipMap, QuestieDB.npcKeys, QuestieDB.npcDataOverrides)
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieDB:Init] NPC GetDBHandle complete.")

    local questSkipMap = QuestieDBCompiler:BuildSkipMap(QuestieDB.questCompilerTypes, QuestieDB.questCompilerOrder)
    QuestieDB.QueryQuest = QuestieDBCompiler:GetDBHandle(questBin, questPtrs, questSkipMap, QuestieDB.questKeys, QuestieDB.questDataOverrides)
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieDB:Init] Quest GetDBHandle complete.")

    local objectSkipMap = QuestieDBCompiler:BuildSkipMap(QuestieDB.objectCompilerTypes, QuestieDB.objectCompilerOrder)
    QuestieDB.QueryObject = QuestieDBCompiler:GetDBHandle(objBin, objPtrs, objectSkipMap, QuestieDB.objectKeys, QuestieDB.objectDataOverrides)
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieDB:Init] Object GetDBHandle complete.")

    local itemSkipMap = QuestieDBCompiler:BuildSkipMap(QuestieDB.itemCompilerTypes, QuestieDB.itemCompilerOrder)
    QuestieDB.QueryItem = QuestieDBCompiler:GetDBHandle(itemBin, itemPtrs, itemSkipMap, QuestieDB.itemKeys, QuestieDB.itemDataOverrides)
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieDB:Init] Item GetDBHandle complete.")

    QuestieDB.NPCPointers = QuestieDB.QueryNPC.pointers
    QuestieDB.QuestPointers = QuestieDB.QueryQuest.pointers
    QuestieDB.ObjectPointers = QuestieDB.QueryObject.pointers
    QuestieDB.ItemPointers = QuestieDB.QueryItem.pointers

    QuestieDB.QueryNPCSingle = QuestieDB.QueryNPC.QuerySingle
    QuestieDB.QueryQuestSingle = QuestieDB.QueryQuest.QuerySingle
    -- Rebuild with each database handle. Cache requirement data, never eligibility.
    questRequirementQuerySource = QuestieDB.QueryQuestSingle
    questRequirementQuery = CreateQuestRequirementQuery(questRequirementQuerySource, QuestieDB.questKeys, QuestieDB.questDataOverrides)
    questUnlocks = nil
    QuestieDB.QueryObjectSingle = QuestieDB.QueryObject.QuerySingle
    QuestieDB.QueryItemSingle = QuestieDB.QueryItem.QuerySingle

    QuestieDB.QueryNPC = QuestieDB.QueryNPC.Query
    QuestieDB.QueryQuest = QuestieDB.QueryQuest.Query
    QuestieDB.QueryObject = QuestieDB.QueryObject.Query
    QuestieDB.QueryItem = QuestieDB.QueryItem.Query

    -- data has been corrected, ensure cache is empty (something might have accessed the api before questie initialized)
    _QuestieDB.questCache = {};
    _QuestieDB.npcCache = {};
    _QuestieDB.questStartCache = {};

    --? This improves performance a lot, the regular functions still work but this is much faster because i caches
    checkRace  = QuestieLib:TableMemoizeFunction(QuestiePlayer.HasRequiredRace)
    checkClass = QuestieLib:TableMemoizeFunction(QuestiePlayer.HasRequiredClass)
    --? Set the localized versions of these.
    QuestieCorrectionshiddenQuests = QuestieCorrections.hiddenQuests
    Questiedbcharhidden = Questie.db.char.hidden
end

function QuestieDB:GetObject(objectId)
    if not objectId then
        return nil
    end

    --local rawdata = QuestieDB.objectData[objectId];
    local rawdata = QuestieDB.QueryObject(objectId, QuestieDB._objectAdapterQueryOrder)

    if not rawdata then
        Questie.Debug(Questie.DEBUG_CRITICAL, "[QuestieDB:GetObject] rawdata is nil for objectID:", objectId)
        return nil
    end

    local obj = {
        id = objectId,
        type = "object"
    }

    for stringKey, intKey in pairs(QuestieDB.objectKeys) do
        obj[stringKey] = rawdata[intKey]
    end
    return obj;
end

function QuestieDB:GetItem(itemId)
    if (not itemId) or (itemId == 0) then
        return nil
    end

    local rawdata = QuestieDB.QueryItem(itemId, QuestieDB._itemAdapterQueryOrder)

    if not rawdata then
        Questie.Debug(Questie.DEBUG_CRITICAL, "[QuestieDB:GetItem] rawdata is nil for itemID:", itemId)
        return nil
    end

    local policy = QuestieCorrections.questItemBlacklist[itemId]
    local item = {
        Id = itemId,
        Sources = {},
        Hidden = policy == true,
        VendorOnly = policy == "vendors"
    }

    for stringKey, intKey in pairs(QuestieDB.itemKeys) do
        item[stringKey] = rawdata[intKey]
    end

    local sources = item.Sources

    if not item.VendorOnly and rawdata[QuestieDB.itemKeys.npcDrops] then
        for _, npcId in pairs(rawdata[QuestieDB.itemKeys.npcDrops]) do
            sources[#sources + 1] = {
                Id = npcId,
                Type = "monster",
            }
        end
    end

    if rawdata[QuestieDB.itemKeys.vendors] then
        for _, npcId in pairs(rawdata[QuestieDB.itemKeys.vendors]) do
            local friendlyToFaction = QuestieDB.QueryNPCSingle(npcId, "friendlyToFaction")
            local isFriendlyToPlayer = QuestieDB.IsFriendlyToPlayer(friendlyToFaction)
            if isFriendlyToPlayer then
                -- We don't want to show vendors from the opposite faction
                sources[#sources + 1] = {
                    Id = npcId,
                    Type = "monster",
                    Vendor = true,
                }
            end
        end
    end

    if not item.VendorOnly and rawdata[QuestieDB.itemKeys.objectDrops] then
        for _, v in pairs(rawdata[QuestieDB.itemKeys.objectDrops]) do
            sources[#sources + 1] = {
                Id = v,
                Type = "object",
            }
        end
    end

    return item
end

---@param itemId ItemId
---@param npcId NpcId
---@return table<number, string>?
function QuestieDB.GetItemDroprate(itemId, npcId)
     if not DropDB or not DropDB.GetItemDroprate then
         Questie.Debug(Questie.DEBUG_CRITICAL, "ItemDrops: DropDB not available")
         return nil
     end
     return DropDB.GetItemDroprate(itemId, npcId)
end

---@param questId number
---@return boolean
function QuestieDB.IsRepeatable(questId)
    local flags = QuestieDB.QueryQuestSingle(questId, "specialFlags")
    return flags and bitband(flags, QuestieDB.specialFlags.REPEATABLE) ~= 0
end

---@param questId number
---@return boolean
function QuestieDB.IsDailyQuest(questId)
    local flags = QuestieDB.QueryQuestSingle(questId, "questFlags")
    -- test a bit flag: (value % (2*flag) >= flag)
    return flags and (flags % QUEST_FLAGS_DAILY_X2) >= QUEST_FLAGS_DAILY
end

---@param questId number
---@return boolean
function QuestieDB.IsWeeklyQuest(questId)
    local flags = QuestieDB.QueryQuestSingle(questId, "questFlags")
    -- test a bit flag: (value % (2*flag) >= flag)
    return flags and (flags % QUEST_FLAGS_WEEKLY_X2) >= QUEST_FLAGS_WEEKLY
end

---@param questId number
---@return boolean
function QuestieDB.IsMonthlyQuest(questId)
    local flags = QuestieDB.QueryQuestSingle(questId, "specialFlags")
    return flags and bitband(flags, QuestieDB.specialFlags.MONTHLY) ~= 0
end

---@param questId number
---@return boolean
function QuestieDB.IsDungeonQuest(questId)
    local questTagId, _ = QuestieDB.GetQuestTagInfo(questId)
    return questTagId == QuestieDB.questTagIds.DUNGEON or questTagId == QuestieDB.questTagIds.HEROIC
end

---@param questId number
---@return boolean
function QuestieDB.IsRaidQuest(questId)
    local questTagId, _ = QuestieDB.GetQuestTagInfo(questId)
    return questTagId == QuestieDB.questTagIds.RAID or questTagId == QuestieDB.questTagIds.RAID_10 or questTagId == QuestieDB.questTagIds.RAID_25
end

---@param questId number
---@return boolean
function QuestieDB.IsPvPQuest(questId)
    local questTagId, _ = QuestieDB.GetQuestTagInfo(questId)
    return questTagId == QuestieDB.questTagIds.PVP
end

---@param questId number
---@return boolean
function QuestieDB.IsGroupQuest(questId)
    local questTagId, _ = QuestieDB.GetQuestTagInfo(questId)
    return questTagId == QuestieDB.questTagIds.ELITE
end

--[[ Commented out because not used anywhere
---@param questId number
---@return boolean
function QuestieDB:IsAQWarEffortQuest(questId)
    return QuestieQuestBlacklist.AQWarEffortQuests[questId]
end
]]--

---@param class string
---@return number
function QuestieDB:GetZoneOrSortForClass(class)
    return QuestieDB.sortKeys[class]
end

local questTagInfoCache = {}

--- Cache local quest tags and apply quest-specific corrections.
---@param questId number
---@return number|nil questTagId
---@return string|nil questTagName
function QuestieDB.GetQuestTagInfo(questId)
    if not questId then return nil, nil end

    if questTagInfoCache[questId] then
        return questTagInfoCache[questId][1], questTagInfoCache[questId][2]
    end

    local questTagId, questTagName
    if pvpQuestTagOverrides[questId] then
        questTagId, questTagName = QuestieDB.questTagIds.PVP, l10n("PvP")
    else
        questTagId, questTagName = GetQuestTagInfo(questId)
        if questTagName then
            questTagName = l10n(questTagId == QuestieDB.questTagIds.ELITE and "Elite" or questTagName)
        end
    end

    -- Cache untagged quests too; the local tag table needs no delayed retry.
    questTagInfoCache[questId] = {questTagId, questTagName}

    return questTagId, questTagName
end

---@param questId number
---@return boolean
function QuestieDB.IsActiveEventQuest(questId)
    --! If you edit the logic here, also edit in QuestieDB:IsLevelRequirementsFulfilled
    return QuestieEvent.activeQuests[questId] == true
end

---@param exclusiveTo table<number, number>
---@return boolean
function QuestieDB:IsExclusiveQuestInQuestLogOrComplete(exclusiveTo)
    if (not exclusiveTo) then
        return false
    end

    for _, exId in pairs(exclusiveTo) do
        if Questie.db.char.complete[exId] or QuestiePlayer.currentQuestlog[exId] then
            return true
        end
    end
    return false
end

---@param questId QuestId
---@param minLevel Level @The level a quest must have at least to be shown
---@param maxLevel Level @The level a quest can have at most to be shown
---@param playerLevel Level? @Pass player level to avoid calling UnitLevel or to use custom level
---@return boolean
function QuestieDB.IsLevelRequirementsFulfilled(questId, minLevel, maxLevel, playerLevel)
    local level, requiredLevel, requiredMaxLevel = QuestieLib.GetEffectiveQuestLevel(questId, playerLevel)

    --* QuestiePlayer.currentQuestlog[parentQuestId] logic is from QuestieDB.IsParentQuestActive, if you edit here, also edit there
    local parentQuestId = QuestieDB.QueryQuestSingle(questId, "parentQuest")
    if parentQuestId and QuestiePlayer.currentQuestlog[parentQuestId] then
        -- If the quest is in the player's log already, there's no need to do any logic here, it must already be available
        return true
    end

    --* QuestieEvent.activeQuests[questId] logic is from QuestieDB.IsParentQuestActive, if you edit here, also edit there
    if (Questie.db.profile.lowLevelStyle ~= Questie.LOWLEVEL_RANGE) and
        minLevel > requiredLevel and
        QuestieEvent.activeQuests[questId]  then
        return true
    end

    if maxLevel >= level then
        if (Questie.db.profile.lowLevelStyle ~= Questie.LOWLEVEL_ALL) and minLevel > level then
            -- The quest level is too low and trivial quests are not shown
            return false
        end
    else
        if (Questie.db.profile.lowLevelStyle == Questie.LOWLEVEL_RANGE) or maxLevel < requiredLevel then
            -- Either an absolute level range is set and maxLevel < level OR the maxLevel is manually set to a lower value
            return false
        end
    end

    if maxLevel < requiredLevel then
        -- Either the players level is not high enough or the maxLevel is manually set to a lower value
        return false
    end

    if requiredMaxLevel ~= 0 and playerLevel > requiredMaxLevel then
        -- The players level exceeds the requiredMaxLevel of a quest
        return false
    end

    return true
end

---@param parentID number
---@return boolean
function QuestieDB.IsParentQuestActive(parentID)
    --! If you edit the logic here, also edit in QuestieDB:IsLevelRequirementsFulfilled
    if (not parentID) or (parentID == 0) then
        return false
    end
    if QuestiePlayer.currentQuestlog[parentID] then
        return true
    end
    return false
end

---@param questId number
---@return boolean
local function IsPreQuestCompleted(questId)
    -- Repeatable quests are removed from the normal completion table so they stay available,
    -- but AzerothCore still counts rewarded repeatables as completed prerequisites.
    return Questie.db.char.complete[questId] or IsQuestCompletedOnServer(questId)
end

---@param preQuestGroup table<number, number>
---@return boolean
function QuestieDB:IsPreQuestGroupFulfilled(preQuestGroup)
    if (not preQuestGroup) or (not next(preQuestGroup)) then
        return true
    end
    for preQuestIndex=1, #preQuestGroup do
        local preQuestId = preQuestGroup[preQuestIndex]
        if preQuestId < 0 then
            -- Negative entries in preQuestGroup skip the exclusiveTo check
            if not IsPreQuestCompleted(-preQuestId) then
                return false
            end
        -- If a quest is not complete and no exclusive quest is complete, the requirement is not fulfilled
        elseif not IsPreQuestCompleted(preQuestId) then
            local preQuest = QuestieDB.QueryQuestSingle(preQuestId, "exclusiveTo")
            if (not preQuest) then
                return false
            end

            local anyExclusiveFinished = false
            for i=1, #preQuest do
                if IsPreQuestCompleted(preQuest[i]) then
                    anyExclusiveFinished = true
                end
            end
            if not anyExclusiveFinished then
                return false
            end
        end
    end
    -- All preQuests are complete
    return true
end

---@param preQuestSingle number[]
---@return boolean
function QuestieDB:IsPreQuestSingleFulfilled(preQuestSingle)
    if (not preQuestSingle) or (not next(preQuestSingle)) then
        return true
    end
    for preQuestIndex=1, #preQuestSingle do
        -- If a quest is complete the requirement is fulfilled
        if IsPreQuestCompleted(preQuestSingle[preQuestIndex]) then
            return true
        end
    end
    -- No preQuest is complete
    return false
end

function QuestieDB.GetQuestGroupPrerequisiteAlternatives(questId)
    local alternatives = QuestieDB.questGroupPrerequisiteAlternatives
    return alternatives and alternatives[questId]
end

local function IsQuestGroupPrerequisiteFulfilled(questId, preQuestGroup)
    local alternatives = QuestieDB.GetQuestGroupPrerequisiteAlternatives(questId)
    return (alternatives and QuestieDB:IsPreQuestSingleFulfilled(alternatives))
        or QuestieDB:IsPreQuestGroupFulfilled(preQuestGroup)
end

-- These masks describe acquisition only. A custom server may already have
-- supplied the item, or may provide an additional NPC/object starter.
local function RestrictedStarter(questId, query, includeMissingMail)
    local rule = starterAccess[questId]
    if not rule then return end
    -- Journey already handles a missing pamphlet for its intended recipient.
    if checkRace[rule[2]] and not (includeMissingMail and rule[3]) then return end
    local starts = query(questId, "startedBy")
    if starts and not starts[1] and not starts[2] and starts[3]
        and starts[3][1] == rule[1] and not starts[3][2] and GetItemCount(rule[1]) == 0 then
        return rule
    end
end

-- Only prove a prerequisite inaccessible from its own race/class rules.
-- Never follow next-quest links or optional breadcrumbs.
local function RestrictedPrerequisite(id, query)
    local races = query(id, "requiredRaces")
    local classes = query(id, "requiredClasses")
    if (races and not checkRace[races]) or (classes and not checkClass[classes]) then
        return not QuestiePlayer.currentQuestlog[id] and not IsPreQuestCompleted(id)
    end
end

local function AllAlternativesRestricted(ids, query)
    if not ids or not ids[1] then return end
    for _, id in ipairs(ids) do
        if not RestrictedPrerequisite(id, query) then return end
    end
    return true
end

local function InaccessiblePrerequisite(questId, query)
    local parent = query(questId, "parentQuest")
    if parent and parent > 0 and RestrictedPrerequisite(parent, query) then return parent end
    local single = query(questId, "preQuestSingle")
    if single and single[1] then
        if AllAlternativesRestricted(single, query) then return single[1] end
        return
    end
    local group = query(questId, "preQuestGroup")
    if not group then return end
    local alternatives = QuestieDB.GetQuestGroupPrerequisiteAlternatives(questId)
    if alternatives and not AllAlternativesRestricted(alternatives, query) then return end
    for _, signedId in ipairs(group) do
        local id = math.abs(signedId)
        if RestrictedPrerequisite(id, query) then
            local exclusive = signedId > 0 and query(id, "exclusiveTo")
            if not exclusive or not exclusive[1] or AllAlternativesRestricted(exclusive, query) then
                return id
            end
        end
    end
end

---@param requiredItemConditions table<number, {number, number}>
---@return boolean fulfilled
---@return number? itemId
---@return boolean? itemRequired
---@return number? requiredCount
function QuestieDB:IsRequiredItemConditionsFulfilled(requiredItemConditions)
    if not requiredItemConditions then
        return true
    end

    for _, condition in pairs(requiredItemConditions) do
        local signedItemId = condition[1]
        local requiredCount = condition[2] or 1
        local itemId = math.abs(signedItemId)
        local itemCount = GetItemCount(itemId)

        if signedItemId > 0 and itemCount < requiredCount then
            return false, itemId, true, requiredCount
        elseif signedItemId < 0 and itemCount >= requiredCount then
            return false, itemId, false, requiredCount
        end
    end

    return true
end

local ACORE_CONDITION_NAMES = {
    [ACORE_CONDITION_AURA] = "aura",
    [ACORE_CONDITION_ITEM] = "item",
    [ACORE_CONDITION_ZONE_ID] = "zone",
    [ACORE_CONDITION_REPUTATION_RANK] = "reputation rank",
    [ACORE_CONDITION_QUEST_REWARDED] = "rewarded quest",
    [ACORE_CONDITION_QUEST_TAKEN] = "active quest",
    [ACORE_CONDITION_QUEST_NONE] = "untaken quest",
    [ACORE_CONDITION_CLASS] = "class",
    [ACORE_CONDITION_ACHIEVEMENT] = "achievement",
    [ACORE_CONDITION_SPAWNMASK] = "spawn mask",
    [ACORE_CONDITION_AREA_ID] = "area",
    [ACORE_CONDITION_SPELL] = "spell",
    [ACORE_CONDITION_QUEST_COMPLETE] = "completed quest",
    [ACORE_CONDITION_DAILY_QUEST_DONE] = "daily quest completion",
    [ACORE_CONDITION_QUEST_STATE] = "quest state",
}

local function HasPlayerAura(spellId)
    for index = 1, 40 do
        local auraSpellId = select(11, UnitBuff("player", index))
        if not auraSpellId then
            break
        elseif auraSpellId == spellId then
            return true
        end
    end

    for index = 1, 40 do
        local auraSpellId = select(11, UnitDebuff("player", index))
        if not auraSpellId then
            break
        elseif auraSpellId == spellId then
            return true
        end
    end

    return false
end

local function IsAzerothCoreQuestRewarded(questId)
    -- AzerothCore's GetQuestRewardStatus intentionally returns false for
    -- ordinary repeatable quests. Daily completion has its own condition type.
    return not QuestieDB.IsRepeatable(questId) and IsQuestCompletedOnServer(questId)
end

local function GetAzerothCoreQuestStatusMask(questId)
    if QuestiePlayer.currentQuestlog[questId] then
        local questLogEntry = QuestLogCache.questLog_DO_NOT_MODIFY[questId]
        if questLogEntry and questLogEntry.isComplete == 1 then
            return ACORE_QUEST_STATUS_COMPLETE
        elseif questLogEntry and questLogEntry.isComplete == -1 then
            return ACORE_QUEST_STATUS_FAILED
        end

        return ACORE_QUEST_STATUS_IN_PROGRESS
    end

    if IsAzerothCoreQuestRewarded(questId) then
        return ACORE_QUEST_STATUS_REWARDED
    end

    return ACORE_QUEST_STATUS_NONE
end

---Converts the 3.3.5 client difficulty values to AzerothCore's zero-based
---Map::GetSpawnMode value. Dynamic raids expose size and normal/heroic mode
---as separate GetInstanceInfo return values.
---@return number spawnMode
local function GetAzerothCoreSpawnMode()
    local isInInstance, instanceType = IsInInstance()
    if not isInInstance then
        return 0
    end

    local _, _, difficulty, _, _, playerDifficulty, isDynamicInstance = GetInstanceInfo()
    difficulty = difficulty or 1

    if instanceType == "raid" and isDynamicInstance and (difficulty == 1 or difficulty == 2) then
        return difficulty - 1 + ((playerDifficulty or 0) * 2)
    end

    return math.max(difficulty - 1, 0)
end

---@param conditionType number
---@return boolean
local function IsAzerothCoreLocationConditionType(conditionType)
    return conditionType == ACORE_CONDITION_ZONE_ID or conditionType == ACORE_CONDITION_AREA_ID
end

---@param condition number[]
---@param ignoreLocationConditions boolean?
---@return boolean
local function IsAzerothCoreConditionFulfilled(condition, ignoreLocationConditions)
    local conditionType = condition[1]
    local value1 = condition[2]
    local value2 = condition[3]
    local value3 = condition[4]
    local isNegative = condition[5] == 1
    local fulfilled = false

    if ignoreLocationConditions and IsAzerothCoreLocationConditionType(conditionType) then
        return true
    end

    if conditionType == ACORE_CONDITION_AURA then
        fulfilled = HasPlayerAura(value1)
    elseif conditionType == ACORE_CONDITION_ITEM then
        fulfilled = GetItemCount(value1, value3 ~= 0) >= value2
    elseif conditionType == ACORE_CONDITION_ZONE_ID then
        fulfilled = QuestiePlayer:GetCurrentZoneId() == value1
    elseif conditionType == ACORE_CONDITION_REPUTATION_RANK then
        local standingId = QuestieReputation:GetFactionStandingId(value1)
        local rankMask = 2 ^ math.max((standingId or 4) - 1, 0)
        fulfilled = bitband(value2, rankMask) ~= 0
    elseif conditionType == ACORE_CONDITION_QUEST_REWARDED then
        fulfilled = IsAzerothCoreQuestRewarded(value1)
    elseif conditionType == ACORE_CONDITION_QUEST_TAKEN then
        fulfilled = GetAzerothCoreQuestStatusMask(value1) == ACORE_QUEST_STATUS_IN_PROGRESS
    elseif conditionType == ACORE_CONDITION_QUEST_NONE then
        fulfilled = GetAzerothCoreQuestStatusMask(value1) == ACORE_QUEST_STATUS_NONE
    elseif conditionType == ACORE_CONDITION_CLASS then
        fulfilled = QuestiePlayer.HasRequiredClass(value1)
    elseif conditionType == ACORE_CONDITION_ACHIEVEMENT then
        fulfilled = select(4, GetAchievementInfo(value1)) == true
    elseif conditionType == ACORE_CONDITION_SPAWNMASK then
        fulfilled = bitband(value1, 2 ^ GetAzerothCoreSpawnMode()) ~= 0
    elseif conditionType == ACORE_CONDITION_AREA_ID then
        fulfilled = QuestiePlayer:GetCurrentAreaId() == value1
    elseif conditionType == ACORE_CONDITION_SPELL then
        fulfilled = IsSpellKnown(value1)
    elseif conditionType == ACORE_CONDITION_QUEST_COMPLETE then
        fulfilled = GetAzerothCoreQuestStatusMask(value1) == ACORE_QUEST_STATUS_COMPLETE
    elseif conditionType == ACORE_CONDITION_DAILY_QUEST_DONE then
        fulfilled = (IsAzerothCoreDailyQuestComplete and IsAzerothCoreDailyQuestComplete(value1))
            or (Questie.db.char.daily and Questie.db.char.daily[value1] == true)
    elseif conditionType == ACORE_CONDITION_QUEST_STATE then
        fulfilled = bitband(value2, GetAzerothCoreQuestStatusMask(value1)) ~= 0
    end

    return isNegative and not fulfilled or (not isNegative and fulfilled)
end

---Evaluates AzerothCore's ConditionMgr grouping: conditions inside an
---ElseGroup are ANDed, while ElseGroups are ORed.
---@param questId number
---@param ignoreLocationConditions boolean?
---@return boolean fulfilled
---@return number[]? failedCondition
function QuestieDB:IsAzerothCoreAvailabilityConditionFulfilled(questId, ignoreLocationConditions)
    local groups = ACORE_QUEST_AVAILABILITY_CONDITIONS[questId]
    if not groups then
        return true
    end

    local lastFailedCondition
    for _, group in ipairs(groups) do
        local groupFulfilled = true
        for _, condition in ipairs(group) do
            if not IsAzerothCoreConditionFulfilled(condition, ignoreLocationConditions) then
                groupFulfilled = false
                lastFailedCondition = condition
                break
            end
        end

        if groupFulfilled then
            return true
        end
    end

    return false, lastFailedCondition
end

---@param questId number
---@return boolean
function QuestieDB:HasAzerothCoreLocationCondition(questId)
    if QuestieDB.acoreLocationConditionQuestIds[questId] then
        return true
    end

    for _, group in ipairs(ACORE_QUEST_AVAILABILITY_CONDITIONS[questId] or {}) do
        for _, condition in ipairs(group) do
            if IsAzerothCoreLocationConditionType(condition[1]) then
                return true
            end
        end
    end

    return false
end

---Evaluates a quest's availability expression for a specific starter spawn
---zone. AREAID conditions are mapped to their parent zone because Questie's
---NPC spawn tables are keyed by parent zone rather than exact subzone.
---@param questId number
---@param spawnZoneId number
---@return boolean
function QuestieDB:IsAzerothCoreAvailabilityConditionFulfilledForSpawnZone(questId, spawnZoneId)
    if not QuestieDB:HasAzerothCoreLocationCondition(questId) then
        return true
    end

    local groups = ACORE_QUEST_AVAILABILITY_CONDITIONS[questId]
    local subZoneToParentZone = ZoneDB.private and ZoneDB.private.subZoneToParentZone

    for _, group in ipairs(groups) do
        local groupFulfilled = true

        for _, condition in ipairs(group) do
            local conditionType = condition[1]
            if IsAzerothCoreLocationConditionType(conditionType) then
                local requiredZoneId = condition[2]
                if conditionType == ACORE_CONDITION_AREA_ID and subZoneToParentZone then
                    requiredZoneId = subZoneToParentZone[requiredZoneId] or requiredZoneId
                end

                local fulfilled = spawnZoneId == requiredZoneId
                if condition[5] == 1 then
                    fulfilled = not fulfilled
                end

                if not fulfilled then
                    groupFulfilled = false
                    break
                end
            elseif not IsAzerothCoreConditionFulfilled(condition) then
                groupFulfilled = false
                break
            end
        end

        if groupFulfilled then
            return true
        end
    end

    return false
end

function QuestieDB:InitializeAzerothCoreAvailabilityConditionIndexes()
    QuestieDB.acoreAuraConditionQuestIds = {}
    QuestieDB.acoreLocationConditionQuestIds = {}

    for questId in pairs(starterAccess) do
        QuestieDB.requiredItemConditionQuestIds[questId] = true
    end
    for questId, groups in pairs(ACORE_QUEST_AVAILABILITY_CONDITIONS) do
        for _, group in ipairs(groups) do
            for _, condition in ipairs(group) do
                if condition[1] == ACORE_CONDITION_ITEM then
                    QuestieDB.requiredItemConditionQuestIds[questId] = true
                elseif condition[1] == ACORE_CONDITION_AURA then
                    QuestieDB.acoreAuraConditionQuestIds[questId] = true
                elseif condition[1] == ACORE_CONDITION_ZONE_ID
                    or condition[1] == ACORE_CONDITION_AREA_ID
                then
                    QuestieDB.acoreLocationConditionQuestIds[questId] = true
                end
            end
        end
    end
end

---@param questId number
---@return string stateKey
function QuestieDB:GetAvailabilityItemConditionState(questId)
    local states = {}
    local starter = starterAccess[questId]
    if starter then
        states[1] = GetItemCount(starter[1]) > 0 and "1" or "0"
    end
    local requiredItemConditions = QuestieDB.QueryQuestSingle(questId, "requiredItemConditions")
    for _, condition in ipairs(requiredItemConditions or {}) do
        local signedItemId = condition[1]
        local itemCount = GetItemCount(math.abs(signedItemId))
        local requiredCount = condition[2] or 1
        local fulfilled = signedItemId > 0 and itemCount >= requiredCount
            or signedItemId < 0 and itemCount < requiredCount
        states[#states + 1] = fulfilled and "1" or "0"
    end

    for _, group in ipairs(ACORE_QUEST_AVAILABILITY_CONDITIONS[questId] or {}) do
        for _, condition in ipairs(group) do
            if condition[1] == ACORE_CONDITION_ITEM then
                states[#states + 1] = IsAzerothCoreConditionFulfilled(condition) and "1" or "0"
            end
        end
    end

    return table.concat(states)
end

---@param condition number[]?
---@return string
function QuestieDB:GetAzerothCoreAvailabilityConditionDescription(condition)
    if not condition then
        return "unknown AzerothCore condition"
    end

    local conditionName = ACORE_CONDITION_NAMES[condition[1]] or ("condition " .. tostring(condition[1]))
    local negativeText = condition[5] == 1 and "negative " or ""
    return negativeText .. conditionName .. " " .. tostring(condition[2])
end

---@param questId number
---@param debugPrint boolean? -- if true, IsDoable will print conclusions to debug channel
---@param ignoreAcoreLocationConditions boolean? -- map pins filter these conditions per starter spawn
---@param questLogQuestIds table<QuestId, boolean>? -- client log snapshot valid only until the caller yields
---@param ignoreManuallyHidden boolean? -- questgiver dialogs still list manually hidden quests
---@return boolean
function QuestieDB.IsDoable(questId, debugPrint, ignoreAcoreLocationConditions, questLogQuestIds, ignoreManuallyHidden)

    --!  Before changing any logic in QuestieDB.IsDoable, make sure
    --!  to mirror the same logic to QuestieDB.IsDoableVerbose!

    -- IsDoable determines if the player is currently eligible for
    -- a quest, and returns that result as true/false in order to
    -- programmatically show/hide quests and determine further logic.

    -- IsDoableVerbose does the same logic, but returns human-readable
    -- explanations as a string for display in the UI.

    -- These functions are maintained separately for performance,
    -- because IsDoable is often called in a loop through every
    -- quest in the DB in order to update icons, while
    -- IsDoableVerbose is only called manually by the user.

    local completedQuests = Questie.db.char.complete
    local currentQuestlog = QuestiePlayer.currentQuestlog
    local queryRequirements = QuestieDB.QueryQuestSingle
    if queryRequirements == questRequirementQuerySource then queryRequirements = questRequirementQuery end

    -- These are localized in the init function
    if completedQuests[questId] then
        if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Quest " .. questId .. " is already finished!") end
        return false
    end

    -- Blacklisted quests
    if QuestieCorrectionshiddenQuests[questId] then
        if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Quest " .. questId .. " is hidden automatically!") end
        return false
    end

    -- Only present in IsDoable, not IsDoableVerbose
    if not ignoreManuallyHidden and Questiedbcharhidden[questId] then
        if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Quest " .. questId .. " is hidden manually!") end
        return false
    end

    -- The snapshot preserves the live membership check used by IsDoableVerbose.
    -- Callers outside an availability batch still query the client directly.
    local isOnQuest
    if questLogQuestIds then
        isOnQuest = questLogQuestIds[questId] == true
    else
        isOnQuest = C_QuestLog.IsOnQuest(questId) == true
    end
    if isOnQuest then
        if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Quest " .. questId .. " is eligible because Player is on the quest!") end
        return true
    end

    if QuestieServer:GetQuestAvailabilityState(questId) == false then
        if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Quest " .. questId .. " is unavailable in the current server state") end
        return false
    end

    if QuestieEvent:IsEventQuest(questId) and not QuestieEvent:IsEventActiveForQuest(questId) then
        if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Event quest " .. questId .. " is not active") end
        return false
    end

    if RestrictedStarter(questId, queryRequirements, true) then return false end

    if QuestieDB.activeChildQuests[questId] then -- The parent quest is active, so this quest is doable
        if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Quest " .. questId .. " is eligible because it's a child quest and the parent is active!") end
        return true
        -- this scenario actually returns true, so it skips the rest of the later checks, because
        -- if we're on the parent quest then we implicitly know all other requirements are met
    end

    local requiredRaces = queryRequirements(questId, "requiredRaces")
    if (requiredRaces and not checkRace[requiredRaces]) then
        QuestieDB.autoBlacklist[questId] = "race"
        if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Race requirement not fulfilled for quest " .. questId) end
        return false
    end

    -- Check the preQuestSingle field where just one of the required quests has to be complete for a quest to show up
    local preQuestSingle = queryRequirements(questId, "preQuestSingle")
    if preQuestSingle then
        local isPreQuestSingleFulfilled = QuestieDB:IsPreQuestSingleFulfilled(preQuestSingle)
        if not isPreQuestSingleFulfilled then
            if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Pre-quest requirement not fulfilled for quest " .. questId) end
            return false
        end
    end

    local requiredClasses = queryRequirements(questId, "requiredClasses")
    if (requiredClasses and not checkClass[requiredClasses]) then
        QuestieDB.autoBlacklist[questId] = "class"
        if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Class requirement not fulfilled for quest " .. questId) end
        return false
    end

    local requiredMinRep = queryRequirements(questId, "requiredMinRep")
    local requiredMaxRep = queryRequirements(questId, "requiredMaxRep")
    if (requiredMinRep or requiredMaxRep) then
        local aboveMinRep, hasMinFaction, belowMaxRep, hasMaxFaction = QuestieReputation:HasFactionAndReputationLevel(requiredMinRep, requiredMaxRep)
        if (not ((aboveMinRep and hasMinFaction) and (belowMaxRep and hasMaxFaction))) then
            --- If we haven't got the faction for min or max we blacklist it
            if not (aboveMinRep and belowMaxRep) then
                QuestieDB.autoBlacklist[questId] = "rep"
            end

            if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Player does not meet reputation requirements for quest " .. questId) end
            return false
        end
    end

    local requiredSkill = queryRequirements(questId, "requiredSkill")
    if (requiredSkill) then
        local hasProfession, hasSkillLevel = QuestieProfessions:HasProfessionAndSkillLevel(requiredSkill)
        if (not (hasProfession and hasSkillLevel)) then
            --? We haven't got the profession so we blacklist it.
            if(not hasProfession) then
                QuestieDB.autoBlacklist[questId] = "skill"
            end

            if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Player does not meet profession requirements for quest " .. questId) end
            return false
        end
    end

    local requiredRanks = queryRequirements(questId, "requiredRanks")
    if (requiredRanks) then
        local hasProfession, hasRankLevel = QuestieProfessions:HasProfessionAndRankLevel(requiredRanks)
        if (not (hasProfession and hasRankLevel)) then
            --? We haven't got the profession so we blacklist it.
            if(not hasProfession) then
                QuestieDB.autoBlacklist[questId] = "rank"
            end

            if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Player does not have profession rank for quest " .. questId) end
            return false
        end
    end

    --? preQuestGroup and preQuestSingle are mutualy exclusive to eachother and preQuestSingle is more prevalent
    --? Only try group if single does not exist.
    if not preQuestSingle then
        -- Check the preQuestGroup field where every required quest has to be complete for a quest to show up
        local preQuestGroup = queryRequirements(questId, "preQuestGroup")
        if preQuestGroup then
            local isPreQuestGroupFulfilled = IsQuestGroupPrerequisiteFulfilled(questId, preQuestGroup)
            if not isPreQuestGroupFulfilled then
                if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Group pre-quest requirement not fulfilled for quest " .. questId) end
                return false
            end
        end
    end

    local parentQuest = queryRequirements(questId, "parentQuest")
    if parentQuest and parentQuest ~= 0 then
        if not currentQuestlog[parentQuest] then
            if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Quest " .. questId .. " has an inactive parent quest") end
            return false
        end
    end

    local nextQuestInChain = queryRequirements(questId, "nextQuestInChain")
    if nextQuestInChain and nextQuestInChain ~= 0 then
        if completedQuests[nextQuestInChain] or currentQuestlog[nextQuestInChain] then
            if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Follow up quests already completed or in the quest log for quest " .. questId) end
            return false
        end
    end

    -- Check if a quest which is exclusive to the current has already been completed or accepted
    -- If yes the current quest can't be accepted
    local ExclusiveQuestGroup = queryRequirements(questId, "exclusiveTo")
    if ExclusiveQuestGroup then -- fix (DO NOT REVERT, tested thoroughly)
        for _, v in pairs(ExclusiveQuestGroup) do
            if completedQuests[v] or currentQuestlog[v] then
                if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Player has completed a quest exclusive with quest " .. questId) end
                return false
            end
        end
    end

    local requiredSpecialization = queryRequirements(questId, "requiredSpecialization")
    if (requiredSpecialization) and (requiredSpecialization > 0) then
        local hasSpecialization = QuestieProfessions:HasSpecialization(requiredSpecialization)
        if (not hasSpecialization) then
            if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Player does not meet profession specialization requirements for quest " .. questId) end
            return false
        end
    end

    local requiredSpell = queryRequirements(questId, "requiredSpell")
    if (requiredSpell) and (requiredSpell ~= 0) then
        local hasSpell = IsSpellKnown(math.abs(requiredSpell))
        if (requiredSpell > 0) and (not hasSpell) then --if requiredSpell is positive, we make the quest unavailable if the player does NOT have the spell
            if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Player does not meet learned spell requirements for quest " .. questId) end
            return false
        elseif (requiredSpell < 0) and hasSpell then --if requiredSpell is negative, we make the quest unavailable if the player DOES  have the spell
            if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Player does not meet unlearned spell requirements for quest " .. questId) end
            return false
        end
    end

    local requiredItemConditions = queryRequirements(questId, "requiredItemConditions")
    if requiredItemConditions then
        QuestieDB.requiredItemConditionQuestIds[questId] = true
        local itemConditionsFulfilled = QuestieDB:IsRequiredItemConditionsFulfilled(requiredItemConditions)
        if not itemConditionsFulfilled then
            if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Player does not meet item requirements for quest " .. questId) end
            return false
        end
    end

    local acoreConditionsFulfilled = QuestieDB:IsAzerothCoreAvailabilityConditionFulfilled(questId, ignoreAcoreLocationConditions)
    if not acoreConditionsFulfilled then
        if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Player does not meet AzerothCore availability conditions for quest " .. questId) end
        return false
    end

    -- Check and see if the Quest requires an achievement before showing as available
    if _QuestieDB:CheckAchievementRequirements(questId) == false then
        if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Player does not meet achievement requirements for quest " .. questId) end
        return false
    end

    -- Check if this quest is a breadcrumb
    local breadcrumbForQuestId = queryRequirements(questId, "breadcrumbForQuestId")
    if breadcrumbForQuestId and breadcrumbForQuestId ~= 0 then
        -- Check the target quest of this breadcrumb
        if completedQuests[breadcrumbForQuestId] or currentQuestlog[breadcrumbForQuestId] then
            if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Target of breadcrumb quest already completed or in the quest log for quest " .. questId) end
            return false
        end
        -- The next case is commented out since it's not a valid check to have. Breadcrumbs to the same quest are not always exclusive to each other
        --[[ Check if the other breadcrumbs are active
        local otherBreadcrumbs = queryRequirements(breadcrumbForQuestId, "breadcrumbs")
        for _, breadcrumbId in ipairs(otherBreadcrumbs or {}) do -- TODO: Remove `or {}` when we have a validation for the breadcrumb data
            if breadcrumbId ~= questId and currentQuestlog[breadcrumbId] then
                if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Alternative breadcrumb quest in the quest log for quest " .. questId) end
                return false
            end
        end]]
    end

    -- Check if this quest has active breadcrumbs
    local breadcrumbs = queryRequirements(questId, "breadcrumbs")
    if breadcrumbs then
        for _, breadcrumbId in ipairs(breadcrumbs) do
            if currentQuestlog[breadcrumbId] then
                if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Breadcrumb quest " .. breadcrumbId .. " in the quest log for quest " .. questId) end
                return false
            end
        end
    end

    -- Check if this quest has a quest that disables it while in quest log
    local disabledByQuest = queryRequirements(questId, "disabledByQuest")
    if disabledByQuest and disabledByQuest ~= 0 then
        if QuestiePlayer.currentQuestlog[disabledByQuest] then
            if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Disabling quest " .. disabledByQuest .. " in the quest log for quest " .. questId) end
            return false
        end
    end

    -- Check if this quest is not detected as active from the NPC/object itself
    if DailyQuests.ShouldBeHidden(questId, completedQuests, currentQuestlog) then
        if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Daily quest " .. questId .. " is not active") end
        return false
    end

    if QuestieDB.IsDailyQuest(questId) and DailyQuests:IsAtDailyQuestLimit() then
        if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Daily quest " .. questId .. " is unavailable because daily quest limit is reached") end
        return false
    end

    -- Check if this quest is visible until you turn in a certain quest
    local availableUntilCompleted = queryRequirements(questId, "availableUntilCompleted")
    if availableUntilCompleted and availableUntilCompleted ~= 0 then
        if completedQuests[availableUntilCompleted] then
            if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Quest " .. questId .. " is not available because " .. availableUntilCompleted .. " has been turned in!") end
            return false
        end
    end

    -- Check if this quest is visible if you have a certain quest in log or turned in (slightly different to preQuestSingle)
    -- In order to not mess with the existing logic for preQuestSingle, this field must be accompanied by preQuestSingle
    local availableStartingWith = queryRequirements(questId, "availableStartingWith")
    if availableStartingWith and availableStartingWith ~= 0 then
        if not completedQuests[availableStartingWith] and not currentQuestlog[availableStartingWith] then
            if debugPrint then Questie.Debug(Questie.DEBUG_SPAM, "[QuestieDB.IsDoable] Quest " .. questId .. " is not available because " .. availableStartingWith .. " is not active/turned in!") end
            return false
        end
    end

    return true
end

---@param questId number
---@param debugPrint boolean? -- if true, IsDoable will print conclusions to debug channel
---@param returnText boolean? -- if true, IsDoable will return plaintext explanation instead of true/false
---@param returnBrief boolean? -- if true and returnText is true, IsDoable will return a very brief explanation instead of a verbose one
---@return boolean
function QuestieDB.IsDoableVerbose(questId, debugPrint, returnText, returnBrief)

    --!  Before changing any logic in QuestieDB.IsDoable, make sure
    --!  to mirror the same logic to QuestieDB.IsDoableVerbose!

    -- IsDoable determines if the player is currently eligible for
    -- a quest, and returns that result as true/false in order to
    -- programmatically show/hide quests and determine further logic.

    -- IsDoableVerbose does the same logic, but returns human-readable
    -- explanations as a string for display in the UI.

    -- These functions are maintained separately for performance,
    -- because IsDoable is often called in a loop through every
    -- quest in the DB in order to update icons, while
    -- IsDoableVerbose is only called manually by the user.

    local completedQuests = Questie.db.char.complete
    local currentQuestlog = QuestiePlayer.currentQuestlog
    local queryRequirements = QuestieDB.QueryQuestSingle
    if queryRequirements == questRequirementQuerySource then queryRequirements = questRequirementQuery end
    local DoableStates = QuestieDB.DoableStates
    local HIDE_ON_MAP = QuestieQuestBlacklist.HIDE_ON_MAP

    local function _HasItemInBags(itemId)
        return GetItemCount(itemId) > 0
    end

    local function _HasKnownItemStartSource(itemId)
        local npcDrops = QuestieDB.QueryItemSingle(itemId, "npcDrops")
        if npcDrops and next(npcDrops) then
            return true
        end

        local objectDrops = QuestieDB.QueryItemSingle(itemId, "objectDrops")
        if objectDrops and next(objectDrops) then
            return true
        end

        return false
    end

    -- Completed quests
    if completedQuests[questId] then
        if returnText and returnBrief then
            return l10n("Unavailable")..l10n(": ")..l10n("Already complete"), false, DoableStates.COMPLETED -- we return false here as we don't want to show it as label when completed in QBZ/QBF
        elseif returnText then
            return "Player has already completed quest " .. questId .. "!", false, DoableStates.COMPLETED
        end
    end

    -- The player has this quest in the quest log
    if C_QuestLog.IsOnQuest(questId) == true then
        local msg = "Quest " .. questId .. " is active"
        if returnText and returnBrief then
            return l10n("Available")..l10n(": ")..l10n("Player is on quest"), false, DoableStates.QUEST_LOG
        elseif returnText and not returnBrief then
            return msg, false, DoableStates.QUEST_LOG
        end
    end

    if C_QuestLog.IsOnQuest(questId) ~= true and QuestieServer:IsQuestDisabled(questId) then
        if returnText and returnBrief then
            return l10n("Unavailable") .. l10n(": ") .. "Disabled by server", true, DoableStates.SERVER_DISABLED
        elseif returnText then
            return "Quest " .. questId .. " is disabled by the server", true, DoableStates.SERVER_DISABLED
        end
    end

    if QuestieServer:IsQuestConditionRestricted(questId) then
        if returnText and returnBrief then
            return l10n("Unavailable") .. l10n(": ") .. "Server quest conditions not met", true, DoableStates.ACORE_CONDITION
        elseif returnText then
            return "Quest " .. questId .. " is unavailable because server quest conditions are not met",
                true, DoableStates.ACORE_CONDITION
        end
    end

    if C_QuestLog.IsOnQuest(questId) ~= true and QuestieServer:IsICCQuestActive(questId) == false then
        if returnText and returnBrief then
            return l10n("Unavailable") .. l10n(": ") .. "ICC weekly quest inactive", true, DoableStates.MISSING_DAILY
        elseif returnText then
            return "Quest " .. questId .. " is unavailable under this ICC instance's weekly selection, difficulty or unlock rules",
                true, DoableStates.MISSING_DAILY
        end
    end

    if C_QuestLog.IsOnQuest(questId) ~= true and QuestieServer:IsWintergraspQuestActive(questId) == false then
        if returnText and returnBrief then
            return l10n("Unavailable") .. l10n(": ") .. "Wintergrasp quest inactive", true, DoableStates.MISSING_DAILY
        elseif returnText then
            return "Quest " .. questId .. " is unavailable under Wintergrasp's faction/pool rules", true, DoableStates.MISSING_DAILY
        end
    end

    if C_QuestLog.IsOnQuest(questId) ~= true and QuestieServer:IsPooledQuestActive(questId) == false then
        if returnText and returnBrief then
            return l10n("Unavailable") .. l10n(": ") .. "Not selected by server", true, DoableStates.MISSING_DAILY
        elseif returnText then
            return "Quest " .. questId .. " is not selected by the server quest pool", true, DoableStates.MISSING_DAILY
        end
    end

    -- Automatically blacklisted quests by Questie. These are localized in the init function
    if QuestieCorrectionshiddenQuests[questId] and QuestieCorrectionshiddenQuests[questId] ~= HIDE_ON_MAP then
        local msg = "Quest " .. questId .. " is hidden automatically"
        local msgevent = "Quest " .. questId .. " is unavailable because the world event is inactive"
        if QuestieEvent.IsServerQuestActive(questId) == false or (QuestieEvent:IsEventQuest(questId) and not QuestieEvent:IsEventActiveForQuest(questId)) then
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Event inactive"), true, DoableStates.EVENT_INACTIVE
            elseif returnText and not returnBrief then
                return msgevent, true, DoableStates.EVENT_INACTIVE
            end
        end
        if returnText and returnBrief then
            return l10n("Unknown")..l10n(": ")..l10n("Automatically blacklisted"), true, DoableStates.BLACKLISTED
        elseif returnText and not returnBrief then
            return msg, true, DoableStates.BLACKLISTED
        end
    end

    if QuestieEvent:IsEventQuest(questId) and not QuestieEvent:IsEventActiveForQuest(questId) then
        local msg = "Quest " .. questId .. " is unavailable because the world event is inactive"
        if returnText and returnBrief then
            return l10n("Unavailable")..l10n(": ")..l10n("Event inactive"), true, DoableStates.EVENT_INACTIVE
        elseif returnText and not returnBrief then
            return msg, true, DoableStates.EVENT_INACTIVE
        end
    end

    -- AQ War Effort quests (one-time world event that has ended for all realms)
    if QuestieQuestBlacklist.AQWarEffortQuests[questId] then
        if returnText and returnBrief then
            return l10n("Unavailable")..l10n(": ")..l10n("Event inactive"), true, DoableStates.EVENT_INACTIVE
        elseif returnText then
            return "AQ event quest " .. questId .. " is not active", true, DoableStates.EVENT_INACTIVE
        end
    end

    -- Scourge Invasion quests (Acore worldstate event)
    if QuestieQuestBlacklist.ScourgeInvasionQuests[questId] and QuestieEvent.IsServerQuestActive(questId) ~= true then
        if returnText and returnBrief then
            return l10n("Unavailable")..l10n(": ")..l10n("Event inactive"), true, DoableStates.EVENT_INACTIVE
        elseif returnText then
            return "Scourge Invasion quest " .. questId .. " is not active", true, DoableStates.EVENT_INACTIVE
        end
    end

    -- Check character race
    local requiredRaces = queryRequirements(questId, "requiredRaces")
    if (requiredRaces and not checkRace[requiredRaces]) then
        local requirementLabel = "Race requirement"
        if requiredRaces == QuestieDB.raceKeys.ALL_ALLIANCE or requiredRaces == QuestieDB.raceKeys.ALL_HORDE then
            requirementLabel = "Faction requirement"
        end
        local msg = requirementLabel .. " not fulfilled for quest " .. questId
        if returnText and returnBrief then
            return l10n("Unavailable")..l10n(": ")..l10n(requirementLabel), true, DoableStates.WRONG_RACE
        elseif returnText and not returnBrief then
            return msg, true, DoableStates.WRONG_RACE
        end
    end

    -- Check character class
    local requiredClasses = queryRequirements(questId, "requiredClasses")
    if (requiredClasses and not checkClass[requiredClasses]) then
        QuestieDB.autoBlacklist[questId] = "class"
        local msg = "Class requirement not fulfilled for quest " .. questId
        if returnText and returnBrief then
            return l10n("Unavailable")..l10n(": ")..l10n("Class requirement"), true, DoableStates.WRONG_CLASS
        elseif returnText and not returnBrief then
            return msg, true, DoableStates.WRONG_CLASS
        end
    end

    local starter = RestrictedStarter(questId, queryRequirements)
    if starter then
        local label = starter[3] and l10n("Starter item mailed to") or l10n("Starter item drops for")
        return l10n("Unavailable") .. l10n(": ") .. label .. l10n(": ") .. QuestieLib:GetRaceString(starter[2]),
            true, DoableStates.INACCESSIBLE_SOURCE
    end
    -- Map eligibility already rejects unmet prerequisites. Journey also needs
    -- to distinguish a permanent restriction from an unfinished prerequisite.
    local blocked = InaccessiblePrerequisite(questId, queryRequirements)
    if blocked then
        local races = queryRequirements(blocked, "requiredRaces")
        local label, value
        if races and not checkRace[races] then
            local faction = races == QuestieDB.raceKeys.ALL_ALLIANCE or races == QuestieDB.raceKeys.ALL_HORDE
            label = faction and l10n("Required Faction") or l10n("Required Race")
            value = QuestieLib:GetRaceString(races)
        else
            label, value = l10n("Required Class"), QuestieLib:GetClassString(queryRequirements(blocked, "requiredClasses"))
        end
        return l10n("Unavailable") .. l10n(": ") .. l10n("Prerequisite") .. " " .. blocked .. " ("
            .. label .. l10n(": ") .. value .. ")", true, DoableStates.INACCESSIBLE_SOURCE
    end

    if QuestieDB.activeChildQuests[questId] then -- The parent quest is active, so this quest is doable
        local msg = "Quest " .. questId .. " is available because it's a child quest, the parent is active and conditions are met"
        if returnText and returnBrief then
            return l10n("Available")..l10n(": ")..l10n("Parent active"), false, DoableStates.PARENT_ACTIVE
        elseif returnText and not returnBrief then
            return msg, false, DoableStates.PARENT_ACTIVE
        end
    end

    -- Check if this quest has a quest that disables it while in quest log
    local disabledByQuest = queryRequirements(questId, "disabledByQuest")
    if disabledByQuest and disabledByQuest ~= 0 then
        if currentQuestlog[disabledByQuest] then
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Disabling quest is active"), true, DoableStates.DISABLED_BY
            elseif returnText and not returnBrief then
                return "Disabling quest " .. disabledByQuest .. " is in the quest log for quest " .. questId, true, DoableStates.DISABLED_BY
            end
        end
    end

    -- Check if this quest is visible until you turn in a certain quest
    local availableUntilCompleted = queryRequirements(questId, "availableUntilCompleted")
    if availableUntilCompleted and availableUntilCompleted ~= 0 then
        if completedQuests[availableUntilCompleted] then
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Disabling quest already turned in"), true, DoableStates.DISABLING_QUEST_COMPLETED
            elseif returnText and not returnBrief then
                return "Quest " .. questId .. " is not available because " .. availableUntilCompleted .. " has been turned in", true, DoableStates.DISABLING_QUEST_COMPLETED
            end
        end
    end

    -- Check if a quest which is exclusive to the current has already been completed or accepted
    -- If yes the current quest can't be accepted
    local ExclusiveQuestGroup = queryRequirements(questId, "exclusiveTo")
    if ExclusiveQuestGroup then -- fix (DO NOT REVERT, tested thoroughly)
        for _, v in pairs(ExclusiveQuestGroup) do
            if completedQuests[v] then
                local msg = "Quest " .. questId .. " is unavailable because exclusive quest " .. v .. " is completed"
                if returnText and returnBrief then
                    return l10n("Unavailable")..l10n(": ")..l10n("Exclusive quest completed"), true, DoableStates.EXCLUSIVE_COMPLETED
                elseif returnText and not returnBrief then
                    return msg, true, DoableStates.EXCLUSIVE_COMPLETED
                end
            elseif currentQuestlog[v] then
                local msg = "Quest " .. questId .. " is unavailable because exclusive quest " .. v .. " is in the quest log"
                if returnText and returnBrief then
                    return l10n("Unavailable")..l10n(": ")..l10n("Exclusive quest in quest log"), true, DoableStates.EXCLUSIVE_IN_QUEST_LOG
                elseif returnText and not returnBrief then
                    return msg, true, DoableStates.EXCLUSIVE_IN_QUEST_LOG
                end
            end
        end
    end

    -- Check profession requirements
    local requiredSkill = queryRequirements(questId, "requiredSkill")
    local requiredRanks = queryRequirements(questId, "requiredRanks")
    -- Until then these two should be mutually exclusive
    -- TODO: if we find a quest that has both requiredSkill and requiredRanks we need to be able to return correct message
    if (requiredSkill) then
        local hasProfession, hasSkillLevel = QuestieProfessions:HasProfessionAndSkillLevel(requiredSkill)
        if not hasProfession then
            local msg = "Profession missing for quest " .. questId
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Profession missing"), true, DoableStates.PROFESSION_MISSING
            elseif returnText and not returnBrief then
                return msg, true, DoableStates.PROFESSION_MISSING
            end
        elseif not hasSkillLevel then
            local msg = "Player does not have required profession skill for quest " .. questId
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Profession skill"), true, DoableStates.PROFESSION_SKILL
            elseif returnText and not returnBrief then
                return msg, true, DoableStates.PROFESSION_SKILL
            end
        end
    end
    if (requiredRanks) then
        local hasProfession, hasRankLevel = QuestieProfessions:HasProfessionAndRankLevel(requiredRanks)
        if not hasProfession then
            local msg = "Profession missing for quest " .. questId
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Profession missing"), true, DoableStates.PROFESSION_MISSING
            elseif returnText and not returnBrief then
                return msg, true, DoableStates.PROFESSION_MISSING
            end
        elseif not hasRankLevel then
            local msg = "Player does not have required profession rank for quest " .. questId
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Profession rank"), true, DoableStates.PROFESSION_RANK
            elseif returnText and not returnBrief then
                return msg, true, DoableStates.PROFESSION_RANK
            end
        end
    end

    -- Check profession specialization requirements
    local requiredSpecialization = queryRequirements(questId, "requiredSpecialization")
    if (requiredSpecialization) and (requiredSpecialization > 0) then
        local hasSpecialization = QuestieProfessions:HasSpecialization(requiredSpecialization)
        if (not hasSpecialization) then
            local msg = "Player does not meet profession specialization requirements for quest " .. questId
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Profession specialization requirement"), true, DoableStates.PROFESSION_SPECIALIZATION
            elseif returnText and not returnBrief then
                return msg, true, DoableStates.PROFESSION_SPECIALIZATION
            end
        end
    end

    -- Check if the character is higher than the quest allows
    local requiredMaxLevel = queryRequirements(questId, "requiredMaxLevel")
    if (requiredMaxLevel and requiredMaxLevel ~= 0 and (UnitLevel("player") > requiredMaxLevel)) then
        local msg = "Player level is too high for quest " .. questId
        if returnText and returnBrief then
            return l10n("Unavailable")..l10n(": ")..l10n("Level too high"), true, DoableStates.LEVEL_TOO_HIGH
        elseif returnText and not returnBrief then
            return msg, true, DoableStates.LEVEL_TOO_HIGH
        end
    end

    -- only present in verbose.
    -- IsDoable has its own logic that varies based on player settings for quest visibility
    local requiredLevel = QuestieDB.GetQuestMinLevel(questId, queryRequirements)
    if (requiredLevel and (UnitLevel("player") < requiredLevel)) then
        local msg = "Player level is too low for quest " .. questId
        if returnText and returnBrief then
            return l10n("Unavailable")..l10n(": ")..l10n("Level too low"), true, DoableStates.LEVEL_TOO_LOW
        elseif returnText and not returnBrief then
            return msg, true, DoableStates.LEVEL_TOO_LOW
        end
    end

    -- Check if this quest is a breadcrumb
    local breadcrumbForQuestId = queryRequirements(questId, "breadcrumbForQuestId")
    if breadcrumbForQuestId and breadcrumbForQuestId ~= 0 then
        -- Check the follow up quest of this breadcrumb
        if completedQuests[breadcrumbForQuestId] or currentQuestlog[breadcrumbForQuestId] then
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Follow up quest active or completed"), true, DoableStates.BREADCRUMB_FOLLOWUP
            elseif returnText and not returnBrief then
                return "Follow up of breadcrumb quest " .. breadcrumbForQuestId .. " already completed or in the quest log for quest " .. questId, true, DoableStates.BREADCRUMB_FOLLOWUP
            end
        end
        -- The next case is commented out since it's not a valid check to have. Breadcrumbs to the same quest are not always exclusive to eachother
        --[[ Check if the other breadcrumbs are active
        local otherBreadcrumbs = queryRequirements(breadcrumbForQuestId, "breadcrumbs")
        for _, breadcrumbId in ipairs(otherBreadcrumbs or {}) do
            if breadcrumbId ~= questId and currentQuestlog[breadcrumbId] then
                if returnText and returnBrief then
                    return l10n("Unavailable")..l10n(": ")..l10n("Another breadcrumb is active"), true, DoableStates.EXCLUSIVE_BREADCRUMB
                elseif returnText and not returnBrief then
                    return "Alternative breadcrumb quest " .. breadcrumbId .." in the quest log for quest " .. questId, true, DoableStates.EXCLUSIVE_BREADCRUMB
                end
            end
        end]]
    end

    -- Check reputation requirements
    local requiredMinRep = queryRequirements(questId, "requiredMinRep")
    local requiredMaxRep = queryRequirements(questId, "requiredMaxRep")
    if (requiredMinRep or requiredMaxRep) then
        local aboveMinRep, hasMinFaction, belowMaxRep, hasMaxFaction = QuestieReputation:HasFactionAndReputationLevel(requiredMinRep, requiredMaxRep)
        -- Below reputation requirement
        if not (aboveMinRep and hasMinFaction) then
            local msg = "Reputation too low for quest " .. questId
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Reputation too low"), true, DoableStates.MISSING_REPUTATION
            elseif returnText and not returnBrief then
                return msg, true, DoableStates.MISSING_REPUTATION
            end
        end
        -- Above reputation requirement
        if not (belowMaxRep and hasMaxFaction) then
            local msg = "Reputation too high for quest " .. questId
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Reputation too high"), true, DoableStates.EXCEED_REPUTATION
            elseif returnText and not returnBrief then
                return msg, true, DoableStates.EXCEED_REPUTATION
            end
        end
    end

    -- Check the preQuestSingle field where just one of the required quests has to be complete for a quest to show up
    local preQuestSingle = queryRequirements(questId, "preQuestSingle")
    if preQuestSingle then
        local isPreQuestSingleFulfilled = QuestieDB:IsPreQuestSingleFulfilled(preQuestSingle)
        if not isPreQuestSingleFulfilled then
            -- A sole prerequisite can itself be locked out. Check fulfillment first:
            -- rewarded repeatables may be absent from the normal completion table.
            if returnText and #preQuestSingle == 1 then
                local exclusives = queryRequirements(preQuestSingle[1], "exclusiveTo")
                for _, exclusiveId in ipairs(exclusives or {}) do
                    local reason, label, status
                    if completedQuests[exclusiveId] then
                        reason, label, status = DoableStates.EXCLUSIVE_COMPLETED, "Exclusive quest completed", "completed"
                    elseif currentQuestlog[exclusiveId] then
                        reason, label, status = DoableStates.EXCLUSIVE_IN_QUEST_LOG, "Exclusive quest in quest log", "in the quest log"
                    end
                    if reason then
                        if returnBrief then
                            return l10n("Unavailable")..l10n(": ")..l10n(label), true, reason
                        end
                        return "Quest " .. questId .. " is unavailable because prerequisite " .. preQuestSingle[1] .. " is blocked by exclusive quest " .. exclusiveId .. " (" .. status .. ")", true, reason
                    end
                end
            end
            local msg = "Pre-quest requirement not fulfilled for quest " .. questId
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Incomplete pre-quest"), true, DoableStates.NO_PREQUESTSINGLE
            elseif returnText and not returnBrief then
                return msg, true, DoableStates.NO_PREQUESTSINGLE
            end
        end
    end

    -- Check the preQuestGroup field where every required quest has to be complete for a quest to show up
    local preQuestGroup = queryRequirements(questId, "preQuestGroup")
    if preQuestGroup then
        local isPreQuestGroupFulfilled = IsQuestGroupPrerequisiteFulfilled(questId, preQuestGroup)
        if not isPreQuestGroupFulfilled then
            local msg = "Group pre-quest requirement not fulfilled for quest " .. questId
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Incomplete pre-quest group"), true, DoableStates.NO_PREQUESTGROUP
            elseif returnText and not returnBrief then
                return msg, true, DoableStates.NO_PREQUESTGROUP
            end
        end
    end

    -- Check parent quests
    local parentQuest = queryRequirements(questId, "parentQuest")
    if parentQuest and parentQuest ~= 0 then
        if not currentQuestlog[parentQuest] then
            local msg = "Quest " .. questId .. " has an inactive parent quest: " .. parentQuest
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Inactive parent"), true, DoableStates.PARENT_INACTIVE
            elseif returnText and not returnBrief then
                return msg, true, DoableStates.PARENT_INACTIVE
            end
        end
    end

    -- Check if it has nextQuestInChain completed or in quest log
    local nextQuestInChain = queryRequirements(questId, "nextQuestInChain")
    if nextQuestInChain and nextQuestInChain ~= 0 then
        if completedQuests[nextQuestInChain] or currentQuestlog[nextQuestInChain] then
            local msg = "Follow up quest " .. nextQuestInChain .. " already completed or in the quest log for quest " .. questId
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Later quest completed or active"), true, DoableStates.NEXTQUESTINCHAIN_ACTIVE_OR_COMPLETED
            elseif returnText and not returnBrief then
                return msg, true, DoableStates.NEXTQUESTINCHAIN_ACTIVE_OR_COMPLETED
            end
        end
    end

    -- Check spell requirements
    local requiredSpell = queryRequirements(questId, "requiredSpell")
    if (requiredSpell) and (requiredSpell ~= 0) then
        local hasSpell = IsSpellKnown(math.abs(requiredSpell))
        if (requiredSpell > 0) and (not hasSpell) then --if requiredSpell is positive, we make the quest unavailable if the player does NOT have the spell
            local msg = "Player does not know spell ID: " .. math.abs(requiredSpell) .. " for quest " .. questId
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Spell not yet learned"), true, DoableStates.SPELL_MISSING
            elseif returnText and not returnBrief then
                return msg, true, DoableStates.SPELL_MISSING
            end
        elseif (requiredSpell < 0) and hasSpell then --if requiredSpell is negative, we make the quest unavailable if the player DOES have the spell
            local msg = "Player knows spell ID: " .. math.abs(requiredSpell) .. " for quest " .. questId
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Already learned spell"), true, DoableStates.SPELL_KNOWN
            elseif returnText and not returnBrief then
                return msg, true, DoableStates.SPELL_KNOWN
            end
        end
    end

    local requiredItemConditions = queryRequirements(questId, "requiredItemConditions")
    if requiredItemConditions then
        QuestieDB.requiredItemConditionQuestIds[questId] = true
        local itemConditionsFulfilled, itemId, itemRequired, requiredCount = QuestieDB:IsRequiredItemConditionsFulfilled(requiredItemConditions)
        if not itemConditionsFulfilled then
            local msg
            if itemRequired then
                msg = "Quest " .. questId .. " requires " .. requiredCount .. " of item " .. itemId .. " in the player's bags"
            else
                msg = "Quest " .. questId .. " requires fewer than " .. requiredCount .. " of item " .. itemId .. " in the player's bags"
            end

            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Missing Requirement"), true, DoableStates.MISSING_START_ITEM
            elseif returnText and not returnBrief then
                return msg, true, DoableStates.MISSING_START_ITEM
            end
        end
    end

    local acoreConditionsFulfilled, failedAcoreCondition = QuestieDB:IsAzerothCoreAvailabilityConditionFulfilled(questId)
    if not acoreConditionsFulfilled then
        local msg = "Player does not meet AzerothCore " .. QuestieDB:GetAzerothCoreAvailabilityConditionDescription(failedAcoreCondition) .. " requirement for quest " .. questId
        if returnText and returnBrief then
            return l10n("Unavailable")..l10n(": ")..l10n("Missing Requirement"), true, DoableStates.ACORE_CONDITION
        elseif returnText and not returnBrief then
            return msg, true, DoableStates.ACORE_CONDITION
        end
    end

    -- Check and see if the Quest requires an achievement before showing as available
    if _QuestieDB:CheckAchievementRequirements(questId) == false then
        local msg = "Player does not meet achievement requirements for quest " .. questId
        if returnText and returnBrief then
            return l10n("Unavailable")..l10n(": ")..l10n("Achievement requirement"), true, DoableStates.MISSING_ACHIEVEMENT
        elseif returnText and not returnBrief then
            return msg, true, DoableStates.MISSING_ACHIEVEMENT
        end
    end

    -- Check if this quest has active breadcrumbs
    local breadcrumbs = queryRequirements(questId, "breadcrumbs")
    if breadcrumbs then
        for _, breadcrumbId in ipairs(breadcrumbs) do
            if currentQuestlog[breadcrumbId] then
                if returnText and returnBrief then
                    return l10n("Unavailable")..l10n(": ")..l10n("A breadcrumb is active"), true, DoableStates.BREADCRUMB_ACTIVE
                elseif returnText and not returnBrief then
                    return "A breadcrumb quest " .. breadcrumbId .." is in the quest log for quest " .. questId, true, DoableStates.BREADCRUMB_ACTIVE
                end
            end
        end
    end

    -- Daily quest not active (based on ShouldBeHidden)
    if DailyQuests.ShouldBeHidden(questId, completedQuests, currentQuestlog) then
        if returnText and returnBrief then
            return l10n("Unavailable")..l10n(": ")..l10n("Daily quest not active"), true, DoableStates.INACTIVE_DAILY
        elseif returnText then
            return "Daily quest " .. questId .. " is not active", true, DoableStates.INACTIVE_DAILY
        end
    end

    if QuestieDB.IsDailyQuest(questId) and DailyQuests:IsAtDailyQuestLimit() then
        if returnText and returnBrief then
            return l10n("Unavailable")..l10n(": ")..l10n("Daily quest limit reached"), true, DoableStates.INACTIVE_DAILY
        elseif returnText then
            return "Daily quest " .. questId .. " is unavailable because daily quest limit is reached", true, DoableStates.INACTIVE_DAILY
        end
    end

    -- Check if this quest is visible if you have a certain quest in log or turned in (slightly different to preQuestSingle)
    local availableStartingWith = queryRequirements(questId, "availableStartingWith")
    if availableStartingWith and availableStartingWith ~= 0 then
        if not completedQuests[availableStartingWith] and not currentQuestlog[availableStartingWith] then
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Enabling quest not active nor turned in"), true, DoableStates.ENABLING_QUEST_MISSING
            elseif returnText and not returnBrief then
                return "Quest " .. questId .. " is not available because " .. availableStartingWith .. " is not active/turned in", true, DoableStates.ENABLING_QUEST_MISSING
            end
        end
    end

    local startedBy = queryRequirements(questId, "startedBy")
    local itemStarts = startedBy and startedBy[3]
    if itemStarts and next(itemStarts) and (not startedBy[1]) and (not startedBy[2]) then
        local hasStartItem = false
        local hasKnownStartSource = false
        local missingStartItems = {}

        for _, itemId in pairs(itemStarts) do
            if _HasItemInBags(itemId) then
                hasStartItem = true
                break
            end

            if _HasKnownItemStartSource(itemId) then
                hasKnownStartSource = true
            else
                tinsert(missingStartItems, itemId)
            end
        end

        if (not hasStartItem) and (not hasKnownStartSource) then
            if returnText and returnBrief then
                return l10n("Unavailable")..l10n(": ")..l10n("Missing Requirement"), true, DoableStates.MISSING_START_ITEM
            elseif returnText and not returnBrief then
                return "Quest " .. questId .. " is unavailable because item start item " .. table.concat(missingStartItems, ", ") .. " is missing", true, DoableStates.MISSING_START_ITEM
            end
        end
    end

    -- Check if daily quests are unavailable via NPC interaction and/or comms.
    if unavailableQuestChecker and unavailableQuestChecker(questId) then
        if returnText and returnBrief then
            return l10n("Unavailable")..l10n(": ")..l10n("Daily quest not active"), true, DoableStates.MISSING_DAILY
        elseif returnText then
            return "Daily quest " .. questId .. " is not active", true, DoableStates.MISSING_DAILY
        end
    end

    -- Available quests
    if returnText and returnBrief then
        return l10n("Available"), false, DoableStates.AVAILABLE
    elseif returnText and not returnBrief then
        return "Quest " .. questId .. " is available", false, DoableStates.AVAILABLE
    else
        return "", false, DoableStates.AVAILABLE
    end
end

---@param questId number
---@return number @Complete = 1, Failed = -1, Incomplete = 0
function QuestieDB.IsComplete(questId)
    local questLogEntry = QuestLogCache.questLog_DO_NOT_MODIFY[questId] -- DO NOT MODIFY THE RETURNED TABLE
    if not questLogEntry then return 0 end

    -- Cached status already determines completion.
    -- Source-item inventory scans only affect the empty-objective fallback.
    if questLogEntry.isComplete then return questLogEntry.isComplete end

    local objectives = questLogEntry.objectives
    if objectives[1] then return 0 end
    if #objectives == 0 and not QuestieQuest:CheckQuestSourceItem(questId) then return 0 end
    return 1
end

---@param self Quest
---@return number @Complete = 1, Failed = -1, Incomplete = 0
local function _IsComplete(self)
    return QuestieDB.IsComplete(self.Id)
end

---@param questLevel number? the level of the quest
---@return boolean @Returns true if the quest should be grey, false otherwise
function QuestieDB.IsTrivial(questLevel)
    if questLevel == nil then
        -- We assume unknown quests are not trivial
        return false
    end

    if questLevel == -1 then
        return false -- Scaling quests are never trivial
    end

    local levelDiff = questLevel - QuestiePlayer.GetPlayerLevel();
    if (levelDiff >= 5) then
        return false -- Red
    elseif (levelDiff >= 3) then
        return false -- Orange
    elseif (levelDiff >= -2) then
        return false -- Yellow
    elseif (-levelDiff <= GetQuestGreenRange("player")) then
        return false -- Green
    else
        return true -- Grey
    end
end

---@return number
local _GetIconScale = function()
    return Questie.db.profile.objectScale or 1
end

local function _GetObjectiveIcon(icon)
    if icon == 0 then
        return nil
    end
    return icon
end

local function _CreateObjectiveData(objectiveType, objective)
    return {
        Type = objectiveType,
        Id = objective[1],
        Text = objective[2],
        Icon = _GetObjectiveIcon(objective[3])
    }
end

local function _CreateKillCreditObjective(objective)
    return {
        Type = "killcredit",
        IdList = objective[1],
        RootId = objective[2],
        Text = objective[3],
        Icon = _GetObjectiveIcon(objective[4])
    }
end

---@param questId QuestId
---@return boolean @Whether a named database quest exists
---Correction-only records can have a pointer without a base quest name.
---Treat those placeholders as unavailable database data for native tracking.
function QuestieDB.HasQuestData(questId)
    local name = QuestieDB.QuestPointers and QuestieDB.QuestPointers[questId]
        and QuestieDB.QueryQuestSingle(questId, "name")
    return type(name) == "string" and name:find("%S") ~= nil
end

--- Returns the follow-up shown in Journey and tooltips.
function QuestieDB.GetQuestChainSuccessor(questId)
    local successor = QuestieDB.QueryQuestSingle(questId, "nextQuestInChain")
    if successor and successor ~= 0 then
        return successor
    end
    return QuestieDB.questDisplayChainLinks and QuestieDB.questDisplayChainLinks[questId] or 0
end

local unlockPrerequisiteFields = {"preQuestSingle", "preQuestGroup"}
local noUnlockPrerequisites = {}

function QuestieDB.GetQuestUnlocks(questId)
    if not questUnlocks then
        questUnlocks = {}
        for childId in pairs(QuestieDB.QuestPointers) do
            local requirements = QuestieDB.QueryQuest(childId, unlockPrerequisiteFields)
            local single, group = requirements[1], requirements[2]
            local usesGroup = not (single and next(single)) and group and next(group)
            local alternatives = usesGroup and QuestieDB.GetQuestGroupPrerequisiteAlternatives(childId) or single
            for _, requirement in pairs(usesGroup and group or noUnlockPrerequisites) do
                local parentId = math.abs(requirement)
                if parentId ~= childId and QuestieDB.QuestPointers[parentId] then
                    local children = questUnlocks[parentId] or {}
                    children[childId] = #group > 1
                    questUnlocks[parentId] = children
                end
            end
            for _, parentId in pairs(alternatives or noUnlockPrerequisites) do
                if parentId ~= childId and QuestieDB.QuestPointers[parentId] then
                    local children = questUnlocks[parentId] or {}
                    children[childId] = false
                    questUnlocks[parentId] = children
                end
            end
        end
    end
    return questUnlocks[questId]
end

local questStartQueryOrder = {"name", "startedBy", "objectivesText", "specialFlags"}

---Available icons need starter/display data, not objective spawn lists.
---Full quest objects remain available through GetQuest for tracker and lifecycle callers.
---@param questId QuestId
---@return table|nil
function QuestieDB.GetQuestStartInfo(questId)
    if not questId or not QuestieDB.HasQuestData(questId) then return nil end
    local fullQuest = _QuestieDB.questCache[questId]
    if fullQuest then return fullQuest end
    local cached = _QuestieDB.questStartCache[questId]
    if cached then return cached end
    local raw = QuestieDB.QueryQuest(questId, questStartQueryOrder)
    if not raw then return nil end
    local startedBy = raw[2] or {}
    local level, requiredLevel = QuestieLib.GetEffectiveQuestLevel(questId)
    local quest = {
        Id = questId,
        name = raw[1],
        Starts = {NPC = startedBy[1], GameObject = startedBy[2], Item = startedBy[3]},
        level = level,
        requiredLevel = requiredLevel,
        Description = raw[3],
    }
    if raw[4] then
        quest.IsRepeatable = bitband(raw[4], QuestieDB.specialFlags.REPEATABLE) ~= 0
    end
    _QuestieDB.questStartCache[questId] = quest
    return quest
end

---@param questId QuestId
---@return Quest|nil @The quest object or nil if usable quest data is missing
function QuestieDB.GetQuest(questId) -- /dump QuestieDB.GetQuest(867)
    if not questId then
        Questie.Debug(Questie.DEBUG_CRITICAL, "[QuestieDB.GetQuest] No questId.")
        return nil
    end
    -- Map/lifecycle callers must not populate objectives from correction-only placeholders.
    -- The tracker independently reads these quests from the native quest log.
    if not QuestieDB.HasQuestData(questId) then return nil end
    if _QuestieDB.questCache[questId] then
        return _QuestieDB.questCache[questId];
    end

    local rawdata = QuestieDB.QueryQuest(questId, QuestieDB._questAdapterQueryOrder)

    if (not rawdata) then
        Questie.Debug(Questie.DEBUG_CRITICAL, "[QuestieDB.GetQuest] rawdata is nil for questID:", questId)
        return nil
    end

    ---@class Quest
    ---@field public Id QuestId
    ---@field public name Name
    ---@field public startedBy StartedBy
    ---@field public finishedBy FinishedBy
    ---@field public requiredLevel Level
    ---@field public questLevel Level
    ---@field public requiredRaces number @bitmask
    ---@field public requiredClasses number @bitmask
    ---@field public objectivesText string[]
    ---@field public triggerEnd { [1]: string, [2]: table<AreaId, CoordPair[]>}
    ---@field public objectives RawObjectives
    ---@field public sourceItemId ItemId
    ---@field public preQuestGroup QuestId[]
    ---@field public preQuestSingle QuestId[]
    ---@field public childQuests QuestId[]
    ---@field public inGroupWith QuestId[]
    ---@field public exclusiveTo QuestId[]
    ---@field public zoneOrSort ZoneOrSort
    ---@field public requiredSkill SkillPair
    ---@field public requiredMinRep ReputationPair
    ---@field public requiredMaxRep ReputationPair
    ---@field public requiredSourceItems ItemId[]
    ---@field public nextQuestInChain number
    ---@field public questFlags number @bitmask: see https://github.com/cmangos/issues/wiki/Quest_template#questflags
    ---@field public specialFlags number @bitmask: 1 = Repeatable, 2 = Needs event, 4 = Monthly reset (req. 1). See https://github.com/cmangos/issues/wiki/Quest_template#specialflags
    ---@field public parentQuest QuestId
    ---@field public reputationReward ReputationPair[]
    ---@field public extraObjectives ExtraObjective[]
    ---@field public requiredMaxLevel Level
    ---@field public breacrumbForQuestId number
    ---@field public breacrumbs QuestId[]
    ---@field public availableUntilCompleted QuestId
    ---@field public availableStartingWith QuestId
    ---@field public requiredRanks SkillPair[]
    ---@field public disabledByQuest QuestId
    ---@field public requiredItemConditions table<number, {number, number}>
    local QO = {
        Id = questId
    }

    -- General filling of the QuestObjective with all database values
    local questKeys = QuestieDB.questKeys
    for stringKey, intKey in pairs(questKeys) do
        QO[stringKey] = rawdata[intKey]
    end

    local questLevel, requiredLevel = QuestieLib.GetEffectiveQuestLevel(questId)
    QO.level = questLevel
    QO.requiredLevel = requiredLevel

    ---@type StartedBy
    local startedBy = QO.startedBy
    QO.Starts = {
        NPC = startedBy[1],
        GameObject = startedBy[2],
        Item = startedBy[3],
    }
    QO.isHidden = rawdata.hidden or QuestieCorrections.hiddenQuests[questId]
    QO.Description = QO.objectivesText
    if QO.specialFlags then
        QO.IsRepeatable = bitband(QO.specialFlags, QuestieDB.specialFlags.REPEATABLE) ~= 0
    end

    QO.IsComplete = _IsComplete

    ---@type FinishedBy
    local finishedBy = QO.finishedBy
    if finishedBy[1] then
        local hostileFaction = QuestiePlayer.faction == "Alliance" and "H" or (QuestiePlayer.faction == "Horde" and "A")
        local hasFriendlyFinisher = false
        for _, id in pairs(finishedBy[1]) do
            if id then
                local friendly = not hostileFaction or QuestieDB.QueryNPCSingle(id, "friendlyToFaction") ~= hostileFaction
                local name = QuestieDB.QueryNPCSingle(id, "name")
                local keepLocal = false
                if friendly and hasFriendlyFinisher and name and name == QO.Finisher.Name and (QO.zoneOrSort or 0) > 0 then
                    local zone = QuestieDB.QueryNPCSingle(id, "zoneID") or 0
                    keepLocal = zone > 0 and zone ~= QO.zoneOrSort and QuestieDB.QueryNPCSingle(QO.Finisher.Id, "zoneID") == QO.zoneOrSort
                end
                if not hasFriendlyFinisher or (friendly and not keepLocal) then
                    QO.Finisher = {
                        Type = "monster",
                        Id = id,
                        ---@type Name @We have to hard-type it here because of the function
                        Name = name
                    }
                    hasFriendlyFinisher = friendly
                end
            end
        end
    end
    if finishedBy[2] then
        for _, id in pairs(finishedBy[2]) do
            if id then
                QO.Finisher = {
                    Type = "object",
                    Id = id,
                    ---@type Name @We have to hard-type it here because of the function
                    Name = QuestieDB.QueryObjectSingle(id, "name")
                }
            end
        end
    end

    --- to differentiate from the current quest log info.
    --- Quest objectives generated from DB+Corrections.
    --- Data itself is for example for monster type { Type = "monster", Id = 16518, Text = "Nestlewood Owlkin inoculated" }
    ---@type Objective[]
    QO.ObjectiveData = {}

    ---@type RawObjectives
    local objectives = QO.objectives
    if objectives then
        -- Preserve quest-log indices even when generated lists use explicit numeric keys.
        if objectives[1] then
            for _, creatureObjective in ipairs(objectives[1]) do
                if creatureObjective then
                    ---@type NpcObjective
                    QO.ObjectiveData[#QO.ObjectiveData+1] = _CreateObjectiveData("monster", creatureObjective)
                end
            end
        end
        if objectives[2] then
            for _, objectObjective in ipairs(objectives[2]) do
                if objectObjective then
                    ---@type ObjectObjective
                    QO.ObjectiveData[#QO.ObjectiveData+1] = _CreateObjectiveData("object", objectObjective)
                end
            end
        end
        if objectives[3] then
            for _, itemObjective in ipairs(objectives[3]) do
                if itemObjective then
                    ---@type ItemObjective
                    QO.ObjectiveData[#QO.ObjectiveData+1] = _CreateObjectiveData("item", itemObjective)
                end
            end
        end
        if objectives[4] then
            ---@type ReputationObjective
            QO.ObjectiveData[#QO.ObjectiveData+1] = {
                Type = "reputation",
                Id = objectives[4][1],
                RequiredRepValue = objectives[4][2]
            }
        end
        if objectives[5] and type(objectives[5]) == "table" and #objectives[5] > 0 then
            for _, creditObjective in ipairs(objectives[5]) do
                ---@type KillObjective
                local killCreditObjective = _CreateKillCreditObjective(creditObjective)

                if QuestieDB.killCreditObjectiveFirst and QuestieDB.killCreditObjectiveFirst[questId] then
                    tinsert(QO.ObjectiveData, 1, killCreditObjective)
                else
                    tinsert(QO.ObjectiveData, killCreditObjective)
                end
            end
        end
        if objectives[6] then
            for _, spellObjective in ipairs(objectives[6]) do
                if spellObjective then
                    ---@type SpellObjective
                    QO.ObjectiveData[#QO.ObjectiveData+1] = {
                        Type = "spell",
                        Id = spellObjective[1],
                        Text = spellObjective[2],
                        ItemSourceId = spellObjective[3],
                    }
                    QO.SpellItemId = spellObjective[3]
                end
            end
        end
    end

    -- Events need to be added at the end of ObjectiveData
    local triggerEnd = QO.triggerEnd
    if triggerEnd then
        ---@type TriggerEndObjective
        QO.ObjectiveData[#QO.ObjectiveData+1] = {
            Type = "event",
            Text = triggerEnd[1],
            Coordinates = triggerEnd[2],
            TooltipTargets = QuestieCorrections.triggerEndTooltipTargets[questId],
        }
    end

    local preQuestGroup = QO.preQuestGroup
    local preQuestSingle = QO.preQuestSingle
    if preQuestGroup and preQuestSingle and next(preQuestGroup) and next(preQuestSingle) then
        Questie.Debug(Questie.DEBUG_CRITICAL, "ERRRRORRRRRRR not mutually exclusive for questID:", questId)
    end

    --- Quest objectives generated from quest log in QuestieQuest.lua -> QuestieQuest:PopulateQuestLogInfo(quest)
    --- Includes also icons drawn to maps, and other stuff.
    ---@type table<ObjectiveIndex, QuestObjective>
    QO.Objectives = {}

    QO.SpecialObjectives = {}

    ---@type ItemId[]
    local requiredSourceItems = QO.requiredSourceItems
    if requiredSourceItems then
        for _, itemId in pairs(requiredSourceItems) do
            if itemId then
                -- Make sure requiredSourceItems aren't already an objective
                local itemObjPresent = false
                if objectives and objectives[3] then
                    for _, itemObjective in pairs(objectives[3]) do
                        if itemObjective then
                            if itemId == itemObjective[1] then
                                itemObjPresent = true
                                break
                            end
                        end
                    end
                end

                -- Make an objective for requiredSourceItem
                if not itemObjPresent then
                    QO.SpecialObjectives[itemId] = {
                        Type = "item",
                        Id = itemId,
                        ---@type string @We have to hard-type it here because of the function
                        Description = QuestieDB.QueryItemSingle(itemId, "name")
                    }
                end
            end
        end
    end

    ---@type ExtraObjective[]
    local extraObjectives = QO.extraObjectives
    if extraObjectives then
        local optionalObjectives = QuestieDB.questOptionalExtraObjectives and QuestieDB.questOptionalExtraObjectives[questId]
        for index, o in pairs(extraObjectives) do
            local specialObjective = {
                IsSupplemental = true,
                Icon = o[2],
                Description = o[3],
                RealObjectiveIndex = o[4],
                Optional = optionalObjectives and optionalObjectives[index] == true and (not o[4] or o[4] == 0) or nil,
            }
            if o[1] then -- custom spawn
                specialObjective.spawnList = {{
                    Name = o[3],
                    Spawns = o[1],
                    Icon = o[2],
                    GetIconScale = _GetIconScale,
                    IconScale = _GetIconScale(),
                }}
            end
            local fishingTarget
            if o[2] == Questie.ICON_TYPE_NODE_FISH and o[1] then
                if not o[5] then
                    fishingTarget = o[4] and QO.ObjectiveData[o[4]]
                elseif #o[5] == 1 and o[5][1][1] == "item" then
                    fishingTarget = QO.SpecialObjectives[o[5][1][2]]
                end
                if fishingTarget and fishingTarget.Type ~= "item" then
                    fishingTarget = nil
                end
            end
            if o[5] and not fishingTarget then -- db ref
                specialObjective.Type = o[5][1][1]
                specialObjective.Id = o[5][1][2]
                if not specialObjective.Optional and not o[1] and #o[5] == 1 and o[2] == Questie.ICON_TYPE_EVENT
                    and (specialObjective.Type == "monster" or specialObjective.Type == "object") then
                    for slot, target in ipairs(QO.ObjectiveData) do
                        if target.Type == specialObjective.Type and target.Id == specialObjective.Id
                            and (not o[4] or o[4] == 0 or o[4] == slot) then
                            specialObjective.SharedObjectiveIndex = slot
                            break
                        end
                    end
                end
                local spawnList = {}

                for _, ref in pairs(o[5]) do
                    local sourceHandler = _QuestieQuest.objectiveSpawnListCallTable[ref[1]]
                    local sourceList = sourceHandler and sourceHandler(ref[2], specialObjective)
                    if not sourceList then
                        Questie.Error("Missing extra objective data for", tostring(ref[1]), "'", specialObjective.Description, "'", tostring(ref[2]))
                    else
                        for k, v in pairs(sourceList) do
                            -- we want to be able to override the icon in the corrections (e.g. Questie.ICON_TYPE_OBJECT on objects instead of Questie.ICON_TYPE_LOOT)
                            v.Icon = o[2]
                            spawnList[k] = v
                        end
                    end
                end

                specialObjective.spawnList = spawnList
            end
            if fishingTarget then
                fishingTarget.FallbackSpawnList = specialObjective.spawnList
            else
                QO.SpecialObjectives[index] = specialObjective
            end
        end
    end

    _QuestieDB.questCache[questId] = QO
    _QuestieDB.questStartCache[questId] = nil
    return QO
end

QuestieDB._CreatureLevelCache = {}
---@param quest Quest
---@return table<string, table> @List of creature names with their min-max level and rank
function QuestieDB:GetCreatureLevels(quest)
    if quest and QuestieDB._CreatureLevelCache[quest.Id] then
        return QuestieDB._CreatureLevelCache[quest.Id]
    end
    local creatureLevels = {}

    local function _CollectCreatureLevels(npcIds)
        for _, npcId in pairs(npcIds) do
            local npc = QuestieDB:GetNPC(npcId)
            if npc and not creatureLevels[npc.name] then
                creatureLevels[npc.name] = {npc.minLevel, npc.maxLevel, npc.rank}
            end
        end
    end

    if quest.objectives then
        if quest.objectives[1] then -- Killing creatures
            for _, creatureObjective in pairs(quest.objectives[1]) do
                local npcId = creatureObjective[1]
                _CollectCreatureLevels({npcId})
            end
        end
        if quest.objectives[3] then -- Looting items from creatures
            for _, itemObjective in pairs(quest.objectives[3]) do
                local itemId = itemObjective[1]
                local npcIds = QuestieDB.QueryItemSingle(itemId, "npcDrops")
                if npcIds then
                    _CollectCreatureLevels(npcIds)
                end
            end
        end
        if quest.objectives[5] then -- Kill credit creatures
            for _, killCreditObjective in pairs(quest.objectives[5]) do
                local npcIds = killCreditObjective[1]
                if npcIds then
                    for i = 1, #npcIds do
                        local npcId = npcIds[i]
                        _CollectCreatureLevels({npcId})
                    end
                end
            end
        end
    end
    if quest.requiredSourceItems then
        for _, itemId in pairs(quest.requiredSourceItems) do
            local npcIds = QuestieDB.QueryItemSingle(itemId, "npcDrops")
            if npcIds then
                _CollectCreatureLevels(npcIds)
            end
        end
    end
    if quest.extraObjectives then
        for _, extraObjective in pairs(quest.extraObjectives) do
            if extraObjective[5] then
                for _, extraObjectiveTarget in pairs(extraObjective[5]) do
                    if extraObjectiveTarget[1] == "monster" then
                        local npcId = extraObjectiveTarget[2]
                        _CollectCreatureLevels({npcId})
                    end
                end
            end
        end
    end
    if quest.Id then
        QuestieDB._CreatureLevelCache[quest.Id] = creatureLevels
    end
    return creatureLevels
end

---@param npcId number
---@return table
function QuestieDB:GetNPC(npcId)
    if not npcId then
        return nil
    end
    if _QuestieDB.npcCache[npcId] then
        return _QuestieDB.npcCache[npcId]
    end

    local rawdata = QuestieDB.QueryNPC(npcId, QuestieDB._npcAdapterQueryOrder)
    if (not rawdata) then
        Questie.Debug(Questie.DEBUG_CRITICAL, "[QuestieDB:GetNPC] rawdata is nil for npcID:", npcId)
        return nil
    end

    local npcKeys = QuestieDB.npcKeys
    local npc = {
        id = npcId,
        type = "monster",
    }
    for stringKey, intKey in pairs(npcKeys) do
        npc[stringKey] = rawdata[intKey]
    end

    local friendlyToFaction = rawdata[npcKeys.friendlyToFaction]
    npc.friendly = QuestieDB.IsFriendlyToPlayer(friendlyToFaction)

    _QuestieDB.npcCache[npcId] = npc
    return npc
end

---@param friendlyToFaction string --The NPC database field friendlyToFaction - so either nil, "A", "H" or "AH"
---@return boolean
function QuestieDB.IsFriendlyToPlayer(friendlyToFaction)
    if (not friendlyToFaction) or friendlyToFaction == "AH" then
        return true
    end

    if friendlyToFaction == "H" then
        return QuestiePlayer.faction == "Horde"
    elseif friendlyToFaction == "A" then
        return QuestiePlayer.faction == "Alliance"
    end

    return false
end

---------------------------------------------------------------------------------------------------
-- Modifications to questDB

-- Quests where the reputation only goes in one direction (ex. Thorium Brotherhood)
QuestieDB.questsOnlyAvailableUntilReputationValue = {
    -- Thorium Brotherhood
    [7736] = true, -- Restoring Fiery Flux Supplies via Kingsblood
    [7737] = true, -- Gaining Acceptance
    [8241] = true, -- Restoring Fiery Flux Supplies via Iron
    [8242] = true, -- Restoring Fiery Flux Supplies via Heavy Leather

    -- Brood of Nozdormu
    [8302] = true, -- The Hand of the Righteous

    -- Argent Dawn
    [9221] = true, -- Superior Armaments of Battle - Friend of the Dawn
    [9222] = true, -- Epic Armaments of Battle - Friend of the Dawn
    [9223] = true, -- Superior Armaments of Battle - Honored Amongst the Dawn
    [9224] = true, -- Epic Armaments of Battle - Honored Amongst the Dawn
    [9225] = true, -- Epic Armaments of Battle - Revered Amongst the Dawn
    [9226] = true, -- Superior Armaments of Battle - Revered Amongst the Dawn
    [28755] = true, -- Annals of the Silver Hand
    [28756] = true, -- Aberrations of Bone

    -- Consortium
    [9882] = true, -- Stealing from Thieves
    [9883] = true, -- More Crystal Fragments
    [9884] = true, -- Membership Benefits
    [9885] = true, -- Membership Benefits
    [9886] = true, -- Membership Benefits
    [9914] = true, -- A Head Full of Ivory
    [9915] = true, -- More Heads Full of Ivory

    -- Cenarion Expedition
    [9784] = true, -- Identify Plant Parts
    --[9802] = true, -- Plants of Zangarmarsh -- TO DO CHECK THIS
    [9875] = true, -- Uncatalogued Species

    -- Sporregar
    --[9739] = true, -- The Sporelings' Plight -- TO DO CHECK THIS
    [9742] = true, -- More Spore Sacs
    --[9743] = true, -- Natural Enemies -- TO DO CHECK THIS
    [9744] = true, -- More Tendrils!
    --[9808] = true, -- Glowcap Mushrooms -- TO DO CHECK THIS
    [9809] = true, -- More Glowcaps

    -- Lower City
    --[10917] = true, -- The Outcast's Plight -- TO DO CHECK THIS
    [10918] = true, -- More Feathers

    -- Order of the Cloud Serpent
    [31784] = true, -- Onyx To Goodness
}

function _QuestieDB:CheckAchievementRequirements(questId)
    -- So far the only Quests that we know of that requires an earned Achievement are the ones offered by:
    -- https://www.wowhead.com/wotlk/npc=35094/crusader-silverdawn
    -- Get Kraken (14108)
    -- The Fate Of The Fallen (14107)
    -- This NPC requires these earned Achievements baseed on a Players home faction:
    -- https://www.wowhead.com/wotlk/achievement=2817/exalted-argent-champion-of-the-alliance
    -- https://www.wowhead.com/wotlk/achievement=2816/exalted-argent-champion-of-the-horde
    if questId == 14101 or questId == 14102 or questId == 14104 or questId == 14105 or questId == 14107 or questId == 14108 then
        if select(4, GetAchievementInfo(2817)) or select(4, GetAchievementInfo(2816)) then
            return true
        end

        return false
    end
end

function _QuestieDB:HideClassAndRaceQuests()
    local questKeys = QuestieDB.questKeys
    for _, entry in pairs(QuestieDB.questData) do
        -- check requirements, set hidden flag if not met
        local requiredClasses = entry[questKeys.requiredClasses]
        if (requiredClasses) and (requiredClasses ~= 0) then
            if (not QuestiePlayer.HasRequiredClass(requiredClasses)) then
                entry.hidden = true
            end
        end
        local requiredRaces = entry[questKeys.requiredRaces]
        if (requiredRaces) and (requiredRaces ~= 0) and (requiredRaces ~= 255) then
            if (not QuestiePlayer.HasRequiredRace(requiredRaces)) then
                entry.hidden = true
            end
        end
    end
    Questie.Debug(Questie.DEBUG_DEVELOP, "Other class and race quests hidden");
end

-- This function is intended for usage with Gossip and Greeting frames, where there's a list of quests but no QuestIDs are
-- obtainable until entering the specific quest dialog.
-- This is a bruteforce method for obtaining a QuestID with no input other than a quest name, and the ID of the questgiver.
-- It compares the name of the quest entry with the names of every quest that questgiver can either start or end.
---@param name string? @The name of the quest entry
---@param questgiverGUID string? @Should be UnitGUID("questnpc")
---@param questStarter boolean @Should be True if this is an available quest, False if this is an "active" quest (quest ender)
---@return number
function QuestieDB.GetQuestIDFromName(name, questgiverGUID, questStarter)
    local questID = 0 -- worst case, we end up returning an ID of 0 if we can't find a match; any function relying on this one should handle 0 cleanly
    if questgiverGUID then
        local questgiverID = tonumber(questgiverGUID:match("-(%d+)-%x+$"), 10)
        local unit_type = strsplit("-", questgiverGUID)
        local field = questStarter and "questStarts" or "questEnds"
        local quests
        if unit_type == "Creature" then
            quests = QuestieDB.QueryNPCSingle(questgiverID, field)
        elseif unit_type == "GameObject" then
            quests = QuestieDB.QueryObjectSingle(questgiverID, field)
        else
            return questID
        end
        if not quests then
            Questie.Debug(Questie.DEBUG_ELEVATED, "[QuestieDB.GetQuestIDFromName] No " .. field .. " for " .. unit_type .. " " .. questgiverID .. ", quest name: " .. name)
            return questID
        end

        for _, id in pairs(quests) do
            if (questStarter or QuestiePlayer.currentQuestlog[id])
                and name == QuestieDB.QueryQuestSingle(id, "name")
                and QuestieDB.IsDoable(id, false, false, nil, true) then
                questID = id
            end
        end
    end
    return questID;
end

QuestieDB.waypointPresets = {
    ORGRIMS_HAMMER = {[ZoneDB.zoneIDs.ICECROWN]={{{62.37,30.60},{61.93,30.93},{61.48,31.24},{61.08,31.55},{60.74,31.92},{60.46,32.44},{60.26,33.11},{60.14,33.85},{60.11,34.63},{60.17,35.35},{60.31,36.01},{60.56,36.66},{60.84,37.33},{61.15,38.00},{61.44,38.67},{61.71,39.28},{62.00,39.92},{62.31,40.55},{62.60,41.20},{62.90,41.83},{63.05,42.20},{63.33,42.85},{63.58,43.53},{63.85,44.19},{64.08,44.86},{64.33,45.50},{64.45,45.87},{64.69,46.56},{64.94,47.21},{65.16,47.87},{65.43,48.51},{65.71,49.15},{66.03,49.77},{66.36,50.46},{66.72,51.10},{67.07,51.67},{67.41,52.08},{67.82,52.37},{68.31,52.47},{68.80,52.38},{69.23,51.98},{69.45,51.56},{69.57,51.13},{69.67,50.59},{69.73,49.96},{69.77,49.26},{69.79,48.48},{69.80,47.62},{69.79,46.68},{69.79,45.68},{69.78,44.90},{69.78,44.25},{69.76,43.55},{69.75,42.80},{69.72,42.01},{69.70,41.20},{69.67,40.38},{69.64,39.54},{69.61,38.71},{69.58,37.88},{69.55,37.07},{69.52,36.28},{69.49,35.54},{69.46,34.83},{69.45,34.18},{69.42,33.50},{69.41,32.46},{69.42,31.52},{69.45,30.67},{69.47,29.92},{69.48,29.25},{69.46,28.65},{69.42,28.12},{69.35,27.83},{69.11,27.19},{68.71,26.77},{68.23,26.54},{67.71,26.51},{67.24,26.55},{66.81,26.76},{66.35,27.09},{65.90,27.52},{65.44,27.95},{65.01,28.39},{64.58,28.73},{64.16,29.10},{63.74,29.43},{63.34,29.79},{62.94,30.11},{62.65,30.37},{62.37,30.60}}}},
    THE_SKYBREAKER = {[ZoneDB.zoneIDs.ICECROWN]={{{63.59,52.34},{63.44,51.88},{63.30,51.52},{63.15,51.19},{63.01,50.85},{62.85,50.52},{62.68,50.17},{62.50,49.78},{62.31,49.36},{62.09,48.88},{61.86,48.33},{61.81,48.20},{61.67,47.88},{61.52,47.52},{61.37,47.13},{61.19,46.74},{61.02,46.32},{60.84,45.88},{60.65,45.44},{60.46,44.99},{60.28,44.53},{60.09,44.08},{59.90,43.63},{59.72,43.18},{59.54,42.75},{59.36,42.34},{59.20,41.94},{59.04,41.56},{58.89,41.22},{58.75,40.87},{58.52,40.30},{58.32,39.77},{58.14,39.27},{57.97,38.80},{57.81,38.39},{57.65,38.03},{57.49,37.72},{57.31,37.50},{57.12,37.34},{56.87,37.29},{56.57,37.39},{56.27,37.60},{55.97,37.88},{55.72,38.23},{55.53,38.61},{55.43,38.95},{55.43,39.09},{55.46,39.49},{55.52,39.92},{55.62,40.39},{55.76,40.88},{55.89,41.38},{56.02,41.85},{56.17,42.25},{56.33,42.68},{56.51,43.13},{56.70,43.56},{56.88,43.99},{57.05,44.39},{57.22,44.74},{57.42,45.15},{57.64,45.52},{57.83,45.81},{58.03,46.14},{58.23,46.56},{58.41,46.90},{58.60,47.25},{58.80,47.62},{59.00,48.03},{59.19,48.46},{59.36,48.84},{59.53,49.22},{59.69,49.63},{59.86,50.04},{60.03,50.46},{60.19,50.90},{60.36,51.32},{60.51,51.74},{60.65,52.17},{60.79,52.59},{60.94,53.02},{61.07,53.46},{61.23,53.89},{61.39,54.30},{61.55,54.72},{61.70,55.18},{61.88,55.65},{62.05,56.14},{62.23,56.58},{62.43,56.95},{62.65,57.21},{62.87,57.30},{62.95,57.27},{63.22,57.16},{63.52,56.97},{63.81,56.68},{64.07,56.32},{64.26,55.91},{64.33,55.47},{64.30,55.11},{64.25,54.72},{64.16,54.30},{64.04,53.84},{63.91,53.36},{63.76,52.88},{63.59,52.34}}}},
}
