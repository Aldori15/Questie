local JourneyBrowser = QuestieLoader:CreateModule("JourneyBrowser")
local Journey = QuestieLoader:ImportModule("QuestieJourney")
local DB = QuestieLoader:ImportModule("QuestieDB")
local Player = QuestieLoader:ImportModule("QuestiePlayer")
local Reputation = QuestieLoader:ImportModule("QuestieReputation")
local ZoneDB = QuestieLoader:ImportModule("ZoneDB")
local EntityData = QuestieLoader:ImportModule("JourneyEntityData")
local JourneyUtils = QuestieLoader:ImportModule("QuestieJourneyUtils")
local Lib = QuestieLoader:ImportModule("QuestieLib")
local l10n = QuestieLoader:ImportModule("l10n")

local art = {[1] = "eastern_kingdoms", [2] = "kalimdor", [3] = "outland", [4] = "northrend", [5] = "dungeon", [10] = "raid"}
local fallback = "Interface\\Icons\\INV_Misc_Map_01"
local cities = {[1497] = true, [1519] = true, [1537] = true, [1637] = true, [1638] = true,
    [1657] = true, [3487] = true, [3557] = true, [3703] = true, [4395] = true}
local zoneLevels = {}

function JourneyBrowser.Art(name)
    return name and (Lib.AddonPath .. "Icons\\Journey\\" .. name .. ".blp")
end

local function Source(rows, kind, id, text, artName, icon, iconCoords)
    rows[#rows + 1] = {key = kind .. ":" .. tostring(id), source = {kind = kind, id = id, title = text},
        text = text, icon = icon or fallback, art = JourneyBrowser.Art(artName), iconCoords = iconCoords}
end

function JourneyBrowser.Zone(id)
    if not Journey.zoneMap then return end
    if not id then id = Player:GetCurrentZoneId() end
    if not id or id == 0 then return end
    if not Journey.zoneMap[id] then id = ZoneDB:GetParentZoneId(id) or id end
    if Journey.zoneMap[id] then
        local name = JourneyUtils:GetZoneName(id)
        if name and name ~= l10n("Unknown Zone") then
            return {kind = "zone", id = id, title = name}
        end
    end
end

local function SortByText(a, b)
    if a.text == b.text then return a.key < b.key end
    return a.text < b.text
end

local function Overview(rows)
    local here = JourneyBrowser.Zone()
    if here then Source(rows, "zone", here.id, here.title, "here") end
    local icons = Lib.AddonPath .. "Icons\\"
    local category = Journey.questCategoryKeys
    local order = {
        category.KALIMDOR, category.EASTERN_KINGDOMS, category.OUTLAND, category.NORTHREND,
        category.DUNGEONS, category.BATTLEGROUNDS, category.RAIDS, category.CLASS, category.PROFESSIONS, category.EVENTS,
    }
    local groupIcons = {
        [category.BATTLEGROUNDS] = icons .. "pvpquest.blp",
        [category.CLASS] = icons .. "weaponmaster.blp",
        [category.EVENTS] = icons .. "eventquest.blp",
        [category.PROFESSIONS] = "Interface\\Icons\\Trade_Engineering",
    }
    local _, class = UnitClass("player")
    local classCoords = CLASS_ICON_TCOORDS and CLASS_ICON_TCOORDS[class]
    if classCoords then groupIcons[category.CLASS] = "Interface\\Glues\\CharacterCreate\\UI-CharacterCreate-Classes" end
    for _, id in ipairs(order) do
        local title = Journey.continents[id]
        if title then Source(rows, "group", id, title, art[id], groupIcons[id], id == category.CLASS and classCoords or nil) end
    end
    Source(rows, "reputation", 0, REPUTATION or l10n("Quests by Faction"), "reputation")
    Source(rows, "raid", 0, l10n("Raid Quests"), "raid")
    Source(rows, "recommended", 0, RECOMMENDED or l10n("Available Quests"), nil, icons .. "available.blp")
    Source(rows, "all", 0, l10n("All Quests"), nil, icons .. "QuestBook.blp")
