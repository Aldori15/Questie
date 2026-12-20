---@class QuestieInit
local QuestieInit = QuestieLoader:CreateModule("QuestieInit")
local _QuestieInit = QuestieInit.private

---@type ThreadLib
local ThreadLib = QuestieLoader:ImportModule("ThreadLib")
---@type QuestieProfiler
local QuestieProfiler = QuestieLoader:ImportModule("Profiler")

---@type QuestEventHandler
local QuestEventHandler = QuestieLoader:ImportModule("QuestEventHandler")
---@type l10n
local l10n = QuestieLoader:ImportModule("l10n")
---@type ZoneDB
local ZoneDB = QuestieLoader:ImportModule("ZoneDB")
---@type Migration
local Migration = QuestieLoader:ImportModule("Migration")
---@type QuestieProfessions
local QuestieProfessions = QuestieLoader:ImportModule("QuestieProfessions")
---@type QuestieTracker
local QuestieTracker = QuestieLoader:ImportModule("QuestieTracker")
---@type AutoRoute
local AutoRoute = QuestieLoader:ImportModule("AutoRoute")
---@type QuestieMap
local QuestieMap = QuestieLoader:ImportModule("QuestieMap")
---@type InstanceLocations
local InstanceLocations = QuestieLoader:ImportModule("InstanceLocations")
---@type QuestieLib
local QuestieLib = QuestieLoader:ImportModule("QuestieLib")
---@type QuestiePlayer
local QuestiePlayer = QuestieLoader:ImportModule("QuestiePlayer")
---@type QuestieDB
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
---@type Cleanup
local QuestieCleanup = QuestieLoader:ImportModule("Cleanup")
---@type DBCompiler
local QuestieDBCompiler = QuestieLoader:ImportModule("DBCompiler")
---@type QuestieCorrections
local QuestieCorrections = QuestieLoader:ImportModule("QuestieCorrections")
---@type QuestieMenu
local QuestieMenu = QuestieLoader:ImportModule("QuestieMenu")
---@type Townsfolk
local Townsfolk = QuestieLoader:ImportModule("Townsfolk")
---@type QuestieQuest
local QuestieQuest = QuestieLoader:ImportModule("QuestieQuest")
---@type IsleOfQuelDanas
local IsleOfQuelDanas = QuestieLoader:ImportModule("IsleOfQuelDanas")
---@type DailyQuests
local DailyQuests = QuestieLoader:ImportModule("DailyQuests")
---@type QuestieIconVisibility
local QuestieIconVisibility = QuestieLoader:ImportModule("QuestieIconVisibility")
---@type QuestieEventHandler
local QuestieEventHandler = QuestieLoader:ImportModule("QuestieEventHandler")
---@type QuestieEvent
local QuestieEvent = QuestieLoader:ImportModule("QuestieEvent")
---@type QuestieJourney
local QuestieJourney = QuestieLoader:ImportModule("QuestieJourney")
---@type HBDHooks
local HBDHooks = QuestieLoader:ImportModule("HBDHooks")
---@type ChatFilter
local ChatFilter = QuestieLoader:ImportModule("ChatFilter")
---@type QuestieShutUp
local QuestieShutUp = QuestieLoader:ImportModule("QuestieShutUp")
---@type Hooks
local Hooks = QuestieLoader:ImportModule("Hooks")
---@type QuestieValidateGameCache
local QuestieValidateGameCache = QuestieLoader:ImportModule("QuestieValidateGameCache")
---@type MinimapIcon
local MinimapIcon = QuestieLoader:ImportModule("MinimapIcon")
---@type QuestieComms
local QuestieComms = QuestieLoader:ImportModule("QuestieComms");
---@type CommsVisibility
local CommsVisibility = QuestieLoader:ImportModule("CommsVisibility")
---@type DailyQuestComms
local DailyQuestComms = QuestieLoader:ImportModule("DailyQuestComms")
---@type QuestiePlayerbots
local QuestiePlayerbots = QuestieLoader:ImportModule("QuestiePlayerbots")
---@type QuestieServer
local QuestieServer = QuestieLoader:ImportModule("QuestieServer")
---@type QuestieOptions
local QuestieOptions = QuestieLoader:ImportModule("QuestieOptions");
---@type QuestieCoords
local QuestieCoords = QuestieLoader:ImportModule("QuestieCoords");
---@type QuestieTooltips
local QuestieTooltips = QuestieLoader:ImportModule("QuestieTooltips");
---@type QuestieDBMIntegration
local QuestieDBMIntegration = QuestieLoader:ImportModule("QuestieDBMIntegration");
---@type TrackerQuestTimers
local TrackerQuestTimers = QuestieLoader:ImportModule("TrackerQuestTimers")
---@type QuestieCombatQueue
local QuestieCombatQueue = QuestieLoader:ImportModule("QuestieCombatQueue")
---@type QuestieSlash
local QuestieSlash = QuestieLoader:ImportModule("QuestieSlash")
---@type Tutorial
local Tutorial = QuestieLoader:ImportModule("Tutorial")
---@type WorldMapButton
local WorldMapButton = QuestieLoader:ImportModule("WorldMapButton")
---@type AvailableQuests
local AvailableQuests = QuestieLoader:ImportModule("AvailableQuests")
---@type QuestieAnnounce
local QuestieAnnounce = QuestieLoader:ImportModule("QuestieAnnounce")
---@type DropDB
local DropDB = QuestieLoader:ImportModule("DropDB")
---@type QuestLogCache
local QuestLogCache = QuestieLoader:ImportModule("QuestLogCache")
---@type QuestieStatus
local QuestieStatus = QuestieLoader:ImportModule("QuestieStatus")

