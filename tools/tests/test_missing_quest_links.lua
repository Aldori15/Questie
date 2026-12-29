-- Run from the addon root with Lua 5.1 or 5.2. Missing data must preserve usable chat text.
local function equal(actual, expected, label)
    assert(actual == expected, label .. ": " .. tostring(actual) .. " ~= " .. tostring(expected))
end
local function noop() end
local modules, hooks, printed = {}, {}, {}
local env = setmetatable({}, {__index = _G})
env._G, env.unpack, env.bit = env, unpack or table.unpack, {band = function() return 0 end}
env.QuestieLoader = {ImportModule = function(_, name)
    modules[name] = modules[name] or {private = {}}
    return modules[name]
end}
env.QuestieLoader.CreateModule = env.QuestieLoader.ImportModule
local function module(name) return env.QuestieLoader:ImportModule(name) end
local function loadModule(path)
    if setfenv then setfenv(assert(loadfile(path)), env)()
    else assert(loadfile(path, "t", env))() end
end
-- Match l10n's format/unpack behavior, including missing trailing argument errors.
local l10n = setmetatable({GetUILocale = function() return "enUS" end}, {__call = function(_, key, ...)
    local args = {...}
    for i, value in ipairs(args) do args[i] = tostring(value) end
    return string.format(key, env.unpack(args))
end})
modules.l10n = l10n
local profile = {questAnnounceLocally = true, questAnnounceObjectives = true, questAnnounceItems = true,
    questAnnounceAccepted = true, questAnnounceAbandoned = true, questAnnounceCompleted = true}