end

local function CountQuest(summary, completed)
    if completed == nil then return end
    summary.total = summary.total + 1
    if completed then summary.completed = summary.completed + 1 end
end

function JourneyBrowser.BuildCompletion(yieldWork)
    local results, eligible, batch, batchSize = {}, {}, {}, 0
    local function CategorizeBatch()
        local groups = Journey.private.questsByZone:CategorizeQuests(batch, true)
        for _, group in ipairs(groups) do
            for _, entry in ipairs(group.children) do
                local id = entry.value
                if group.value == "a" or group.value == "p" or group.value == "c" then
                    eligible[id] = group.value == "c"
                elseif group.value == "u" and not eligible[id] then
                    eligible[id] = nil
                end
            end
        end
        batch, batchSize = {}, 0
    end
    for id in pairs(DB.QuestPointers) do
        if not (DB.IsRepeatable(id) or DB.IsDailyQuest(id) or DB.IsWeeklyQuest(id) or DB.IsMonthlyQuest(id)) then
            batch[id], batchSize = true, batchSize + 1
            if batchSize == 25 then CategorizeBatch() end
        end
        yieldWork()
    end
    if batchSize > 0 then CategorizeBatch() end

    local all, raid = {completed = 0, total = 0}, {completed = 0, total = 0}
    for id, completed in pairs(eligible) do
        CountQuest(all, completed)
        if QuestieCompat.QuestTag[id] and DB.IsRaidQuest(id) then CountQuest(raid, completed) end
        yieldWork()
    end
    results["all:0"], results["raid:0"] = all, raid

    local zoneMap = Journey.zoneMap or {}
    for groupId, zones in pairs(Journey.zones) do
        local summary, seen = {completed = 0, total = 0}, {}
        local function CountZone(zoneId)
            local zone = {completed = 0, total = 0}
            for id in pairs(zoneMap[zoneId] or {}) do
                local completed = eligible[id]
                CountQuest(zone, completed)
                if completed ~= nil and not seen[id] then
                    CountQuest(summary, completed)
                    seen[id] = true
                end
                yieldWork()
            end
            results["zone:" .. zoneId] = zone
        end
        if groupId == Journey.questCategoryKeys.CLASS then
            local classZone = DB:GetZoneOrSortForClass(select(2, UnitClass("player")))
            if classZone then CountZone(classZone) end
        else
            for zoneId in pairs(zones) do CountZone(zoneId) end
        end
        results["group:" .. groupId] = summary
    end
    return results
end

function JourneyBrowser.ApplyCompletion(rows, completion)
    for _, row in ipairs(rows) do
        local summary = row.source and completion and completion[row.key]
        row.completion = summary and summary.total > 0 and summary or nil
    end
end

local function Progress(id)
    local quest = Player.currentQuestlog[id]
    if not quest then return end
    if DB.IsComplete(id) == 1 then return COMPLETE or l10n("Completed") end
    local done, total = 0, 0
    for _, objective in pairs(type(quest) == "table" and quest.Objectives or {}) do
        total = total + 1
        if objective.Completed then done = done + 1 end
    end
    if total > 0 then return done .. "/" .. total end
end

