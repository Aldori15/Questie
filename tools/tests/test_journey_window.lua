-- Run from the addon root with Lua 5.2+. Exercises the Wrath window, pooled list and controller.
local env = setmetatable({}, {__index = _G})
env._G, env.UISpecialFrames = env, {}
env.unpack, env.date = table.unpack, os.date
local modules, native, timers, displayed = {}, {}, {}, {}
local function module(_, name)
    modules[name] = modules[name] or {private = {}}
    return modules[name]
end
local function noop() end
local function equal(actual, expected, label)
    assert(actual == expected, label .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
env.QuestieLoader = {CreateModule = module, ImportModule = module}
env.Questie = {started = true, db = {char = {journey = {}, journeyWindow = {}}, global = {},
    profile = {showJourneyQuestID = true, showJourneyNPCID = true, showJourneyObjectID = true}}, Print = noop}
local completions = 0
env.QuestieCompat = {RequestCompletedQuestRefresh = function() completions = completions + 1 end,
    GetUnboundedStringWidth = function(label) return #label:GetText() * 6 end,
    C_Timer = {NewTimer = function(_, callback)
        local ticker = {callback = callback, Cancel = function(self) self.cancelled = true end}
        timers[#timers + 1] = ticker
        return ticker
    end}}
env.InCombatLockdown = function() return env.combat end
env.UnitAffectingCombat = function() return false end
env.UnitName = function() return "Tester" end
env.UnitClass = function() return "Mage", "MAGE" end
env.CLASS_ICON_TCOORDS = {MAGE = {0.25, 0.49609375, 0, 0.25}}
env.PlaySound = noop
env.geterrorhandler = function() return error end
env.GameTooltip = {GetOwner = noop}

local methods = {}
function methods:SetToplevel(value) self.toplevel = value end
function methods:Raise() self.raised = true end
function methods:SetScript(key, callback) self.scripts[key] = callback end
function methods:HookScript(key, callback)
    local original = self.scripts[key]
    self.scripts[key] = function(...)
        if original then original(...) end
        callback(...)
    end
end
function methods:GetScript(key) return self.scripts[key] end
function methods:Fire(key, ...) if self.scripts[key] then self.scripts[key](self, ...) end end
function methods:GetParent() return self.parent end
function methods:SetParent(parent) self.parent = parent end
function methods:GetName() return self.name end
function methods:SetSize(width, height) self.width, self.height = width, height end
function methods:GetSize() return self:GetWidth(), self:GetHeight() end
function methods:GetWidth() return self.width or 300 end
function methods:GetHeight() return self.height or 325 end
function methods:SetWidth(width) self.width = width end
function methods:SetHeight(height) self.height = height end
function methods:IsShown() return self.shown end
function methods:Show() if not self.shown then self.shown = true; self:Fire("OnShow") end end
function methods:Hide() if self.shown then self.shown = false; self:Fire("OnHide") end end
function methods:RegisterEvent(event) self.event = event end
function methods:SetText(value) self.text = value; self:Fire("OnTextChanged", false) end
function methods:GetText() return self.text or "" end
function methods:SetFontString(label) self.label = label end
function methods:GetFontString() return self.label end
function methods:GetValue() return self.value or 0 end
function methods:SetValue(value)
    value = math.max(self.minimum or 0, math.min(self.maximum or 1000, value))
    if value ~= self:GetValue() then self.value = value; self:Fire("OnValueChanged") end
end
function methods:SetMinMaxValues(minimum, maximum)
    self.minimum, self.maximum = minimum, maximum
    self:SetValue(self:GetValue())
end
function methods:GetEffectiveScale() return 1 end
function methods:GetLeft() return 0 end
function methods:Enable() self.disabled = false end
function methods:Disable() self.disabled = true end
local function create(kind, name, parent)
    local frame = setmetatable({kind = kind, name = name, parent = parent, scripts = {}, shown = true},
        {__index = function(_, key)
            if methods[key] then return methods[key] end
            if key:match("^Set") or key:match("^Register") or key:match("^Enable") or key:match("^Clear")
                or key:match("Highlight$") or key == "StopMovingOrSizing" then return noop end
        end})
    native[#native + 1] = frame
    if name then env[name] = frame end
    return frame
end
function methods:CreateFontString() return create("FontString", nil, self) end
function methods:CreateTexture() return create("Texture", nil, self) end
env.CreateFrame = create
env.UIParent = create("Frame")
env.UIParent:SetSize(1200, 900)
env.LibStub = function()
    return {Create = function(_, kind)
        return {frame = create(kind), scrollbar = create("Slider"), SetScroll = noop, SetLayout = noop,
            DoLayout = noop, PauseLayout = noop, ResumeLayout = noop, ReleaseChildren = noop, SetText = noop,
            SetFullWidth = noop, AddChild = noop}
    end}
end

setmetatable(module(nil, "l10n"), {__call = function(_, key, ...) return key:format(...) end})
modules.l10n.translations = {["Elwynn Forest"] = {enUS = true}, Westfall = {enUS = true}}
modules.l10n.zoneLookup = {[0] = {[12] = "Elwynn Forest", [40] = "Westfall"}}
modules.l10n.questCategoryLookup = {[-161] = "Mage"}
module(nil, "QuestieOptions").HideFrame = noop
module(nil, "QuestieOptionsEngine").StyleActionButton = function(_, action) action.frame.styled = true end
modules.QuestieOptionsEngine.SetActionButtonSelected = function(_, action, selected) action.frame.selected = selected end
module(nil, "QuestieLib").AddonPath = "Interface\\AddOns\\Questie-335\\"
modules.QuestieLib.GetEffectiveQuestLevel = function() return 7 end
local db = module(nil, "QuestieDB")
db.QuestPointers, db.NPCPointers, db.ObjectPointers, db.ItemPointers = {[60] = true, [9] = true, [160] = true}, {}, {}, {}
env.QuestieCompat.QuestTag = {[9] = 81, [6281] = 62}
env.Questie.icons = {dungeonquest = "purple", dungeonquest_complete = "purple-complete",
    raidquest = "orange", raidquest_complete = "orange-complete", complete = "complete"}
db.IsDungeonQuest = function(id) return env.QuestieCompat.QuestTag[id] == 81 end
db.QuestPointers[6281] = true
db.IsRaidQuest = function(id)
    assert(env.QuestieCompat.QuestTag[id], "raid browser only checks tagged quests")
    return env.QuestieCompat.QuestTag[id] == 62
end
db.QueryQuestSingle = function(id, key)
    if key == "zoneOrSort" then return ({[60] = 12, [9] = 40, [160] = 0, [1860] = -161, [999] = -9999})[id] end
    return ({[60] = "Kobold Candles", [9] = "The Killing Fields", [160] = "Other quest",
    [117] = "Thunderbrew Lager", [6281] = "Continue to Stormwind"})[id] end
db.GetQuest = function(id) return {Id = id} end
db.IsComplete = function() return 0 end
for id = 1, 7000 do db.NPCPointers[id] = true end
db.QueryNPCSingle = function(id) return "Test NPC " .. id end
module(nil, "QuestiePlayer").GetCurrentZoneId = function() return 12 end
modules.QuestiePlayer.GetPlayerLevel = function() return 7 end
modules.QuestiePlayer.currentQuestlog = {[60] = {Objectives = {{Completed = true}, {Completed = false}}}}
module(nil, "QuestDetailsFrame").Draw = function(_, _, quest) displayed[#displayed + 1] = quest.Id end
module(nil, "QuestieSearchResults").SpawnDetailsFrame = function(_, _, id) displayed[#displayed + 1] = -id end
assert(loadfile("Modules/Journey/JourneyEntityData.lua", "t", env))()
modules.JourneyEntityData.Start = noop
modules.JourneyEntityData.Color = function() return 1, 1, 1 end

assert(loadfile("Modules/Map/InstanceLocations.lua", "t", env))()
assert(loadfile("Database/Zones/zoneDB.lua", "t", env))()
for _, file in ipairs({"QuestieJourney", "QuestieJourneyUtils", "JourneyBrowser", "JourneyList", "JourneyHints", "JourneyWindow"}) do
    assert(loadfile("Modules/Journey/" .. file .. ".lua", "t", env))()
end
do
    local list = modules.JourneyList.Create(env.UIParent, noop)
    local rowData = {text = "A name", note = "A long note with status text"}
    list:SetSize(110, 25)
    list:SetRows({rowData})
    local row
    for _, candidate in ipairs(native) do
        if candidate.data == rowData then row = candidate; break end
    end
    assert(row)
    equal(row.note:GetWidth(), 48, "long note uses the remaining width beside the whole title")
    equal(row.titleWidth, 36, "truncated note leaves room for the whole title")
    local tooltip = env.GameTooltip
    local hoverNote
    tooltip.SetOwner, tooltip.SetText, tooltip.Show = noop, noop, noop
    tooltip.AddLine = function(_, line) hoverNote = line end
    row:Fire("OnEnter")
    equal(hoverNote, rowData.note, "hover displays the full note")

    list:SetWidth(95)
    list:Fire("OnSizeChanged")
    equal(row.note:GetText(), "", "note is omitted when too little room remains")
    assert(row.titleWidth > 36, "unused note space is available to the title")
    list:SetWidth(400)
    list:Fire("OnSizeChanged")
    equal(row.note:GetWidth(), #rowData.note * 6, "expanding the list restores the full note")
    equal(row.hiddenNote, nil, "a fully visible note clears its overflow text")

    list:SetRows({{text = "Old Lion Statue", kind = "object", id = 31, searchResult = true}})
    equal(row.note:GetText(), "Object ID: 31", "object search results label the number")
    list:SetWidth(170)
    list:Fire("OnSizeChanged")
    equal(row.note:GetText(), "", "a narrow row can hide the ID without showing a partial number")
    list:SetWidth(400)
    list:Fire("OnSizeChanged")
    env.Questie.db.profile.showJourneyObjectID = false
    list:Fire("OnSizeChanged")
    equal(row.note:GetText(), "", "the Journey ID setting controls the row label")
    env.Questie.db.profile.showJourneyObjectID = true

    local results = {}
    for _, id in ipairs({1860, 9, 60, 160, 999}) do
        results[#results + 1] = {kind = "quest", id = id, text = "Quest", searchResult = true}
    end
    list:SetSize(400, 125)
    list:SetRows(results)
    equal(results[1].note, "Mage", "class sort resolves to a category")
    equal(results[2].note, "Westfall", "positive area resolves to a zone")
    equal(results[3].note, "1/2", "progress takes priority over the zone")
    equal(results[4].note, nil, "zero has no location")
    equal(results[5].note, nil, "unknown sort has no location")
    equal(row.note:GetText(), "Mage  Quest ID: 1860", "category and ID share a wide row")
    list:SetWidth(110)
    list:Fire("OnSizeChanged")
    equal(row.note:GetText(), "Mage", "narrow rows drop the ID as a whole")
end
do
    db.ItemPointers = {[11] = true, [12] = true}
    db.QueryItemSingle = function(id) return id == 11 and "Localized item" or "" end
    env.GetItemInfo = function(id)
        assert(id == 12, "valid database names skip the client lookup")
        return "Client item"
    end
    for _, query in ipairs({"12", "client item", "localized item"}) do
        local items
        modules.JourneyBrowser.Search(query, noop, function(kind, matches)
            if kind == "item" then items = matches end
        end)
        equal(items[1].text, query == "localized item" and "Localized item" or "Client item", "item search uses displayed names")
    end
    db.ItemPointers, db.QueryItemSingle, env.GetItemInfo = {}, nil, nil
end
local journey = modules.QuestieJourney
journey.zoneMap = {[12] = {[60] = true}, [40] = {[9] = true, [117] = true, [6281] = true}}
journey.continents = {[1] = "Eastern Kingdoms", [2] = "Kalimdor", [6] = "Battlegrounds", [7] = "Mage", [8] = "Professions", [9] = "Events"}
do
    assert(loadfile("Localization/lookups/lookupZones.lua", "t", env))()
    local instances = modules.l10n.zoneCategoryLookup[5]
    local raids = {1977, 2717, 3607, 3805, 3836, 3923, 4603, 4722, 4812}
    local zones = modules.ZoneDB
    local rebuild, relevant = zones.RebuildZonesWithQuests, zones.GetRelevantZones
    zones.RebuildZonesWithQuests = function() return journey.zoneMap end
    local includeRaids = true
    zones.GetRelevantZones = function()
        local group = {[206] = instances[206]}
        if includeRaids then
            for _, id in ipairs(raids) do group[id] = assert(instances[id]) end
        end
        return {[1] = {[12] = "Elwynn Forest", [40] = "Westfall"}, [5] = group}
    end
    journey:RefreshQuestZoneData()
    for _, id in ipairs(raids) do
        equal(journey.zones[10][id], instances[id], "Wrath raid belongs to Raids")
        equal(journey.zones[5][id], nil, "raid removed from Dungeons")
    end
    includeRaids = false
    journey:RefreshQuestZoneData()
    equal(journey.continents[10], nil, "empty raid directory disappears after refresh")
    includeRaids = true
    journey:RefreshQuestZoneData()
    zones.RebuildZonesWithQuests, zones.GetRelevantZones = rebuild, relevant
end
journey.private.questsByZone.CategorizeQuests = function(_, ids)
    local group = {value = "a", text = "Available Quests", children = {}}
    local repeatable = {value = "r", text = "Repeatable Quests", children = {}}
    local missing = {value = "p", text = "Missing Requirement", children = {}}
    for id in pairs(ids) do
        local category = id == 117 and repeatable or id == 6281 and missing or group
        category.children[#category.children + 1] = {value = id, text = db.QueryQuestSingle(id)}
    end
    return {group, repeatable, missing}
end
journey.private.GetEntryText = function(_, entry) return entry.Title end

do
    local entry = {value = 9, text = "Dungeon quest"}
    local groups = {{value = "a", text = "Available", children = {entry}}}
    equal(modules.JourneyBrowser.GetQuestRows(groups, {})[2].icon, "purple", "available dungeon marker")
    modules.QuestiePlayer.currentQuestlog[9] = {}
    entry.icon = "complete"
    equal(modules.JourneyBrowser.GetQuestRows(groups, {})[2].icon, "purple-complete", "dungeon turn-in marker")
    modules.QuestiePlayer.currentQuestlog[9] = nil
    entry.value, entry.icon = 6281, nil
    equal(modules.JourneyBrowser.GetQuestRows(groups, {})[2].icon, "orange", "available raid marker")
end

do
    local entries = {}
    local order = {}
    for _, row in ipairs(modules.JourneyBrowser.Build({kind = "overview"}, {}, noop)) do
        entries[row.key] = row
        if row.source.kind == "group" then order[#order + 1] = row.source.id end
    end
    equal(table.concat(order, ","), "2,1,5,6,10,7,8,9", "overview groups follow map order")
    equal(entries["group:5"].text, "Dungeons", "dungeons have a separate directory")
    equal(entries["group:10"].text, "Raids", "raids have a separate directory")
    equal(entries["group:10"].art, modules.JourneyBrowser.Art("raid"), "raid directory artwork")
    local icons = modules.QuestieLib.AddonPath .. "Icons\\"
    equal(entries["recommended:0"].icon, icons .. "available.blp", "available quests use the quest marker")
    equal(entries["all:0"].icon, icons .. "QuestBook.blp", "all quests use the quest book")
    equal(entries["group:6"].icon, icons .. "pvpquest.blp", "Battlegrounds use the PvP marker")
    equal(entries["group:7"].iconCoords, env.CLASS_ICON_TCOORDS.MAGE, "class row uses the player's own class icon")
    equal(entries["group:8"].icon, "Interface\\Icons\\Trade_Engineering", "professions use a profession icon")
    equal(entries["group:9"].icon, icons .. "eventquest.blp", "events use the event marker")
    equal(entries["group:1"].art, icons .. "Journey\\eastern_kingdoms.blp", "continent art is retained")
    equal(entries["raid:0"].text, "Raid Quests", "raid quest list is distinct from the instance browser")
end

do
    local entries = {}
    for _, row in ipairs(modules.JourneyBrowser.Build({kind = "group", id = 5}, {}, noop)) do entries[row.key] = row end
    equal(entries["zone:206"].art, modules.JourneyBrowser.Art("dungeon"), "Utgarde Keep uses dungeon art")
    equal(entries["zone:4812"], nil, "Icecrown Citadel is absent from the dungeon list")
    entries = {}
    for _, row in ipairs(modules.JourneyBrowser.Build({kind = "group", id = 10}, {}, noop)) do entries[row.key] = row end
    equal(entries["zone:206"], nil, "Utgarde Keep is absent from the raid list")
    equal(entries["zone:4812"].art, modules.JourneyBrowser.Art("raid"), "Icecrown Citadel uses raid art")
    equal(entries["zone:2717"].art, modules.JourneyBrowser.Art("raid"), "Molten Core uses raid art")
end

local function drain(window)
    for _ = 1, 50 do
        if not window:GetScript("OnUpdate") then return end
        window:Fire("OnUpdate")
    end
    error("Journey job did not finish")
end

env.combat = true
equal(journey:Show(), nil, "combat blocks opening Journey")
env.combat = false
journey:OpenZone(40)
local window = assert(env.QuestieJourneyFrame)
assert(window.toplevel, "Journey stacks as a top-level window")
journey:Show()
assert(window.raised, "opening an already visible Journey brings it forward")
drain(window)
equal(completions, 1, "opening Journey refreshes known completions")
local function FindRow(key)
    for _, frame in ipairs(native) do
        if frame.data and frame.data.key == key and frame:IsShown() then return frame end
    end
end
assert(FindRow("category:a:9"), "cold map shortcut starts Journey on Westfall")
assert(not FindRow("category:r:117") and not FindRow("category:p:6281"), "secondary categories start collapsed")
assert(FindRow("category:r")):Fire("OnClick")
drain(window)
assert(FindRow("category:r:117"), "a collapsed category can be expanded")
journey:HideJourneyWindow()
journey:OpenZone(40)
drain(window)
assert(FindRow("category:r:117"), "reopening a zone remembers explicit expansion")
local westfallTabs = 0
for _, control in ipairs(native) do
    assert(control:GetText() ~= "Unknown Zone", "named map shortcut never creates an unknown tab")
    if control.kind == "Button" and control:GetText() == "Westfall" then
        westfallTabs = westfallTabs + 1
        equal(control.styled, true, "zone tab uses the Settings button style")
        equal(control.selected, true, "opened zone tab is selected")
    end
end
equal(westfallTabs, 1, "reopening Westfall reuses its existing tab")
journey.zoneMap[123456] = {}
equal(modules.JourneyBrowser.Zone(123456), nil, "an unnamed area cannot create a tab")
journey:OpenZone(12)
drain(window)
local westfallClose, elwynnClose
for _, control in ipairs(native) do
    if control.kind == "Button" and control:GetText() == "X" and control:IsShown() then
        if control:GetParent():GetText() == "Westfall" then westfallClose = control end
        if control:GetParent():GetText() == "Elwynn Forest" then elwynnClose = control end
    end
end
assert(westfallClose and elwynnClose, "multiple zone tabs have visible close buttons")
westfallClose:Fire("OnClick")
assert(not westfallClose:IsShown() and not elwynnClose:GetParent():IsShown(), "the final tab cannot be closed")
local row = assert(FindRow("category:log:60"), "the current zone opens with active quests first")
equal(row.data.note, "1/2", "active quest shows progress")
row:Fire("OnClick")
equal(displayed[#displayed], 60, "native quest row opens the existing authoritative details")

local search
for _, frame in ipairs(native) do if frame.kind == "EditBox" then search = frame; break end end
assert(search)
local function FindButton(text, parent)
    for _, control in ipairs(native) do
        if control.kind == "Button" and control:GetText() == text and control:IsShown()
            and (not parent or control:GetParent() == parent) then return control end
    end
end
local function TypeQuery(text)
    search:SetText(text)
    search:Fire("OnTextChanged", true)
end
search:SetText("60")
search:Fire("OnEnterPressed")
equal(window:GetScript("OnUpdate"), nil, "numeric ID search completes before the next frame")
assert(FindRow("quest:60"), "exact quest ID is shown immediately")
assert(not FindRow("quest:160"), "numeric search does not include partial ID matches")
assert(not FindRow("npc:60"), "quest results exclude other entity types")
for _, control in ipairs(native) do
    if control.kind == "Button" and control:GetText() == "NPCs (1)" then control:Fire("OnClick"); break end
end
assert(FindRow("npc:60"), "NPC tab displays its own results")
equal(FindRow("npc:60").note:GetText(), "NPC ID: 60", "the NPC tab identifies each ID")
assert(not FindRow("quest:60"), "switching result tabs replaces the visible list")
local savedSearch = assert(FindButton("Search - 60"))
local zone = assert(FindButton("Elwynn Forest"), "search keeps the zone tab open")
TypeQuery("9")
timers[#timers].callback()
assert(FindButton("Search - 9"), "typing opens a separate search tab")
TypeQuery("160")
timers[#timers].callback()
assert(not FindButton("Search - 9"), "typing updates the draft tab")
local secondSearch = assert(FindButton("Search - 160"))
search:Fire("OnEditFocusLost")
assert(FindRow("quest:160"), "leaving the box keeps the latest query")
equal(FindRow("quest:160").note:GetText(), "Quest ID: 160", "the Quests tab identifies each ID")

TypeQuery(" [60] ")
timers[#timers].callback()
assert(FindRow("npc:60"), "a bracketed query reuses the search and restores its selected result type")
equal(displayed[#displayed], -60, "returning to a search restores the selected details")
equal(FindButton("Search - 60"), savedSearch, "repeating a query keeps its existing tab")
assert(FindButton("Search - 160"), "saved searches remain available when a different search is recalled")
local clear = assert(FindButton("X", search))
clear:Fire("OnClick")
equal(search:GetText(), "", "clear empties the search box")
assert(not clear:IsShown(), "clear hides while the input is empty")
drain(window)
assert(FindRow("category:log:60") and zone.selected, "clear returns to the zone tab")
assert(FindButton("Search - 60") and FindButton("Search - 160"), "clearing the input keeps saved searches")
assert(FindButton("X", secondSearch)):Fire("OnClick")
assert(not FindButton("Search - 160") and zone.selected, "closing an inactive search leaves the zone visible")

search:SetText("Test NPC 12")
search:Fire("OnEnterPressed")
drain(window)
local manyResults = assert(FindButton("Search - Test NPC 12"))
local scroll = env.QuestieJourneyListScrollBar
scroll:SetValue(8)
local selectedNPC
for _, candidate in ipairs(native) do
    if candidate:IsShown() and candidate.data and candidate.data.kind == "npc" then
        selectedNPC = candidate.data.id
        candidate:Fire("OnClick")
        break
    end
end
assert(selectedNPC, "a scrolled NPC search has a selectable result")
zone:Fire("OnClick")
drain(window)
manyResults:Fire("OnClick")
drain(window)
equal(scroll:GetValue(), 8, "search tabs restore their result scroll position")
equal(displayed[#displayed], -selectedNPC, "search tabs restore a selected result beyond the first row")
assert(FindButton("X", manyResults)):Fire("OnClick")
drain(window)
assert(not FindButton("Search - Test NPC 12"), "closing the active search removes the tab")

search:SetText("The Killing Fields")
search:Fire("OnEnterPressed")
assert(FindRow("quest:9"), "quest names publish before a large NPC scan finishes")
assert(window:GetScript("OnUpdate"), "remaining name searches continue in the background")

search:SetText("Test NPC")
search:Fire("OnEnterPressed")
window:Fire("OnUpdate")
assert(window:GetScript("OnUpdate"), "search yields with many candidates")
journey:OpenZone(40)
drain(window)
assert(FindRow("category:a:9"), "switching zones cancels the stale search")
assert(not FindRow("npc:1"), "cancelled search does not publish results")

journey:OpenEntity("npc", 12)
drain(window)
equal(displayed[#displayed], -12, "entity links open NPC details")
env.Questie.db.char.journey = {{Title = "A note", Timestamp = 100, Event = "Note", Note = "Text"}}
journey:OpenTab("journey")
drain(window)
assert(FindRow("entry:1"), "saved history appears in the history tab")
equal(FindRow("entry:1").data.icon, "Interface\\Icons\\INV_Misc_Note_03", "manual notes use note artwork")

local categorized = 0
local categorize = journey.private.questsByZone.CategorizeQuests
journey.private.questsByZone.CategorizeQuests = function(self, ids)
    categorized = categorized + 1
    return categorize(self, ids)
end
window:OpenSource({kind = "raid", id = 0, title = "Raid Quests"}, true)
drain(window)
equal(categorized, 1, "opening Raid Quests categorizes its candidates")
assert(not FindRow("category:a") and not FindRow("category:p:6281"), "only raid quests appear and Missing Requirement starts collapsed")
assert(FindRow("category:p")):Fire("OnClick")
assert(FindRow("category:p:6281"), "expanding Missing Requirement shows its quests immediately")
assert(FindRow("category:p")):Fire("OnClick")
assert(not FindRow("category:p:6281"), "collapsing Missing Requirement hides its quests immediately")
equal(window:GetScript("OnUpdate"), nil, "toggling a category does not start a new job")
equal(categorized, 1, "toggling a category reuses the current groups")
window:RequestRefresh()
timers[#timers].callback()
drain(window)
equal(categorized, 2, "a quest update still recategorizes the current page")

do
    db.QuestPointers[117], db.QuestPointers[118] = true, true
    db.IsRepeatable = function(id) return id == 117 end
    db.IsDailyQuest = function(id) return id == 118 end
    db.IsWeeklyQuest, db.IsMonthlyQuest = noop, noop
    journey.zoneMap[40][60] = true
    journey.zoneMap[206] = {[60] = true}
    journey.zoneMap[4812] = {[9] = true, [6281] = true}
    env.Questie.db.char.complete = {[60] = true, [117] = true, [118] = true}
    journey.private.questsByZone.CategorizeQuests = function(_, ids, forSummary)
        local groups = {
            {value = "a", text = "Available", children = {}},
            {value = "c", text = "Completed", children = {}},
            {value = "p", text = "Missing Requirement", children = {}},
            {value = "u", text = "Unobtainable", children = {}},
        }
        for id in pairs(ids) do
            if forSummary then assert(id ~= 117 and id ~= 118, "repeatable and daily quests never enter the completion tally") end
            local group = env.Questie.db.char.complete[id] and 2 or (id == 6281 and 3 or (id == 160 and 4 or 1))
            local children = groups[group].children
            children[#children + 1] = {value = id, text = db.QueryQuestSingle(id)}
        end
        return groups
    end

    local done, limit, seconds = 0, 25, 3661
    env.GetDailyQuestsCompleted = function() return done end
    env.GetMaxDailyQuests = function() return limit end
    env.GetQuestResetTime = function() return seconds end
    env.QuestieCompat.GetQuestResetTime = env.GetQuestResetTime
    window:OpenSource({kind = "overview", title = "Overview"})
    drain(window)

    local daily, count, reset, bar
    for _, control in ipairs(native) do
        if control.text == "Daily quests  0/25  (25 remaining)" then
            count, daily = control, control:GetParent()
        end
    end
    assert(daily and daily:IsShown(), "Overview shows the daily allowance without a bridge")
    for _, control in ipairs(native) do
        if control:GetParent() == daily then
            if control.kind == "Frame" then bar = control end
            if control ~= count and control.kind == "FontString" then reset = control end
        end
    end
    equal(reset.text, "Resets in 01:01:01", "daily timer shows hours, minutes and seconds")
    local fill
    for _, control in ipairs(native) do
        if control:GetParent() == bar and control.kind == "Texture" and not control:IsShown() then fill = control end
    end
    assert(fill, "empty daily bar hides the fill")
    local function ResizeDaily(width, expected)
        bar:SetWidth(width)
        bar:Fire("OnSizeChanged", width, 6)
        assert(fill:IsShown(), "nonzero progress remains visible")
        equal(fill:GetWidth(), expected, "fill tracks the resized bar immediately")
    end
    done = 1
    daily:Fire("OnUpdate", 1)
    ResizeDaily(1000, 40)
    ResizeDaily(500, 20)
    ResizeDaily(800, 32)
    done, seconds = 17, 3660
    daily:Fire("OnUpdate", 0.5)
    equal(fill:GetWidth(), 32, "daily refresh is throttled")
    daily:Fire("OnUpdate", 0.5)
    equal(count.text, "Daily quests  17/25  (8 remaining)", "turn-ins update while Overview stays open")
    equal(fill:GetWidth(), 544, "daily bar follows native progress")
    equal(reset.text, "Resets in 01:01:00", "reset countdown ticks")
    done, limit, seconds = 20, 20, 0
    daily:Fire("OnUpdate", 1)
    equal(count.text, "Daily quests  20/20  (0 remaining)", "uses reported cap")
    equal(fill:GetWidth(), 800, "bar adjusts to cap")
    ResizeDaily(600, 600)
    done, seconds = 0, 86400
    daily:Fire("OnUpdate", 1)
    equal(fill:IsShown(), false, "daily rollover clears the bar")
    equal(reset.text, "Resets in 24:00:00", "rollover uses the next reset")
    env.GetQuestResetTime = nil
    daily:Fire("OnUpdate", 1)
    equal(reset.text, "", "missing timer leaves the daily count visible")
    local worker
    for _, candidate in ipairs(native) do
        if candidate:GetParent() == window and candidate:GetScript("OnUpdate") then worker = candidate end
    end
    assert(worker, "completion has its own background worker")
    local function FinishCount()
        for _ = 1, 50 do
            if not worker:GetScript("OnUpdate") then return end
            worker:Fire("OnUpdate")
        end
        error("Journey completion job did not finish")
    end
    equal(FindRow("group:1").data.completion, nil, "Overview opens before the completion tally finishes")
    FinishCount()
    equal(FindRow("group:1").completionBar.text.text, "1/3", "group counts shared quests once and excludes unobtainable quests")
    equal(FindRow("all:0").completionBar.text.text, "1/3", "global total counts a shared quest once")
    equal(FindRow("group:5").completionBar.text.text, "1/1", "dungeons count only dungeon quests")
    equal(FindRow("group:10").completionBar.text.text, "0/2", "raid locations count quests independently of raid tags")
    equal(FindRow("raid:0").completionBar.text.text, "0/1", "raid tally counts only eligible raid quests")
    equal(FindRow("recommended:0").data.completion, nil, "available quests does not have a completion bar")

    env.Questie.db.char.complete[9] = true
    journey:RefreshCompletionView()
    timers[#timers].callback()
    drain(window)
    FinishCount()
    equal(FindRow("group:1").completionBar.text.text, "2/3", "completed quest refreshes the Overview without reopening")
    assert(FindRow("group:1")):Fire("OnClick")
    drain(window)
    equal(daily:IsShown(), false, "daily progress only appears on Overview")
    env.GetDailyQuestsCompleted, env.GetMaxDailyQuests, env.QuestieCompat.GetQuestResetTime = nil, nil, nil
    equal(FindRow("zone:40").completionBar.text.text, "2/3", "zone uses its own quest membership")
    equal(FindRow("zone:12").completionBar.text.text, "1/1", "completed zone shows a full bar")
    window:OpenSource({kind = "all", id = 0, title = "All Quests"})
    drain(window)
    local completionFooter
    for _, candidate in ipairs(native) do
        if candidate:GetParent() == window and candidate.text == "2/3 eligible one-time quests completed" then
            completionFooter = candidate
        end
    end
    assert(completionFooter, "All Quests labels the completion tally separately from the category counts")
end

journey:HideJourneyWindow()
equal(window:IsShown(), false, "Journey closes through its normal entry point")
equal(window:GetScript("OnUpdate"), nil, "closing removes the background job")
do
    local hints, hint = modules.JourneyHints, modules.TutorialHint
    local global = env.Questie.db.global
    local minimap, map, choice = create("Button"), create("Button"), create("Frame")
    env.QuestieTutorialChooseObjectiveType = choice
    env.Questie.minimapConfigIcon = {GetMinimapButton = function() return minimap end}
    env.Questie.WorldMap = {Button = map}
    methods.IsVisible = methods.IsShown
    function methods:UnregisterAllEvents() self.event = nil end
    local shown, accept, skip
    function hint.Hide() shown, accept, skip = nil, nil, nil end
    function hint.Show(anchor, text, side, gotIt, dismiss)
        assert(anchor:IsVisible() and text and not env.combat)
        shown, accept, skip = anchor, gotIt, dismiss
        return true
    end
    map:Hide()
    global.journeyHint = "entry"
    hints.Initialize()
    local events = native[#native]
    assert(not shown, "objective selection takes priority")
    choice:Hide()
    equal(shown, minimap, "minimap entry")
    minimap:Hide()
    assert(not shown)
    map:Show()
    equal(shown, map, "world map fallback")
    skip()
    map:Hide()
    minimap:Show()
    hints.Initialize()
    assert(not shown and global.journeyHint == "done" and not events.event)

    hints.Replay()
    equal(shown, minimap, "replay after skip")
    accept()
    drain(window)
    equal(shown, FindButton("Quests"), "zone step")
    shown:Fire("OnClick")
    equal(shown, search, "search step")
    window:Hide()
    assert(not shown and global.journeyHint == "search")
    journey:Show()
    equal(shown, search, "resume on reopening")
    search:Fire("OnEditFocusGained")
    equal(shown, FindButton("+"), "search focus advances")
    shown:Fire("OnClick")
    drain(window)
    equal(global.journeyHint, "categories", "overview opened")
    equal(shown, assert(FindRow("group:5")), "point at the Dungeons row")
    local list = scroll:GetParent()
    local height = list:GetHeight()
    list:SetHeight(175)
    list:Fire("OnSizeChanged")
    scroll:SetValue(1)
    equal(shown, assert(FindRow("group:5")), "follow the category when its row changes")
    scroll:SetValue(99)
    assert(not shown, "never point at a recycled row after Dungeons scrolls out")
    scroll:SetValue(0)
    list:SetHeight(height)
    list:Fire("OnSizeChanged")
    equal(shown, assert(FindRow("group:5")), "restore the category hint on scrolling back")
    shown:Fire("OnClick")
    drain(window)
    equal(global.journeyHint, "dungeon", "dungeons opened")
    equal(shown, assert(FindRow("zone:206")), "point at the first dungeon row")
    shown:Fire("OnClick")
    drain(window)
    equal(shown, FindButton("My Journey"), "dungeon selected")
    shown:Fire("OnClick")
    equal(shown, FindButton("Questie Options"), "history opened")
    modules.QuestieOptions.OpenConfigWindow = noop
    shown:Fire("OnClick")
    assert(not shown and global.journeyHint == "done" and not events.event)
    hints.Replay()
    journey:OpenZone()
    env.combat = true
    hint.Hide()
    events:Fire("OnEvent", "PLAYER_REGEN_ENABLED")
    assert(not shown)
    env.combat = false
    events:Fire("OnEvent", "PLAYER_REGEN_ENABLED")
    equal(shown, FindButton("Quests"), "resume after combat")
    accept()
    accept()
    accept()
    drain(window)
    equal(global.journeyHint, "categories", "Got it opens Overview")
    accept()
    drain(window)
    equal(global.journeyHint, "dungeon", "Got it opens Dungeons")
    window:Hide()
    hints.Initialize()
    journey:OpenZone(12)
    equal(global.journeyHint, "dungeon", "returning in another zone preserves the dungeon step")
    equal(shown, FindButton("+"), "resume prompt points to navigation")
    accept()
    drain(window)
    assert(FindRow("zone:206"), "resume restores the dungeon directory")
    equal(global.journeyHint, "dungeon", "resume does not acknowledge the pending step")
    accept()
    accept()
    accept()
    assert(not shown and global.journeyHint == "done")

    window:Hide()
    minimap:Hide()
    map:Show()
    local openedMap
    modules.WorldMapButton.OpenJourney = function()
        openedMap = true
        map:Hide()
        journey:OpenZone(12)
    end
    hints.Replay()
    accept()
    assert(openedMap and global.journeyHint == "zone")
    skip()
    window:Hide()
    hints.Replay()
    assert(window:IsShown() and global.journeyHint == "zone", "replay without either map button")
    skip()
end
print("Journey window regressions passed (navigation, combat, pooled rows, search cancellation and saved history)")