env.Questie = {started = true, db = {profile = profile, char = {complete = {}}}, Debug = noop,
    Print = function(_, text) printed[#printed + 1] = assert(text) end}
env.UnitName, env.UnitGUID = function() return "Player" end, function() return "Player-GUID" end
local names = {[1] = "Known Quest", [3] = "Known Native Quest", [5] = ""}
local nativeIds = {2, 3}
local function nativeLink(id) return "|cffffff00|Hquest:" .. id .. ":10|h[Native " .. id .. "]|h|r" end
env.GetQuestLogTitle = function(index)
    local id = nativeIds[index]
    if id then return "Native " .. id, 10, nil, 0, false, false, nil, false, id end
end
env.GetQuestLink = function(index) return nativeLink(nativeIds[index]) end
local function editBox(text, cursor)
    return {
        text = text, cursor = cursor or #text,
        GetText = function(self) return self.text end,
        SetText = function(self, value) self.text, self.cursor = value, #value end,
        GetCursorPosition = function(self) return self.cursor end,
        SetCursorPosition = function(self, value) self.cursor = value end,
    }
end
env.ChatFrame1EditBox = editBox("Keep my draft")
local active, insertions = env.ChatFrame1EditBox, 0
env.ChatEdit_GetActiveWindow = function() return active end
env.ChatEdit_InsertLink = function(text)
    insertions = insertions + 1
    active.text = active.text:sub(1, active.cursor) .. text .. active.text:sub(active.cursor + 1)
    active.cursor = active.cursor + #text
end
env.IsShiftKeyDown = function() return true end
env.string = setmetatable({split = function(_, value) return value:match("([^:]+):([^:]+):?(.*)") end}, {__index = string})
env.hooksecurefunc = function(name, callback) hooks[name] = callback end
env.ItemRefTooltip, env.GameTooltip = {SetHyperlink = noop}, {SetHyperlink = noop}
env.ChatFrame_AddMessageEventFilter, env.ChatFrame_RemoveMessageEventFilter = noop, noop
env.GetItemInfo = function() return "Quest item", "[Quest item]" end
env.SelectQuestLogEntry, env.SetAbandonQuest, env.AbandonQuest = noop, noop, noop
local grouped, raid, pvp = false, false, false
env.QuestieCompat = {IsInPvPInstance = function() return pvp end, IsInGroup = function() return grouped end, IsInRaid = function() return raid end, C_Timer = {}}
local db, lib = module("QuestieDB"), module("QuestieLib")
db.QueryQuestSingle = function(id, field) if field == "name" then return names[id] end end
db.QuestPointers = {[1] = true, [3] = true, [6] = true}
db.IsRepeatable, db.IsPvPQuest = function() return false end, function() return false end
local itemQuestId
db.QueryItemSingle = function(_, field) if field == "startQuest" then return itemQuestId end end
lib.AddonPath = "Interface/AddOns/Questie-335/"
lib.GetEffectiveQuestLevel = function() return 10, 10 end
lib.GetColoredQuestName = function(_, id)
    assert(names[id] and names[id] ~= "", "missing name reached quest coloring")
    return names[id]
end
lib.PrintDifficultyColor = function(_, _, text) return text end
module("QuestieEvent").IsEventQuest = function() return false end
loadModule("Compat/QuestLog.lua")
loadModule("Modules/QuestLinks/Link.lua")
loadModule("Modules/QuestLinks/ChatFilter.lua")
env.LibStub = function() return {} end
loadModule("Modules/Sounds.lua")
loadModule("Modules/QuestieAnnounce.lua")
loadModule("Modules/Quest/BreadcrumbQuests.lua")
local link, announce = module("QuestieLink"), module("QuestieAnnounce")

-- Unknown/empty database rows get ordinary native links or readable text, never custom links.
for _, id in ipairs({2, 4, 5}) do
    equal(link:GetQuestLinkStringById(id), id == 2 and nativeLink(2) or "Quest " .. id, "missing quest link " .. id)
    equal(link:GetQuestHyperLink(id), nil, "missing quest cannot build custom hyperlink " .. id)
end
equal(link:GetQuestLinkStringById(1), "|cffffff00|Hquest:1:10|h[Known Quest]|h|r", "known quest link stays native")
equal(link:GetQuestLinkStringById(3), nativeLink(3), "known quest keeps its live native link")
assert(link:GetQuestHyperLink(1):find("|Hquestie:1:", 1, true), "known custom hyperlinks remain available")
-- Keep the compatibility insertion contract used by native-only quests and chat commands.
equal(link:GetQuestInsertStringById(2), nativeLink(2), "native-only quest can still be inserted")
local filter = module("ChatFilter").Filter
for _, id in ipairs({2, 6}) do
    local original = "Look at " .. nativeLink(id)
    local suppressed, replacement = filter({}, "CHAT_MSG_SAY", original, "Player")
    assert(not suppressed, "missing custom link must not suppress chat")
    equal(replacement or original, original, "native chat link remains intact " .. id)
end
local _, converted = filter({}, "CHAT_MSG_SAY", "[Known Quest (1)]", "Player")
assert(converted and converted:find("|Hquestie:1:", 1, true), "known chat links still convert")
local insert = link.GetQuestInsertStringById
link.GetQuestInsertStringById = function() end
hooks.ChatFrame_OnHyperlinkShow({}, "questie:4:Player-GUID", "[Missing]", "LeftButton")
equal(active.text, "Keep my draft", "nil shift-click replacement preserves draft")
equal(insertions, 0, "nil shift-click replacement is not inserted")
link.GetQuestInsertStringById = insert

do
    local raw = link:GetQuestHyperLink(1)
    local native = link:GetQuestLinkStringById(1)
    local function click(before, inserted, after, expected)
        active = editBox(before .. inserted .. after, #before + #inserted)
        hooks.ChatFrame_OnHyperlinkShow({}, "questie:1:Player-GUID", raw, "LeftButton")
        equal(active.text, before .. expected .. after, "shift-click preserves surrounding text")
        equal(active.cursor, #before + #expected, "cursor stays after inserted link")
        equal(env.ChatFrame1EditBox.text, "Keep my draft", "inactive chat box untouched")
    end
    click("", raw, "", native)
    click("Need help ", raw, " and " .. nativeLink(3), native)
    click("Café " .. raw .. " ", raw, "!", native)
    click("Hello ", "", " world", native)
    click(raw .. " and ", "", "!", native)
    click(".quest add ", raw, "", "1")
    env.GetFixedLink = function(text) return "|cffffff00" .. text .. "|r" end
    click("Hello ", env.GetFixedLink(raw), "", native)
    click("Hello ", raw, "", native)
    active = editBox("Before " .. raw .. " after")
    active.GetCursorPosition, active.SetCursorPosition = nil, nil
    hooks.ChatFrame_OnHyperlinkShow({}, "questie:1:Player-GUID", raw, "LeftButton")
    equal(active.text, "Before " .. native .. " after", "literal replacement without cursor APIs")
    hooks.ChatFrame_OnHyperlinkShow({}, "quest:1:10", native, "LeftButton")
    hooks.ChatFrame_OnHyperlinkShow({}, "questie:1:Player-GUID", raw, "RightButton")
    equal(active.text, "Before " .. native .. " after", "native links and right-clicks are ignored")
    env.GetFixedLink, active = nil, env.ChatFrame1EditBox
end

-- Exercise all message paths with nil/empty quest names and a usable native-only quest.
for _, id in ipairs({2, 4, 5}) do
    local expected = id == 2 and nativeLink(2) or "Quest " .. id
    local function checkMessage(callback, label)
        local before = #printed
        callback()
        equal(#printed, before + 1, label .. " prints once")
        assert(printed[#printed]:find(expected, 1, true), label .. " must retain a readable quest reference")
    end
    checkMessage(function() announce:AnnounceObjectiveToChannel(id, "Objective", "1/1") end, "objective")
    checkMessage(function() announce:AnnounceQuestItemLootedToChannel(id, 100 + id) end, "quest item")
    for _, method in ipairs({"AcceptedQuest", "AbandonedQuest", "CompletedQuest"}) do
        checkMessage(function() announce[method](announce, id) end, method)
    end
    itemQuestId, profile.questAnnounceLocally = id, false
    checkMessage(function() announce:ItemLooted("|Hitem:" .. (200 + id) .. "|h[Quest item]|h", "Player", nil, nil, "Player") end,
        "self item announcement")
    profile.questAnnounceLocally = true
    checkMessage(function() announce.IncompleteBreadcrumbQuest(1, id) end, "incomplete breadcrumb")
    checkMessage(function() assert(module("BreadcrumbQuests").AbandonQuest(2, id)) end, "breadcrumb abandonment")
end
-- Solo starter-item notifications honor their item toggle and the master silence setting.
profile.questAnnounceChannel = "disabled"
itemQuestId = 1
local itemId = 500
local getItemInfo = env.GetItemInfo
env.GetItemInfo = function(id) return "Item " .. id, "[Item " .. id .. "]" end
for _, items in ipairs({true, false}) do
    for _, locally in ipairs({true, false}) do
        for _, shutUp in ipairs({true, false}) do
            itemId = itemId + 1
            profile.questAnnounceItems, profile.questAnnounceLocally, profile.questieShutUp = items, locally, shutUp
            local before = #printed
            announce:ItemLooted("|Hitem:" .. itemId .. "|h[Test]|h", "Player", nil, nil, "Player")
            local expected = items and not shutUp and 1 or 0
            equal(#printed, before + expected, "starter-item notification respects settings")
            if expected == 1 then
                local wording = locally and "Picked up " or "You picked up "
                equal(printed[#printed], wording .. "[Item " .. itemId .. "] which starts "
                    .. link:GetQuestHyperLink(1) .. "!", "enabled notification preserves wording and links")
            end
        end
    end
end
env.GetItemInfo = getItemInfo

-- The quest starter sound uses the same loot lookup, independently of chat preferences.
local sounds = {}
env.PlaySoundFile = function(path, channel)
    equal(channel, "Master", "quest starter sound uses the Wrath sound channel")
    sounds[#sounds + 1] = path
end
profile.questAnnounceItems = false
profile.questItemLootedSoundChoiceName = "Window Close"
local starterLoot = "|Hitem:1972|h[Westfall Deed]|h"
announce:ItemLooted(starterLoot, "Player", nil, nil, "Player")
equal(#sounds, 0, "starter sound is opt-in")
profile.soundOnQuestItemLooted = true
local beforeSound = #printed
announce:ItemLooted(starterLoot, "Player", nil, nil, "Player")
equal(sounds[1], "Sound/Interface/AuctionWindowClose.wav", "own starter loot plays the selected Wrath sound")
equal(#printed, beforeSound, "sound does not enable chat announcements")
announce:ItemLooted(starterLoot, "OtherPlayer", nil, nil, "")
itemQuestId = 0
announce:ItemLooted("|Hitem:117|h[Tough Jerky]|h", "Player", nil, nil, "Player")
equal(#sounds, 1, "another player's loot and ordinary loot stay silent")
profile.soundOnQuestItemLooted = false

-- Exercise quest-link progress with the original sparse objective indices.
local addPlayerProgress
for index = 1, 30 do
    local name, value = debug.getupvalue(link.CreateQuestTooltip, index)
    if name == "_AddPlayerQuestProgress" then
        addPlayerProgress = value
        break
    end
end
assert(addPlayerProgress)
env.Questie.Colorize = function(_, text) return text end
db.IsComplete = function() return 0 end
lib.GetObjectiveDescription = function(_, objective) return objective.Description end
lib.GetRGBForObjective = function() return "" end
module("QuestiePlayer").currentQuestlog = {[1] = true}
local cache = module("QuestLogCache")
local native = {type = "item", raw_text = "Étoffe de laine : 2/5"}
cache.TryGetQuest = function() return {objectives = {[3] = native}} end
local objective = {Index = 3, Type = "item", Description = "Wool Cloth", Collected = 2, Needed = 5}
local function progressLine()
    local lines = {}
    addPlayerProgress({AddLine = function(_, text) lines[#lines + 1] = text end}, {Id = 1, Objectives = {[3] = objective}})
    return lines[3]
end
equal(progressLine(), " - Étoffe de laine : 2/5|r", "quest links preserve native wording and counter placement")
objective.Collected = 3
equal(progressLine(), " - Wool Cloth: 3/5|r", "updated progress wins over a stale client text counter")
objective.Collected, objective.IsRequiredSourceItem = 2, true
equal(progressLine(), " - Wool Cloth: 2/5|r", "synthetic source items cannot borrow a native row")
objective.IsRequiredSourceItem = nil
objective.Type, objective.Needed, native.type, native.raw_text = "event", 0, "event", "Read the note."
equal(progressLine(), " - Read the note.|r", "action instructions keep their text without a fabricated counter")

local sent = {}
env.SendChatMessage = function(message, channel)
    assert(message:find("{rt1} Questie: ", 1, true) == 1)
    sent[#sent + 1] = channel
end
local function checkChannel(setting, expected, locally)
    profile.questAnnounceChannel, profile.questAnnounceLocally = setting, locally
    local before, localBefore = #sent, #printed
    for i = 1, 2 do
        announce:AnnounceObjectiveToChannel(2, setting .. tostring(pvp) .. tostring(raid) .. tostring(grouped), "1/1")
    end
    equal(#printed, localBefore + (locally and 1 or 0), "local output and duplicate suppression")
    equal(#sent, before + (expected and 1 or 0), "group output and duplicate suppression")
    equal(sent[before + 1], expected, "announcement channel")
end
checkChannel("both", nil, true)
grouped = true
checkChannel("both", "PARTY", true)
checkChannel("party", "PARTY", false)
checkChannel("raid", nil, false)
raid = true
checkChannel("both", "RAID", true)
checkChannel("party", nil, true)
checkChannel("raid", "RAID", false)
pvp = true
checkChannel("both", nil, true)
raid = false
checkChannel("party", nil, true)

print("Missing quest links: native fallbacks, chat preservation, announcement formats and item settings passed")