--- COMPATIBILITY ---
local C_Timer = QuestieCompat.C_Timer

local coYield = coroutine.yield
local databaseCompiledThisInitialization = false
local startupFailed = false
local startupTicker, optionsTicker, groupSyncTicker
local startupComplete, optionsComplete = false, false

local compiledDatabaseKeys = {
    "npcBin", "npcPtrs", "questBin", "questPtrs", "objBin", "objPtrs", "itemBin", "itemPtrs",
}

local function HasCompleteCompiledDatabase(global)
    for _, key in ipairs(compiledDatabaseKeys) do
        local data = global[key]
        if type(data) ~= "string" or data == "" then
            return false
        end
    end
    return true
end

local function StopStartup(id, report)
    if startupFailed then return end
    startupFailed = true
    Questie.started = false
    databaseCompiledThisInitialization = false
    if startupTicker then startupTicker:Cancel(); startupTicker = nil end
    if optionsTicker then optionsTicker:Cancel(); optionsTicker = nil end
    if groupSyncTicker then groupSyncTicker:Cancel(); groupSyncTicker = nil end
    QuestieStatus.Clear("startup.initializing")
    QuestieStatus.Set(id, {
        severity = QuestieStatus.Severity.Error,
        message = "Questie could not start: %s",
        args = {tostring(report)},
        action = "Reload the UI. If the problem persists, report this error.",
    })
end

local function ClearInitializingStatus()
    if startupComplete and optionsComplete and not startupFailed then
        QuestieStatus.Clear("startup.initializing")
    end
end

local function OnOptionsInitialized(success, report)
    optionsTicker = nil
    if success == false then
        StopStartup("startup.options", report)
        return
    end
    optionsComplete = true
    ClearInitializingStatus()
end

local function loadFullDatabase()
    print("\124cFF4DDBFF [1/9] " .. l10n("Loading database") .. "...")

    QuestieInit:LoadBaseDB()

    print("\124cFF4DDBFF [2/9] " .. l10n("Applying database corrections") .. "...")

    coYield()
    QuestieCorrections:Initialize()

    print("\124cFF4DDBFF [3/9] " .. l10n("Initializing townsfolk") .. "...")
    coYield()
    Townsfolk.Initialize()

    print("\124cFF4DDBFF [4/9] " .. l10n("Initializing locale") .. "...")
    coYield()
    l10n:Initialize()

    print("\124cFF4DDBFF [5/9] " .. l10n("Optimizing waypoints") .. "...")
    coYield()
    QuestieCorrections:PreCompile()
end

---Run the validator
local function runValidator()
    for _, key in ipairs({"questData", "npcData", "objectData", "itemData"}) do
        local data = QuestieDB[key]
        if type(data) == "string" or (type(data) == "table" and data.__questieSourceChunks) then
            Questie.Error("Cannot run the validator on deferred source data, load database first")
            return false
        end
    end
    -- Run validator
    if Questie.db.profile.debugEnabled then
        local validationPassed = true
        coYield()
        print("Validating NPCs...")
        if not QuestieDBCompiler:ValidateNPCs() then validationPassed = false end
        coYield()
        print("Validating objects...")
        if not QuestieDBCompiler:ValidateObjects() then validationPassed = false end
        coYield()
        print("Validating items...")
        if not QuestieDBCompiler:ValidateItems() then validationPassed = false end
        coYield()
        print("Validating quests...")
        if not QuestieDBCompiler:ValidateQuests() then validationPassed = false end
        return validationPassed
    end
    return false
