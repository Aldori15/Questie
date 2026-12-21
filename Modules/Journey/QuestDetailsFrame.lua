---@class QuestDetailsFrame
local QuestDetailsFrame = QuestieLoader:CreateModule("QuestDetailsFrame")
---@type QuestieJourney
local QuestieJourney = QuestieLoader:ImportModule("QuestieJourney")
local _QuestieJourney = QuestieJourney.private
-------------------------
--Import modules.
-------------------------
---@type QuestieJourneyUtils
local QuestieJourneyUtils = QuestieLoader:ImportModule("QuestieJourneyUtils")
---@type QuestieDB
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
local QuestiePlayer = QuestieLoader:ImportModule("QuestiePlayer")
---@type QuestieReputation
local QuestieReputation = QuestieLoader:ImportModule("QuestieReputation")
---@type QuestieCorrections
local QuestieCorrections = QuestieLoader:ImportModule("QuestieCorrections")
---@type TrackerUtils
local TrackerUtils = QuestieLoader:ImportModule("TrackerUtils")
---@type QuestieLib
local QuestieLib = QuestieLoader:ImportModule("QuestieLib")
---@type QuestieQuest
local QuestieQuest = QuestieLoader:ImportModule("QuestieQuest")
---@type QuestieProfessions
local QuestieProfessions = QuestieLoader:ImportModule("QuestieProfessions")
---@type l10n
local l10n = QuestieLoader:ImportModule("l10n")
local ServerProgress = QuestieLoader:ImportModule("QuestieServerProgress")
local QuestXP = QuestieLoader:ImportModule("QuestXP")
local OptionsEngine = QuestieLoader:ImportModule("QuestieOptionsEngine")
local EntityData = QuestieLoader:ImportModule("JourneyEntityData")
local JourneyMap = QuestieLoader:ImportModule("JourneyMap")

local AceGUI = LibStub("AceGUI-3.0")
local stringrep = string.rep

local function _SerializeTable(theTable, ret, indent)
    ret = ret .. stringrep("    ", indent) .. "{\n"
    indent = indent + 1
    for k, v in pairs(theTable) do
        local valueType = type(v)
        if valueType == "nil" then
            ret = ret .. stringrep("    ", indent) .. "[" .. k .. "]=nil"
        elseif valueType == "table" then
            ret = _SerializeTable(v, ret .. stringrep("    ", indent) .. "[" .. k .. "]=\n", indent)
        else
            ret = ret .. stringrep("    ", indent) .. "[" .. k .. "]=" .. v
        end
        ret = ret .. "\n"
    end
    return ret .. stringrep("    ", indent - 1) .. "},"
end

local function _SerializeRawQuestData(theTable, theKeys)
    local ret = Questie:Colorize("Raw data (shown because debug is enabled):\n\n", "red")
    for key, _ in pairs(theKeys) do
        ret = ret .. Questie:Colorize(key, "yellow") .. ": "
        local valueType = type(theTable[key])
        if valueType == "nil" then
            ret = ret .. "nil"
        elseif valueType == "table" then
            ret = _SerializeTable(theTable[key], ret, 0)
        else
            ret = ret .. theTable[key]
        end
        ret = ret .. "\n"
    end
    return ret
end

---@param text string
---@param fullWidth boolean
---@return AceHeader
local function _CreateHeading(text, fullWidth)
    ---@type AceHeader
    local header = AceGUI:Create("Heading")
    header:SetFullWidth(fullWidth)
    header:SetText(text)

    return header
end

---@param text string
---@param fullWidth boolean
---@return AceLabel
local function _CreateLabel(text, fullWidth)
    ---@type AceLabel
    local label = AceGUI:Create("Label")
    label:SetFullWidth(fullWidth)
    label:SetText(text)

    return label
end

local function _RequirementIcon(isMet)
    return "|TInterface\\RaidFrame\\ReadyCheck-" .. (isMet and "Ready" or "NotReady") .. ":14:14:0:0|t "
end

local function _AddLinkedQuestParagraph(frame, lookup, header, isMet, note)
    local group, unmet
    for _, questId in pairs(lookup or {}) do
        local linkedQuest = QuestieDB.GetQuest(math.abs(questId))
        if linkedQuest then
            if not group then
                group = AceGUI:Create("InlineGroup")
                group:SetFullWidth(true)
                group:SetLayout("List")
                group:SetTitle(header)
                frame:AddChild(group)
            end
            local icon
            if isMet then
                local met = isMet(questId)
                icon = _RequirementIcon(met)
                unmet = unmet or not met
            end
            local label = _QuestieJourney:GetInteractiveQuestLabel(linkedQuest, icon, note)
            label:SetFullWidth(true)
            label:SetCallback("OnClick", function()
                _QuestieJourney:HideJourneyTooltip()
                QuestieJourney:OpenEntity("quest", linkedQuest.Id)
            end)
            group:AddChild(label)
        end
    end
    return group ~= nil, unmet
end

local function _GetRequiredFaction(races)
    if not races or races == 0 then return end

    local alliance = bit.band(races, QuestieDB.raceKeys.ALL_ALLIANCE) ~= 0
    local horde = bit.band(races, QuestieDB.raceKeys.ALL_HORDE) ~= 0
    if alliance ~= horde then
        return alliance and "Alliance" or "Horde"
    end
end

