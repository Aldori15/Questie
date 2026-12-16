---@class MapIconTooltip
local MapIconTooltip = QuestieLoader:CreateModule("MapIconTooltip");
local _MapIconTooltip = {}
local QuestieWaypoints = QuestieLoader:ImportModule("QuestieWaypoints")
local QuestieFrame = QuestieLoader:ImportModule("QuestieFrame")
local tinsert = table.insert;

---@type QuestieMap
local QuestieMap = QuestieLoader:ImportModule("QuestieMap")
---@type QuestieReputation
local QuestieReputation = QuestieLoader:ImportModule("QuestieReputation")
---@type QuestieCorrections
local QuestieCorrections = QuestieLoader:ImportModule("QuestieCorrections")
---@type QuestiePlayer
local QuestiePlayer = QuestieLoader:ImportModule("QuestiePlayer")
local QuestLogCache = QuestieLoader:ImportModule("QuestLogCache")
---@type QuestieEvent
local QuestieEvent = QuestieLoader:ImportModule("QuestieEvent")
---@type QuestieDB
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
---@type QuestieLib
local QuestieLib = QuestieLoader:ImportModule("QuestieLib")
---@type TooltipLayout
local TooltipLayout = QuestieLoader:ImportModule("TooltipLayout")
---@type QuestieComms
local QuestieComms = QuestieLoader:ImportModule("QuestieComms")
---@type l10n
local l10n = QuestieLoader:ImportModule("l10n")
---@type QuestXP
local QuestXP = QuestieLoader:ImportModule("QuestXP")
---@type ZoneDB
local ZoneDB = QuestieLoader:ImportModule("ZoneDB")

--- COMPATIBILITY ---
local C_Map = QuestieCompat.C_Map
local WorldMapFrame = QuestieCompat.WorldMapFrame
local FormatLargeNumber = QuestieCompat.FormatLargeNumber
local GetQuestLogRewardMoney = QuestieCompat.GetQuestLogRewardMoney
local GetClassColor = QuestieCompat.GetClassColor

local HBDPins = QuestieCompat.HBDPins or LibStub("HereBeDragonsQuestie-Pins-2.0")


local REPUTATION_ICON_PATH = QuestieLib.AddonPath .. "Icons\\reputation.blp"
local REPUTATION_ICON_TEXTURE = "|T" .. REPUTATION_ICON_PATH .. ":14:14:2:0|t"
local NEXT_QUEST_ICON_PATH = QuestieLib.AddonPath .. "Icons\\nextquest.blp"
local NEXT_QUEST_ICON_TEXTURE_SIZE = 16
local NEXT_QUEST_ICON_TEXTURE = "|T" .. NEXT_QUEST_ICON_PATH .. ":" .. NEXT_QUEST_ICON_TEXTURE_SIZE .. ":" .. NEXT_QUEST_ICON_TEXTURE_SIZE .. ":2:0|t"
local BREADCRUMB_TOOLTIP_ICON_PATH = QuestieLib.AddonPath .. "Icons\\breadcrumbtooltip.blp"
local BREADCRUMB_TOOLTIP_ICON_TEXTURE_SIZE = 16
local BREADCRUMB_TOOLTIP_ICON_TEXTURE = "|T" .. BREADCRUMB_TOOLTIP_ICON_PATH .. ":" .. BREADCRUMB_TOOLTIP_ICON_TEXTURE_SIZE .. ":" .. BREADCRUMB_TOOLTIP_ICON_TEXTURE_SIZE .. ":2:0|t"

local TRANSPARENT_ICON_TEXTURE = ""


local lastTooltipShowTimestamp = GetTime()
local pathTooltip

-- helper function to format a label with a colon, respecting localization rules
local function FormatLabelWithColon(label)
    local locale = GetLocale()
    if locale == "frFR" then
        return label .. " :"
    else
        return label .. ":"
    end
end