function JourneyBrowser.GetQuestRows(groups, collapsed)
    local rows = {}
    local active = {value = "log", text = QUEST_LOG or l10n("Quests"), children = {}}
    local shown = {}
    for _, group in ipairs(groups) do
        for _, entry in ipairs(group.children) do
            if Player.currentQuestlog[entry.value] and not shown[entry.value] then
                active.children[#active.children + 1] = entry
                shown[entry.value] = true
            end
        end
    end
    for index = 0, #groups do
        local group = groups[index] or active
        local entries = {}
        for _, entry in ipairs(group.children) do
            if group == active or group.value == "h" or not shown[entry.value] then
                entries[#entries + 1] = entry
            end
        end
        if #entries > 0 then
            local key = "category:" .. group.value
            local label = group.text:gsub("%s*%[.*$", "")
            local isCollapsed = collapsed[key]
            if isCollapsed == nil then isCollapsed = group.value ~= "log" and group.value ~= "a" end
            rows[#rows + 1] = {key = key, text = (isCollapsed and "+  " or "-  ") .. label .. " (" .. #entries .. ")",
                header = true, collapsed = isCollapsed}
            if not isCollapsed then
                for _, entry in ipairs(entries) do
                    local icon = entry.icon
                    local turnIn = group == active and icon == Questie.icons.complete
                    if (group.value == "a" or turnIn) and QuestieCompat.QuestTag[entry.value] then
                        if DB.IsDungeonQuest(entry.value) then
                            icon = turnIn and Questie.icons.dungeonquest_complete or Questie.icons.dungeonquest
                        elseif DB.IsRaidQuest(entry.value) then
                            icon = turnIn and Questie.icons.raidquest_complete or Questie.icons.raidquest
                        end
                    end
                    rows[#rows + 1] = {key = key .. ":" .. entry.value, kind = "quest", id = entry.value,
                        text = entry.text, icon = icon, indent = 9, note = Progress(entry.value)}
                end
            end
        end
    end
    return rows
end

local function CollectQuests(source, yieldWork)
    local ids = DB.QuestPointers
    if source.kind == "zone" then ids = Journey.zoneMap[source.id] end
    if source.kind == "faction" then ids = Journey.factionMap[source.id] end
    if source.kind == "raid" then ids = QuestieCompat.QuestTag end
    local result, batch, levels, count = {}, {}, {}, 0
    local level = Player.GetPlayerLevel()
    local function AddBatch()
        local groups
        if source.kind == "faction" then
            groups = Journey.private.questsByFaction:CollectFactionQuests(source.id, batch)
        else
            groups = Journey.private.questsByZone:CategorizeQuests(batch)
        end
        for index, group in ipairs(groups) do
            if result[index] then
                local children = result[index].children
                for _, entry in ipairs(group.children) do children[#children + 1] = entry end
            else
                result[index] = group
            end
        end
        batch, count = {}, 0
    end
    for id in pairs(ids or {}) do
        if source.kind ~= "raid" or (DB.QuestPointers[id] and DB.IsRaidQuest(id)) then
            local questLevel = Lib.GetEffectiveQuestLevel(id, level) or 0
            if source.kind ~= "recommended" or math.abs(questLevel - level) <= 3 then
                levels[id] = questLevel
                batch[id], count = true, count + 1
                if count == 40 then AddBatch() end
            end
            yieldWork()
        end
    end
    if count > 0 then AddBatch() end
    for _, group in ipairs(result) do
        table.sort(group.children, function(a, b)
            local al, bl = levels[a.value], levels[b.value]
            if al ~= bl then return al < bl end
            return a.value < b.value
        end)
    end
    return result
end

function JourneyBrowser.QuestSearchNote(id)
    local progress = Progress(id)
    if progress then return progress end
    local zone = DB.QueryQuestSingle(id, "zoneOrSort")
    if not zone or zone == 0 then return end
    if zone < 0 then return ZoneDB.GetCategoryName(zone) end
    local name = ZoneDB.GetZoneName(zone, "")
    if name ~= "" then return name end
end

JourneyBrowser.searchTypes = {
    {kind = "quest", label = "Quests", pointers = "QuestPointers", lookup = "QueryQuestSingle"},
    {kind = "npc", label = "NPCs", pointers = "NPCPointers", lookup = "QueryNPCSingle"},
    {kind = "object", label = "Objects", pointers = "ObjectPointers", lookup = "QueryObjectSingle"},
    {kind = "item", label = "Items", pointers = "ItemPointers"},
}

function JourneyBrowser.Search(query, yieldWork, publish)
    query = query:lower()
    local quoted = query:match('^"(.*)"$') or query:match("^'(.*)'$")
    if quoted then query = quoted end
    local id = query:match("^%d+$") and tonumber(query)
    for _, search in ipairs(JourneyBrowser.searchTypes) do
        local kind, pointers = search.kind, DB[search.pointers]
        local lookup = kind == "item" and EntityData.ItemName or DB[search.lookup]
        local matches = {}
        if id then
            local name = pointers[id] and lookup(id, "name")
            if name then
                matches[1] = {key = kind .. ":" .. id, kind = kind, id = id, text = name, searchResult = true}
            end
        elseif query ~= "" then
            for key in pairs(pointers) do
                local name = lookup(key, "name")
                if name then
                    local lower = name:lower()
                    if lower == query or (not quoted and lower:find(query, 1, true)) then
                        matches[#matches + 1] = {key = kind .. ":" .. key, kind = kind, id = key,
                            text = name, searchResult = true, exact = lower == query}
                    end
                end
                yieldWork()
            end
            table.sort(matches, function(a, b)
                if a.exact ~= b.exact then return a.exact end
                return SortByText(a, b)
            end)
        end
        publish(kind, matches)
    end
end

local function History(rows, query, yieldWork)
    local day
    for index = #Questie.db.char.journey, 1, -1 do
        local entry = Questie.db.char.journey[index]
        local label = Journey.private:GetEntryText(entry)
        if query == "" or label:lower():find(query:lower(), 1, true) then
            local entryDay = date("%Y-%m-%d", entry.Timestamp)
            if entryDay ~= day then
                rows[#rows + 1] = {key = "day:" .. entryDay, text = entryDay, header = true}
                day = entryDay
            end
            rows[#rows + 1] = {key = "entry:" .. index, text = label, entry = entry, kind = "history",
                icon = entry.Event == "Note" and "Interface\\Icons\\INV_Misc_Note_03" or nil, note = date("%H:%M", entry.Timestamp)}
        end
        yieldWork()
    end
end

function JourneyBrowser.Build(source, collapsed, yieldWork)
    local rows = {}
    local groups
    if source.kind == "overview" then
        Overview(rows)
    elseif source.kind == "group" then
        local category = Journey.questCategoryKeys
        if source.id == category.CLASS then
            groups = CollectQuests({kind = "zone", id = DB:GetZoneOrSortForClass(select(2, UnitClass("player")))}, yieldWork)
        else
            for id, name in pairs(Journey.zones[source.id] or {}) do
                Source(rows, "zone", id, name, art[source.id])
                if not zoneLevels[id] then
                    local minimum, maximum
                    for questId in pairs(Journey.zoneMap[id] or {}) do
                        local level = DB.QueryQuestSingle(questId, "questLevel")
                        if type(level) == "number" and level > 0 then
                            minimum = math.min(minimum or level, level)
                            maximum = math.max(maximum or level, level)
                        end
                        yieldWork()
                    end
                    zoneLevels[id] = {minimum, maximum}
                end
                local range = zoneLevels[id]
                local row = rows[#rows]
                row.level = cities[id] and 0 or (range[1] or math.huge)
                if range[1] and not cities[id] then row.note = range[1] .. "–" .. range[2] end
            end
            table.sort(rows, function(a, b)
                if a.level ~= b.level then return a.level < b.level end
                return SortByText(a, b)
            end)
        end
    elseif source.kind == "reputation" then
        Journey.private.questsByFaction:InitializeFactionQuestData(yieldWork)
        for id in pairs(Journey.factionMap or {}) do
            local name = Reputation.GetFactionName(id)
            if name then Source(rows, "faction", id, name, "reputation") end
        end
        table.sort(rows, SortByText)
    elseif source.kind == "history" then
        History(rows, source.query or "", yieldWork)
    elseif source.kind == "entity" then
        rows[1] = source.entity
    else
        groups = CollectQuests(source, yieldWork)
    end
    if groups then return JourneyBrowser.GetQuestRows(groups, collapsed), groups end
    return rows
end
