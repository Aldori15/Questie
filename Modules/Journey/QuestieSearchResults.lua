---@class QuestieSearchResults
local QuestieSearchResults = QuestieLoader:CreateModule("QuestieSearchResults")
-------------------------
--Import modules.
-------------------------
---@type QuestDetailsFrame
local QuestDetailsFrame = QuestieLoader:ImportModule("QuestDetailsFrame")
---@type QuestieJourney
local QuestieJourney = QuestieLoader:ImportModule("QuestieJourney")
local _QuestieJourney = QuestieJourney.private
---@type QuestieJourneyUtils
local QuestieJourneyUtils = QuestieLoader:ImportModule("QuestieJourneyUtils")
---@type QuestieSearch
local QuestieSearch = QuestieLoader:ImportModule("QuestieSearch")
---@type QuestieMap
local QuestieMap = QuestieLoader:ImportModule("QuestieMap")
---@type ThreadLib
local ThreadLib = QuestieLoader:ImportModule("ThreadLib")
---@type QuestieDB
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
---@type QuestieCorrections
local QuestieCorrections = QuestieLoader:ImportModule("QuestieCorrections")
---@type QuestieLib
local QuestieLib = QuestieLoader:ImportModule("QuestieLib")
---@type QuestieLink
local QuestieLink = QuestieLoader:ImportModule("QuestieLink")
---@type TrackerUtils
local TrackerUtils = QuestieLoader:ImportModule("TrackerUtils")
---@type l10n
local l10n = QuestieLoader:ImportModule("l10n")
local OptionsEngine = QuestieLoader:ImportModule("QuestieOptionsEngine")

local GetItemInfo = GetItemInfo
local GetItemIcon = GetItemIcon
local stringsub = string.sub
local C_Timer = QuestieCompat.C_Timer

local AceGUI = LibStub("AceGUI-3.0");

local _HandleTreeItemSelected
local lastOpenSearch = "quest"
local _selected = 0

local BY_NAME = 1
local BY_ID = 2

local function _GetFallbackName(resultType, id)
    if resultType == "quest" then
        return l10n("Quest ID") .. " " .. id
    elseif resultType == "npc" then
        return l10n("NPC ID") .. " " .. id
    elseif resultType == "object" then
        return l10n("Object ID") .. " " .. id
    elseif resultType == "item" then
        return l10n("Item ID") .. " " .. id
    end

    return tostring(id)
end

local function _GetDisplayName(resultType, id, name)
    if name and name ~= "" then
        return name
    end

    return _GetFallbackName(resultType, id)
end

local EntityData = QuestieLoader:ImportModule("JourneyEntityData")
local Player = QuestieLoader:ImportModule("QuestiePlayer")
local ZoneDB = QuestieLoader:ImportModule("ZoneDB")
local ServerProgress = QuestieLoader:ImportModule("QuestieServerProgress")

local queryByKind = {
    quest = "QueryQuestSingle",
    npc = "QueryNPCSingle",
    object = "QueryObjectSingle",
    item = "QueryItemSingle",
}

local function AddWidget(parent, kind, text)
    local widget = AceGUI:Create(kind)
    widget:SetFullWidth(true)
    if text then widget:SetText(text) end
    parent:AddChild(widget)
    return widget
end

local function Range(first, last)
    if not first or first <= 0 then return nil end
    if last and last > first then return first .. "–" .. last end
    return tostring(first)
end