local function GetSortedQuests(quests)
    local sortedQuests, ids, ranks = {}, {}, {}
    for _, quest in pairs(quests) do
        sortedQuests[#sortedQuests + 1] = quest
        ids[quest.questId] = true
    end
    for rank, id in ipairs(QuestieLib:SortQuestIDsByLevel(ids, true)) do ranks[id] = rank end
    table.sort(sortedQuests, function(left, right)
        if ranks[left.questId] ~= ranks[right.questId] then return ranks[left.questId] < ranks[right.questId] end
        return (left.title or "") < (right.title or "")
    end)
    return sortedQuests
end

---@param questId QuestId
---@param questLevel number
---@param indent string
---@return string, string
function _MapIconTooltip.GetNextQuestInChainLines(questId, questLevel, indent)
    local questTitle = QuestieLib:GetColoredQuestName(questId, Questie.db.profile.enableTooltipsQuestLevel, false)

    local xpRewardString = ""
    local xpReward = QuestXP:GetQuestLogRewardXP(questId, Questie.db.profile.showQuestXpAtMaxLevel)
    if xpReward > 0 then
        xpRewardString = QuestieLib:PrintDifficultyColor(questLevel, l10n("(") .. l10n("%s XP", FormatLargeNumber(xpReward)) .. l10n(")") .. " ", QuestieDB.IsRepeatable(questId), QuestieEvent:IsEventQuest(questId), QuestieDB.IsPvPQuest(questId))
    end

    local moneyRewardString = ""
    local moneyReward = QuestXP.GetQuestRewardMoney(questId)
    if moneyReward > 0 then
        moneyRewardString = Questie:Colorize(l10n("(") .. GetCoinTextureString(moneyReward) .. l10n(")") .. " ", "white")
    end

    return indent .. questTitle, xpRewardString .. moneyRewardString
end

function MapIconTooltip:Show()
    if QuestieWaypoints.EndHover then QuestieWaypoints.EndHover(self) end
    return MapIconTooltip.ShowOnTooltip(self)
end

function MapIconTooltip.ShowOnTooltip(self, targetTooltip, owner, icons)
    local _, _, _, alpha = self.texture:GetVertexColor();
    if alpha == 0 and not owner then
        Questie.Debug(Questie.DEBUG_DEVELOP, "[MapIconTooltip:Show] Alpha of texture is 0, nothing to show")
        return
    end
    if not owner and GetTime() - lastTooltipShowTimestamp < 0.05 and GameTooltip:IsShown() then
        Questie.Debug(Questie.DEBUG_DEVELOP, "[MapIconTooltip:Show] Call has been too fast, not showing again")
        return
    end
    lastTooltipShowTimestamp = GetTime()

    if not self.data then
        Questie.Debug(Questie.DEBUG_DEVELOP, "[MapIconTooltip:Show] Icon data is nil, nothing to show")
        return
    end

    local Tooltip = targetTooltip or QuestieCompat.SetupTooltip(self) or GameTooltip;
    Tooltip._owner = owner or self;
    Tooltip._showIcon, Tooltip._showData = self, self.data
    Tooltip._showOwner, Tooltip._showIcons = owner, icons
    Tooltip._showIconData = {}
    for _, listed in ipairs(icons or {}) do
        Tooltip._showIconData[listed] = listed.data
    end
    if owner then pathTooltip = Tooltip end
    Tooltip:SetOwner(owner or self, "ANCHOR_CURSOR"); --"ANCHOR_CURSOR" or (self, self)

    local maxDistCluster = 1
    local mapId = WorldMapFrame:GetMapID();

    if C_Map and C_Map.GetMapInfo then
        local mapInfo = C_Map.GetMapInfo(mapId)
        if mapInfo then
            if (mapInfo.mapType == 0 or mapInfo.mapType == 1) then -- Cosmic or World
                maxDistCluster = 6
            elseif mapInfo.mapType == 2 then                       -- Continent
                maxDistCluster = 4
            end
        end
    end

    if self.miniMapIcon then
        if _MapIconTooltip:IsMinimapInside() then
            maxDistCluster = 0.3 / (1 + Minimap:GetZoom())
        else
            maxDistCluster = 0.5 / (1 + Minimap:GetZoom())
        end
    end

    if QuestieWaypoints.SetHighlighted then QuestieWaypoints.SetHighlighted(self.data, true) end

    -- FIXME: `data` can be nil here which leads to an error, will have to debug:
    -- https://discordapp.com/channels/263036731165638656/263040777658171392/627808795715960842
    -- happens when a note doesn't get removed after a quest has been finished, see #1170
    -- TODO: change how the logic works, so this [ObjectiveIndex?] can be nil
    -- it is nil on some notes like starters/finishers, because its for objectives. However, it needs to be an number here for duplicate checks
    if not self.data.ObjectiveIndex then
        self.data.ObjectiveIndex = 0
    end

    --for k,v in pairs(self.data.tooltip) do
    --Tooltip:AddLine(v);
    --end

    local usedText = {}
    local npcAndObjectOrder = {};
    local giverRanks = {}
    local questOrder = {};
    local manualOrder = {}
    local manualOrderSeen = {}

    local tint = not self.data.touchedPins
    if tint then self.data.touchedPins = {} end
    local seenIcons = {}
    ---@param icon IconFrame
    local function handleMapIcon(icon, listed)
        if seenIcons[icon] then return end
        seenIcons[icon] = true
        local iconData = icon.data

        if not iconData then
            Questie.Error("[MapIconTooltip:Show] handleMapIcon - iconData is nil! self.data.Id =", self.data.Id, "- Aborting!")
            return
        end

        -- Skip icons that are hidden (FakeHide'd or faded out), unless it's the hovered icon itself
        if icon ~= self and not listed and (icon.hidden or icon.texture.a == 0) then
            return
        end

        -- Do not recolor MiniMap, Available and Completed Quest Icons.
        if tint and (not icon.miniMapIcon) and not (iconData.Type == "available" or iconData.Type == "complete") and self.data.Id == iconData.Id then -- Recolor hovered icons
            local entry = {}
            entry.color = { icon.texture.r, icon.texture.g, icon.texture.b, icon.texture.a };
            entry.icon = icon;
            entry.data = iconData;
            if Questie.db.profile.questObjectiveColors then
                icon.texture:SetVertexColor(1, 1, 1, 1);   -- If different colors are active simply change it to the regular icon color
            else
                icon.texture:SetVertexColor(0.6, 1, 1, 1); -- Without colors make it blueish
            end
            tinsert(self.data.touchedPins, entry);
        end
        if listed or (icon.x and icon.AreaID == self.AreaID) then
            local dist = listed and 0 or QuestieLib:Maxdist(icon.x, icon.y, self.x, self.y);
            if dist < maxDistCluster then
                if iconData.Type == "available" or iconData.Type == "complete" then
                    if not npcAndObjectOrder[iconData.Name] then
                        npcAndObjectOrder[iconData.Name] = {};
                    end

                    local tip = _MapIconTooltip:GetAvailableOrCompleteTooltip(icon)
                    npcAndObjectOrder[iconData.Name][tip.title] = tip
                    local rank = iconData.DropperRank
                    if rank and rank >= 1 and rank <= 4 then
                        giverRanks[iconData.Name] = giverRanks[iconData.Name] or rank
                    end
                elseif iconData.ObjectiveData and iconData.ObjectiveData.Description
                    and (iconData.ObjectiveData.IsPartyObjective
                        or (QuestiePlayer.currentQuestlog[iconData.Id] and QuestLogCache.TryGetQuest(iconData.Id))) then
                    local key = iconData.Id
                    if not questOrder[key] then
                        questOrder[key] = {};
                    end

                    local orderedTooltips = {}
                    iconData.ObjectiveData.isUpdated = false
                    iconData.ObjectiveData:Update()
                    local tooltips = _MapIconTooltip:GetObjectiveTooltip(icon)
                    for _, tip in ipairs(tooltips) do
                        tinsert(orderedTooltips, 1, tip);
                    end
                    for _, tip in ipairs(orderedTooltips) do
                        local quest = questOrder[key]
                        _MapIconTooltip:AddTooltipsForQuest(icon, tip, quest, usedText)
                    end
                elseif icon.ManualTooltipData or iconData.ManualTooltipData then
                    local manualTooltipData = icon.ManualTooltipData or iconData.ManualTooltipData
                    local source = iconData.ManualTooltipData or manualTooltipData
                    local seenLocations = manualOrderSeen[source]
                    if not seenLocations then
                        seenLocations = {}
                        manualOrderSeen[source] = seenLocations
                    end
                    local location = false
                    if Questie.db.profile.showManualTooltipCoordinates then
                        for _, line in ipairs(manualTooltipData.Body or {}) do
                            if type(line) == "table" and line[1] == "Coordinates:" then
                                location = line[2] or false
                                break
                            end
                        end
                    end
                    if not seenLocations[location] then
                        seenLocations[location] = true
                        tinsert(manualOrder, manualTooltipData)
                    end
                end
            end
        end
    end

    -- Explicit route owners must be accepted before ordinary icon visibility and
    -- cluster checks can reject their hidden or distant copies.
    for _, icon in ipairs(icons or {}) do handleMapIcon(icon, true) end

    if self.miniMapIcon then
        for icon, _ in pairs(HBDPins.activeMinimapPins) do
            handleMapIcon(icon)
        end
    else
        for pin in HBDPins.worldmapProvider:GetMap():EnumeratePinsByTemplate("HereBeDragonsPinsTemplateQuestie") do
            handleMapIcon(pin.icon)
        end
    end

    Tooltip.npcAndObjectOrder = npcAndObjectOrder
    Tooltip.questOrder = questOrder
    Tooltip.manualOrder = manualOrder
    Tooltip.miniMapIcon = self.miniMapIcon

    -- 3.3.5 renders the modern transparent texture spacer visibly, so use a shared text indent
    -- for nested quest rows instead of TooltipLayout.CreateIndentUI().
    local nestedQuestTitleIndent = "        "
    local nextQuestLabelPrefix = "  " .. NEXT_QUEST_ICON_TEXTURE .. " "
    local breadcrumbLabelPrefix = "  " .. BREADCRUMB_TOOLTIP_ICON_TEXTURE .. " "
    local breadcrumbTitleIndent = nestedQuestTitleIndent

    local function _AddNextInChainRows(tooltipRows, questId)
        local DoableStates = QuestieDB.DoableStates
        local nextQuestId = QuestieDB.GetQuestChainSuccessor(questId)
        if nextQuestId == 0 then nextQuestId = QuestieDB.QueryQuestSingle(questId, "breadcrumbForQuestId") or 0 end

        local firstInChain = true
        local visitedQuestIds = {[questId] = true}
        while nextQuestId > 0 and not visitedQuestIds[nextQuestId] and not QuestieCorrections.hiddenQuests[nextQuestId] do
            local _, _, returnReason = QuestieDB.IsDoableVerbose(nextQuestId, false, true, true)
            if returnReason == DoableStates.WRONG_RACE or returnReason == DoableStates.WRONG_CLASS or
                returnReason == DoableStates.PROFESSION_MISSING or returnReason == DoableStates.PROFESSION_SPECIALIZATION then
                break
            end

            visitedQuestIds[nextQuestId] = true
            if firstInChain then
                tooltipRows:AddLine(nextQuestLabelPrefix .. l10n("Next in chain:"), 0.86, 0.86, 0.86)
                firstInChain = false
            end

            local nextQuestLevel = QuestieLib.GetEffectiveQuestLevel(nextQuestId)
            local nextQuestTitle, nextQuestReward = _MapIconTooltip.GetNextQuestInChainLines(
                nextQuestId, nextQuestLevel, nestedQuestTitleIndent)
            tooltipRows:AddDoubleLine(nextQuestTitle, nextQuestReward, 1, 1, 1)

            local nextNextQuestId = QuestieDB.GetQuestChainSuccessor(nextQuestId)
            if nextNextQuestId == 0 then nextNextQuestId = QuestieDB.QueryQuestSingle(nextQuestId, "breadcrumbForQuestId") or 0 end
            nextQuestId = nextNextQuestId
        end
    end

    Tooltip._Rebuild = function(self)
        -- generate the tooltips
        local shift = IsShiftKeyDown()
        local haveGiver = false -- hack
        local firstLine = true;
        local tooltipRows = TooltipLayout:CreateRows()

        -- tooltips for quest icons on the map
        local giverNames = {}
        for name in pairs(self.npcAndObjectOrder) do giverNames[#giverNames + 1] = name end
        table.sort(giverNames)
        for _, npcOrObjectName in ipairs(giverNames) do
            local quests = self.npcAndObjectOrder[npcOrObjectName]
            local rank = giverRanks[npcOrObjectName]
            local rankLabel = rank and ((rank == 2 or rank == 4) and (ITEM_QUALITY3_DESC or "Rare") or l10n("Elite"))
            local giverLabel = rankLabel and (npcOrObjectName .. " (" .. rankLabel .. ")") or npcOrObjectName
            haveGiver = true
            if shift and (not firstLine) then
                -- Spacer between NPCs
                tooltipRows:AddLine("             ")
            end
            if (firstLine and not shift) then
                tooltipRows:AddDoubleLine(giverLabel, "(" .. l10n('Hold Shift') .. ")", 0.2, 1, 0.2, 0.43, 0.43, 0.43);
                firstLine = false;
            elseif (firstLine and shift) then
                tooltipRows:AddLine(giverLabel, 0.2, 1, 0.2);
                firstLine = false;
            else
                tooltipRows:AddLine(giverLabel, 0.2, 1, 0.2);
            end

            for _, questData in ipairs(GetSortedQuests(quests)) do
                local reputationReward = QuestieReputation.GetReputationReward(questData.questId)

                if questData.title ~= nil then
                    local quest = QuestieDB.GetQuest(questData.questId)
                    local rewardString = ""
                    if (quest and shift) then
                        local xpReward = QuestXP:GetQuestLogRewardXP(questData.questId, Questie.db.profile.showQuestXpAtMaxLevel)
                        if xpReward > 0 then
                            rewardString = QuestieLib:PrintDifficultyColor(quest.level, "(" .. l10n("%s XP", FormatLargeNumber(xpReward)) .. ") ", QuestieDB.IsRepeatable(questData.questId), QuestieDB.IsActiveEventQuest(questData.questId), QuestieDB.IsPvPQuest(questData.questId))
                        end

                        local moneyReward = QuestXP.GetQuestRewardMoney(questData.questId)
                        if moneyReward > 0 then
                            rewardString = rewardString .. Questie:Colorize("(" .. GetCoinTextureString(moneyReward) .. ") ", "white")
                        end
                    end
                    rewardString = rewardString .. questData.type

                    if (not shift) and reputationReward and next(reputationReward) then
                        tooltipRows:AddDoubleLine(REPUTATION_ICON_TEXTURE .. " " .. questData.title, rewardString, 1, 1, 1, 1, 1, 0);
                    else
                        if shift then
                            tooltipRows:AddDoubleLine(questData.title, rewardString, 1, 1, 1, 1, 1, 0);
                        else
                            -- We use a transparent icon because this eases setting the correct margin
                            tooltipRows:AddDoubleLine(TRANSPARENT_ICON_TEXTURE .. " " .. questData.title, rewardString, 1, 1, 1, 1, 1, 0);
                        end
                    end
                    -- Add dungeon information if this is a dungeon quest
                    if shift and quest then
                        local zoneOrSort = quest.zoneOrSort
                        if zoneOrSort and zoneOrSort > 0 then
                            local localizedDungeonName = ZoneDB:GetLocalizedDungeonName(zoneOrSort)
                            if localizedDungeonName then
                                tooltipRows:AddLine("  " .. FormatLabelWithColon(l10n("Instance")) .. " " .. localizedDungeonName, 0.7, 0.7, 0.7)
                            end
                        end
                    end
                end
                if questData.subData and shift then
                    local dataType = type(questData.subData)
                    if dataType == "table" then
                        for _, rawLine in pairs(questData.subData) do
                            tooltipRows:AddDescription(QuestieLib:FormatQuestText(rawLine), "  ", 0.86, 0.86, 0.86);
                        end
                    elseif dataType == "string" then
                        tooltipRows:AddDescription(QuestieLib:FormatQuestText(questData.subData), "  ", 0.86, 0.86, 0.86);
                    end
                end

                local questTooltipHint = QuestieCorrections.questTooltipHints[questData.questId]
                if questTooltipHint then
                    tooltipRows:AddLine("  " .. l10n(questTooltipHint), 0.60, 0.78, 1.00)
                end

                if shift and reputationReward and next(reputationReward) then
                    local rewardString = QuestieReputation.GetReputationRewardString(reputationReward)
                    if rewardString and rewardString ~= "" then
                        tooltipRows:AddDescription(REPUTATION_ICON_TEXTURE .. " " .. rewardString, "  ", Questie:ColorizeRGB("reputationBlue"))
                    end
                end

                if shift and Questie.db.profile.enableTooltipsBreadcrumbQuests then
                    local breadcrumbs = QuestieDB.QueryQuestSingle(questData.questId, "breadcrumbs")
                    if breadcrumbs then
                        local exclusiveQuestCompleted = false
                        for _, breadcrumbId in ipairs(breadcrumbs) do
                            local exclusiveQuests = QuestieDB.QueryQuestSingle(breadcrumbId, "exclusiveTo")
                            if QuestieDB:IsExclusiveQuestInQuestLogOrComplete(exclusiveQuests) then
                                exclusiveQuestCompleted = true
                                break
                            end
                        end

                        local firstBreadcrumb = true
                        for _, breadcrumbId in ipairs(breadcrumbs) do
                            local requiredRaces = QuestieDB.QueryQuestSingle(breadcrumbId, "requiredRaces")
                            local requiredClasses = QuestieDB.QueryQuestSingle(breadcrumbId, "requiredClasses")
                            local availableUntilCompleted = QuestieDB.QueryQuestSingle(breadcrumbId, "availableUntilCompleted")
                            local unavailableBecauseCompleted = availableUntilCompleted and availableUntilCompleted ~= 0
                                and Questie.db.char.complete[availableUntilCompleted]

                            if (not QuestieCorrections.hiddenQuests[breadcrumbId])
                                and (not Questie.db.char.complete[breadcrumbId])
                                and (not QuestiePlayer.currentQuestlog[breadcrumbId])
                                and QuestiePlayer.HasRequiredRace(requiredRaces)
                                and QuestiePlayer.HasRequiredClass(requiredClasses)
                                and (not exclusiveQuestCompleted)
                                and (not unavailableBecauseCompleted) then
                                if firstBreadcrumb then
                                    tooltipRows:AddLine(breadcrumbLabelPrefix .. FormatLabelWithColon(l10n("Breadcrumb Quests")) .. " ", 0.86, 0.86, 0.86)
                                    firstBreadcrumb = false
                                end

                                local breadcrumbLevel = QuestieLib.GetEffectiveQuestLevel(breadcrumbId)
                                local breadcrumbTitle, breadcrumbReward = _MapIconTooltip.GetNextQuestInChainLines(breadcrumbId, breadcrumbLevel, breadcrumbTitleIndent)
                                tooltipRows:AddDoubleLine(breadcrumbTitle, breadcrumbReward, 1, 1, 1)
                            end
                        end
                    end
                end

                if shift and Questie.db.profile.enableTooltipsNextInChain then
                    _AddNextInChainRows(tooltipRows, questData.questId)
                end

            end
        end

        -- tooltips for objectives of active quests
        local sortedQuestIds = QuestieLib:SortQuestIDsByLevel(self.questOrder, true)
        ---@param questId number
        for _, questId in ipairs(sortedQuestIds) do
            local textList = self.questOrder[questId]
            ---@type Quest
            local quest = QuestieDB.GetQuest(questId);
            local questTitle = QuestieLib:GetColoredQuestName(questId, Questie.db.profile.enableTooltipsQuestLevel, true, true);
            local xpReward = QuestXP:GetQuestLogRewardXP(questId, Questie.db.profile.showQuestXpAtMaxLevel);
            r, g, b = QuestieLib:GetDifficultyColorPercent(quest.level);
            if haveGiver then
                if shift and xpReward > 0 then
                    local rewardString = QuestieLib:PrintDifficultyColor(quest.level, "(" .. l10n("%s XP", FormatLargeNumber(xpReward)) .. ") ", QuestieDB.IsRepeatable(questId), QuestieEvent:IsEventQuest(questId), QuestieDB.IsPvPQuest(questId))
                    tooltipRows:AddLine(" ");
                    tooltipRows:AddDoubleLine(questTitle, rewardString .. "(" .. l10n("Active") .. ")", 0.2, 1, 0.2, 1, 1, 0);
                    haveGiver = false -- looks better when only the first one shows (active)
                else
                    tooltipRows:AddLine(" ");
                    tooltipRows:AddDoubleLine(questTitle, "(" .. l10n("Active") .. ")", 1, 1, 1, 1, 1, 0);
                    haveGiver = false -- looks better when only the first one shows (active)
                end
            else
                if (quest and shift and xpReward > 0) then
                    tooltipRows:AddDoubleLine(questTitle, "(" .. l10n("%s XP", FormatLargeNumber(xpReward)) .. ")", 0.2, 1, 0.2, r, g, b);
                    firstLine = false;
                elseif (firstLine and not shift) then
                    tooltipRows:AddDoubleLine(questTitle, "(" .. l10n('Hold Shift') .. ")", 0.2, 1, 0.2, 0.43, 0.43, 0.43); --"(Shift+click)"
                    firstLine = false;
                else
                    tooltipRows:AddLine(questTitle);
                end
            end

            local function _GetLevelString(creatureLevels, name)
                local levelString = name
                if creatureLevels[name] then
                    local minLevel = creatureLevels[name][1]
                    local maxLevel = creatureLevels[name][2]
                    local rank = creatureLevels[name][3]
                    if minLevel == maxLevel then
                        levelString = name .. " (" .. minLevel
                    else
                        levelString = name .. " (" .. minLevel .. "-" .. maxLevel
                    end

                    if rank and rank == 1 then
                        levelString = levelString .. "+"
                    end

                    levelString = levelString .. ")"
                end
                return levelString
            end

            -- Used to get the white color for the quests which don't have anything to collect
            local defaultQuestColor = QuestieLib:GetRGBForObjective({})

            -- Add what dungeon this is in if this is a dungeon quest
            if shift and quest then
                local zoneOrSort = quest.zoneOrSort
                if zoneOrSort and zoneOrSort > 0 then
                    local localizedDungeonName = ZoneDB:GetLocalizedDungeonName(zoneOrSort)
                    if localizedDungeonName then
                        tooltipRows:AddLine("  " .. FormatLabelWithColon(l10n("Instance")) .. " " .. localizedDungeonName, 0.7, 0.7, 0.7)
                    end
                end
            end

            if shift then
                local creatureLevels = QuestieDB:GetCreatureLevels(quest) -- Data for min and max level
                local addedCreatureNames = {}
                for _, textData in ipairs(textList) do
                    for textLine, nameData in pairs(textData) do
                        local dataType = type(nameData)
                        if dataType == "table" then
                            for name in pairs(nameData) do
                                if (not addedCreatureNames[name]) then
                                    addedCreatureNames[name] = true
                                    name = _GetLevelString(creatureLevels, name)
                                    tooltipRows:AddLine("   |cFFDDDDDD" .. name);
                                end
                            end
                        elseif dataType == "string" and (not addedCreatureNames[nameData]) then
                            addedCreatureNames[nameData] = true
                            nameData = _GetLevelString(creatureLevels, nameData)
                            tooltipRows:AddLine("   |cFFDDDDDD" .. nameData);
                        end
                        tooltipRows:AddLine("      " .. defaultQuestColor .. textLine);
                    end
                end
            else
                for _, textData in ipairs(textList) do
                    for textLine, _ in pairs(textData) do
                        tooltipRows:AddLine("   " .. defaultQuestColor .. textLine);
                    end
                end
            end

            if shift and Questie.db.profile.enableTooltipsNextInChain and Questie.db.profile.enableTooltipsNextInChainOnActiveQuests then
                _AddNextInChainRows(tooltipRows, questId)
            end
        end

        if next(self.npcAndObjectOrder) and next(self.manualOrder) then
            -- Spacer before townsfolk
            tooltipRows:AddLine("             ")
        end

        table.sort(self.manualOrder, function(left, right)
            local leftOrder = left.SortOrder or 99
            local rightOrder = right.SortOrder or 99
            if leftOrder ~= rightOrder then
                return leftOrder < rightOrder
            end

            local leftName = left.SortName or left.Title or ""
            local rightName = right.SortName or right.Title or ""
            return leftName < rightName
        end)

        local isFirstManualEntry = true
        local hasShownManualShiftHint = false
        for _, data in ipairs(self.manualOrder) do
            local title = data.Title
            local showBodyOnShift = data.showBodyOnShift

            if shift and not isFirstManualEntry then
                tooltipRows:AddLine(" ")
            end
            isFirstManualEntry = false

            local body = data.Body
            if showBodyOnShift and (not shift) then
                if not hasShownManualShiftHint then
                    tooltipRows:AddDoubleLine(title, "(" .. l10n('Hold Shift') .. ")", 1, 1, 1, 0.43, 0.43, 0.43)
                    hasShownManualShiftHint = true
                else
                    tooltipRows:AddLine(title)
                end
            else
                tooltipRows:AddLine(title)
                for _, stringOrTable in ipairs(body) do
                    local dataType = type(stringOrTable)
                    if dataType == "string" then
                        tooltipRows:AddLine(stringOrTable)
                    elseif dataType == "table" and (not stringOrTable.option or Questie.db.profile[stringOrTable.option]) then
                        if stringOrTable[1] == "Coordinates:" and not Questie.db.profile.showManualTooltipCoordinates then
                            -- skip coordinates when disabled
                        else
                            tooltipRows:AddDoubleLine(stringOrTable[1], '|cFFffffff' .. stringOrTable[2] .. '|r') --normal, white
                        end
                    end
                end
            end
            if self.miniMapIcon == false and not data.disableShiftToRemove then
                tooltipRows:AddLine(Questie:Colorize(l10n("Shift-click to hide"), "gray")) -- grey
            end
        end

        TooltipLayout:Render(self, tooltipRows)
    end
    Tooltip:_Rebuild() -- we separate this so things like MODIFIER_STATE_CHANGED can redraw the tooltip
    Tooltip:SetFrameStrata("TOOLTIP");
    Tooltip.ShownAsMapIcon = true
    Tooltip:Show();
end

local function _RefreshTooltip(tooltip, questId)
    if not tooltip then return end
    local icon, owner = tooltip._showIcon, tooltip._showOwner
    if not tooltip.ShownAsMapIcon or not tooltip:IsShown() or not icon or not icon.data
        or icon.data ~= tooltip._showData or tooltip:GetOwner() ~= (owner or icon)
        or not (tooltip.questOrder and tooltip.questOrder[questId]) then
        return
    end
    -- Patrol paths can show faded or hidden icon copies, but their root must remain visible.
    if (owner and owner.IsVisible and not owner:IsVisible())
        or (not owner and (icon.hidden or (icon.IsVisible and not icon:IsVisible()))) then
        return
    end
    local _, _, _, alpha = icon.texture:GetVertexColor()
    if alpha == 0 and not owner then return end

    local icons
    if tooltip._showIcons then
        icons = {}
        for _, listed in ipairs(tooltip._showIcons) do
            if listed.data and listed.data == tooltip._showIconData[listed] then
                icons[#icons + 1] = listed
            end
        end
    end

    QuestieFrame.ResetHoverHighlights(icon)
    lastTooltipShowTimestamp = 0
    MapIconTooltip.ShowOnTooltip(icon, tooltip, owner, icons)
end

-- Recollect progress for open tooltips without replacing their owner or reviving recycled pins.
function MapIconTooltip.RefreshQuest(questId)
    _RefreshTooltip(GameTooltip, questId)
    if WorldMapTooltip ~= GameTooltip then _RefreshTooltip(WorldMapTooltip, questId) end
    if pathTooltip ~= GameTooltip and pathTooltip ~= WorldMapTooltip then
        _RefreshTooltip(pathTooltip, questId)
    end
end

local isLastMinimapInside, lastMinimapInsideCheckTimestamp

function _MapIconTooltip:IsMinimapInside()
    if lastMinimapInsideCheckTimestamp and GetTime() - lastMinimapInsideCheckTimestamp < 1 then
        return isLastMinimapInside
    end

    local tempzoom = 0;
    if (GetCVar("minimapZoom") == GetCVar("minimapInsideZoom")) then
        if (GetCVar("minimapInsideZoom") + 0 >= 3) then
            Minimap:SetZoom(Minimap:GetZoom() - 1);
            tempzoom = 1;
        else
            Minimap:SetZoom(Minimap:GetZoom() + 1);
            tempzoom = -1;
        end
    end
    if (GetCVar("minimapInsideZoom") + 0 == Minimap:GetZoom()) then
        Minimap:SetZoom(Minimap:GetZoom() + tempzoom);
        isLastMinimapInside = true
        lastMinimapInsideCheckTimestamp = GetTime()
        return true
    else
        isLastMinimapInside = false
        lastMinimapInsideCheckTimestamp = GetTime()
        Minimap:SetZoom(Minimap:GetZoom() + tempzoom);
        return false
    end
end

--- Get the quest tag to display in the tooltip
---@param quest Quest
---@return string tag
local function _GetQuestTag(quest)
    if quest.Type == "complete" then
        return "(" .. l10n("Complete") .. ")";
    else
        local questTagId, questTag = QuestieDB.GetQuestTagInfo(quest.Id)
        local questTagIds = QuestieDB.questTagIds
        local isRaidQuest = questTagId == questTagIds.RAID or questTagId == questTagIds.RAID_10 or questTagId == questTagIds.RAID_25
        local requiredClasses = QuestieDB.QueryQuestSingle(quest.Id, "requiredClasses")
        local isClassRestrictedQuest = requiredClasses and requiredClasses ~= QuestieDB.classKeys.NONE and requiredClasses ~= QuestieDB.classKeys.ALL_CLASSES

        if (QuestieEvent and QuestieEvent.activeQuests[quest.Id]) then
            return "(" .. l10n("Event") .. ")";
        elseif (questTagId == questTagIds.PVP) then
            if QuestieDB.IsDailyQuest(quest.Id) then
                return "(" .. l10n("Daily PvP") .. ")";
            end
            return "(" .. l10n("PvP") .. ")";
        elseif (QuestieDB.IsMonthlyQuest(quest.Id)) then
            return "(" .. l10n("Monthly") .. ")";
        elseif (QuestieDB.IsWeeklyQuest(quest.Id)) then
            -- Weekly raids still show as "Raid"
            if isRaidQuest then
                return "(" .. questTag .. ")";
            end
            return "(" .. (WEEKLY or l10n("Weekly")) .. ")";
        elseif (QuestieDB.IsDailyQuest(quest.Id)) then
            if questTagId == questTagIds.DUNGEON then
                return "(" .. l10n("Daily Dungeon") .. ")";
            elseif questTagId == questTagIds.HEROIC then
                return "(" .. l10n("Daily Heroic") .. ")";
            end
            return "(" .. (DAILY or l10n("Daily")) .. ")";
        elseif (QuestieDB.IsRepeatable(quest.Id)) then
            return "(" .. l10n("Repeatable") .. ")";
        elseif (questTagId == questTagIds.ELITE or questTagId == questTagIds.CLASS or isRaidQuest or questTagId == questTagIds.DUNGEON or questTagId == questTagIds.WORLD_EVENT or questTagId == questTagIds.LEGENDARY or questTagId == questTagIds.ESCORT or questTagId == questTagIds.HEROIC) then
            -- Group(Elite), Class, Raid, Dungeon, World Event, Legendary, Escort, or Heroic
            return "(" .. questTag .. ")";
        elseif isClassRestrictedQuest then
            return "(" .. l10n("Class") .. ")";
        else
            return "(" .. l10n("Available") .. ")";
        end
    end
end

function _MapIconTooltip:GetAvailableOrCompleteTooltip(icon)
    local tip = {};
    local iconData = icon.data or {}
    if iconData.Id then
        tip.type = _GetQuestTag(iconData)
        tip.title = QuestieLib:GetColoredQuestName(iconData.Id, Questie.db.profile.enableTooltipsQuestLevel, false, true)
    else
        tip.type = iconData.Type == "complete" and "(" .. l10n("Complete") .. ")" or "(" .. l10n("Available") .. ")"
        tip.title = iconData.Name or l10n("Unknown")
    end
    tip.subData = iconData.QuestData and iconData.QuestData.Description
    tip.questId = iconData.Id;

    return tip
end

function _MapIconTooltip:GetObjectiveTooltip(icon)
    local tooltips = {}
    local iconData = icon.data
    local objective = iconData.ObjectiveData
    local description = QuestieLib:GetObjectiveDescription(objective)
    local text = description
    local color = QuestieLib:GetRGBForObjective(objective)
    -- A local pin carries the live objective type, which can differ from the quest database.
    local objectiveData = iconData.QuestData and iconData.QuestData.ObjectiveData
    local canonicalObjective = objectiveData and objectiveData[iconData.ObjectiveIndex]
    local isEvent = objective.Type == "event" or (canonicalObjective and canonicalObjective.Type == "event")
    if objective.Needed then
        if objective.Type == "spell" and objective.spawnList[iconData.ObjectiveTargetId].ItemId then
            text = color .. tostring(QuestieDB.QueryItemSingle(objective.spawnList[iconData.ObjectiveTargetId].ItemId, "name"))
        elseif not isEvent and objective.HasCounter ~= false then
            text = color .. tostring(objective.Collected) .. "/" .. tostring(objective.Needed) .. " " .. text
        else
            text = color .. text
        end
    end
    if QuestieComms then
        local anotherPlayer = false;
        local quest = QuestieComms:GetQuest(iconData.Id)
        if quest then
            for playerName, objectiveData in pairs(quest) do
                local playerInfo = QuestiePlayer:GetPartyMemberByName(playerName)
                local playerColor = playerInfo and ("|c" .. playerInfo.colorHex) or "|cFFCCCCCC"
                if playerColor then
                    local objectiveEntry = objectiveData[iconData.ObjectiveIndex]
                    if not objectiveEntry then
                        Questie.Debug(Questie.DEBUG_DEVELOP, "[_MapIconTooltip:GetObjectiveTooltip] No objective data for quest", quest.Id)
                        objectiveEntry = {} -- This will make "GetRGBForObjective" return default color
                    end
                    local remoteText = description
                    local remoteColor
                    local fulfilled, required = objectiveEntry.fulfilled, objectiveEntry.required
                    if isEvent then
                        local finished = objectiveEntry.finished
                        -- Some older senders only provide counters. A zero target cannot prove completion.
                        if finished == nil and fulfilled and required and required > 0 then
                            finished = fulfilled >= required
                        end
                        if objectiveEntry.status == "F" then finished = false end
                        local progress = finished == nil and {} or {Collected = finished and 1 or 0, Needed = 1}
                        remoteColor = QuestieLib:GetRGBForObjective(progress)
                        if finished then
                            remoteText = remoteText .. " " .. l10n("(") .. l10n("Complete") .. l10n(")")
                        end
                    else
                        remoteColor = QuestieLib:GetRGBForObjective(objectiveEntry)
                        if objective.HasCounter ~= false and fulfilled and required then
                            remoteText = tostring(fulfilled) .. "/" .. tostring(required) .. " " .. remoteText
                        end
                    end
                    local colorizedPlayerName = " (" .. playerColor .. playerName .. "|r" .. remoteColor .. ")|r"

                    if objectiveEntry.status == "F" then
                        colorizedPlayerName = colorizedPlayerName .. " |cFFFF4444[" .. l10n("Failed") .. "]|r"
                    end

                    remoteText = remoteColor .. remoteText .. colorizedPlayerName
                    local partyMemberTip = {
                        [remoteText] = {},
                    }
                    if iconData.Name then
                        partyMemberTip[remoteText][iconData.Name] = true;
                    end
                    tinsert(tooltips, partyMemberTip);
                    anotherPlayer = true;
                end
            end
            -- Don't label the objective with the local player's name when it belongs to a
            -- party member and the local player doesn't have the quest themselves.
            if anotherPlayer and not objective.IsPartyObjective then
                local name = UnitName("player");
                local _, playerClass = UnitClass("player")
                local _, _, _, argbHex = GetClassColor(playerClass)
                name = " (|c" .. argbHex .. name .. "|r" .. color .. ")|r";
                text = text .. name;
            end
        end
    end

    -- For a party member's objective the local player doesn't have, skip the unattributed
    -- objective line; the per-player lines above already cover it. Keep it as a fallback if
    -- no party lines were added, so the tooltip is never empty.
    if not objective.IsPartyObjective or #tooltips == 0 then
        local t = {
            [text] = {},
        }
        if iconData.Name then
            t[text][iconData.Name] = true;
        end
        tinsert(tooltips, 1, t);
    end

    if canonicalObjective and iconData.QuestData.SpecialObjectives then
        for _, guide in pairs(iconData.QuestData.SpecialObjectives) do
            if guide.SharedObjectiveIndex and guide.SharedObjectiveIndex == iconData.ObjectiveIndex
                and guide.Id == iconData.ObjectiveTargetId then
                local hint = QuestieLib:GetObjectiveDescription(guide)
                if hint ~= "" and hint ~= description then
                    tinsert(tooltips, 1, {["|cff99c7ff" .. hint .. "|r"] = {}})
                end
            end
        end
    end

    local objectiveTooltipHintData = QuestieCorrections.objectiveTooltipHints[iconData.Id]
    local objectiveTooltipHint
    if type(objectiveTooltipHintData) == "table" then
        objectiveTooltipHint = objectiveTooltipHintData[iconData.ObjectiveTargetId] or objectiveTooltipHintData[iconData.ObjectiveIndex]
    elseif type(objectiveTooltipHintData) == "string" then
        objectiveTooltipHint = objectiveTooltipHintData
    end

    if objectiveTooltipHint then
        tinsert(tooltips, 1, {["|cff99c7ff" .. l10n(objectiveTooltipHint) .. "|r"] = {},})
    end

    return tooltips
end

function _MapIconTooltip:AddTooltipsForQuest(icon, tip, quest, usedText)
    for text, nameTable in pairs(tip) do
        local data = {}
        data[text] = nameTable
        -- Add the data for the first time
        if not usedText[icon.data.Id] then
            usedText[icon.data.Id] = {
                [text] = true
            }
            tinsert(quest, data)
            -- add another line to an existing entry
        elseif not usedText[icon.data.Id][text] then
            tinsert(quest, data)
            usedText[icon.data.Id][text] = true
        else
            --We want to add more NPCs as possible candidates when shift is pressed.
            if icon.data.Name then
                for dataIndex, _ in pairs(quest) do
                    if quest[dataIndex][text] then
                        quest[dataIndex][text][icon.data.Name] = true;
                    end
                end
            end
        end
    end
end
