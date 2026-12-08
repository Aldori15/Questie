---@class Migration
local Migration = QuestieLoader:CreateModule("Migration")
---@type l10n
local l10n = QuestieLoader:ImportModule("l10n")
---@type QuestieIconVisibility
local QuestieIconVisibility = QuestieLoader:ImportModule("QuestieIconVisibility")

local formerTrackerSorts = {
    byZone = {"alphabetical", "level"},
    byZonePlayerProximity = {"proximity", "proximity"},
    byZonePlayerProximityReversed = {"proximity", "proximity", true, true},
    byLevel = {"none", "level"},
    byLevelReversed = {"none", "level", false, true},
    byComplete = {"none", "complete"},
    byCompleteReversed = {"none", "complete", false, true},
    byLatest = {"none", "latest"},
    byLatestReversed = {"none", "latest", false, true},
    byProximity = {"none", "proximity"},
    byProximityReversed = {"none", "proximity", false, true},
}

function Migration.MigrateTrackerSorting()
    local profile = Questie.db.profile
    local sorts = formerTrackerSorts[profile.trackerSortObjectives]
    if sorts then
        profile.trackerZoneSort = sorts[1]
        profile.trackerQuestSort = sorts[2]
        profile.trackerZoneSortReversed = sorts[3] or false
        profile.trackerQuestSortReversed = sorts[4] or false
    end
    profile.trackerSortObjectives = nil
end

function Migration.MigrateDebugPrint(db)
    if db.global.debugPrintMigrated then return end
    for _, profile in pairs(db.profiles) do
        if not profile.debugEnabledPrint then profile.debugLevel = 0 end
        profile.debugEnabledPrint = nil
    end
    db.global.debugPrintMigrated = true
end

function Migration.MigrateQuestIdSettings(profile)
    if profile.enableTooltipsQuestID then
        profile.showTooltipQuestID = true
        profile.showTrackerQuestID = true
    end
    profile.enableTooltipsQuestID = nil
end