local function AddRawData(parent, record, fields)
    if not Questie.db.profile.debugEnabled or not record then return end
    local lines = {"Raw data"}
    local function AddField(key, value, indent)
        if type(value) == "table" then
            lines[#lines + 1] = indent .. key .. ":"
            for childKey, child in pairs(value) do AddField(tostring(childKey), child, indent .. "    ") end
        else
            lines[#lines + 1] = indent .. key .. ": " .. tostring(value)
        end
    end
    for key in pairs(fields) do AddField(key, record[key], "") end
    AddWidget(parent, "Label", table.concat(lines, "\n"))
end

local function ColoredName(kind, id, name)
    local red, green, blue = EntityData.Color(kind, id)
    return ("|cff%02x%02x%02x%s|r"):format(math.floor(red * 255), math.floor(green * 255), math.floor(blue * 255), name)
end

local function QuestStatus(id)
    if Player.currentQuestlog[id] then
        local state = QuestieDB.IsComplete(id)
        if state == 1 then return l10n("Complete") end
        if state == -1 then return l10n("Failed") end
        return l10n("Active")
    end
    if Questie.db.char.complete[id] then return l10n("Completed") end
    local reason, unavailable = QuestieDB.IsDoableVerbose(id, false, true, true)
    return unavailable and reason or l10n("Available")
end

function QuestieSearchResults.ShowTooltip(owner, kind, id, name, note)
    if not queryByKind[kind] then return end
    GameTooltip:SetOwner(owner, "ANCHOR_RIGHT")
    GameTooltip:ClearLines()
    local itemLink = kind == "item" and select(2, GetItemInfo(id))
    if itemLink then
        GameTooltip:SetHyperlink(itemLink)
    else
        name = name or _GetDisplayName(kind, id, QuestieDB[queryByKind[kind]](id, "name"))
        if kind == "quest" then
            local quest = QuestieDB.GetQuest(id)
            if quest and quest.name then
                name = quest.name
                if Questie.db.profile.enableTooltipsQuestLevel and quest.level then
                    name = "[" .. quest.level .. "] " .. name
                end
            end
            GameTooltip:AddLine(name, 1, 0.82, 0)
            if quest then
                GameTooltip:AddLine(QuestStatus(id), 1, 1, 1)
                GameTooltip:AddLine(_QuestieJourney:CreateObjectiveText(quest.Description), 1, 1, 1, true)
                ServerProgress:AddQuestTooltip(GameTooltip, id)
            end
        else
            GameTooltip:AddLine(name, EntityData.Color(kind, id))
            if kind == "npc" then
                local npc = QuestieDB:GetNPC(id)
                if npc then
                    if npc.subName and npc.subName ~= "" then GameTooltip:AddLine(npc.subName, 1, 1, 1) end
                    local level = Range(npc.minLevel, npc.maxLevel)
                    if level then GameTooltip:AddLine(l10n("Level") .. " " .. level, 1, 1, 1) end
                end
            end
        end
    end
    -- The native item tooltip hook can add the ID itself.
    if EntityData.ShowId(kind, "tooltip") and not itemLink then
        GameTooltip:AddLine(EntityData.IdLabel(kind) .. ": " .. id, 1, 1, 1)
    end
    if note and note ~= tostring(id) then GameTooltip:AddLine(note, 1, 1, 1, true) end
    GameTooltip:Show()
end

local function Link(parent, kind, id, name, note, width)
    local link = AceGUI:Create("InteractiveLabel")
    if width then link:SetRelativeWidth(width) else link:SetFullWidth(true) end
    local title = kind == "quest" and QuestieLib:GetColoredQuestName(id, true, false, nil, EntityData.ShowId(kind))
        or ColoredName(kind, id, name)
    link:SetText(note and (title .. "  |cffaaaaaa" .. note .. "|r") or title)
    link:SetUserData("id", id)
    link:SetUserData("type", kind)
    link:SetCallback("OnEnter", function(self) QuestieSearchResults.ShowTooltip(self.frame, kind, id, name, note) end)
    link:SetCallback("OnLeave", function() GameTooltip:Hide() end)
    link:SetCallback("OnClick", function()
        GameTooltip:Hide()
        QuestieJourney:OpenEntity(kind, id)
    end)
    parent:AddChild(link)
end

local function QuestSection(parent, title, ids)
    if #ids == 0 then return end
    AddWidget(parent, "Heading", title)
    for _, id in ipairs(ids) do
        Link(parent, "quest", id, QuestieDB.QueryQuestSingle(id, "name"), QuestStatus(id))
    end
end

local function IsPinned(id)
    local frames = QuestieMap.manualFrames and QuestieMap.manualFrames["any"]
    return frames and frames[id] ~= nil
end

local function SetPinned(id, shown)
    if not shown then
        QuestieMap:UnloadManualFrames(id)
    elseif not IsPinned(id) then
        if id > 0 then
            QuestieMap:ShowNPC(id, nil, nil, nil, nil, nil, nil, nil, true)
        else
            QuestieMap:ShowObject(-id, nil, nil, nil, nil, nil, nil, true)
        end
    end
end

local mapJob
local function MapButton(parent, ids, refresh, width)
    if #ids == 0 then return end
    local button = AceGUI:Create("Button")
    if width then button:SetRelativeWidth(width) else button:SetFullWidth(true) end
    OptionsEngine:StyleActionButton(button)
    local function AllPinned()
        for _, id in ipairs(ids) do if not IsPinned(id) then return false end end
        return true
    end
    local function UpdateText()
        button:SetText(l10n(AllPinned() and "Remove from Map" or "Show on Map"))
    end
    UpdateText()
    button:SetCallback("OnEnter", UpdateText)
    button:SetCallback("OnClick", function()
        if mapJob then return end
        local shown = not AllPinned()
        if #ids == 1 then
            SetPinned(ids[1], shown)
            UpdateText()
        else
            mapJob = true
            ThreadLib.Thread(function()
                for index, id in ipairs(ids) do
                    SetPinned(id, shown)
                    if index % 30 == 0 then coroutine.yield() end
                end
            end, 0, nil, function()
                mapJob = nil
                if refresh then refresh() end
            end, "JourneyShowSources")
        end
    end)
    parent:AddChild(button)
end

local function AddId(parent, kind, id)
    if EntityData.ShowId(kind) then AddWidget(parent, "Label", EntityData.IdLabel(kind) .. ": " .. id) end
end

local function ZoneName(id)
    return QuestieJourneyUtils:GetZoneName(id)
end

local function BestCoordinates(zones)
    for _, zone in ipairs(zones) do
        if zone.x then return zone end
    end
end

local function AddSpawnLocations(parent, zones, id)
    if #zones == 0 then
        AddWidget(parent, "Label", l10n("No spawn data available."))
        return
    end

    AddWidget(parent, "Heading", l10n("Locations"))
    for _, zone in ipairs(zones) do
        local text = ZoneName(zone.id)
        if #zones == 1 and zone.count == 1 and zone.x then
            text = text .. ("  %.2f, %.2f"):format(zone.x, zone.y)
        else
            text = text .. "  (" .. zone.count .. ")"
        end
        local uiMapId = ZoneDB:GetUiMapIdByAreaId(zone.id)
        if uiMapId then
            local link = AddWidget(parent, "InteractiveLabel", text)
            link:SetCallback("OnClick", function()
                SetPinned(id, true)
                local worldMap = QuestieCompat.WorldMapFrame
                worldMap:Show()
                worldMap:SetMapID(uiMapId)
            end)
        else
            AddWidget(parent, "Label", text)
        end
    end
end

function QuestieSearchResults:SpawnDetailsFrame(parent, id, kind)
    local entity
    if kind == "npc" then entity = QuestieDB:GetNPC(id) else entity = QuestieDB:GetObject(id) end
    if not entity then return end
    local name = _GetDisplayName(kind, id, entity.name)
    AddWidget(parent, "Heading", name)
    if kind == "npc" then
        if entity.subName and entity.subName ~= "" then AddWidget(parent, "Label", entity.subName) end
        local level = Range(entity.minLevel, entity.maxLevel)
        local classification = ({[1] = _G.ELITE, [2] = _G.RARE_ELITE, [3] = _G.BOSS, [4] = _G.RARE})[entity.rank]
        if level then
            AddWidget(parent, "Label", l10n("Level") .. " " .. level .. (classification and ("  " .. classification) or ""))
        end
        local health = Range(entity.minLevelHealth, entity.maxLevelHealth)
        if health then AddWidget(parent, "Label", l10n("Health") .. ": " .. health) end
    end
    AddId(parent, kind, id)

    local starts, ends = EntityData.QuestList(entity.questStarts), EntityData.QuestList(entity.questEnds)
    local available, active, ready, excluded = 0, 0, 0, {}
    for _, questId in ipairs(starts) do
        excluded[questId] = true
        if QuestieDB.IsDoable(questId) then available = available + 1 end
    end
    for _, questId in ipairs(ends) do
        excluded[questId] = true
        if Player.currentQuestlog[questId] and QuestieDB.IsComplete(questId) == 1 then ready = ready + 1 end
    end
    local needed = EntityData.NeededFor(kind, id, excluded)
    for _, questId in ipairs(needed) do
        if Player.currentQuestlog[questId] and QuestieDB.IsComplete(questId) == 0 then active = active + 1 end
    end
    local status = {}
    if ready > 0 then status[#status + 1] = l10n("Complete") .. " " .. ready end
    if available > 0 then status[#status + 1] = l10n("Available") .. " " .. available end
    if active > 0 then status[#status + 1] = l10n("Active") .. " " .. active end
    if #status > 0 then AddWidget(parent, "Label", table.concat(status, "  ·  ")) end

    QuestSection(parent, l10n("Starts the following quests"), starts)
    QuestSection(parent, l10n("Ends the following quests"), ends)
    QuestSection(parent, l10n("Needed for"), needed)

    local items = EntityData.QuestItems(kind, id)
    if #items > 0 then
        AddWidget(parent, "Heading", l10n(kind == "npc" and "Drops quest items" or "Contains quest items"))
        for _, itemId in ipairs(items) do
            Link(parent, "item", itemId, _GetDisplayName("item", itemId, QuestieDB.QueryItemSingle(itemId, "name")))
        end
    end

    local mapId = kind == "npc" and id or -id
    local zones = EntityData.Zones(entity.spawns)
    AddSpawnLocations(parent, zones, mapId)
    if #zones > 0 then
        MapButton(parent, {mapId})
        local first = BestCoordinates(zones)
        if first and TomTom and TomTom.AddWaypoint then
            local button = AddWidget(parent, "Button", l10n("Set |cFF54e33bTomTom|r Target"))
            OptionsEngine:StyleActionButton(button)
            button:SetCallback("OnClick", function()
                TrackerUtils:SetTomTomTarget(name, first.id, first.x, first.y)
            end)
        end
    end
    AddRawData(parent, entity, kind == "npc" and QuestieDB.npcKeys or QuestieDB.objectKeys)
end

local sourceTypes = {
    {kind = "npc", field = "npcDrops", label = "NPCs"},
    {kind = "object", field = "objectDrops", label = "Objects"},
    {kind = "npc", field = "vendors", label = "Vendors"},
    {kind = "item", field = "itemDrops", label = "Contained in"},
}

local function SourceEntries(itemId, source)
    local lookup = QuestieDB[queryByKind[source.kind]]
    local entries = {}
    for _, id in ipairs(QuestieDB.QueryItemSingle(itemId, source.field) or {}) do
        local name = lookup(id, "name")
        if name and (source.field ~= "vendors" or QuestieDB.IsFriendlyToPlayer(lookup(id, "friendlyToFaction"))) then
            local zone, drop
            if source.kind ~= "item" then zone = EntityData.Zones(lookup(id, "spawns"))[1] end
            if source.field == "npcDrops" then drop = QuestieDB.GetItemDroprate(itemId, id) end
            entries[#entries + 1] = {id = id, name = name, zone = zone, rate = drop and drop[1]}
        end
    end
    table.sort(entries, function(a, b)
        local aRate, bRate = a.rate or -1, b.rate or -1
        if aRate ~= bRate then return aRate > bRate end
        if a.name ~= b.name then return a.name < b.name end
        return a.id < b.id
    end)
    return entries
end

local SOURCES_PER_PAGE = 25

local function SourceSection(parent, source, entries)
    AddWidget(parent, "Heading", l10n(source.label))
    local section = AddWidget(parent, "SimpleGroup")
    section:SetLayout("List")
    local function ShowPage(offset)
        section:PauseLayout()
        section:ReleaseChildren()
        local last = math.min(offset + SOURCES_PER_PAGE - 1, #entries)
        for index = offset, last do
            local entry = entries[index]
            local row = AddWidget(section, "SimpleGroup")
            row:SetLayout("Flow")
            local note = entry.zone and ZoneName(entry.zone.id) or nil
            if entry.rate then
                local percent = (entry.rate < 0.01 and "%.3f%%" or "%.2f%%"):format(entry.rate)
                note = note and (note .. "  ·  " .. percent) or percent
            end
            Link(row, source.kind, entry.id, entry.name, note, entry.zone and 0.59 or nil)
            if entry.zone then
                MapButton(row, {source.kind == "npc" and entry.id or -entry.id}, nil, 0.38)
            end
        end
        if #entries > SOURCES_PER_PAGE then
            local controls = AddWidget(section, "SimpleGroup")
            controls:SetLayout("Flow")
            local previous = AceGUI:Create("Button")
            previous:SetWidth(40)
            previous:SetText("<")
            previous:SetDisabled(offset == 1)
            OptionsEngine:StyleActionButton(previous)
            previous:SetCallback("OnClick", function()
                ShowPage(offset - SOURCES_PER_PAGE)
                parent:DoLayout()
            end)
            controls:AddChild(previous)
            local page = AceGUI:Create("Label")
            page:SetWidth(100)
            page:SetText(("%d–%d / %d"):format(offset, last, #entries))
            controls:AddChild(page)
            local nextPage = AceGUI:Create("Button")
            nextPage:SetWidth(40)
            nextPage:SetText(">")
            nextPage:SetDisabled(last == #entries)
            OptionsEngine:StyleActionButton(nextPage)
            nextPage:SetCallback("OnClick", function()
                ShowPage(offset + SOURCES_PER_PAGE)
                parent:DoLayout()
            end)
            controls:AddChild(nextPage)
        end
        section:ResumeLayout()
        section:DoLayout()
    end
    ShowPage(1)
end

function QuestieSearchResults:ItemDetailsFrame(parent, id, refresh)
    local name = _GetDisplayName("item", id, QuestieDB.QueryItemSingle(id, "name"))
    local group = AceGUI:Create("SimpleGroup")
    group:SetFullWidth(true)
    group:SetLayout("Flow")
    parent:AddChild(group)
    local icon = AceGUI:Create("Icon")
    icon:SetWidth(36)
    icon:SetHeight(34)
    icon:SetImageSize(28, 28)
    icon:SetImage(GetItemIcon(id) or "Interface\\Icons\\INV_Misc_QuestionMark")
    icon:SetCallback("OnEnter", function(self) QuestieSearchResults.ShowTooltip(self.frame, "item", id, name) end)
    icon:SetCallback("OnLeave", function() GameTooltip:Hide() end)
    icon:SetCallback("OnClick", function()
        local itemLink = select(2, GetItemInfo(id))
        if not itemLink then return end
        if IsShiftKeyDown() then ChatEdit_InsertLink(itemLink)
        elseif IsControlKeyDown() and DressUpItemLink then DressUpItemLink(itemLink) end
    end)
    group:AddChild(icon)
    local label = AceGUI:Create("InteractiveLabel")
    label:SetRelativeWidth(0.82)
    label:SetText(ColoredName("item", id, name))
    label:SetCallback("OnEnter", function(self) QuestieSearchResults.ShowTooltip(self.frame, "item", id, name) end)
    label:SetCallback("OnLeave", function() GameTooltip:Hide() end)
    group:AddChild(label)
    local _, _, _, _, _, itemType, itemSubType = GetItemInfo(id)
    if itemType then
        AddWidget(parent, "Label", itemSubType ~= itemType and itemSubType or itemType)
    end
    AddId(parent, "item", id)

    local starts = QuestieDB.QueryItemSingle(id, "startQuest")
    local excluded = {}
    if starts and starts > 0 then
        QuestSection(parent, l10n("Starts the following quests"), EntityData.QuestList({starts}))
        excluded[starts] = true
    end
    QuestSection(parent, l10n("Needed for"), EntityData.NeededFor("item", id, excluded))

    if QuestieCorrections.questItemBlacklist[id] then
        AddWidget(parent, "Label", l10n("This item is blacklisted because it has too many sources"))
    else
        local ids, seen, hasSources = {}, {}, false
        for _, source in ipairs(sourceTypes) do
            local entries = SourceEntries(id, source)
            if #entries > 0 then
                hasSources = true
                SourceSection(parent, source, entries)
                for _, entry in ipairs(entries) do
                    if entry.zone then
                        local mapId = source.kind == "npc" and entry.id or -entry.id
                        if not seen[mapId] then
                            ids[#ids + 1], seen[mapId] = mapId, true
                        end
                    end
                end
            end
        end
        if not hasSources and not (starts and starts > 0) then
            AddWidget(parent, "Label", l10n("No spawn data available."))
        end
        if #ids > 1 then MapButton(parent, ids, refresh) end
    end
    QuestSection(parent, l10n("Reward from"), EntityData.QuestList(QuestieDB.QueryItemSingle(id, "questRewards")))
    if Questie.db.profile.debugEnabled then AddRawData(parent, QuestieDB:GetItem(id), QuestieDB.itemKeys) end
end



-- draws a list of results of a certain type, e.g. "quest"
function QuestieSearchResults:DrawResultTab(container, resultType)
    -- probably already done by `JourneySelectTabGroup`, doesn't hurt to be safe though
    container:ReleaseChildren();

    local results = {}
    local database
    if resultType == "quest" then
        database = QuestieDB.QueryQuestSingle
    elseif resultType == "npc" then
        database = QuestieDB.QueryNPCSingle
    elseif resultType == "object" then
        database = QuestieDB.QueryObjectSingle
    elseif resultType == "item" then
        database = QuestieDB.QueryItemSingle
    else
        return
    end
    local max=0
    for k,_ in pairs(QuestieSearch.LastResult[resultType]) do
        if k > max then max = k end
    end
    for k=1, max do
        if QuestieSearch.LastResult[resultType][k] then
            local name = _GetDisplayName(resultType, k, database(k, "name"))
            if name then
                local complete = ''
                if Questie.db.char.complete[k] and resultType == "quest" then
                    complete = Questie:Colorize("(" .. l10n("Complete") .. ")" , "green")
                end
                local id = ''
                if EntityData.ShowId(resultType) then
                    id = ' (' .. k .. ')'
                end
                table.insert(results, {
                    ["text"] = name .. id .. " " .. complete,
                    ["value"] = tonumber(k)
                })
            end
        end
    end
    local resultFrame = AceGUI:Create("SimpleGroup");
    resultFrame:SetLayout("Fill");
    resultFrame:SetFullWidth(true);
    resultFrame:SetFullHeight(true);

    local resultTree = AceGUI:Create("TreeGroup");
    resultTree:SetFullWidth(true);
    resultTree:SetFullHeight(true);
    resultTree.treeframe:SetWidth(415);
    resultTree:SetTree(results);
    -- Programmatic selection fires OnGroupSelected, without a mouse click.
    resultTree:SetCallback("OnGroupSelected", _HandleTreeItemSelected)
    resultTree:SetCallback("OnClick", function(_, _, selectedId)
        if IsShiftKeyDown() and lastOpenSearch == "quest" then
            ChatEdit_InsertLink(QuestieLink:GetQuestInsertStringById(tonumber(selectedId)))
        end
    end)

    resultFrame:AddChild(resultTree)
    container:AddChild(resultFrame);
    if _selected ~= 0 then
        resultTree:SelectByValue(_selected)
        _selected = 0
    end
end

_HandleTreeItemSelected = function(group, _, value)
    -- This is either the questId, npcId, objectId or itemId
    local selectedId = tonumber(value)

    -- get master frame and create scroll frame inside
    local master = group.frame.obj;
    master:ReleaseChildren();
    master:SetLayout("Fill");
    master:SetFullWidth(true);
    master:SetFullHeight(true);

    local details = AceGUI:Create("ScrollFrame");
    details:SetLayout("Flow");
    master:AddChild(details);

    if lastOpenSearch == "quest" then
        QuestDetailsFrame:Draw(details, QuestieDB.GetQuest(selectedId))
    elseif lastOpenSearch == "npc" then
        QuestieSearchResults:SpawnDetailsFrame(details, selectedId, 'npc');
    elseif lastOpenSearch == "object" then
        QuestieSearchResults:SpawnDetailsFrame(details, selectedId, 'object')
    elseif lastOpenSearch == "item" then
        QuestieSearchResults:ItemDetailsFrame(details, selectedId)
    end
end

local function SelectTabGroup(container, _, resultType)
    lastOpenSearch = resultType
    QuestieSearchResults:DrawResultTab(container, resultType);
end

local function _GetSearchFunction(searchBox, searchGroup)
    return function()
        if searchBox:GetText() ~= "" then
            local searchText = searchBox:GetText()

            local itemName = GetItemInfo(searchText)
            if stringsub(searchText, 1, 4) == "|cff" and itemName then
                -- An itemLink was added to the searchBox
                searchBox:SetText(itemName)
                QuestieSearchResults:DrawSearchResultTab(searchGroup, BY_NAME, itemName, false)
            elseif stringsub(searchText, 1, 4) == "|cff" then
                -- This should be impossible to reach, since when you see an item link in the game the item should
                -- be cached already which would be caught by the condition above
                Questie.Debug(Questie.DEBUG_DEVELOP, "Search with link of an uncached item")
            else
                -- Normal search
                local text = string.trim(searchText, " \n\r\t[]");
                QuestieSearchResults:DrawSearchResultTab(searchGroup, tonumber(text) and BY_ID or BY_NAME, text, false)
            end
            searchBox:ClearFocus()
        end
    end
end

-- Draw search results from advanced search tab
local searchResultTabs
function QuestieSearchResults:DrawSearchResultTab(searchGroup, searchType, query, useLast)
    if not searchResultTabs then
        searchGroup:ReleaseChildren();
        if searchType == BY_NAME and (not useLast) then
            QuestieSearch:ByName(query)
        elseif searchType == BY_ID and (not useLast) then
            QuestieSearch:ByID(query)
        end
        local results = QuestieSearch.LastResult;
        local resultTypes = {
            ["quest"] = "Quests",
            ["npc"] = "Mobs",
            ["object"] = "Objects",
            ["item"] = "Items",
        }
        local resultCountTotal = 0
        local resultCounts = {
            total = 0,
            quest = 0,
            npc = 0,
            object = 0,
            item = 0
        }
        for type,_ in pairs(resultTypes) do
            for _,_ in pairs(results[type]) do
                resultCountTotal = resultCountTotal + 1
                resultCounts[type] = resultCounts[type] + 1
            end
        end
        if (resultCountTotal == 0) then
            local noresults = AceGUI:Create("Label");
            noresults:SetText(Questie:Colorize(l10n('No Match for Search Results: %s', query), 'yellow'));
            noresults:SetFullWidth(true);
            searchGroup:AddChild(noresults);
            return;
        end
        searchResultTabs = AceGUI:Create("TabGroup");
        searchResultTabs:SetFullWidth(true);
        searchResultTabs:SetFullHeight(true);
        searchResultTabs:SetLayout("Flow");
        searchResultTabs:SetTabs({
            {
                text = l10n('Quests') .. " ("..resultCounts.quest..")",
                value = "quest",
                disabled = resultCounts.quest == 0,
            },
            {
                text = l10n('NPCs') .. " ("..resultCounts.npc..")",
                value = "npc",
                disabled = resultCounts.npc == 0,
            },
            {
                text = l10n('Objects') .. " ("..resultCounts.object..")",
                value = "object",
                disabled = resultCounts.object == 0,
            },
            {
                text = l10n('Items') .. " ("..resultCounts.item..")",
                value = "item",
                disabled = resultCounts.item == 0,
            },
        })
        searchResultTabs:SetCallback("OnGroupSelected", SelectTabGroup)
        if _selected == 0 then searchResultTabs:SelectTab("quest"); end
        searchGroup:AddChild(searchResultTabs);
    else
        searchGroup:ReleaseChildren();
        searchResultTabs = nil;
        self:DrawSearchResultTab(searchGroup, searchType, query, useLast);
    end
end

-- The "Advanced Search" tab
local typeDropdown
local searchBox
local searchGroup
local searchButton
function QuestieSearchResults:DrawSearchTab(container)
    -- Header
    local header = AceGUI:Create("Heading");
    header:SetText(l10n("Enter in your Search"));
    header:SetFullWidth(true);
    container:AddChild(header);
    QuestieJourneyUtils:Spacer(container);

    searchBox = AceGUI:Create("EditBox");
    searchGroup = AceGUI:Create("SimpleGroup");
    searchButton = AceGUI:Create("Button");

    searchButton:SetText(l10n("Search"));
    searchButton:SetDisabled(true);
    searchButton:SetCallback("OnClick", _GetSearchFunction(searchBox, searchGroup));
    container:AddChild(searchButton);

    searchBox:SetRelativeWidth(0.6);
    searchBox:SetLabel(l10n("Advanced Search") .. " (".. l10n("Quests") .. ", ".. l10n("NPCs") .. ", ".. l10n("Objects") .. ", ".. l10n("Items") .. ")");
    searchBox:DisableButton(true);
    searchBox:SetCallback("OnTextChanged", function()
        if searchBox:GetText() ~= "" then
            searchButton:SetDisabled(false);
        else
            searchButton:SetDisabled(true);
        end
    end);
    searchBox:SetCallback("OnEnterPressed", _GetSearchFunction(searchBox, searchGroup));
    -- Check for existence of previous search, if present use its text
    if QuestieSearch.LastResult.query ~= "" then
        searchBox:SetText(QuestieSearch.LastResult.query)
    end
    container:AddChild(searchBox);
    C_Timer.After(0, function()
        if searchBox and searchBox.frame:IsShown() and searchBox.editbox then
            searchBox:SetFocus()
            searchBox.editbox:SetCursorPosition(searchBox.editbox:GetNumLetters())
        end
    end)

    searchGroup:SetFullHeight(true);
    searchGroup:SetFullWidth(true);
    searchGroup:SetLayout("fill");
    container:AddChild(searchGroup);
    -- Check for existence of previous search, if present use its result
    if QuestieSearch.LastResult.query ~= "" then
        searchButton:SetDisabled(false)
        local text = string.trim(searchBox:GetText(), " \n\r\t[]")
        QuestieSearchResults:DrawSearchResultTab(searchGroup, tonumber(text) and BY_ID or BY_NAME, text, true)
    end
end

function QuestieSearchResults:GetDetailFrame(detailType, id)
    local frame = AceGUI:Create("Frame")
    frame:SetHeight(500)
    frame:SetWidth(300)
    frame:SetLayout("Fill");
    local details = AceGUI:Create("ScrollFrame")
    details:SetFullWidth(true);
    details:SetFullHeight(true);
    details:SetLayout("Flow")
    frame:AddChild(details)
    if detailType == "quest" then
        QuestDetailsFrame:Draw(details, QuestieDB.GetQuest(id))
        frame:SetTitle(l10n("Quest Details"))
    elseif detailType == "npc" then
        QuestieSearchResults:SpawnDetailsFrame(details, id, detailType)
        frame:SetTitle(l10n("NPC Details"))
    elseif detailType == "object" then
        QuestieSearchResults:SpawnDetailsFrame(details, id, detailType)
        frame:SetTitle(l10n("Object Details"))
    elseif detailType == "item" then
        QuestieSearchResults:ItemDetailsFrame(details, id)
        frame:SetTitle(l10n("Item Details"))
    else
        frame:ReleaseChildren()
        return
    end
    frame:Show()
end

function QuestieSearchResults:SetSearch(detailType, id)
    _selected = id
    searchBox:SetText(tostring(id))
    QuestieSearchResults:DrawSearchResultTab(searchGroup, BY_ID, id, false)
    searchResultTabs:SelectTab(detailType)
end