end

-- ********************************************************************************
-- Start of QuestieInit.Stages ******************************************************

-- stage worker functions. Most are coroutines.
QuestieInit.Stages = {}

QuestieInit.Stages[1] = function() -- run as a coroutine
    Questie.Debug(Questie.DEBUG_CRITICAL, "[QuestieInit:Stage1] Starting the real init.")

    --? This was moved here because the lag that it creates is much less noticable here, while still initalizing correctly.
    Questie.Debug(Questie.DEBUG_CRITICAL, "[QuestieInit:Stage1] Starting QuestieOptions.Initialize Thread.")
    MinimapIcon:Init()
    optionsTicker = ThreadLib.Thread(QuestieOptions.Initialize, 0, l10n("Error during initialization!"),
        OnOptionsInitialized, "QuestieOptions.Initialize")

    HBDHooks:Init()

    Questie:SetIcons()

    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage1] UI locale initializing.")
    if QUESTIE_LOCALES_OVERRIDE ~= nil then
        l10n:InitializeLocaleOverride()
    end

    -- Set proper locale. Either default to client Locale or override based on user.
    if Questie.db.global.questieLocaleDiff then
        l10n:SetUILocale(Questie.db.global.questieLocale);
    else
        if QUESTIE_LOCALES_OVERRIDE ~= nil then
            l10n:SetUILocale(QUESTIE_LOCALES_OVERRIDE.locale);
        else
            l10n:SetUILocale(GetLocale());
        end
    end

    QuestieShutUp:ToggleFilters(Questie.db.profile.questieShutUp)

    coYield()
    ZoneDB:Initialize()

    coYield()
    Migration:Migrate()

    IsleOfQuelDanas.Initialize() -- This has to happen before option init

    QuestieProfessions:Init()
    l10n:CompactTranslations()
    coYield()

    local dbCompiled = false

    local global = Questie.db.global
    if not global.dbIsCompiled
        or global.dbCompiledOnVersion ~= QuestieLib:GetAddonVersionString()
        or global.dbCompiledLang ~= l10n:GetUILocale()
        or global.dbCompiledSchemaVersion ~= QuestieDBCompiler.compiledSchemaVersion
        or not HasCompleteCompiledDatabase(global) then
        -- A partial or interrupted rebuild must be retried on the next startup.
        global.dbIsCompiled = false
        Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage1] DB compile beginning.")
        print("\124cFFAAEEFF" .. l10n("Questie DB has updated!") .. "\124r\124cFFFF6F22 " .. l10n("Data is being processed, this may take a few moments and cause some lag..."))
        loadFullDatabase()
        QuestieDBCompiler:Compile()
        dbCompiled = true
        databaseCompiledThisInitialization = true
        Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage1] DB compile completed.")
    else
        Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage1] Cached DB loading.")
        l10n:Initialize()
        Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage1] Localizations initialized.")
        coYield()
        QuestieCorrections:MinimalInit()
        Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage1] Cached DB loaded.")
    end

    -- The remaining init path no longer needs the source lookup blobs after database setup.
    QuestieCleanup:ClearLocalization()
    collectgarbage()

    local dbCompiledCount = Questie.db.global.dbCompiledCount

    -- The class file token returned by UnitClass is locale independent.
    local _, playerClass = UnitClass("player")
    if (not Questie.db.char.townsfolk) or (dbCompiledCount ~= Questie.db.char.townsfolkVersion) or (Questie.db.char.townsfolkClass ~= playerClass) then
        Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage1] Townsfolk building.")
        coYield()
        if Townsfolk:BuildCharacterTownsfolk() then
            Questie.db.char.townsfolkVersion = dbCompiledCount
        end
    end

    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage1] QuestieDB initializing.")
    coYield()
    QuestieDB:Initialize()
    Townsfolk.InitializePetFoodIndex(playerClass)

    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage1] Object name cache building.")
    l10n:BuildObjectNameCacheAsync()

    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage1] Tutorial initializing.")
    coYield()
    Tutorial.Initialize()

    --? Only run the validator on recompile if debug is enabled, otherwise it's a waste of time.
    if Questie.db.profile.debugEnabled and dbCompiled then
        if Questie.db.profile.skipValidation ~= true then
            Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage1] Validator running.")
            if runValidator() then
                print("\124cFF4DDBFF Load and Validation complete.")
            else
                Questie.Error("Load complete, but database validation failed.")
                QuestieStatus.Set("startup.database-validation", {
                    severity = QuestieStatus.Severity.Warning,
                    message = "Database validation reported problems.",
                    action = "Recompile the database. If the problem persists, report the validation errors.",
                })
            end
        else
            print("\124cFF4DDBFF Validation skipped, load complete.")
        end
    end

    QuestieCleanup:Run()