-- add functions to this table to migrate users who have not yet run said function.
-- make sure to always add to the end of the table as it runs first to last
local migrationFunctions = {
    [1] = function() end,
    [2] = function() end,
    [3] = function() end,
    [4] = function() end,
    [5] = function()
        Questie.db.profile.enableTooltipsNextInChain = true
    end,
    [6] = function()
        -- Migrate users from the old default (0.03) to the new default (0.01)
        -- without overriding custom values.
        local initDelay = Questie.db.profile.initDelay
        if (initDelay == nil) or (initDelay > 0.029 and initDelay < 0.031) then
            Questie.db.profile.initDelay = 0.01
        end
    end,
    [7] = function()
        local alpha = Questie.db.profile.trackerBackdropAlpha or 1
        Questie.db.profile.trackerBackdropColor = {r = 0, g = 0, b = 0, a = alpha}
        Questie.db.profile.trackerBackdropAlpha = nil
    end,
    [8] = function()
        Questie.db.profile.alwaysGlowMinimap = true
    end,
    [9] = function()
        Questie.db.profile.trackerDisableHoverFade = false
    end,
    [10] = function()
        Questie.db.global = Questie.db.global or {}
        Questie.db.global.unavailableQuestsDeterminedByTalking = Questie.db.global.unavailableQuestsDeterminedByTalking or {}
        ---@type table<string, number>
        Questie.db.global.lastKnownDailyReset = {}
    end,
    [11] = function()
        Questie.db.profile.questAnnounceIncompleteBreadcrumb = true
    end,
    [12] = function()
        Questie.db.profile.trackerWidthRatio = 0.20
    end,
    [13] = function()
        Questie.db.profile.enableTooltipDroprates = true
    end,
    [14] = function()
        local _, playerClass = UnitClass("player")
        if playerClass == "ROGUE" and Questie.db.profile.townsfolkConfig["Reagents"] then
            Questie.db.profile.townsfolkConfig["Reagents"] = false
            Questie.db.profile.townsfolkConfig["Poisons"] = true
        else
            Questie.db.profile.townsfolkConfig["Poisons"] = false
        end
    end,
    [15] = function()
        local previousVersion = Questie.db.profile.migrationVersion or 0
        if previousVersion == 0 then return end

        local previousHideInDungeons = Questie.db.profile.hideTrackerInDungeons

        Questie.db.profile.minimizeTrackerInCombat = false
        Questie.db.profile.minimizeTrackerInDungeons = previousHideInDungeons
        Questie.db.profile.hideTrackerInCombat = false
        Questie.db.profile.hideTrackerInDungeons = false
    end,
    [16] = function()
        Questie.db.profile.globalTownsfolkScale = 0.6
        Questie.db.profile.globalMiniMapTownsfolkScale = 0.7
    end,
    [17] = function()
        local autoAccept = Questie.db.profile.autoAccept
        if type(autoAccept) ~= "table" then
            autoAccept = {}
            Questie.db.profile.autoAccept = autoAccept
        end

        if Questie.db.profile.autoaccept ~= nil then
            autoAccept.enabled = Questie.db.profile.autoaccept
            Questie.db.profile.autoaccept = nil
        elseif autoAccept.enabled == nil then
            autoAccept.enabled = false
        end

        if Questie.db.profile.acceptTrivial ~= nil then
            autoAccept.trivial = Questie.db.profile.acceptTrivial
            Questie.db.profile.acceptTrivial = nil
        elseif autoAccept.trivial == nil then
            autoAccept.trivial = false
        end

        if autoAccept.repeatable == nil then
            autoAccept.repeatable = true
        end

        if autoAccept.pvp == nil then
            autoAccept.pvp = true
        end

        if Questie.db.profile.autoreject_battleground ~= nil then
            autoAccept.rejectSharedInBattleground = Questie.db.profile.autoreject_battleground
            Questie.db.profile.autoreject_battleground = nil
        elseif autoAccept.rejectSharedInBattleground == nil then
            autoAccept.rejectSharedInBattleground = false
        end
    end,
    [18] = function()
        Questie.db.profile.questObjectiveColors = true
        Questie.db.profile.questMinimapObjectiveColors = true
    end,
    [19] = function()
        Questie.db.profile.townsfolkConfig = Questie.db.profile.townsfolkConfig or {}
        Questie.db.profile.townsfolkConfig["Meeting Stones"] = false
    end,
    [20] = function()
        Questie.db.profile.clusterLevelHotzone = nil
        Questie.db.profile.objectiveFilterDistance = 2
    end,
    [21] = function()
        if Questie.db.profile.trackerFontOutline == "None" then
            Questie.db.profile.trackerFontOutline = ""
        end
    end,
    [22] = function()
        Questie.db.profile.trimObjectiveText = true
    end,
    [23] = function()
        QuestieIconVisibility:MigrateProfile(Questie.db.profile)
    end,
    [24] = function()
        Questie.db.profile.showQuestXpAtMaxLevel = false
    end,
    [25] = function()
        Questie.db.profile.autoAccept.abandonBreadcrumbFollowup = false
    end,
    [26] = function()
        Questie.db.profile.showPartyQuestObjectives = true
    end,
    [27] = function()
        local outline = Questie.db.profile.trackerFontOutline
        if outline == "None" then
            Questie.db.profile.trackerFontOutline = ""
        elseif outline == "Outline" then
            Questie.db.profile.trackerFontOutline = "OUTLINE"
        elseif outline == "Monochrome" then
            Questie.db.profile.trackerFontOutline = "MONOCHROME"
        elseif outline ~= "" and outline ~= "OUTLINE" and outline ~= "MONOCHROME" then
            Questie.db.profile.trackerFontOutline = ""
        end
    end,
    [28] = function()
        Questie.db.profile.enableTooltipsBreadcrumbQuests = false
    end,
    [29] = function()
        Questie.db.profile.mapCoordinatesEnabled = false
        Questie.db.profile.showManualTooltipCoordinates = false
    end,
    [30] = function()
        Questie.db.global.lastDailyRequestDate = nil
        Questie.db.global.lastDailyRequestResetTime = nil
    end,
    [31] = function()
        local previousMinimizeInInstances = Questie.db.profile.minimizeTrackerInDungeons
        local previousHideInInstances = Questie.db.profile.hideTrackerInDungeons

        Questie.db.profile.minimizeTrackerInInstances = previousMinimizeInInstances
        Questie.db.profile.hideTrackerInInstances = previousHideInInstances
        Questie.db.profile.minimizeTrackerInDungeons = nil
        Questie.db.profile.hideTrackerInDungeons = nil
    end,
    [32] = function()
        if Questie.db.profile.showWaypointLines == false then
            Questie.db.profile.waypointMinimapEnabled = false
        end
    end,
    [33] = function()
        Questie.db.profile.showBlizzardQuestTimer = nil
    end,
    [34] = function()
        Questie.db.profile.questAnnounceChannel = "disabled"
    end,
    [35] = function()
        Questie.db.profile.trimObjectiveText = nil
    end,
    [36] = function()
        local profile = Questie.db.profile
        local untrack = profile.trackerbindUntrack
        -- Untrack wins over opening the log on both quest and achievement rows.
        if untrack and untrack ~= "disabled" and profile.trackerbindOpenQuestLog == untrack then
            profile.trackerbindOpenQuestLog = "disabled"
        end
    end,
    [37] = Migration.MigrateTrackerSorting,
}

function Migration:Migrate()
    if not Questie.db.profile.migrationVersion then
        Questie.db.profile.migrationVersion = 0
    end

    local currentVersion = Questie.db.profile.migrationVersion
    local targetVersion = table.getn(migrationFunctions)

    if currentVersion == targetVersion then
        Questie.Debug(Questie.DEBUG_DEVELOP, "[Migration] Nothing to migrate. Already on latest version:", targetVersion)
        return
    end

    Questie.Debug(Questie.DEBUG_DEVELOP, "[Migration] Starting Questie migration for targetVersion", targetVersion)

    while currentVersion < targetVersion do
        currentVersion = currentVersion + 1
        migrationFunctions[currentVersion]()
    end

    Questie.db.profile.migrationVersion = currentVersion
end
