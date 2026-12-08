---@class QuestieJourneyUtils
local QuestieJourneyUtils = QuestieLoader:CreateModule("QuestieJourneyUtils")
---@type l10n
local l10n = QuestieLoader:ImportModule("l10n")
---@type ZoneDB
local ZoneDB = QuestieLoader:ImportModule("ZoneDB")

local AceGUI = LibStub("AceGUI-3.0");

function QuestieJourneyUtils:GetSortedZoneKeys(zones)
    local function compare(a, b)
        return zones[a] < zones[b]
    end

    local zoneNames = {}
    for k, _ in pairs(zones) do
        table.insert(zoneNames, k)
    end
    table.sort(zoneNames, compare)
    return zoneNames
end

function QuestieJourneyUtils:Spacer(container, size)
    local spacer = AceGUI:Create("Label");
    spacer:SetFullWidth(true);
    spacer:SetText(" ");
    if size and size == "large" then
        spacer:SetFontObject(GameFontHighlightLarge);
    elseif size and size == "small" then
        spacer:SetFontObject(GameFontHighlightSmall);
    else
        spacer:SetFontObject(GameFontHighlight);
    end
    container:AddChild(spacer);
end

function QuestieJourneyUtils:AddLine(frame, text)
    local label = AceGUI:Create("Label")
    label:SetFullWidth(true);
    label:SetText(text)
    label:SetFontObject(GameFontNormal)
    frame:AddChild(label)
end

local function FindLookupName(lookup, zoneId)
    for _, data in pairs(lookup or {}) do
        if data[zoneId] then
            return data[zoneId]
        end
    end
end

local function FindZoneName(zoneId)
    local dungeons = ZoneDB.private and ZoneDB.private.dungeons
    local dungeon = dungeons and dungeons[zoneId]
    return FindLookupName(l10n.zoneLookup, zoneId) or FindLookupName(l10n.zoneCategoryLookup, zoneId) or (dungeon and dungeon[1])
end

---Returns the zone name ready to display in the current Questie locale.
function QuestieJourneyUtils:GetZoneName(id)
    local zoneId = id
    local name = FindZoneName(zoneId)
    if not name and ZoneDB.GetAreaIdByUiMapId then
        local success, areaId = pcall(ZoneDB.GetAreaIdByUiMapId, ZoneDB, zoneId)
        if success and areaId then
            zoneId = areaId
            name = FindZoneName(zoneId)
        end
    end

    if not name then
        local areaName = C_Map and C_Map.GetAreaInfo and C_Map.GetAreaInfo(zoneId)
        local uiMapID = ZoneDB.GetUiMapIdByAreaId and ZoneDB:GetUiMapIdByAreaId(zoneId) or zoneId
        local mapInfo = uiMapID and C_Map and C_Map.GetMapInfo and C_Map.GetMapInfo(uiMapID)
        local compatMapInfo = uiMapID and QuestieCompat.UiMapData and QuestieCompat.UiMapData[uiMapID]
        name = areaName or (mapInfo and mapInfo.name) or (compatMapInfo and compatMapInfo.name)
    end

    if not name then return l10n("Unknown Zone") end
    if l10n.translations[name] then return l10n(name) end
    return name
end