end

QuestieInit.Stages[2] = function()
    Questie.Debug(Questie.DEBUG_INFO, "[QuestieInit:Stage2] Stage 2 start.")
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage2] QuestiePlayer initializing.")
    QuestiePlayer:Initialize()
    coYield()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage2] QuestieJourney initializing.")
    QuestieJourney:Initialize()

    local keepWaiting = true
    -- We had users reporting that a quest did not reach a valid state in the game cache.
    -- In this case we still need to continue the initialization process, even though a specific quest might be bugged
    C_Timer.After(3, function()
        if keepWaiting then
            Questie.Debug(Questie.DEBUG_CRITICAL, "QuestieInit: Timeout waiting for Game Cache validation. Continuing.")
            keepWaiting = false
        end
    end)

    -- Continue to the next Init Stage once Game Cache's Questlog is good
    while (not QuestieValidateGameCache:IsCacheGood()) and keepWaiting do
        coYield()
    end
    keepWaiting = false
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage2] Game cache ready.")
end

QuestieInit.Stages[3] = function() -- run as a coroutine
    Questie.Debug(Questie.DEBUG_INFO, "[QuestieInit:Stage3] Stage 3 start.")

    -- register events that rely on questie being initialized
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage3] Late events registering.")
    QuestieEventHandler:RegisterLateEvents()

    -- ** OLD ** Questie:ContinueInit() ** START **
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage3] QuestieTooltips initializing.")
    QuestieTooltips:Initialize()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage3] DropDB initializing.")
    DropDB:Initialize()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage3] QuestieCoords initializing.")
    QuestieCoords:Initialize()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage3] Quest timers initializing.")
    TrackerQuestTimers:Initialize()
    coYield()

    if Questie.db.profile.dbmHUDEnable then
        Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage3] QuestieDBM initializing.")
        QuestieDBMIntegration:EnableHUD()
    end
    -- ** OLD ** Questie:ContinueInit() ** END **

    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage3] QuestieMap initializing.")
    QuestieMap:InitializeQueue()

    coYield()
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage3] QuestieQuest initializing.")
    QuestieQuest:Initialize()
    coYield()
    -- Seed the quest log baseline before live quest events are registered.
    local cacheMiss, _, questIdsChecked = QuestLogCache.CheckForChanges(nil)
    if cacheMiss then
        Questie.Debug(Questie.DEBUG_CRITICAL, "QuestieInit: Game Cache did not fill in time, waiting for valid cache.")
        questIdsChecked = QuestieInit.WaitForValidGameCache()
    end
    QuestEventHandler.InitQuestLogStates(questIdsChecked)
    coYield()
    QuestEventHandler:RegisterEvents()
    ChatFilter:RegisterEvents()
    coYield()
    QuestieQuest:GetAllQuestIdsNoObjectives()
    coYield()

    -- Full quest hydration yields and queues tracker work. Initialize the tracker and
    -- queue first so 335 does not discard or run that work against an uninitialized tracker.
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage3] QuestieTracker initializing.")
    QuestieTracker.Initialize()
    Hooks:HookQuestLogTitle()
    QuestieCombatQueue.Initialize()
    QuestieQuest:GetAllQuestIds()

    -- Defer optional startup work until the tracker has been hydrated.
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage3] Communications initializing.")
    CommsVisibility:Initialize()
    DailyQuestComms.Initialize()
    QuestieComms:Initialize()
    QuestiePlayerbots:Initialize()
    CommsVisibility:ScheduleSnapshot("INITIALIZE")
    coYield()

    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage3] Slash commands registering.")
    QuestieSlash.RegisterSlashCommands()

    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage3] World map button initializing.")
    WorldMapButton.Initialize()
    coYield()

    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage3] Instance locations initializing.")
    InstanceLocations.Initialize()
    coYield()

    QuestieAnnounce:InitializeLogoFilter()

    local dateToday = date("%y-%m-%d")

    if Questie.db.profile.showAQWarEffortQuests and ((not Questie.db.profile.aqWarningPrintDate) or (Questie.db.profile.aqWarningPrintDate < dateToday)) then
        Questie.db.profile.aqWarningPrintDate = dateToday
        C_Timer.After(2, function()
            print("|cffff0000-----------------------------|r")
            Questie:Print("|cffff0000The AQ War Effort quests are shown for you. If your server is done you can hide those quests in the General settings of Questie!|r");
            print("|cffff0000-----------------------------|r")
        end)
    end

    if Questie.db.profile.showScourgeInvasionQuests and ((not Questie.db.profile.scourgeInvasionWarningPrintDate) or (Questie.db.profile.scourgeInvasionWarningPrintDate < dateToday)) then
        Questie.db.profile.scourgeInvasionWarningPrintDate = dateToday
        C_Timer.After(2, function()
            print("|cffff0000-----------------------------|r")
            Questie:Print("|cffff0000The Scourge Invasion quests are shown for you. If the worldstate event is not active on your server, you can hide those quests in the Icon settings of Questie!|r");
            print("|cffff0000-----------------------------|r")
        end)
    end

    if Questie.db.profile.showSunsReachQuests and (not Questie.db.profile.isIsleOfQuelDanasPhaseReminderDisabled) then
        C_Timer.After(2, function()
            Questie:Print(l10n("Saved fallback phase for Isle of Quel'Danas: %s. Live server data takes precedence when available. Change the phase or disable this reminder under %s.",
                IsleOfQuelDanas.localizedPhaseNames[Questie.db.profile.isleOfQuelDanasPhase], l10n("Icons")))
        end)
    end

    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage3] QuestieMenu initializing.")
    coYield()
    QuestieMenu:OnLogin()

    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage3] DailyQuests initializing.")
    coYield()
    DailyQuests.Initialize()

    coYield()
    if Questie.db.profile.debugEnabled then
        QuestieLoader:PopulateGlobals()
    end

    if startupFailed then return end
    Questie.started = true
    QuestieLoader:ImportModule("JourneyHints").Initialize()
    QuestieQuest:ResumeLootedSpawns()
    AutoRoute.RestoreSavedWaypoint()
    AutoRoute.PruneRoute()
    AutoRoute.ScheduleUpdate(0.5)

    if QuestieIconVisibility:IsEnabledAnywhere("event") then
        Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage3] QuestieEvent initializing.")
        QuestieEvent.Initialize()
    end

    QuestieServer:Initialize()

    -- 3.3.5 can miss the emulated group join sync on login/reload while already in a party.
    -- Request a fresh quest log sync only after Questie is fully initialized.
    local syncTicker
    local attempts = 0
    syncTicker = C_Timer.NewTicker(0.5, function()
        attempts = attempts + 1

        local currentMembers = QuestieCompat.GetNumGroupMembers()

        if currentMembers > 0 then
            QuestiePlayer.numberOfGroupMembers = currentMembers
            Questie:SendMessage("QC_ID_REQUEST_FULL_QUESTLIST")
            syncTicker:Cancel()
        elseif attempts >= 10 then
            syncTicker:Cancel()
        end
    end)
    groupSyncTicker = syncTicker

    -- We only update this if Questie fully loads to make sure we don't update it on crashes/fast reloads
    QuestieLib.UpdateLastKnownDailyReset()

    -- We do this last because it will run for a while and we don't want to block the rest of the init
    Questie.Debug(Questie.DEBUG_DEVELOP, "[QuestieInit:Stage3] Drawing available quests.")
    coYield()
    AvailableQuests.CalculateAndDrawAll(function(success, report)
        if success == false then StopStartup("startup.available-quests", report) end
    end)

    Questie.Debug(Questie.DEBUG_INFO, "[QuestieInit:Stage3] Questie init done.")
