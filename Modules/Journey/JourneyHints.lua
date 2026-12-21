---@class JourneyHints
local JourneyHints = QuestieLoader:CreateModule("JourneyHints")
local Journey = QuestieLoader:ImportModule("QuestieJourney")
local WorldMapButton = QuestieLoader:ImportModule("WorldMapButton")
local Options = QuestieLoader:ImportModule("QuestieOptions")
local Hint = QuestieLoader:ImportModule("TutorialHint")
local l10n = QuestieLoader:ImportModule("l10n")

local steps = {
    resume = {"Click Got it to return to the tutorial page."},
    entry = {"Click the Questie icon to open Journey.", "zone"},
    zone = {"Use the Quests tab to browse quests in your zone and other areas.", "search"},
    search = {"Search for quests, NPCs, objects and items by name or ID.", "plus"},
    plus = {"Click + to browse quest categories in the Overview tab.", "categories"},
    categories = {"Select Dungeons to browse quests by instance.", "dungeon"},
    dungeon = {"Choose a dungeon to see its quests. Each bar shows how many eligible one-time quests you have completed.", "history"},
    history = {"Open My Journey to view your history and add notes.", "settings"},
    settings = {"Open Questie Options here. You can replay this tutorial under General.", "done"},
}

local minimap, worldMap, controls, page
local events, showing

local function Hide()
    if showing then Hint.Hide() end
    showing = nil
end

local function Skip()
    Questie.db.global.journeyHint = "done"
    Hide()
    events:UnregisterAllEvents()
end

local Update
local function GotIt()
    local key = showing
    if not key then return end
    if key == "resume" then
        Hide()
        key = Questie.db.global.journeyHint == "dungeon" and "categories" or "plus"
    else
        JourneyHints.Advance(key)
    end
    if key == "entry" then
        if worldMap and worldMap:IsVisible() then
            WorldMapButton.OpenJourney()
        else
            Journey:OpenZone()
        end
    elseif key == "plus" then
        controls.window:OpenSource({kind = "overview", title = OVERVIEW or "Overview"}, true)
    elseif key == "categories" then
        local id = Journey.questCategoryKeys.DUNGEONS
        controls.window:OpenSource({kind = "group", id = id, title = Journey.continents[id]}, true)
    else
        Update()
    end
end

local function Show(key, anchor, side)
    if Hint.Show(anchor, l10n(steps[key][1]), side, GotIt, Skip) then showing = key end
end

function JourneyHints.Advance(key)
    if not events or Questie.db.global.journeyHint ~= key then return end
    Hide()
    local nextKey = steps[key][2]
    if nextKey == "done" then Skip() else Questie.db.global.journeyHint = nextKey end
end

Update = function()
    if not events then return end
    local key = Questie.db.global.journeyHint
    if key == "done" then return end
    Hide()
    if InCombatLockdown() or (QuestieTutorialChooseObjectiveType and QuestieTutorialChooseObjectiveType:IsShown()) then return end
    if not controls or not controls.window:IsShown() then
        if key == "entry" then
            if worldMap and worldMap:IsVisible() then
                Show(key, worldMap, "BOTTOM")
            elseif minimap and minimap:IsVisible() then
                Show(key, minimap, "LEFT")
            end
        end
        return
    end

    if not page then return end
    if key == "entry" then
        JourneyHints.Advance("entry")
        key = "zone"
    end
    if page.kind == "history" and key ~= "settings" and key ~= "history" then return end
    if key == "plus" and page.kind == "overview" then
        JourneyHints.Advance("plus")
        key = "categories"
    end
    if key == "zone" then
        Show(key, controls.quests, "BOTTOM")
    elseif key == "categories" or key == "dungeon" then
        local inDungeons = page.kind == "group" and page.id == Journey.questCategoryKeys.DUNGEONS
        if not Journey.continents[Journey.questCategoryKeys.DUNGEONS] then
            Questie.db.global.journeyHint = "history"
            Show("history", controls.history, "BOTTOM")
        elseif inDungeons then
            JourneyHints.Advance("categories")
            local row = controls.list:GetVisibleRow()
            if row and row.data.source and row.data.source.kind == "zone" then
                Show("dungeon", row, "BOTTOM")
            end
        elseif page.kind == "overview" and key == "categories" then
            local row = controls.list:GetVisibleRow("group:" .. Journey.questCategoryKeys.DUNGEONS)
            if row then Show("categories", row, "BOTTOM") end
        else
            Show("resume", controls.plus, "BOTTOM")
        end
    else
        Show(key, controls[key], "BOTTOM")
    end
end

function JourneyHints.Bind(buttons)
    controls = buttons
    controls.list.onRowsChanged = function()
        local key = Questie.db.global.journeyHint
        if page and (key == "categories" or key == "dungeon") then Update() end
    end
end

function JourneyHints.PageChanged(source)
    if not events or Questie.db.global.journeyHint == "done" then return end
    if not source then
        page = nil
        Hide()
        return
    end
    if source.kind == "history" then
        JourneyHints.Advance("history")
    end
    page = source
    Update()
end

function JourneyHints.Interact(key)
    if showing == key then
        JourneyHints.Advance(key)
        Update()
    end
end

function JourneyHints.Initialize()
    if Questie.db.global.journeyHint == "done" then return end
    if not events then
        events = CreateFrame("Frame")
        events:SetScript("OnEvent", Update)
        minimap = Questie.minimapConfigIcon and Questie.minimapConfigIcon:GetMinimapButton("Questie")
        worldMap = Questie.WorldMap and Questie.WorldMap.Button
        local function RefreshEntry()
            if Questie.db.global.journeyHint == "entry" then Update() end
        end
        for _, button in pairs({minimap, worldMap}) do
            button:HookScript("OnShow", RefreshEntry)
            button:HookScript("OnHide", RefreshEntry)
        end
        if QuestieTutorialChooseObjectiveType then
            QuestieTutorialChooseObjectiveType:HookScript("OnHide", Update)
        end
    end
    events:RegisterEvent("PLAYER_REGEN_ENABLED")
    Update()
end

function JourneyHints.Replay()
    if InCombatLockdown() then return end
    Options:HideFrame()
    Questie.db.global.journeyHint = "entry"
    JourneyHints.Initialize()
    if not showing then Journey:OpenZone() end
end