local function _AddAlternativePrerequisites(container, quest, alternatives)
    local faction = _GetRequiredFaction(quest.requiredRaces) or QuestiePlayer.faction
    local shown = {}
    for _, id in pairs(alternatives) do
        local requiredFaction = _GetRequiredFaction(QuestieDB.QueryQuestSingle(math.abs(id), "requiredRaces"))
        if not faction or not requiredFaction or faction == requiredFaction then
            shown[#shown + 1] = id
        end
    end

    shown = #shown > 0 and shown or alternatives
    local visible = _AddLinkedQuestParagraph(container, shown, l10n("Requires one of these quests to be finished"),
        function(id) return QuestieDB:IsPreQuestSingleFulfilled({id}) end)
    return visible and not QuestieDB:IsPreQuestSingleFulfilled(shown)
end

local function _GetQuestDisplayName(quest)
    if quest.name and quest.name ~= "" then
        return quest.name
    end

    return l10n("Quest ID") .. " " .. quest.Id
end

local function _FormatProfession(requirement)
    local name = QuestieProfessions:GetProfessionName(requirement[1])
    local text = name and l10n(name) or tostring(requirement[1])
    if requirement[2] and requirement[2] > 1 then
        text = text .. " (" .. requirement[2] .. ")"
    end
    return text
end

local standingThresholds = {-42000, -6000, -3000, 0, 3000, 9000, 21000, 42000}

local function _FormatStanding(value)
    local standing = #standingThresholds
    while standing > 1 and value < standingThresholds[standing] do
        standing = standing - 1
    end
    local name = _G["FACTION_STANDING_LABEL" .. standing]
    if not name then return tostring(value) end
    local points = value - standingThresholds[standing]
    return points > 0 and (name .. " + " .. points) or name
end

local function _BuildRequirements(quest, requiredLevel)
    local id = quest.Id
    local states = QuestieDB.DoableStates
    local explained = {}
    local group = AceGUI:Create("SimpleGroup")
    group:SetFullWidth(true)
    group:SetLayout("List")

    if quest.preQuestSingle and next(quest.preQuestSingle) then
        explained[states.NO_PREQUESTSINGLE] = _AddAlternativePrerequisites(group, quest, quest.preQuestSingle)
    end
    if quest.preQuestGroup and next(quest.preQuestGroup) then
        local alternatives = QuestieDB.GetQuestGroupPrerequisiteAlternatives(id)
        local alternativesMissing = alternatives and _AddAlternativePrerequisites(group, quest, alternatives)
        local heading = alternatives and l10n("Or complete all of these quests") or l10n("Requires all of these quests to be finished")
        local _, visibleUnmet = _AddLinkedQuestParagraph(group, quest.preQuestGroup, heading,
            function(preQuestId) return QuestieDB:IsPreQuestGroupFulfilled({preQuestId}) end)
        explained[states.NO_PREQUESTGROUP] = visibleUnmet and (not alternatives or alternativesMissing)
            and not QuestieDB:IsPreQuestGroupFulfilled(quest.preQuestGroup)
    end

    local questLog = QuestiePlayer.currentQuestlog
    local parent = QuestieDB.QueryQuestSingle(id, "parentQuest")
    if parent and parent > 0 then
        local active = questLog[parent]
        local visible = _AddLinkedQuestParagraph(group, {parent}, l10n("Quest"),
            function() return active end, l10n("in your quest log"))
        explained[states.PARENT_INACTIVE] = visible and not active
    end
    local enabling = QuestieDB.QueryQuestSingle(id, "availableStartingWith")
    if enabling and enabling > 0 then
        local enabled = questLog[enabling] or Questie.db.char.complete[enabling]
        local visible = _AddLinkedQuestParagraph(group, {enabling}, l10n("Quest"),
            function() return enabled end, l10n("in your quest log or finished"))
        explained[states.ENABLING_QUEST_MISSING] = visible and not enabled
    end

    local function Add(label, value, isMet, missingReason)
        if value == "" then return end
        local text = Questie:Colorize(label .. l10n(": "), "yellow") .. value
        group:AddChild(_CreateLabel(_RequirementIcon(isMet) .. text, true))
        if not isMet then explained[missingReason] = true end
    end

    local level = UnitLevel("player")
    if requiredLevel > 1 then
        Add(l10n("Required Level"), requiredLevel, level >= requiredLevel, states.LEVEL_TOO_LOW)
    end
    local maxLevel = QuestieDB.QueryQuestSingle(id, "requiredMaxLevel")
    if maxLevel and maxLevel > 0 then
        Add(l10n("Maximum Level"), maxLevel, level <= maxLevel, states.LEVEL_TOO_HIGH)
    end

    local races = QuestieDB.QueryQuestSingle(id, "requiredRaces")
    if races and races ~= 0 and races ~= QuestieDB.raceKeys.ALL_ALLIANCE + QuestieDB.raceKeys.ALL_HORDE then
        local isFaction = races == QuestieDB.raceKeys.ALL_ALLIANCE or races == QuestieDB.raceKeys.ALL_HORDE
        local isMet = QuestiePlayer.HasRequiredRace(races)
        if not isFaction or not isMet then
            Add(isFaction and l10n("Required Faction") or l10n("Required Race"),
                QuestieLib:GetRaceString(races), isMet, states.WRONG_RACE)
        end
    end
    local classes = QuestieDB.QueryQuestSingle(id, "requiredClasses")
    if classes and classes ~= 0 then
        Add(l10n("Required Class"), QuestieLib:GetClassString(classes),
            QuestiePlayer.HasRequiredClass(classes), states.WRONG_CLASS)
    end

    local skill = QuestieDB.QueryQuestSingle(id, "requiredSkill")
    if skill then
        local hasProfession, hasSkill = QuestieProfessions:HasProfessionAndSkillLevel(skill)
        Add(l10n("Required Profession"), _FormatProfession(skill), hasProfession and hasSkill,
            hasProfession and states.PROFESSION_SKILL or states.PROFESSION_MISSING)
    end
    local ranks = QuestieDB.QueryQuestSingle(id, "requiredRanks")
    if ranks and #ranks > 0 then
        local names = {}
        for _, rank in ipairs(ranks) do names[#names + 1] = _FormatProfession(rank) end
        local hasProfession, hasRank = QuestieProfessions:HasProfessionAndRankLevel(ranks)
        Add(l10n("Required Profession"), table.concat(names, " / "), hasProfession and hasRank,
            hasProfession and states.PROFESSION_RANK or states.PROFESSION_MISSING)
    end
    local specialization = QuestieDB.QueryQuestSingle(id, "requiredSpecialization")
    if specialization and specialization > 0 then
        local name = QuestieProfessions:GetSpecializationName(specialization)
        -- Some specialization fields encode a profession whose specializations must be absent.
        if name then
            Add(l10n("Required Profession"), l10n(name), QuestieProfessions:HasSpecialization(specialization),
                states.PROFESSION_SPECIALIZATION)
        end
    end

    local minRep = QuestieDB.QueryQuestSingle(id, "requiredMinRep")
    local maxRep = QuestieDB.QueryQuestSingle(id, "requiredMaxRep")
    if minRep or maxRep then
        local aboveMin, hasMin, belowMax, hasMax = QuestieReputation:HasFactionAndReputationLevel(minRep, maxRep)
        if minRep then
            Add(QuestieReputation.GetFactionName(minRep[1]) or tostring(minRep[1]), _FormatStanding(minRep[2]),
                aboveMin and hasMin, states.MISSING_REPUTATION)
        end
        if maxRep then
            Add(QuestieReputation.GetFactionName(maxRep[1]) or tostring(maxRep[1]), l10n("below %s", _FormatStanding(maxRep[2])),
                belowMax and hasMax, states.EXCEED_REPUTATION)
        end
    end

    local spell = QuestieDB.QueryQuestSingle(id, "requiredSpell")
    if spell and spell ~= 0 then
        local spellId = math.abs(spell)
        local name = GetSpellInfo(spellId) or tostring(spellId)
        local known = IsSpellKnown(spellId)
        if spell > 0 then
            Add(l10n("Spell"), name, known, states.SPELL_MISSING)
        else
            Add(l10n("Spell"), l10n("Must not know %s", name), not known, states.SPELL_KNOWN)
        end
    end

    if #group.children == 0 then
        AceGUI:Release(group)
        group = nil
    end
    return group, explained
end

---@param questLevel number
---@param questMinLevel number
---@return number|nil red
---@return number|nil orange
---@return number|nil yellow
---@return number|nil green
---@return number|nil gray
local function _GetLevelDifficultyRanges(questLevel, questMinLevel)
    local charLevel = UnitLevel("player")
    local red, orange, yellow, green, gray

    -- First player level where the quest is gray under native 3.3.5 rules.
    -- GetQuestGreenRange is 4 below level 10, then 5/6/7 per decade and 8 at 40+.
    if questLevel ~= -1 then
        if questLevel <= 4 then
            gray = questLevel + 5
        elseif questLevel <= 13 then
            gray = questLevel + 6
        elseif questLevel <= 22 then
            gray = questLevel + 7
        elseif questLevel <= 31 then
            gray = questLevel + 8
        else
            gray = questLevel + 9
        end
    end

    -- Calculate Base Values.
    if questLevel == -1 then
        questLevel = (questMinLevel <= charLevel and charLevel) or (questMinLevel > charLevel and questMinLevel)
        if questMinLevel == questLevel then
            yellow = questLevel
        elseif questMinLevel ~= questLevel then
            yellow = questMinLevel .. "-" .. questLevel
        end
    else
        red = questMinLevel
        orange = questLevel - 4
        yellow = questLevel - 2
        green = questLevel + 3

        -- Double check for negative values.
        if yellow <= 0 or yellow < questMinLevel then
            yellow = questMinLevel
        end

        if orange and orange < questMinLevel then
            orange = questMinLevel
        end

        if orange == yellow then
            orange = nil
        end

        if red and (red == orange or not orange) then
            red = nil
        end

        if green and green < questMinLevel then
            green = questMinLevel
        end

        if gray and gray < questMinLevel then
            gray = questMinLevel
        end
    end

    return red, orange, yellow, green, gray
end

---@param questLevel number
---@param questMinLevel number
---@return string
local function _GetDifficultyString(questLevel, questMinLevel)
    local red, orange, yellow, green, gray = _GetLevelDifficultyRanges(questLevel, questMinLevel)
    local diffStr = ""

    if red then
        diffStr = diffStr .. "|cFFFF1A1A[" .. red .. "]|r "
    end

    if orange then
        diffStr = diffStr .. "|cFFFF8040[" .. orange .. "]|r "
    end

    diffStr = diffStr .. "|cFFFFFF00[" .. yellow .. "]|r "

    if green then
        diffStr = diffStr .. "|cFF40C040[" .. green .. "]|r "
    end

    if gray then
        diffStr = diffStr .. "|cFFC0C0C0[" .. gray .. "]|r "
    end

    return Questie:Colorize(l10n("Difficulty Range: %s", diffStr), "yellow")
end

---Creates a TomTom waypoint button if TomTom is available and coordinates are valid, otherwise returns nil.
---@param name string
---@param zone AreaId
---@param x number
---@param y number
---@return AceGUIWidget|nil
local function CreateTomTomButton(name, zone, x, y)
    if (not (TomTom and TomTom.AddWaypoint)) or (x == -1 and y == -1) then
        return nil
    end

    local tomTomButton = AceGUI:Create("Button")
    OptionsEngine:StyleActionButton(tomTomButton)
    tomTomButton:SetText(l10n("Set |cFF54e33bTomTom|r Target"))
    tomTomButton:SetCallback("OnClick", function()
        TrackerUtils:SetTomTomTarget(name, zone, x, y)
    end)
    return tomTomButton
end

---@param questId QuestId
---@return string|nil
local function _GetReputationRewardString(questId)
    if not questId then
        return nil
    end

    local reputationRewards = QuestieReputation.GetReputationReward(questId)
    if not reputationRewards or not next(reputationRewards) then
        return nil
    end

    return QuestieReputation.GetReputationRewardString(reputationRewards)
end

local REWARD_WIDGET = "QuestieJourneyRewards"
local COIN_SIZE, COIN_GAP, REWARD_GAP = 12, 4, 10
local rewardWidgetRegistered

local function _CreateRewardRow()
    local frame = CreateFrame("Frame", nil, UIParent)
    local summary = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
    summary:SetPoint("TOPLEFT", 0, -1)
    summary:SetJustifyH("LEFT")
    local coins = {}
    for index, name in ipairs({"Gold", "Silver", "Copper"}) do
        local amount = frame:CreateFontString(nil, "ARTWORK", "GameFontHighlightSmall")
        local icon = frame:CreateTexture(nil, "ARTWORK")
        amount:Hide()
        icon:SetTexture("Interface\\MoneyFrame\\UI-" .. name .. "Icon")
        icon:SetSize(COIN_SIZE, COIN_SIZE)
        icon:SetPoint("LEFT", amount, "RIGHT", COIN_GAP, 0)
        icon:Hide()
        coins[index] = {amount = amount, icon = icon}
    end

    local row = {type = REWARD_WIDGET, frame = frame}
    function row:OnAcquire()
        self:SetWidth(300)
    end

    function row:OnWidthSet(width)
        if width <= 0 then return end
        summary:SetWidth(width)
        local _, fontSize = summary:GetFont()
        local lineHeight = math.max(COIN_SIZE, fontSize) + 2
        local x, y = math.ceil(QuestieCompat.GetUnboundedStringWidth(summary)) + REWARD_GAP, 0
        local textHeight = math.ceil(summary:GetStringHeight())
        if textHeight > lineHeight then x, y = 0, textHeight end
        for _, coin in ipairs(coins) do
            if coin.amount:IsShown() then
                local textWidth = math.ceil(QuestieCompat.GetUnboundedStringWidth(coin.amount))
                local pairWidth = textWidth + COIN_GAP + COIN_SIZE
                if x > 0 and x + pairWidth > width then x, y = 0, y + lineHeight end
                coin.amount:SetWidth(textWidth)
                coin.amount:SetPoint("LEFT", frame, "TOPLEFT", x, -y - lineHeight / 2)
                x = x + pairWidth + REWARD_GAP
            end
        end
        if frame:GetHeight() ~= y + lineHeight then self:SetHeight(y + lineHeight) end
    end

    function row:SetReward(summaryText, money)
        summary:SetText(summaryText)
        local amounts = {math.floor(money / 10000), math.floor(money / 100) % 100, money % 100}
        for index, coin in ipairs(coins) do
            local amount = amounts[index]
            if amount > 0 then
                coin.amount:SetText(QuestieCompat.FormatLargeNumber(amount))
                coin.amount:Show()
                coin.icon:Show()
            else
                coin.amount:Hide()
                coin.icon:Hide()
            end
        end
        self:OnWidthSet(frame:GetWidth())
    end

    return AceGUI:RegisterAsWidget(row)
end

local function _AddRewards(container, questId)
    if not QuestXP.GetQuestLogRewardXP then return end

    local xp = QuestXP:GetQuestLogRewardXP(questId, Questie.db.profile.showQuestXpAtMaxLevel)
    local money = math.max(0, QuestXP.GetQuestRewardMoney(questId))
    if xp <= 0 and money == 0 then return end

    if not rewardWidgetRegistered then
        AceGUI:RegisterWidgetType(REWARD_WIDGET, _CreateRewardRow, 1)
        rewardWidgetRegistered = true
    end
    local text = Questie:Colorize((REWARDS or "Rewards") .. l10n(": "), "yellow")
    if xp > 0 then
        text = text .. l10n("%s XP", QuestieCompat.FormatLargeNumber(xp))
    end
    local row = AceGUI:Create(REWARD_WIDGET)
    row:SetFullWidth(true)
    row:SetReward(text, money)
    container:AddChild(row)
end

---@param quest Quest
---@return table
local function _GetCompatibleFinisher(quest)
    if not quest or not quest.Finisher then
        return {}
    end

    if quest.Finisher.NPC or quest.Finisher.GameObject then
        return quest.Finisher
    end

    if quest.Finisher.Type == "monster" and quest.Finisher.Id then
        return {NPC = {quest.Finisher.Id}}
    end

    if quest.Finisher.Type == "object" and quest.Finisher.Id then
        return {GameObject = {quest.Finisher.Id}}
    end

    return {}
end

-- TODO remove again once the call in manageZoneTree was removed
---@param container ScrollFrame
---@param quest Quest
function QuestDetailsFrame:Draw(container, quest)
    local questNameHeader = _CreateHeading(_GetQuestDisplayName(quest), true)
    container:AddChild(questNameHeader)

    QuestieJourneyUtils:Spacer(container)

    local requiredLevel = QuestieDB.QueryQuestSingle(quest.Id, "requiredLevel") or 1
    local requirements, explained = _BuildRequirements(quest, requiredLevel)
    local eligibilityText, shouldShowDoableLabel, reason = QuestieDB.IsDoableVerbose(quest.Id, false, true, true)
    if shouldShowDoableLabel and not explained[reason] then
        container:AddChild(_CreateLabel(Questie:Colorize(l10n("Doable") .. l10n(": "), "yellow") .. eligibilityText, true))
    end

    local finisher = _GetCompatibleFinisher(quest)
    local showOnMap = JourneyMap.GetQuestMapAction(quest, finisher)
    if showOnMap then
        local button = AceGUI:Create("Button")
        button:SetFullWidth(true)
        button:SetText(l10n("Show on Map"))
        OptionsEngine:StyleActionButton(button)
        button:SetCallback("OnClick", showOnMap)
        container:AddChild(button)
    end

    local obj = AceGUI:Create("Label")
    obj:SetText(_QuestieJourney:CreateObjectiveText(quest.Description))
    obj:SetFullWidth(true)
    container:AddChild(obj)

    QuestieJourneyUtils:Spacer(container)

    local questInfoHeader = _CreateHeading(l10n("Quest Information"), true)
    container:AddChild(questInfoHeader)

    local completedCheckbox = AceGUI:Create("CheckBox")
    completedCheckbox:SetValue(Questie.db.char.complete[quest.Id])
    completedCheckbox:SetLabel(l10n("Complete"))
    completedCheckbox:SetDisabled(true)
    completedCheckbox:SetHeight(16)
    completedCheckbox.text:SetFontObject(GameFontHighlightSmall)
    completedCheckbox:SetFullWidth(true)
    container:AddChild(completedCheckbox)

    local hiddenByQuestieCheckbox = AceGUI:Create("CheckBox")
    hiddenByQuestieCheckbox:SetValue(QuestieCorrections.hiddenQuests[quest.Id])
    hiddenByQuestieCheckbox:SetLabel(l10n("Hidden by Questie"))
    hiddenByQuestieCheckbox:SetDisabled(true)
    hiddenByQuestieCheckbox:SetHeight(16)
    hiddenByQuestieCheckbox.text:SetFontObject(GameFontHighlightSmall)
    hiddenByQuestieCheckbox:SetFullWidth(true)
    container:AddChild(hiddenByQuestieCheckbox)

    local hideQuestCheckbox = AceGUI:Create("CheckBox")
    hideQuestCheckbox.questId = quest.Id
    hideQuestCheckbox:SetLabel(l10n("Hidden"))
    hideQuestCheckbox:SetValue(Questie.db.char.hidden[quest.Id] ~= nil)
    hideQuestCheckbox.text:SetFontObject(GameFontHighlightSmall)
    hideQuestCheckbox:SetFullWidth(true)
    hideQuestCheckbox:SetCallback("OnValueChanged", function(frame)
        if Questie.db.char.hidden[frame.questId] ~= nil then
            frame:SetValue(false)
            QuestieQuest:UnhideQuest(frame.questId)
        else
            frame:SetValue(true)
            QuestieQuest:HideQuest(frame.questId)
        end
    end)
    hideQuestCheckbox:SetCallback("OnEnter", function()
        if GameTooltip:IsShown() then
            return
        end
        GameTooltip:SetOwner(hideQuestCheckbox.frame, "ANCHOR_CURSOR")
        GameTooltip:AddLine(l10n("Quest is hidden"))
        GameTooltip:AddLine(l10n("\nIf checked, hides the quest from the map, even if it is active.\n\nHiding a quest is also possible by Shift-clicking it on the map."), 1, 1, 1, true)
        GameTooltip:SetFrameStrata("TOOLTIP")
        GameTooltip:Show()
    end)
    hideQuestCheckbox:SetCallback("OnLeave", function()
        if GameTooltip:IsShown() then
            GameTooltip:Hide()
        end
    end)
    container:AddChild(hideQuestCheckbox)

    -- Generic Quest Information

    if EntityData.ShowId("quest") then
        local questIdLabel = _CreateLabel(Questie:Colorize(l10n("Quest ID") .. l10n(": "), "yellow") .. quest.Id, true)
        container:AddChild(questIdLabel)
    end

    local displayQuestLevel = QuestieLib.GetEffectiveQuestLevel(quest.Id)
    local levelLabel = _CreateLabel(Questie:Colorize(l10n("Quest Level") .. l10n(": "), "yellow") .. displayQuestLevel, true)
    container:AddChild(levelLabel)

    -- We need to query this so we don't get wrong results for -1 type quests
    local questLevel = QuestieDB.QueryQuestSingle(quest.Id, "questLevel")

    local levelDiffString = _GetDifficultyString(questLevel, requiredLevel)
    local levelDiffLabel = _CreateLabel(levelDiffString, true)
    container:AddChild(levelDiffLabel)

    local reputationRewardString = _GetReputationRewardString(quest.Id)
    if reputationRewardString then
        local labelText = Questie:Colorize(l10n("Reputation Reward") .. l10n(": "), "yellow") .. Questie:Colorize(reputationRewardString, "reputationBlue")
        local reputationRewardLabel = _CreateLabel(labelText, true)
        container:AddChild(reputationRewardLabel)
    end

    _AddRewards(container, quest.Id)

    local breadcrumbForQuestId = QuestieDB.QueryQuestSingle(quest.Id, "breadcrumbForQuestId")
    if breadcrumbForQuestId and breadcrumbForQuestId ~= 0 then
        local completedStatus = Questie.db.char.complete[quest.Id] and Questie:Colorize(YES, "green") or Questie:Colorize(NO, "red")
        local completedLabel = _CreateLabel(Questie:Colorize(l10n("Completed") .. l10n(": "), "yellow") .. completedStatus, true)
        container:AddChild(completedLabel)
    end

    if QuestieDB.IsRepeatable(quest.Id) then
        local repeatableType = QuestieDB.IsDailyQuest(quest.Id) and "Daily"
            or QuestieDB.IsWeeklyQuest(quest.Id) and "Weekly"
            or QuestieDB.IsMonthlyQuest(quest.Id) and "Monthly"
        local labelText = Questie:Colorize(l10n("Repeatable") .. (repeatableType and l10n(": ") or ""), "yellow")
        if repeatableType then
            labelText = labelText .. l10n(repeatableType)
        end
        local repeatableLabel = _CreateLabel(labelText, true)
        container:AddChild(repeatableLabel)
    end

    ServerProgress:AddQuestDetails(container, quest.Id)

    if requirements then
        QuestieJourneyUtils:Spacer(container)
        container:AddChild(_CreateHeading(l10n("Requirements"), true))
        container:AddChild(requirements)
    end

    local nextQuestId = QuestieDB.GetQuestChainSuccessor(quest.Id)
    if nextQuestId == 0 then nextQuestId = QuestieDB.QueryQuestSingle(quest.Id, "breadcrumbForQuestId") or 0 end
    local nextQuestIds, visitedQuestIds = {}, {[quest.Id] = true}
    while nextQuestId > 0 and not visitedQuestIds[nextQuestId] and not QuestieCorrections.hiddenQuests[nextQuestId] do
        visitedQuestIds[nextQuestId] = true
        nextQuestIds[#nextQuestIds + 1] = nextQuestId
        local followingQuestId = QuestieDB.GetQuestChainSuccessor(nextQuestId)
        if followingQuestId == 0 then followingQuestId = QuestieDB.QueryQuestSingle(nextQuestId, "breadcrumbForQuestId") or 0 end
        nextQuestId = followingQuestId
    end
    if #nextQuestIds > 0 then
        QuestieJourneyUtils:Spacer(container)
        _AddLinkedQuestParagraph(container, nextQuestIds, l10n("Next in chain:"))
    end

    local unlocks = QuestieDB.GetQuestUnlocks(quest.Id)
    if unlocks then
        local unlocked, grouped = {}, {}
        for childId, requiresOtherQuests in pairs(unlocks) do
            if not visitedQuestIds[childId] and not QuestieCorrections.hiddenQuests[childId]
                and QuestiePlayer.HasRequiredRace(QuestieDB.QueryQuestSingle(childId, "requiredRaces"))
                and QuestiePlayer.HasRequiredClass(QuestieDB.QueryQuestSingle(childId, "requiredClasses"))
            then
                local list = requiresOtherQuests and grouped or unlocked
                list[#list + 1] = childId
            end
        end
        if #unlocked > 0 then
            table.sort(unlocked)
            QuestieJourneyUtils:Spacer(container)
            _AddLinkedQuestParagraph(container, unlocked, l10n("Unlocks"))
        end
        if #grouped > 0 then
            table.sort(grouped)
            QuestieJourneyUtils:Spacer(container)
            _AddLinkedQuestParagraph(container, grouped, l10n("Unlocks with other quests"))
        end
    end

    QuestieJourneyUtils:Spacer(container)

    -- Get Quest Start NPC
    if quest.Starts and quest.Starts.NPC then
        local startNPCGroup = AceGUI:Create("InlineGroup")
        startNPCGroup:SetLayout("List")
        startNPCGroup:SetTitle(l10n("Quest Start NPC Information"))
        startNPCGroup:SetFullWidth(true)
        container:AddChild(startNPCGroup)

        QuestieJourneyUtils:Spacer(startNPCGroup)

        local startNpc = QuestieDB:GetNPC(quest.Starts.NPC[1])

        local startNPCNameLabel = _CreateLabel(startNpc.name, true)
        startNPCNameLabel:SetFontObject(GameFontHighlight)
        startNPCNameLabel:SetColor(255, 165, 0)
        startNPCGroup:AddChild(startNPCNameLabel)

        if EntityData.ShowId("npc") then
            startNPCGroup:AddChild(_CreateLabel(EntityData.IdLabel("npc") .. l10n(": ") .. startNpc.id, true))
        end

        local startNPCZoneLabel = AceGUI:Create("Label")
        local startindex = 0
        if (not startNpc.spawns) then
            return
        end
        for i in pairs(startNpc.spawns) do
            startindex = i
        end

        if startindex == 0 then
            return
        end
        startNPCZoneLabel:SetText(QuestieJourneyUtils:GetZoneName(startindex))
        startNPCZoneLabel:SetFullWidth(true)
        startNPCGroup:AddChild(startNPCZoneLabel)

        local startx = startNpc.spawns[startindex][1][1]
        local starty = startNpc.spawns[startindex][1][2]
        if (startx ~= -1 or starty ~= -1) then
            local startNPCLocLabel = AceGUI:Create("Label")
            startNPCLocLabel:SetText("X" .. l10n(": ") .. string.format("%.2f",startx) .." || Y" .. l10n(": ") .. string.format("%.2f",starty))
            startNPCLocLabel:SetFullWidth(true)
            startNPCGroup:AddChild(startNPCLocLabel)
        end

        local tomTomButton = CreateTomTomButton(startNpc.name, startindex, startx, starty)
        if tomTomButton then
            QuestieJourneyUtils:Spacer(startNPCGroup)
            startNPCGroup:AddChild(tomTomButton)
        end

        -- Also Starts
        if startNpc.questStarts and #startNpc.questStarts >= 2 then
            QuestieJourneyUtils:Spacer(startNPCGroup)

            local alsoStartsLabel = AceGUI:Create("Label")
            alsoStartsLabel:SetText(l10n("This NPC Also Starts the following quests:"))
            alsoStartsLabel:SetColor(255, 165, 0)
            alsoStartsLabel:SetFontObject(GameFontHighlight)
            alsoStartsLabel:SetFullWidth(true)
            startNPCGroup:AddChild(alsoStartsLabel)

            QuestieJourneyUtils:Spacer(startNPCGroup)
            for _, v in pairs(startNpc.questStarts) do
                if v ~= quest.Id then
                    local startQuest = QuestieDB.GetQuest(v)
                    local label = _QuestieJourney:GetInteractiveQuestLabel(startQuest)
                    startNPCGroup:AddChild(label)
                end
            end
        end
    end

    -- Get Quest Start GameObject
    if quest.Starts and quest.Starts.GameObject then
        local startObjectGroup = AceGUI:Create("InlineGroup")
        startObjectGroup:SetLayout("List")
        startObjectGroup:SetTitle(l10n("Quest Start Object Information"))
        startObjectGroup:SetFullWidth(true)
        container:AddChild(startObjectGroup)

        QuestieJourneyUtils:Spacer(startObjectGroup)

        for _, oid in pairs(quest.Starts.GameObject) do
            local startObj = QuestieDB:GetObject(oid)

            local startObjectNameLabel = AceGUI:Create("Label")
            startObjectNameLabel:SetText(startObj.name)
            startObjectNameLabel:SetFontObject(GameFontHighlight)
            startObjectNameLabel:SetColor(255, 165, 0)
            startObjectNameLabel:SetFullWidth(true)
            startObjectGroup:AddChild(startObjectNameLabel)

            if EntityData.ShowId("object") then
                startObjectGroup:AddChild(_CreateLabel(EntityData.IdLabel("object") .. l10n(": ") .. startObj.id, true))
            end

            local startObjectZoneLabel = AceGUI:Create("Label")
            local startindex = 0
            for i in pairs(startObj.spawns) do
                startindex = i
            end

            startObjectZoneLabel:SetText(QuestieJourneyUtils:GetZoneName(startindex))
            startObjectZoneLabel:SetFullWidth(true)
            startObjectGroup:AddChild(startObjectZoneLabel)

            local startx = startObj.spawns[startindex][1][1]
            local starty = startObj.spawns[startindex][1][2]
            if (startx ~= -1 or starty ~= -1) then
                local startObjectLocLabel = AceGUI:Create("Label")
                startObjectLocLabel:SetText("X" .. l10n(": ") .. string.format("%.2f",startx) .." || Y" .. l10n(": ") .. string.format("%.2f",starty))
                startObjectLocLabel:SetFullWidth(true)
                startObjectGroup:AddChild(startObjectLocLabel)
            end

            local tomTomButton = CreateTomTomButton(startObj.name, startindex, startx, starty)
            if tomTomButton then
                QuestieJourneyUtils:Spacer(startObjectGroup)
                startObjectGroup:AddChild(tomTomButton)
            end

            -- Also Starts
            if startObj.questStarts and #startObj.questStarts >= 2 then
                QuestieJourneyUtils:Spacer(startObjectGroup)

                local alsoStartsLabel = AceGUI:Create("Label")
                alsoStartsLabel:SetText(l10n("This Object Also Starts the following quests:"))
                alsoStartsLabel:SetColor(255, 165, 0)
                alsoStartsLabel:SetFontObject(GameFontHighlight)
                alsoStartsLabel:SetFullWidth(true)
                startObjectGroup:AddChild(alsoStartsLabel)

                QuestieJourneyUtils:Spacer(startObjectGroup)
                for _, v in pairs(startObj.questStarts) do
                    if v ~= quest.Id then
                        local startQuest = QuestieDB.GetQuest(v)
                        local label = _QuestieJourney:GetInteractiveQuestLabel(startQuest)
                        startObjectGroup:AddChild(label)
                    end
                end
            end
        end
    end

    -- Get Quest Start Item
    if quest.Starts and quest.Starts.Item then
        local startItemGroup = AceGUI:Create("InlineGroup")
        startItemGroup:SetLayout("List")
        startItemGroup:SetTitle(l10n("Quest Start Item Information"))
        startItemGroup:SetFullWidth(true)
        container:AddChild(startItemGroup)

        QuestieJourneyUtils:Spacer(startItemGroup)

        for _, iid in pairs(quest.Starts.Item) do
            local startItem = QuestieDB:GetItem(iid)

            local startItemNameLabel = AceGUI:Create("Label")
            startItemNameLabel:SetText(startItem.name)
            startItemNameLabel:SetFontObject(GameFontHighlight)
            startItemNameLabel:SetColor(255, 165, 0)
            startItemNameLabel:SetFullWidth(true)
            startItemGroup:AddChild(startItemNameLabel)

            if EntityData.ShowId("item") then
                startItemGroup:AddChild(_CreateLabel(EntityData.IdLabel("item") .. l10n(": ") .. startItem.Id, true))
            end

            QuestieJourneyUtils:Spacer(startItemGroup)
        end
    end

    QuestieJourneyUtils:Spacer(container)

    if finisher.NPC then
        local endNPCGroup = AceGUI:Create("InlineGroup")
        endNPCGroup:SetLayout("List")
        endNPCGroup:SetTitle(l10n("Quest Turn-in NPC Information"))
        endNPCGroup:SetFullWidth(true)
        container:AddChild(endNPCGroup)
        QuestieJourneyUtils:Spacer(endNPCGroup)

        for i, npcId in ipairs(finisher.NPC) do
            if i > 1 then
                QuestieJourneyUtils:Spacer(endNPCGroup)
            end

            local endNPC = QuestieDB:GetNPC(npcId)
            if endNPC then
                local endNPCNameLabel = AceGUI:Create("Label")
                endNPCNameLabel:SetText(endNPC.name)
                endNPCNameLabel:SetFontObject(GameFontHighlight)
                endNPCNameLabel:SetColor(255, 165, 0)
                endNPCNameLabel:SetFullWidth(true)
                endNPCGroup:AddChild(endNPCNameLabel)

                if EntityData.ShowId("npc") then
                    endNPCGroup:AddChild(_CreateLabel(EntityData.IdLabel("npc") .. l10n(": ") .. endNPC.id, true))
                end

                if endNPC.spawns then
                    local endNPCZoneLabel = AceGUI:Create("Label")
                    local endindex = 0
                    for zone in pairs(endNPC.spawns) do
                        endindex = zone
                    end

                    endNPCZoneLabel:SetText(QuestieJourneyUtils:GetZoneName(endindex))
                    endNPCZoneLabel:SetFullWidth(true)
                    endNPCGroup:AddChild(endNPCZoneLabel)

                    if next(endNPC.spawns) then
                        local endx = endNPC.spawns[endindex][1][1]
                        local endy = endNPC.spawns[endindex][1][2]
                        if (endx ~= -1 or endy ~= -1) then
                            local endNPCLocLabel = AceGUI:Create("Label")
                            endNPCLocLabel:SetText("X" .. l10n(": ") .. string.format("%.2f", endx) .." || Y" .. l10n(": ") .. string.format("%.2f", endy))
                            endNPCLocLabel:SetFullWidth(true)
                            endNPCGroup:AddChild(endNPCLocLabel)
                        end

                        local tomTomButton = CreateTomTomButton(endNPC.name, endindex, endx, endy)
                        if tomTomButton then
                            QuestieJourneyUtils:Spacer(endNPCGroup)
                            endNPCGroup:AddChild(tomTomButton)
                        end
                    end
                end

                -- Also ends
                if endNPC.questEnds and #endNPC.questEnds >= 2 then
                    QuestieJourneyUtils:Spacer(endNPCGroup)

                    local alsoEndsLabel = AceGUI:Create("Label")
                    alsoEndsLabel:SetText(l10n("This NPC Also Completes the following quests:"))
                    alsoEndsLabel:SetFontObject(GameFontHighlight)
                    alsoEndsLabel:SetColor(255, 165, 0)
                    alsoEndsLabel:SetFullWidth(true)
                    endNPCGroup:AddChild(alsoEndsLabel)

                    QuestieJourneyUtils:Spacer(endNPCGroup)
                    for _, v in ipairs(endNPC.questEnds) do
                        if v ~= quest.Id then
                            local endQuest = QuestieDB.GetQuest(v)
                            local label = _QuestieJourney:GetInteractiveQuestLabel(endQuest)
                            endNPCGroup:AddChild(label)
                        end
                    end
                end
            end
        end

        QuestieJourneyUtils:Spacer(endNPCGroup)

        -- Fix for sometimes the scroll content will max out and not show everything until window is resized
        container.content:SetHeight(10000)
    end

    if finisher.GameObject then
        local endObjectGroup = AceGUI:Create("InlineGroup")
        endObjectGroup:SetLayout("List")
        endObjectGroup:SetTitle(l10n("Quest Turn-in Object Information"))
        endObjectGroup:SetFullWidth(true)
        container:AddChild(endObjectGroup)
        QuestieJourneyUtils:Spacer(endObjectGroup)

        for i, objectId in ipairs(finisher.GameObject) do
            if i > 1 then
                QuestieJourneyUtils:Spacer(endObjectGroup)
            end

            local endObject = QuestieDB:GetObject(objectId)
            if endObject then
                local endObjectNameLabel = AceGUI:Create("Label")
                endObjectNameLabel:SetText(endObject.name)
                endObjectNameLabel:SetFontObject(GameFontHighlight)
                endObjectNameLabel:SetColor(255, 165, 0)
                endObjectNameLabel:SetFullWidth(true)
                endObjectGroup:AddChild(endObjectNameLabel)

                if EntityData.ShowId("object") then
                    endObjectGroup:AddChild(_CreateLabel(EntityData.IdLabel("object") .. l10n(": ") .. endObject.id, true))
                end

                if endObject.spawns then
                    local endObjectZoneLabel = AceGUI:Create("Label")
                    local endindex = 0
                    for zone in pairs(endObject.spawns) do
                        endindex = zone
                    end

                    endObjectZoneLabel:SetText(QuestieJourneyUtils:GetZoneName(endindex))
                    endObjectZoneLabel:SetFullWidth(true)
                    endObjectGroup:AddChild(endObjectZoneLabel)

                    if next(endObject.spawns) then
                        local endx = endObject.spawns[endindex][1][1]
                        local endy = endObject.spawns[endindex][1][2]
                        if (endx ~= -1 or endy ~= -1) then
                            local endObjectLocLabel = AceGUI:Create("Label")
                            endObjectLocLabel:SetText("X" .. l10n(": ") .. string.format("%.2f", endx) .." || Y" .. l10n(": ") .. string.format("%.2f", endy))
                            endObjectLocLabel:SetFullWidth(true)
                            endObjectGroup:AddChild(endObjectLocLabel)
                        end

                        local tomTomButton = CreateTomTomButton(endObject.name, endindex, endx, endy)
                        if tomTomButton then
                            QuestieJourneyUtils:Spacer(endObjectGroup)
                            endObjectGroup:AddChild(tomTomButton)
                        end
                    end
                end

                -- Also ends
                if endObject.questEnds and #endObject.questEnds >= 2 then
                    QuestieJourneyUtils:Spacer(endObjectGroup)

                    local alsoEndsLabel = AceGUI:Create("Label")
                    alsoEndsLabel:SetText(l10n("This Object Also Completes the following quests:"))
                    alsoEndsLabel:SetFontObject(GameFontHighlight)
                    alsoEndsLabel:SetColor(255, 165, 0)
                    alsoEndsLabel:SetFullWidth(true)
                    endObjectGroup:AddChild(alsoEndsLabel)

                    QuestieJourneyUtils:Spacer(endObjectGroup)
                    for _, v in ipairs(endObject.questEnds) do
                        if v ~= quest.Id then
                            local endQuest = QuestieDB.GetQuest(v)
                            local label = _QuestieJourney:GetInteractiveQuestLabel(endQuest)
                            endObjectGroup:AddChild(label)
                        end
                    end
                end
            end
        end

        QuestieJourneyUtils:Spacer(endObjectGroup)

        -- Fix for sometimes the scroll content will max out and not show everything until window is resized
        container.content:SetHeight(10000)
    end

    if Questie.db.profile.debugEnabled then
        QuestieJourneyUtils:Spacer(container)
        QuestieJourneyUtils:AddLine(container, _SerializeRawQuestData(quest, QuestieDB.questKeys))
    end
end

---@param quest Quest
---@return AceInteractiveLabel
function _QuestieJourney:GetInteractiveQuestLabel(quest, prefix, note)
    ---@type AceInteractiveLabel
    local label = AceGUI:Create("InteractiveLabel")
    local questId = quest.Id

    local text = QuestieLib:GetColoredQuestName(questId, Questie.db.profile.enableTooltipsQuestLevel, false, true,
        EntityData.ShowId("quest"))
    label:SetText((prefix or "") .. text .. (note and (" " .. note) or ""))
    label:SetUserData("id", questId)
    label:SetUserData("name", quest.name)
    label:SetCallback("OnClick", function()
        ItemRefTooltip:SetHyperlink("%|Hquestie:" .. questId .. ":.*%|h", "%[%[" .. quest.level .. "%] " .. quest.name .. " %(" .. questId .. "%)%]")
    end)
    label:SetCallback("OnEnter", _QuestieJourney.ShowJourneyTooltip)
    label:SetCallback("OnLeave", _QuestieJourney.HideJourneyTooltip)

    return label
end