end

-- End of QuestieInit.Stages ******************************************************
-- ********************************************************************************



--- We really want to wait for the cache to be filled before we continue.
--- Other addons can interfere with the cache and we need to make sure it's correct.
---@return table<number, boolean>|nil
function QuestieInit.WaitForValidGameCache()
    local doWait = true
    local retries = 0
    local questIdsChecked

    local timer
    timer = C_Timer.NewTicker(1, function()
        local cacheMiss, _, newQuestIdsChecked = QuestLogCache.CheckForChanges(nil)
        if (not cacheMiss) or retries >= 3 then
            if retries == 3 then
                Questie.Debug(Questie.DEBUG_CRITICAL, "QuestieInit: Game Cache did not become valid in 3 seconds, continuing with initialization.")
            end
            doWait = false
            timer:Cancel()
        end
        questIdsChecked = newQuestIdsChecked
        retries = retries + 1
    end)

    while doWait do
        coYield()
    end

    return questIdsChecked
end

function QuestieInit:LoadDatabase(key)
    local source = QuestieDB[key]
    if not source then
        error("Missing base database " .. tostring(key) ..
            "; check earlier Lua errors while loading Database/AzerothCore files", 0)
    end
    local sources
    if type(source) == "string" then
        sources = {source} -- Support the inherited single-source format as well.
    elseif type(source) == "table" and source.__questieSourceChunks == true and #source > 0 then
        sources = source
    else
        error("Invalid base database source for " .. tostring(key), 0)
    end

    local data = {}
    QuestieDB[key] = data
    for index, chunkSource in ipairs(sources) do
        coYield()
        local func, err = loadstring(chunkSource, "@QuestieDB/" .. key .. "/chunk-" .. index)
        if (not func) then
            error("Failed to load database " .. tostring(key) .. " chunk " .. index .. ": " .. tostring(err), 0)
        end
        coYield()
        local rows = func()
        if type(rows) ~= "table" then
            error("Invalid database result for " .. tostring(key) .. " chunk " .. index, 0)
        end
        for id, row in pairs(rows) do
            if data[id] ~= nil then
                error("Duplicate record " .. tostring(id) .. " in database " .. tostring(key), 0)
            end
            data[id] = row
        end
        sources[index] = nil -- Release each source after compiling its records.
    end
