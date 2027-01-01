-- Run from the addon root with Lua 5.1 or 5.2+.
local function equal(actual, expected, label)
    assert(actual == expected, label .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
local function noop() end
local env = setmetatable({}, {__index = _G})
env._G, env.abs, env.tinsert = env, math.abs, table.insert
env.string = setmetatable({trim = function(value) return tostring(value):match("^%s*(.-)%s*$") end}, {__index = string})
local modules, widgets, links, rendered, chat = {}, {}, {}, {}, {}
local shift, tooltipShown = false, false
local function module(name)
    modules[name] = modules[name] or {private = {}}
    return modules[name]
end
env.QuestieLoader = {CreateModule = function(_, name) return module(name) end, ImportModule = function(_, name) return module(name) end}
env.Questie = {db = {char = {complete = {}, hidden = {}}, profile = {}}, Colorize = function(_, text) return text end}
env.QuestieCompat = {C_Timer = {After = noop}}
env.UnitLevel = function() return 80 end
env.YES, env.NO = "Yes", "No"
env.GetItemInfo = function() return "Item", "item:5" end
env.GetItemQualityColor = function() return 1, 1, 1 end
env.GetItemIcon = noop
env.IsShiftKeyDown = function() return shift end
env.ChatEdit_InsertLink = function(link) chat[#chat + 1] = link end
env.GameTooltip = {IsShown = function() return tooltipShown end, Hide = function() tooltipShown = false end}
local popupId
env.ItemRefTooltip = {SetHyperlink = function(_, link) popupId = tonumber(link:match("questie:(%d+):")) end}
local constructors = {}
local function create(_, kind)
    if constructors[kind] then
        local widget = constructors[kind]()
        widget:OnAcquire()
        return widget
    end
    local widget = {kind = kind, children = {}, callbacks = {}, userdata = {}, treeframe = {SetWidth = noop},
        text = {SetFontObject = noop}, content = {SetHeight = noop}}
    widget.frame = {obj = widget}
    setmetatable(widget, {__index = function() return noop end})
    function widget:AddChild(child) self.children[#self.children + 1] = child end
    function widget:ReleaseChildren() self.children = {} end
    function widget:SetText(value) self.value = value end
    function widget:SetTitle(value) self.title = value end
    function widget:SetFullWidth(value) self.fullWidth = value end
    function widget:GetText() return self.value or "" end
    function widget:SetUserData(key, value) self.userdata[key] = value end
    function widget:GetUserData(key) return self.userdata[key] end
    function widget:SetCallback(event, callback) self.callbacks[event] = callback end
    function widget:Fire(event, ...)
        if self.callbacks[event] then self.callbacks[event](self, event, ...) end
    end
    function widget:SelectTab(value) self:Fire("OnGroupSelected", value) end
    -- AceGUI selection fires OnGroupSelected; OnClick is a separate mouse event.
    function widget:SelectByValue(value)
        self.selected = tostring(value)
        self:Fire("OnGroupSelected", self.selected)
    end
    function widget:Click(value)
        value = tostring(value)
        self:Fire("OnClick", value, self.selected == value)
        if self.selected ~= value then self:SelectByValue(value) end
    end
    widgets[kind] = widget
    if kind == "InteractiveLabel" then links[#links + 1] = widget end
    return widget
end
env.LibStub = function()
    return {Create = create, Release = noop, RegisterWidgetType = function(_, name, constructor) constructors[name] = constructor end,
        RegisterAsWidget = function(_, widget)
            widget.SetFullWidth = noop
            widget.SetWidth = function(self, width) self.frame.width = width; self:OnWidthSet(width) end
            widget.SetHeight = function(self, height) self.frame.height = height end
            return widget
        end}
end
local function loadModule(path)
    local file = assert(io.open(path, "r"))
    local source = file:read("*a")
    file:close()
    if setfenv then setfenv(assert(loadstring(source, "@" .. path)), env)()
    else assert(load(source, "@" .. path, "t", env))() end
end
local l10n = module("l10n")
setmetatable(l10n, {__call = function(_, text, ...) return string.format(text, ...) end})
module("QuestieJourneyUtils").Spacer = noop
module("QuestieOptionsEngine").StyleActionButton = noop
module("QuestieServerProgress").AddQuestDetails = noop
module("QuestieCorrections").hiddenQuests = {}
loadModule("Database/Blacklists/QuestieItemBlacklist.lua")
module("QuestieCorrections").questItemBlacklist = module("QuestieItemBlacklist"):Load()
module("QuestieReputation").GetReputationReward = noop
local journey = module("QuestieJourney")
journey.private.CreateObjectiveText = function() return "Objective" end
journey.private.ShowJourneyTooltip = noop
journey.private.HideJourneyTooltip = env.GameTooltip.Hide
local lib = module("QuestieLib")
lib.GetEffectiveQuestLevel = function() return 80 end
lib.GetRaceString, lib.GetClassString = function() return "" end, function() return "" end
lib.GetColoredQuestName = function(_, id) return "Quest " .. id end
module("QuestieLink").GetQuestInsertStringById = function(_, id) return "335-link:" .. id end
local db = module("QuestieDB")
local player = module("QuestiePlayer")
db.raceKeys = {ALL_ALLIANCE = 1101, ALL_HORDE = 690}
db.DoableStates = {LEVEL_TOO_LOW = 26, WRONG_RACE = 6, NO_PREQUESTSINGLE = 7,
    NO_PREQUESTGROUP = 11, PARENT_INACTIVE = 12, ENABLING_QUEST_MISSING = 28, SERVER_DISABLED = 34}
db.IsPreQuestSingleFulfilled = function(_, ids)
    for _, id in ipairs(ids) do if env.Questie.db.char.complete[math.abs(id)] then return true end end
    return false
end
db.IsPreQuestGroupFulfilled = function(_, ids)
    for _, id in ipairs(ids) do if not env.Questie.db.char.complete[math.abs(id)] then return false end end
    return true
end
player.currentQuestlog = {}
env.bit = {band = function(left, right)
    for mask = 0, 10 do
        if math.floor(left / 2^mask) % 2 == 1 and math.floor(right / 2^mask) % 2 == 1 then return 1 end
    end
    return 0
end}
player.HasRequiredRace = function(race) return race ~= 2 end
player.HasRequiredClass = function(class) return class ~= 4 end
db.GetQuestUnlocks = noop
db.GetQuestChainSuccessor = function(id) return db.QueryQuestSingle(id, "nextQuestInChain") or 0 end
db.GetQuest = function(id) return {Id = id, name = "Quest " .. id, level = 80} end
db.GetQuestMinLevel = function(id) return db.QueryQuestSingle(id, "requiredLevel") end
db.QueryQuestSingle = function(_, key)
    if key == "requiredLevel" or key == "questLevel" then return 80 end
    if key == "name" then return "Quest" end
end
db.QueryNPCSingle = function(_, key)
    if key == "name" then return "NPC" end
    if key == "spawns" then return {[1] = {{25, 25}}} end
end
db.QueryObjectSingle = function(_, key) if key == "name" then return "Object" end end
db.QueryItemSingle = function(_, key)
    if key == "name" then return "Item" end
    if key == "npcDrops" then return {6} end
end
db.GetItemDroprate = function() return {12.5} end
db.IsFriendlyToPlayer = function() return true end
db.IsRepeatable = function() return false end
db.IsDoableVerbose = function() return nil, false end
module("QuestieMap").GetFramesForQuest = function() return {} end
module("MapIconFlash").GetTargetMap = function() end
local search = module("QuestieSearch")
search.LastResult = {query = "", quest = {}, npc = {}, object = {}, item = {}}
search.ByID = function(_, id)
    search.LastResult = {query = id, quest = {[id] = true}, npc = {[id] = true}, object = {[id] = true}, item = {[id] = true}}
end
loadModule("Modules/Journey/JourneyMap.lua")
loadModule("Modules/Journey/QuestDetailsFrame.lua")
loadModule("Modules/Journey/JourneyEntityData.lua")
loadModule("Modules/Journey/QuestieSearchResults.lua")
local results, details = modules.QuestieSearchResults, modules.QuestDetailsFrame
local drawQuest, drawItem = details.Draw, results.ItemDetailsFrame
do
    local profile = env.Questie.db.profile
    local function HasQuestId()
        local container = create(nil, "SimpleGroup")
        drawQuest(details, container, {Id = 5, name = "Quest"})
        for _, child in ipairs(container.children) do
            if child:GetText() == "Quest ID: 5" then return true end
        end
        return false
    end
    profile.showJourneyQuestID, profile.showTooltipQuestID = true, false
    assert(HasQuestId(), "Journey quest details can display IDs with tooltip IDs disabled")
    profile.showJourneyQuestID, profile.showTooltipQuestID = false, true
    assert(not HasQuestId(), "Tooltip IDs cannot force an ID into Journey details")
    profile.showJourneyQuestID, profile.showTooltipQuestID = nil, nil
end
do
    local xp = module("QuestXP")
    local cases = {{7, 15, 25, {0, 0, 25}}, {47, 65, 175, {0, 1, 75}}, {212, 6550, 15000, {1, 50, 0}},
        {60, 45, 0, {0, 0, 0}}, {61, 0, 25, {0, 0, 25}}, {62, 0, 0}}
    local byId = {}
    for _, case in ipairs(cases) do
        byId[case[1]] = case
    end
    xp.GetQuestLogRewardXP = function(_, id) return byId[id][2] end
    xp.GetQuestRewardMoney = function(id) return byId[id][3] end
    local function addRegion(list)
        local region = {shown = true}
        function region:Show() self.shown = true end
        function region:Hide() self.shown = false end
        function region:IsShown() return self.shown end
        function region:SetPoint(...) self.point = {...} end
        function region:SetText(text) self.text = text end
        function region:SetTexture(texture) self.texture = texture end
        function region:SetWidth(width) self.width = width end
        function region:GetFont() return "font", 12 end
        function region:GetStringHeight() return 12 end
        region.SetJustifyH, region.SetSize = noop, noop
        list[#list + 1] = region
        return region
    end
    local createFrame = env.CreateFrame
    env.CreateFrame = function()
        local frame = {texts = {}, textures = {}}
        function frame:CreateFontString() return addRegion(self.texts) end
        function frame:CreateTexture() return addRegion(self.textures) end
        function frame:GetWidth() return self.width or 0 end
        function frame:GetHeight() return self.height or 0 end
        return frame
    end
    env.QuestieCompat.FormatLargeNumber = tostring
    env.QuestieCompat.GetUnboundedStringWidth = function(region)
        local text = (region.text or ""):gsub("%[/?yellow%]", "")
        return #text * 6
    end
    local colorize = env.Questie.Colorize
    env.Questie.Colorize = function(_, text, color)
        if color == "yellow" then return "[yellow]" .. text .. "[/yellow]" end
        return text
    end
    for _, case in ipairs(cases) do
        local container = create(nil, "SimpleGroup")
        drawQuest(details, container, {Id = case[1], name = "Test quest"})
        local reward
        for _, child in ipairs(container.children) do
            if child.type == "QuestieJourneyRewards" then reward = child end
        end
        if case[4] then
            local summary = reward.frame.texts[1]
            local experience = case[2] > 0 and (case[2] .. " XP") or ""
            equal(summary.text, "[yellow]Rewards: [/yellow]" .. experience, "reward text for quest " .. case[1])
            local right = env.QuestieCompat.GetUnboundedStringWidth(summary)
            for index, name in ipairs({"Gold", "Silver", "Copper"}) do
                local amount, coin = reward.frame.texts[index + 1], reward.frame.textures[index]
                equal(coin:IsShown(), case[4][index] > 0, "only nonzero denominations are shown")
                if coin:IsShown() then
                    equal(amount.text, tostring(case[4][index]), "amount matches the denomination")
                    equal(amount.point[5], -7, "all denominations share the first line at normal width")
                    assert(amount.point[4] > right, "successive amounts are spaced apart")
                    equal(coin.point[2], amount, "coin is anchored to its own amount")
                    assert(coin.point[4] > 0, "amount and icon have a positive gap")
                    equal(coin.texture, "Interface\\MoneyFrame\\UI-" .. name .. "Icon", "coin matches the denomination")
                    right = amount.point[4] + amount.width + coin.point[4] + 12
                end
            end
            if case[1] == 212 then
                reward:SetWidth(125)
                local gold, silver = reward.frame.texts[2], reward.frame.texts[3]
                assert(gold.point[5] < -7, "narrow width moves a whole coin pair to the next line")
                equal(gold.point[5], silver.point[5], "both coin pairs fit together on the next line")
                reward:SetReward(summary.text, 25)
                assert(not reward.frame.textures[1]:IsShown() and not reward.frame.textures[2]:IsShown(), "new rewards hide prior coins")
            end
        else
            equal(reward, nil, "no row for a quest without XP or money")
        end
    end
    env.CreateFrame = createFrame
    env.Questie.Colorize = colorize
    xp.GetQuestLogRewardXP = nil
end
db.GetQuestGroupPrerequisiteAlternatives = function(id) return id == 2851 and {2847} or nil end
details.Draw = function(_, _, quest) rendered[#rendered + 1] = {type = "quest", id = quest.Id} end
results.SpawnDetailsFrame = function(_, _, id, kind) rendered[#rendered + 1] = {type = kind, id = id} end
results.ItemDetailsFrame = function(_, _, id) rendered[#rendered + 1] = {type = "item", id = id} end
local searchOpened = false
journey.tabGroup = {SelectTab = function(_, tab)
    equal(tab, "search", "prerequisite opens Advanced Search")
    equal(tooltipShown, false, "hover tooltip hidden before changing tabs")
    results:DrawSearchTab(create(nil, "SimpleGroup"))
    searchOpened = true
end}
function journey:OpenEntity(kind, id)
    self.tabGroup:SelectTab("search")
    results:SetSearch(kind, id)
end

-- Prerequisites use existing labels, navigate from a view with no search controls, and normalize signed IDs.
drawQuest(details, create(nil, "SimpleGroup"), {Id = 5, name = "Parent", preQuestSingle = {-6}, preQuestGroup = {7, 8}})
equal(#links, 3, "single and grouped prerequisite links rendered")
for _, link in ipairs(links) do
    equal(link.fullWidth, true, "prerequisite links use the available paragraph width")
    tooltipShown = true
    link:Fire("OnClick")
    equal(searchOpened, true, "search created before linked navigation")
    equal(rendered[#rendered].id, link:GetUserData("id"), "each link selects its own quest")
    equal(widgets.TreeGroup.selected, tostring(link:GetUserData("id")), "linked quest highlighted")
end
equal(popupId, nil, "prerequisites navigate instead of opening a popup")
journey.private:GetInteractiveQuestLabel(db.GetQuest(9)):Fire("OnClick")
equal(popupId, 9, "other quest labels retain their popup behavior")

local firstAlternativeLink = #links + 1
drawQuest(details, create(nil, "SimpleGroup"), {Id = 2851, name = "Wild Leather Boots", preQuestGroup = {2848, 2849, 2850}})
for offset, id in ipairs({2847, 2848, 2849, 2850}) do
    equal(links[firstAlternativeLink + offset - 1]:GetUserData("id"), id, "mixed prerequisite link")
end

local originalQuery = db.QueryQuestSingle
do
    local races = {[40] = 1, [41] = 2, [42] = 0}
    db.QueryQuestSingle = function(id, key)
        if key == "requiredRaces" then return races[id] end
        return originalQuery(id, key)
    end
    player.faction = "Alliance"
    local container = create(nil, "SimpleGroup")
    drawQuest(details, container, {Id = 5, name = "Parent", preQuestSingle = {-40, 41, 42}})
    local requirements = container.children[#container.children]
    local group
    for _, child in ipairs(requirements.children) do
        if child.title == "Requires one of these quests to be finished" then group = child end
    end
    equal(#group.children, 2, "opposite-faction alternative is filtered for a neutral quest")
    equal(group.children[1]:GetUserData("id"), 40, "signed same-faction link is preserved")
    equal(group.children[2]:GetUserData("id"), 42, "neutral alternative remains visible")

    local first = #links + 1
    drawQuest(details, create(nil, "SimpleGroup"), {Id = 5, name = "Parent", requiredRaces = 2, preQuestSingle = {40, 41}})
    equal(#links, first, "quest faction takes precedence over player faction")
    equal(links[first]:GetUserData("id"), 41, "viewer can still inspect the quest's own prerequisite")
    drawQuest(details, create(nil, "SimpleGroup"), {Id = 5, name = "Parent", requiredRaces = 2, preQuestSingle = {40}})
    equal(links[#links]:GetUserData("id"), 40, "a sole prerequisite remains visible")
    player.faction = nil
end
do
    local reason = db.DoableStates.LEVEL_TOO_LOW
    local verifyLevel, verifyStatus = env.UnitLevel, db.IsDoableVerbose
    local hasRace, raceString = player.HasRequiredRace, lib.GetRaceString
    local races = db.raceKeys.ALL_ALLIANCE
    db.QueryQuestSingle = function(id, key)
        if id == 5 and key == "requiredRaces" then return races end
        if id == 5 and key == "parentQuest" then return 7 end
        return originalQuery(id, key)
    end
    lib.GetRaceString = function(_, mask) return mask == 1 and "Human" or "Alliance" end
    env.UnitLevel = function() return 10 end
    env.Questie.db.char.complete[6] = true
    db.IsDoableVerbose = function() return "Unavailable test reason", true, reason end

    local function draw()
        local container = create(nil, "SimpleGroup")
        drawQuest(details, container, {Id = 5, name = "Test", preQuestSingle = {6}})
        local function collect(widget)
            local text = widget:GetText()
            local texts = {type(text) == "string" and text or ""}
            for _, child in ipairs(widget.children) do texts[#texts + 1] = collect(child) end
            return table.concat(texts, "\n")
        end
        local requirements = container.children[#container.children]
        return collect(container), requirements
    end
    local texts, requirements = draw()
    assert(texts:find("Requirements", 1, true) and texts:find("Required Level: 80", 1, true))
    assert(not texts:find("Unavailable test reason", 1, true), "level row explains the blocker")
    assert(not texts:find("Required Faction", 1, true), "matching faction is omitted")
    assert(requirements.children[1].children[1]:GetText():find("ReadyCheck-Ready", 1, true), "completed prerequisite has a check")
    local parent = requirements.children[2].children[1]
    assert(parent:GetText():find("ReadyCheck-NotReady", 1, true) and parent:GetText():find("in your quest log", 1, true))
    races = 1
    assert(draw():match("ReadyCheck%-Ready[^\n]*Required Race: Human"), "matching race gets a check")
    races = 1791
    assert(not draw():find("Required Race", 1, true), "all playable races are unrestricted")
    races = db.raceKeys.ALL_ALLIANCE
    player.HasRequiredRace = function() return false end
    reason = db.DoableStates.SERVER_DISABLED
    texts = draw()
    assert(texts:find("Required Faction: Alliance", 1, true))
    assert(texts:find("Unavailable test reason", 1, true), "server blocker remains visible")

    env.Questie.db.char.complete[6] = nil
    env.UnitLevel, db.IsDoableVerbose = verifyLevel, verifyStatus
    player.HasRequiredRace, lib.GetRaceString = hasRace, raceString
    db.QueryQuestSingle = originalQuery
end
db.QueryQuestSingle = function(id, key)
    if id == 5 and key == "nextQuestInChain" then return 6 end
    if id == 70 and key == "requiredClasses" then return 4 end
    if id == 71 and key == "requiredRaces" then return 2 end
    return originalQuery(id, key)
end
db.GetQuestUnlocks = function(id) return id == 5 and {[6] = false, [8] = false, [9] = true, [70] = false, [71] = true, [72] = false} end
modules.QuestieCorrections.hiddenQuests[72] = true
local unlockContainer = create(nil, "SimpleGroup")
drawQuest(details, unlockContainer, {Id = 5, name = "Parent"})
local groups = {}
for _, child in ipairs(unlockContainer.children) do groups[child.title or ""] = child end
equal(#groups["Unlocks"].children, 1, "chain duplicates, hidden quests and wrong classes are omitted")
equal(groups["Unlocks"].children[1]:GetUserData("id"), 8, "individual unlock is linked")
equal(#groups["Unlocks with other quests"].children, 1, "wrong races are omitted")
equal(groups["Unlocks with other quests"].children[1]:GetUserData("id"), 9, "grouped unlock is linked")
db.QueryQuestSingle, db.GetQuestUnlocks = originalQuery, noop
modules.QuestieCorrections.hiddenQuests[72] = nil

-- Automatic navigation opens exactly one detail panel of the requested type, even with Shift held.
shift = true
for _, kind in ipairs({"quest", "npc", "object", "item"}) do
    local before = #rendered
    results:SetSearch(kind, 5)
    equal(#rendered, before + 1, "one detail draw for " .. kind)
    equal(rendered[#rendered].type, kind, "matching IDs select requested result type")
    equal(rendered[#rendered].id, 5, "requested ID rendered")
end
equal(#chat, 0, "programmatic selection never inserts chat links")

-- A normal click renders once; Shift-click works even on an already selected quest.
shift = false
results:DrawSearchResultTab(create(nil, "SimpleGroup"), 2, 5, false)
local tree, before = widgets.TreeGroup, #rendered
tree:Click(5)
equal(#rendered, before + 1, "mouse selection draws details once")
shift = true
tree:Click(5)
equal(#chat, 1, "Shift-click on selected quest inserts a link")
equal(chat[1], "335-link:5", "existing 3.3.5 chat-link function used")
equal(#rendered, before + 1, "selected quest is not redundantly redrawn")

-- Exercise the real item-source label from the reported navigation path.
module("QuestieJourneyUtils").GetZoneName = function() return "Test Zone" end
local map = module("QuestieMap")
map.manualFrames = {any = {}}
map.ShowNPC = function(_, id, ...)
    equal(select(8, ...), true, "Journey's item source creates a Journey pin")
    map.manualFrames.any[id] = {"TestJourneyPin"}
end
env.TestJourneyPin = {}
local manualMapOpens = 0
env.InCombatLockdown = noop
module("MapIconFlash").GetTargetMap = function(frames)
    if frames.TestJourneyPin then return 1429 end
end
module("MapIconFlash").OpenMapAndFlash = function(frames, mapId)
    equal(frames.TestJourneyPin, env.TestJourneyPin, "Journey flashes its existing manual pin")
    equal(mapId, 1429, "item source opens the selected map")
    manualMapOpens = manualMapOpens + 1
end
map.UnloadManualFrames = function(_, id) map.manualFrames.any[id] = nil end
do
    local query = db.QueryItemSingle
    db.QueryItemSingle = function(id, field)
        assert(field ~= "npcDrops" and field ~= "objectDrops" and field ~= "itemDrops", "milk skips drop queries")
        if field == "vendors" then return {5111} end
        return query(id, field)
    end
    drawItem(results, create(nil, "SimpleGroup"), 1179)
    equal(links[#links]:GetUserData("id"), 5111, "milk links to the vendor")
    db.QueryItemSingle = query
end
local itemDetails = create(nil, "SimpleGroup")
drawItem(results, itemDetails, 5)
local sourceLink = links[#links]
equal(sourceLink:GetUserData("type"), "npc", "item source is a linked NPC")
assert(sourceLink:GetText():find("12.50%", 1, true), "source shows drop rate")
local mapButton = assert(widgets.Button)
equal(mapButton:GetText(), "Show on Map", "individual item source starts unpinned")
mapButton:Fire("OnClick")
assert(map.manualFrames.any[6], "source button shows that NPC on the map")
equal(manualMapOpens, 1, "new pins open and flash their map")
equal(mapButton:GetText(), "Remove from Map", "source button reflects pin state")
mapButton:Fire("OnClick")
equal(map.manualFrames.any[6], nil, "source button removes that NPC from the map")
equal(manualMapOpens, 1, "removing pins leaves the map alone")
tooltipShown = true
sourceLink:Fire("OnClick")
equal(tooltipShown, false, "source hover tooltip hidden")
equal(rendered[#rendered].type, "npc", "item source immediately opens NPC details")
equal(rendered[#rendered].id, 6, "item source opens the right NPC")
equal(#chat, 1, "source navigation does not insert a chat link")

-- The real details renderer shows reference chains, independent of the player's eligibility.
local function drawChain(records, hidden)
    local query, isDoable = db.QueryQuestSingle, db.IsDoableVerbose
    local corrections = module("QuestieCorrections")
    local previousHidden = corrections.hiddenQuests
    local linkReads = 0
    db.QueryQuestSingle = function(id, field)
        if field == "nextQuestInChain" or field == "breadcrumbForQuestId" then
            linkReads = linkReads + 1
            assert(linkReads <= 40, "cyclic chains must not hang the details renderer")
            return records[id] and records[id][field]
        end
        return query(id, field)
    end
    db.IsDoableVerbose = function() return "Different class", true, "WRONG_CLASS" end
    corrections.hiddenQuests = hidden or {}
    local frame = create(nil, "SimpleGroup")
    drawQuest(details, frame, {Id = 1, name = "Chain root"})
    db.QueryQuestSingle, db.IsDoableVerbose = query, isDoable
    corrections.hiddenQuests = previousHidden
    local section
    for _, child in ipairs(frame.children) do
        if child.kind == "InlineGroup" and child.title == "Next in chain:" then
            assert(not section, "only one follow-up section is rendered")
            section = child
        end
    end
    local ids = {}
    for _, link in ipairs(section and section.children or {}) do
        ids[#ids + 1] = link:GetUserData("id")
        equal(link.fullWidth, true, "linked follow-up uses the available paragraph width")
    end
    return table.concat(ids, ","), section
end
for _, missing in ipairs({"zero", "nil"}) do
    local ids, section = drawChain({[1] = {nextQuestInChain = missing == "zero" and 0 or nil, breadcrumbForQuestId = 2},
        [2] = {nextQuestInChain = 3}, [3] = {nextQuestInChain = 0}})
    equal(ids, "2,3", "initial " .. missing .. " link follows breadcrumb and keeps later chain order")
    assert(section, "breadcrumb chain has a localized section")
end
do
    local ids, section = drawChain({[1] = {nextQuestInChain = 2, breadcrumbForQuestId = 4},
        [2] = {nextQuestInChain = 0, breadcrumbForQuestId = 3}})
    equal(ids, "2,3", "explicit chain wins and breadcrumb fallback works at later steps")
    tooltipShown, searchOpened = true, false
    section.children[1]:Fire("OnClick")
    equal(searchOpened, true, "follow-up link creates Advanced Search before navigation")
    equal(tooltipShown, false, "follow-up navigation dismisses the hover tooltip")
    equal(rendered[#rendered].id, 2, "follow-up link opens its own quest details")
    equal(widgets.TreeGroup.selected, "2", "follow-up link selects its quest in search")
    equal(#chat, 1, "follow-up navigation does not insert chat links")
end
equal(drawChain({[1] = {nextQuestInChain = 2}, [2] = {breadcrumbForQuestId = 3},
    [3] = {nextQuestInChain = 2}}), "2,3", "mixed cycles do not duplicate follow-ups")
equal(drawChain({[1] = {nextQuestInChain = 2}, [2] = {nextQuestInChain = 1}}), "2", "cycle does not redisplay the root quest")
equal(drawChain({[1] = {breadcrumbForQuestId = 1}}), "", "self-link is omitted")
equal(drawChain({[1] = {nextQuestInChain = 2}, [2] = {nextQuestInChain = 3}}, {[3] = true}), "2", "hidden follow-up stops the reference chain")
for _, records in ipairs({{}, {[1] = {nextQuestInChain = 0}},
    {[1] = {nextQuestInChain = -2, breadcrumbForQuestId = 3}}}) do
    local ids, section = drawChain(records)
    equal(ids, "", "absent or negative endpoint has no follow-ups")
    equal(section, nil, "absent chain has no empty section")
end
local _, hiddenSection = drawChain({[1] = {nextQuestInChain = 2}}, {[2] = true})
equal(hiddenSection, nil, "hidden first follow-up has no empty section")

-- Compare Journey's displayed threshold with the native 3.3.5 green ranges.
-- The native helper indexes {4, 4, 5, 5, 6, 6, 7, 7, 8, ...} by player level / 5.
local baseQuery = db.QueryQuestSingle
local function difficultyText(questLevel, minLevel)
    db.QueryQuestSingle = function(id, key)
        if key == "questLevel" then return questLevel end
        if key == "requiredLevel" then return minLevel end
        return baseQuery(id, key)
    end
    local frame = create(nil, "SimpleGroup")
    drawQuest(details, frame, {Id = 5, name = "Difficulty test"})
    db.QueryQuestSingle = baseQuery
    for _, child in ipairs(frame.children) do
        if type(child.value) == "string" and child.value:find("Difficulty Range:", 1, true) then
            return child.value
        end
    end
    error("missing rendered difficulty range")
end
for questLevel = 1, 80 do
    local gray = questLevel + 3
    while true do
        local greenRange = gray < 10 and 4 or gray < 20 and 5 or gray < 30 and 6 or gray < 40 and 7 or 8
        if gray - questLevel > greenRange then break end
        gray = gray + 1
    end
    local text = difficultyText(questLevel, 1)
    equal(tonumber(text:match("|cFFC0C0C0%[(%d+)%]|r")), gray, "native gray threshold for quest level " .. questLevel)
    equal(tonumber(text:match("|cFF40C040%[(%d+)%]|r")), questLevel + 3, "green threshold preserved")
    equal(tonumber(text:match("|cFFFFFF00%[(%d+)%]|r")), math.max(1, questLevel - 2), "yellow threshold preserved")
end
equal(tonumber(difficultyText(5, 20):match("|cFFC0C0C0%[(%d+)%]|r")), 20, "minimum level still clamps gray threshold")
local scaling = difficultyText(-1, 1)
assert(not scaling:find("|cFFC0C0C0", 1, true), "scaling quests have no gray threshold")
assert(scaling:find("|cFFFFFF00[1-80]|r", 1, true), "scaling quest follows player level")
assert(difficultyText(-1, 85):find("|cFFFFFF00[85]|r", 1, true), "scaling quest respects a higher minimum level")

-- AceGUI is shared across addons. Newer TreeGroups leave pooled buttons visible
-- when SetTree(nil) returns before the row-hiding pass; an empty table clears them.
local pooledTree = {rows = {"Year 2026"}, treeframe = {SetWidth = noop},
    SetFullWidth = noop, SetFullHeight = noop, EnableButtonTooltips = noop, SetCallback = noop}
function pooledTree:SetTree(tree)
    self.tree = tree
    if tree then self.rows = tree end
end
env.LibStub = function() return {Create = function(_, kind)
    equal(kind, "TreeGroup", "quest list acquires a pooled tree")
    return pooledTree
end} end
journey.private.questsByZone = {}
journey.private.lastZoneSelection = {}
module("QuestieJourneyFactions").BuildFactionIntroductionOrder = function() return {} end
loadModule("Modules/Journey/tabs/QuestsByZone/QuestsByZone.lua")
loadModule("Modules/Journey/tabs/QuestsByFaction/QuestsByFactions.lua")
for _, tab in ipairs({journey.private.questsByZone, journey.private.questsByFaction}) do
    local container = create(nil, "SimpleGroup")
    pooledTree.rows = {"Year 2026"}
    tab:ManageTree(container, nil)
    equal(#pooledTree.rows, 0, "unselected filter clears pooled Journey history")
    local quests = {{value = "a", text = "Available quests"}}
    tab:ManageTree(container, quests)
    equal(pooledTree.rows, quests, "selecting a filter displays its quests")
    tab:ManageTree(container, nil)
    equal(#pooledTree.rows, 0, "changing filter clears the previous quest list")
    tab:ManageTree(container, {})
    equal(#pooledTree.rows, 0, "empty quest result remains blank")
end

-- Restoring a saved selection must tolerate either missing tree input.
do
    local zone = journey.private.questsByZone
    local separator = string.char(1)
    local saved = "a" .. separator .. "6"
    local tree = {{value = "a", children = {{value = 6}}}}
    local selections, scheduled = {}, {}
    local target = {SelectByValue = function(_, value) selections[#selections + 1] = value end}
    env.strsplit = function(_, value) return value:match("([^" .. separator .. "]+)" .. separator .. "(.*)") end
    local after = env.QuestieCompat.C_Timer.After
    env.QuestieCompat.C_Timer.After = function(_, callback) scheduled[#scheduled + 1] = callback end
    journey.private.lastZoneSelection[3] = saved
    zone:RestoreSavedQuestSelection(nil, tree)
    zone:RestoreSavedQuestSelection(target, nil)
    zone:RestoreSavedQuestSelection(nil, nil)
    equal(journey.private.lastZoneSelection[3], saved, "missing tree inputs preserve the saved selection")
    equal(#selections, 0, "missing tree inputs do not select a row")
    equal(#scheduled, 0, "missing tree inputs do not schedule a detail redraw")
    zone:RestoreSavedQuestSelection(target, tree)
    equal(selections[1], saved, "valid tree still restores its selected quest")
    equal(#scheduled, 1, "valid restoration still schedules details")
    zone:RestoreSavedQuestSelection(target, {{value = "p", children = {{value = 6}}}})
    equal(journey.private.lastZoneSelection[3], "p" .. separator .. "6", "restoration follows category changes")
    zone:RestoreSavedQuestSelection(target, {})
    equal(journey.private.lastZoneSelection[3], nil, "valid empty tree clears an obsolete selection")
    env.QuestieCompat.C_Timer.After = after
end
do
    loadModule("Modules/Journey/QuestieJourney.lua")
    env.Questie.started = true
    local visible = false
    env.QuestieJourneyFrame = {Show = function() visible = true end, Hide = function() visible = false end,
        IsShown = function() return visible end}
    env.PlaySound = noop
    env.InCombatLockdown, env.UnitAffectingCombat = noop, noop
    module("QuestieOptions").HideFrame = noop
    local requests, draws = 0, 0
    env.QuestieCompat.RequestCompletedQuestRefresh = function() requests = requests + 1 end
    env.QuestieJourneyFrame.RequestRefresh = function() draws = draws + 1 end
    journey:ToggleJourneyWindow()
    equal(requests, 1, "opening Journey requests server completions")
    equal(visible, true, "Journey opens immediately while requesting completions")
    journey:RefreshCompletionView()
    equal(draws, 1, "the open Journey tab refreshes when new completions arrive")
    journey:ToggleJourneyWindow()
    equal(requests, 1, "closing Journey does not request a refresh")
    journey:RefreshCompletionView()
    equal(draws, 1, "a closed Journey does not redraw")
end
do
    local quests = {[101] = true, [102] = true, [103] = true, [104] = true, [4963] = true}
    local states = {PARENT_ACTIVE = 1, PARENT_INACTIVE = 2, COMPLETED = 3, EXCLUSIVE_COMPLETED = 4, EXCLUSIVE_IN_QUEST_LOG = 5}
    db.DoableStates = setmetatable(states, {__index = function() return -1 end})
    db.QuestPointers = quests
    db.QueryQuest = function() return {0} end
    db.IsDoableVerbose = function(id) return nil, false, id == 4963 and states.EXCLUSIVE_IN_QUEST_LOG or id - 100 end
    db.QueryQuestSingle = function(id, key)
        if key == "exclusiveTo" then
            if id == 4963 then return {4962} end
            return {10, 11}
        end
        if key == "parentQuest" then return 12 end
    end
    db.IsExclusiveQuestInQuestLogOrComplete = function(_, ids)
        for _, id in ipairs(ids or {}) do
            if player.currentQuestlog[id] or env.Questie.db.char.complete[id] then return true end
        end
        return false
    end
    player.currentQuestlog = {[10] = true, [1799] = true, [4962] = true}
    env.Questie.db.char.complete[11], env.Questie.db.char.complete[12] = true, true
    lib.SortQuestIDsByLevel = function() return {{1, 101}, {1, 102}, {1, 103}, {1, 104}, {40, 4963}} end
    module("QuestieQuestBlacklist").AQWarEffortQuests = {}
    module("QuestieQuestBlacklist").ScourgeInvasionQuests = {}
    module("QuestieJourneyFactions").BuildFactionIntroductionOrder = function() return {} end
    loadModule("Modules/Journey/tabs/QuestsByZone/QuestsByZone.lua")
    loadModule("Modules/Journey/tabs/QuestsByFaction/QuestsByFactions.lua")
    journey.factionMap = {[1] = quests}

    for _, tree in ipairs({journey.private.questsByZone:CategorizeQuests(quests), journey.private.questsByFaction:CollectFactionQuests(1)}) do
        equal(#tree[4].children, 1, "only the quest actually completed is in Completed")
        equal(tree[4].children[1].value, 103, "completed quest remains in Completed")
        local unobtainable = {}
        for _, entry in ipairs(tree[6].children) do unobtainable[entry.value] = true end
        equal(#tree[6].children, 4, "blocked quests are counted once each in Unobtainable")
        equal(unobtainable[101], true, "active parent's excluded child is unobtainable")
        equal(unobtainable[102], true, "completed parent's uncompleted child is unobtainable")
        equal(unobtainable[104], true, "a completed exclusive alternative makes the unchosen quest unobtainable")
        equal(unobtainable[4963], true, "Shard of an Infernal is unobtainable with Shard of a Felhound active")
    end
end
do
    db.QuestPointers = {[101] = true, [102] = true, [103] = true}
    local questData = {
        [101] = {objectives = {[3] = {{5}}, [5] = {{{6, 7}, 8}}, [6] = {{10, nil, 15}}}},
        [102] = {requiredRaces = 2, objectives = {[3] = {{5}}}},
        [103] = {requiredSourceItems = {5, 1179}, objectives = {[2] = {{40}}}},
    }
    db.QueryQuestSingle = function(id, field) return questData[id] and questData[id][field] end
    db.QueryItemSingle = function(id, field)
        if id == 5 and field == "relatedQuests" then return {101} end
        if (id == 5 or id == 1179) and field == "npcDrops" then return {6} end
    end
    local work
    module("ThreadLib").Thread = function(build, _, _, finished)
        work = function()
            local job = coroutine.create(build)
            repeat assert(coroutine.resume(job)) until coroutine.status(job) == "dead"
            finished(true)
        end
    end
    local data = modules.JourneyEntityData
    local refreshed = false
    data.Start(function() refreshed = true end)
    equal(refreshed, false, "first render doesn't wait for the relationships to load")
    work()
    equal(refreshed, true, "completed index requests a detail refresh")
    equal(table.concat(data.NeededFor("item", 5), ","), "101,103", "item combines references without duplicate or wrong-faction quests")
    equal(table.concat(data.NeededFor("item", 15), ","), "101", "spell objective item is indexed")
    equal(table.concat(data.NeededFor("npc", 8), ","), "101", "kill credit root NPC is indexed")
    equal(table.concat(data.NeededFor("object", 40), ","), "103", "object objective is indexed")
    equal(table.concat(data.QuestItems("npc", 6), ","), "5", "NPC links to quest items it drops")
end
print("Journey navigation, entity details, prerequisites, quest categories and completion refresh passed")
