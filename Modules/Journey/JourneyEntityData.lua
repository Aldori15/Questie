local Data = QuestieLoader:CreateModule("JourneyEntityData")
local DB = QuestieLoader:ImportModule("QuestieDB")
local Player = QuestieLoader:ImportModule("QuestiePlayer")
local Corrections = QuestieLoader:ImportModule("QuestieCorrections")
local ThreadLib = QuestieLoader:ImportModule("ThreadLib")
local Lib = QuestieLoader:ImportModule("QuestieLib")
local l10n = QuestieLoader:ImportModule("l10n")

local idSettings = {
    quest = {journey = "showJourneyQuestID", tooltip = "showTooltipQuestID", label = "Quest ID"},
    npc = {journey = "showJourneyNPCID", tooltip = "enableTooltipsNPCID", label = "NPC ID"},
    object = {journey = "showJourneyObjectID", tooltip = "enableTooltipsObjectID", label = "Object ID"},
    item = {journey = "showJourneyItemID", tooltip = "enableTooltipsItemID", label = "Item ID"},
}

function Data.ShowId(kind, surface)
    local setting = idSettings[kind]
    return setting ~= nil and Questie.db.profile[setting[surface or "journey"]] == true
end

function Data.IdLabel(kind)
    return l10n(idSettings[kind].label)
end

function Data.ItemName(id)
    local name = DB.QueryItemSingle(id, "name")
    if name and name ~= "" then return name end
    return (GetItemInfo(id))
end

function Data.Color(kind, id)
    if kind == "item" then
        local _, _, quality = GetItemInfo(id)
        if quality then
            local red, green, blue = GetItemQualityColor(quality)
            if red then return red, green, blue end
        end
    elseif kind == "npc" then
        local faction = DB.QueryNPCSingle(id, "friendlyToFaction")
        if not faction then return 1, 0.82, 0 end
        if DB.IsFriendlyToPlayer(faction) then return 0.25, 1, 0.25 end
        return 1, 0.25, 0.25
    elseif kind == "object" then
        return 1, 0.82, 0
    end
    return 0.94, 0.94, 0.94
end

function Data.CanListQuest(id)
    local hidden = Corrections.hiddenQuests[id]
    return DB.QuestPointers[id] and (not hidden or hidden == "HIDE_ON_MAP")
        and Player.HasRequiredRace(DB.QueryQuestSingle(id, "requiredRaces"))
        and Player.HasRequiredClass(DB.QueryQuestSingle(id, "requiredClasses"))
end

local questLinks, itemSources, building

local function Add(index, id, relatedId)
    if not id or id <= 0 then return end
    local values = index[id] or {}
    values[relatedId] = true
    index[id] = values
end

function Data.Start(onReady)
    if questLinks or building then return end
    building = true
    ThreadLib.Thread(function()
        local quests = {npc = {}, object = {}, item = {}}
        local items = {npc = {}, object = {}}
        local count = 0
        local function Step()
            count = count + 1
            if count % 100 == 0 then coroutine.yield() end
        end
        for id in pairs(DB.QuestPointers) do
            local objectives = DB.QueryQuestSingle(id, "objectives") or {}
            for _, row in ipairs(objectives[1] or {}) do Add(quests.npc, row[1], id) end
            for _, row in ipairs(objectives[2] or {}) do Add(quests.object, row[1], id) end
            for _, row in ipairs(objectives[3] or {}) do Add(quests.item, row[1], id) end
            for _, row in ipairs(objectives[5] or {}) do
                for _, npcId in ipairs(row[1] or {}) do Add(quests.npc, npcId, id) end
                Add(quests.npc, row[2], id)
            end
            for _, row in ipairs(objectives[6] or {}) do Add(quests.item, row[3], id) end
            for _, itemId in ipairs(DB.QueryQuestSingle(id, "requiredSourceItems") or {}) do Add(quests.item, itemId, id) end
            Add(quests.item, DB.QueryQuestSingle(id, "sourceItemId"), id)
            for _, target in ipairs(DB.questEventTooltipTargets and DB.questEventTooltipTargets[id] or {}) do
                if target[1] == "monster" then Add(quests.npc, target[2], id)
                elseif target[1] == "object" then Add(quests.object, target[2], id) end
            end
            Step()
        end
        for id in pairs(quests.item) do
            if not Corrections.questItemBlacklist[id] then
                for _, npcId in ipairs(DB.QueryItemSingle(id, "npcDrops") or {}) do
                    Add(items.npc, npcId, id)
                    Step()
                end
                for _, objectId in ipairs(DB.QueryItemSingle(id, "objectDrops") or {}) do
                    Add(items.object, objectId, id)
                    Step()
                end
            end
            Step()
        end
        questLinks, itemSources = quests, items
    end, 0, nil, function(success)
        building = nil
        if success then onReady() end
    end, "JourneyEntityRelations")
end

function Data.NeededFor(kind, id, excluded)
    local quests = {}
    if questLinks then
        for questId in pairs(questLinks[kind][id] or {}) do quests[#quests + 1] = questId end
    end
    if kind == "item" then
        for _, questId in ipairs(DB.QueryItemSingle(id, "relatedQuests") or {}) do quests[#quests + 1] = questId end
    end
    return Data.QuestList(quests, excluded)
end

function Data.QuestList(ids, excluded)
    local results, levels, names = {}, {}, {}
    for _, rawId in ipairs(ids or {}) do
        local id = math.abs(rawId)
        if not levels[id] and not (excluded and excluded[id]) and Data.CanListQuest(id) then
            levels[id] = Lib.GetEffectiveQuestLevel(id) or 0
            names[id] = DB.QueryQuestSingle(id, "name") or ""
            results[#results + 1] = id
        end
    end
    table.sort(results, function(a, b)
        if levels[a] ~= levels[b] then return levels[a] < levels[b] end
        if names[a] ~= names[b] then return names[a] < names[b] end
        return a < b
    end)
    return results
end

function Data.QuestItems(kind, id)
    local results = {}
    for itemId in pairs(itemSources and itemSources[kind][id] or {}) do
        if #Data.NeededFor("item", itemId) > 0 then results[#results + 1] = itemId end
    end
    table.sort(results, function(a, b)
        local aName = DB.QueryItemSingle(a, "name") or ""
        local bName = DB.QueryItemSingle(b, "name") or ""
        if aName == bName then return a < b end
        return aName < bName
    end)
    return results
end

function Data.Zones(spawns)
    local zones = {}
    for id, coords in pairs(spawns or {}) do
        if #coords > 0 then
            local zone = {id = id, count = #coords}
            for _, point in ipairs(coords) do
                if point[1] and point[2] and point[1] >= 0 and point[2] >= 0 then
                    zone.x, zone.y = point[1], point[2]
                    break
                end
            end
            zones[#zones + 1] = zone
        end
    end
    table.sort(zones, function(a, b)
        if a.count == b.count then return a.id < b.id end
        return a.count > b.count
    end)
    return zones
end