end

function QuestieInit:LoadBaseDB()
    QuestieInit:LoadDatabase("npcData")
    QuestieInit:LoadDatabase("objectData")
    QuestieInit:LoadDatabase("questData")
    QuestieInit:LoadDatabase("itemData")
end

function _QuestieInit.StartStageCoroutine()
    for i = 1, #QuestieInit.Stages do
        if startupFailed then return end
        QuestieInit.Stages[i]()
        Questie.Debug(Questie.DEBUG_INFO, "[QuestieInit:StartStageCoroutine] Stage " .. i .. " done.")
    end
end

function _QuestieInit.OnInitializationComplete(success, report)
    startupTicker = nil
    if success == false then
        StopStartup("startup.login", report)
        return
    end
    if startupFailed then return end
    startupComplete = true
    ClearInitializingStatus()
    if Questie.db.profile.debugEnabled then
        local unresolvedImports = QuestieLoader:GetUnresolvedModuleImports()
        if #unresolvedImports > 0 then
            Questie.Debug(Questie.DEBUG_CRITICAL, "[QuestieLoader] Modules imported without declarations:", table.concat(unresolvedImports, ", "))
        end
    end

    -- Compat.HBD installs its minimap OnUpdate script only after pins exist. A startup session begins before
    -- that, so refresh once after initialization to include the late frame script and any late module methods.
    if QuestieProfiler.active then
        local refreshed, refreshResult = pcall(QuestieProfiler.RefreshHooks, QuestieProfiler)
        if not refreshed or refreshResult ~= true then
            Questie.Error("QuestieProfiler failed to refresh hooks after initialization", refreshResult)
        end
    end

    if not databaseCompiledThisInitialization then return end
    databaseCompiledThisInitialization = false

    -- ThreadLib still holds the completed coroutine while invoking its callback.
    -- Defer one frame so that the coroutine and its temporary compile data can be collected too.
    C_Timer.After(0, function()
        collectgarbage("collect")
    end)
end

-- called by the PLAYER_LOGIN event handler
function QuestieInit:Init()
    if startupFailed then return end
    databaseCompiledThisInitialization = false
    startupComplete, optionsComplete = false, false
    QuestieStatus.Set("startup.initializing", {severity = QuestieStatus.Severity.Info, message = "Initializing Questie..."})
    startupTicker = ThreadLib.Thread(_QuestieInit.StartStageCoroutine, Questie.db.profile.initDelay or 0,
        l10n("Error during initialization!"), _QuestieInit.OnInitializationComplete, "QuestieInit.StartStageCoroutine")

    if Questie.db.profile.trackerEnabled then
        -- This needs to be called ASAP otherwise tracked Achievements in the Blizzard WatchFrame shows upon login
        local WatchFrame = QuestTimerFrame or WatchFrame

        -- Classic WotLK
        WatchFrame:Hide()
    end
end
