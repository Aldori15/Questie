-- Run from the addon root with Lua 5.1 or 5.2+.
-- Load the owning modules whole; exercise their registered callbacks without Compat startup patching.
local function equal(actual, expected, label)
    assert(actual == expected, label .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
local function read(path)
    local file = assert(io.open(path, "r"))
    local source = file:read("*a")
    file:close()
    return source
end
local env = setmetatable({}, {__index = _G})
env._G = env
env.unpack, env.tinsert = unpack or table.unpack, table.insert
local function loadModule(path)
    local source = read(path)
    local chunk
    if setfenv then
        chunk = setfenv(assert(loadstring(source, "@" .. path)), env)
    else
        chunk = assert(load(source, "@" .. path, "t", env))
    end
    chunk()
end
local function noop() end
local function forbidden() error("obsolete options callback used") end
local profile = {enabled = true, enableMapIcons = true, debugEnabled = false,
    initDelay = 0.01, useQuestieLinks = false, resetDailyQuests = true, weeklyResetDay = 4}
local char = {dailyQuests = {[101] = true}, weeklyQuests = {[102] = true}}
env.Questie = {db = {profile = profile, char = char, global = {}}, Debug = noop,
    LOWLEVEL_NONE = 1, LOWLEVEL_ALL = 2, LOWLEVEL_OFFSET = 3, LOWLEVEL_RANGE = 4,
    icons = setmetatable({}, {__index = function(_, key) return "icon/" .. key end})}
env.StaticPopupDialogs, env.UISpecialFrames = {}, {}
env.CANCEL, env.YES, env.NO = "Cancel", "Yes", "No"
env.GetExpansionLevel = function() return 2 end
local popups, reloads, cvar = 0, 0, "0"
env.ReloadUI = function() reloads = reloads + 1 end
env.StaticPopup_Show = function(name)
    equal(name, "QUESTIE_RELOAD", "reload prompt")
    assert(env.StaticPopupDialogs[name], "popup must be registered before settings are used")
    popups = popups + 1
end
env.GetCVar = function(name)
    equal(name, "questFadingDisable", "native instant-text CVar")
    return cvar
end
env.SetCVar = function(name, value)
    equal(name, "questFadingDisable", "native instant-text CVar")
    equal(type(value), "string", "native CVar value type")
    equal(env.QUEST_FADING_DISABLE, value, "global agrees with CVar")
    cvar = value
end
local visibilityCalls, manualVisibilityCalls = 0, 0
env.QuestieCompat = {C_Timer = {}, CALENDAR_WEEKDAY_NAMES = {
    "Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"},
    ClearExplorationCache = forbidden}
loadModule("Modules/Libs/QuestieLoader.lua")
local loader = env.QuestieLoader
local quest = loader:CreateModule("QuestieQuest")
quest.ToggleNotes = forbidden
local visibility = loader:CreateModule("MapIconVisibility")
visibility.RefreshManualIconVisibility = function()
    manualVisibilityCalls = manualVisibilityCalls + 1
end
visibility.RefreshQuestIconVisibility = function()
    visibilityCalls = visibilityCalls + 1
end
loader:CreateModule("QuestieNameplate").HideCurrentFrames = forbidden
loader:CreateModule("QuestieOptionsDefaults").Load = function() return {profile = {}} end
loadModule("Modules/Options/QuestieOptionsUtils.lua")
local l10n = loader:CreateModule("l10n")
setmetatable(l10n, {__call = function(_, value) return value end})

local registered, engineInitialized
env.PlaySound, env.InCombatLockdown = noop, function() return false end
loader:CreateModule("QuestieJourney").IsShown = function() return false end
env.CreateFrame = forbidden
local libraries = {
    ["AceGUI-3.0"] = {Create = forbidden},
    ["AceConfigDialog-3.0"] = {AddToBlizOptions = forbidden, SetDefaultSize = forbidden, Open = forbidden},
    ["AceConfig-3.0"] = {RegisterOptionsTable = function(_, name, options)
        equal(name, "Questie", "registered options name")
        assert(options.args.advanced_tab.args.initDelay, "settings exist at registration")
        registered = options
    end},
    ["AceDBOptions-3.0"] = {GetOptionsTable = function() return {type = "group", args = {}} end},
    ["AceConfigRegistry-3.0"] = {GetOptionsTable = forbidden},
    ["LibSharedMedia-3.0"] = {MediaType = {SOUND = "sound"}, List = function() return {} end},
}
env.LibStub = function(name) return assert(libraries[name], "unexpected library: " .. name) end
loader:CreateModule("QuestieOptionsEngine").Initialize = function(_, schema)
    equal(schema, registered, "standalone engine receives the registered source schema")
    equal(env.QuestieConfigFrame, nil, "initialization does not create a legacy settings window")
    engineInitialized = true
end
local engineCalls = {toggle = 0, hide = 0, refresh = 0}
local engine = loader:ImportModule("QuestieOptionsEngine")
engine.ToggleConfigWindow = function() engineCalls.toggle = engineCalls.toggle + 1 end
engine.HideFrame = function() engineCalls.hide = engineCalls.hide + 1 end
engine.RefreshIfShown = function() engineCalls.refresh = engineCalls.refresh + 1 end
loadModule("Modules/Options/QuestieOptions.lua")
local options = loader:ImportModule("QuestieOptions")
local initialize = options.Initialize
-- Follow the TOC order for the tabs involved in this refactor.
loadModule("Modules/Options/AdvancedTab/QuestieOptionsAdvanced.lua")
loadModule("Modules/Options/AutoTab/QuestieOptionsAuto.lua")
loadModule("Modules/Options/GeneralTab/QuestieOptionsGeneral.lua")
loadModule("Modules/Options/IconsTab/QuestieOptionsIcons.lua")
loadModule("Modules/Options/NameplateTab/QuestieOptionsNameplate.lua")
for _, tab in ipairs({"map", "tracker"}) do
    options.tabs[tab] = {Initialize = function() return {type = "group", args = {}} end}
end
local initialization = coroutine.create(function() options:Initialize() end)
while coroutine.status(initialization) ~= "dead" do
    local ok, message = coroutine.resume(initialization)
    assert(ok, message)
end
assert(engineInitialized, "standalone settings engine initializes with the existing options")
equal(options.Initialize, initialize, "initialization method is not replaced")
equal(env.QuestieConfigFrame, nil, "no legacy settings frame is published")
equal(next(env.UISpecialFrames), nil, "controller does not register an obsolete Escape frame")
equal(options.OpenOldConfigWindow, nil, "obsolete settings command method is absent")

local interface = registered.args.general_tab.args.interface_options_group.args
equal(interface.replayJourneyTutorial.width, 1.2, "compact tutorial button in Interface Options")
local instant = interface.instantQuest
local nameplate = registered.args.nameplate_tab.args.nameplate_options_group.args.nameplateEnabled
local unexplored = registered.args.icons_tab.args.map_settings_group.args.hideUnexploredMapIconsToggle
local advanced = registered.args.advanced_tab.args
local tests = 1
do
    local auto = registered.args.auto_tab.args
    local npcRules = auto.npcrules_group
    local dungeon = npcRules.args.npc_dungeonquests
    equal(npcRules.disabled(), true, "NPC rules depend on Auto Accept")
    auto.autoaccept.set(nil, true)
    equal(npcRules.disabled(), false, "NPC rules are available when Auto Accept is enabled")
    equal(dungeon.disabled, nil, "Dungeon/Raid Quests is editable")
    equal(dungeon.get(), true, "Dungeon/Raid Quests defaults to enabled")
    dungeon.set(nil, false)
    equal(profile.autoAccept.dungeon, false, "Dungeon/Raid Quests saves to the active profile")
    equal(dungeon.get(), false, "Dungeon/Raid Quests reads the saved value")
    tests = tests + 1
end
do
    local journeyRefreshes, trackerRefreshes = 0, 0
    loader:ImportModule("QuestieJourney").RefreshDisplay = function() journeyRefreshes = journeyRefreshes + 1 end
    loader:ImportModule("QuestieTracker").Update = function(_, force)
        equal(force, true, "changing tracker IDs forces a redraw")
        trackerRefreshes = trackerRefreshes + 1
    end
    local ids = advanced.showIDs.args
    local questIds = ids.quest.args
    equal(ids.spell.args.journey, nil, "spell IDs only have a tooltip control")
    equal(ids.item.args.tracker, nil, "item IDs do not have a tracker control")
    profile.enableTooltips = false
    equal(questIds.tooltip.disabled(), true, "tooltip IDs depend on tooltips being enabled")
    equal(questIds.journey.disabled(), false, "Journey IDs can be set independently of tooltips")
    equal(questIds.tracker.disabled(), false, "tracker IDs can be set independently of tooltips")
    profile.enableTooltips = true
    questIds.tooltip.set(nil, true)
    questIds.journey.set(nil, false)
    questIds.tracker.set(nil, false)
    equal(questIds.tooltip.get(), true, "quest tooltip IDs are enabled on their own")
    equal(questIds.journey.get(), false, "quest Journey IDs remain off")
    equal(questIds.tracker.get(), false, "quest tracker IDs remain off")
    ids.npc.args.tooltip.set(nil, true)
    ids.npc.args.journey.set(nil, false)
    equal(ids.npc.args.tooltip.get(), true, "NPC tooltip IDs are enabled on their own")
    equal(ids.npc.args.journey.get(), false, "NPC Journey IDs remain off")
    equal(journeyRefreshes, 2, "only Journey changes refresh Journey")
    equal(trackerRefreshes, 1, "only tracker changes refresh the tracker")
    tests = tests + 1
end
for _, value in ipairs({true, false}) do
    instant.set({}, value)
    equal(cvar, value and "1" or "0", "instant-text state")
    equal(instant.get(), value, "instant-text getter")
    local prompts = popups
    nameplate.set({"nameplateEnabled"}, value)
    equal(profile.nameplateEnabled, value, "nameplate setting persisted")
    equal(nameplate.get({"nameplateEnabled"}), value, "nameplate getter")
    equal(popups, prompts + 1, "nameplate change prompts for reload")
    unexplored.set({}, value)
    equal(profile.hideUnexploredMapIcons, value, "unexplored setting persisted")
    equal(unexplored.get(), value, "unexplored getter")
    equal(profile.enabled, true, "visibility change does not disable Questie")
    tests = tests + 1
end
equal(visibilityCalls, 2, "both visibility changes refreshed")
equal(manualVisibilityCalls, 2, "both visibility changes refreshed manual pins")

equal(advanced.initDelay.get({"initDelay"}), 0.1, "init-delay display units")
advanced.initDelay.set({"initDelay"}, 0.7)
assert(math.abs(profile.initDelay - 0.07) < 0.000001, "init-delay saved units")
equal(advanced.initDelay.hidden(), true, "init-delay hidden without debugging")
profile.debugEnabled = true
equal(advanced.initDelay.hidden(), false, "init-delay visible with debugging")
tests = tests + 1

for _, value in ipairs({true, false}) do
    local prompts = popups
    advanced.useQuestieLinks.set({"useQuestieLinks"}, value)
    equal(advanced.useQuestieLinks.get({"useQuestieLinks"}), value, "link setting persisted")
    equal(popups, prompts + 1, "link change prompts for reload")

    profile.dailyResetTime, char.dailyResetTime = 111, 222
    prompts = popups
    advanced.resetDailyQuests.set({"resetDailyQuests"}, value)
    equal(advanced.resetDailyQuests.get({"resetDailyQuests"}), value, "daily-reset setting persisted")
    equal(profile.dailyResetTime, nil, "profile daily timestamp invalidated")
    equal(char.dailyResetTime, 222, "character daily timestamp preserved")
    equal(popups, prompts + 1, "daily-reset change prompts for reload")
    equal(advanced.weeklyResetDay.disabled(), not value, "weekly setting depends on daily reset")
    tests = tests + 1
end

equal(advanced.weeklyResetDay.values, env.QuestieCompat.CALENDAR_WEEKDAY_NAMES, "weekday labels")
profile.weeklyResetTime, char.weeklyResetTime = 333, 444
local prompts = popups
advanced.weeklyResetDay.set({"weeklyResetDay"}, 7)
equal(advanced.weeklyResetDay.get({"weeklyResetDay"}), 7, "weekly day persisted")
equal(profile.weeklyResetTime, nil, "profile weekly timestamp invalidated")
equal(char.weeklyResetTime, nil, "character weekly timestamp invalidated")
equal(popups, prompts + 1, "weekly change prompts for reload")
equal(char.dailyQuests[101], true, "daily quest history preserved")
equal(char.weeklyQuests[102], true, "weekly quest history preserved")
tests = tests + 1

local edgeToggle = registered.args.icons_tab.args.minimap_settings_group.args.floatIconsOnMinimapEdge
env.InCombatLockdown = function() return false end
local prompts = popups
edgeToggle.set({"floatIconsOnMinimapEdge"}, false)
equal(profile.floatIconsOnMinimapEdge, false, "minimap edge setting persisted")
equal(popups, prompts + 1, "minimap edge change prompts for reload")
equal(reloads, 0, "minimap edge change waits for confirmation")
tests = tests + 1

local popup = env.StaticPopupDialogs.QUESTIE_RELOAD
popup.OnAccept()
equal(reloads, 1, "accepting reload prompt reloads UI")
local strata
popup.OnShow({SetFrameStrata = function(_, value) strata = value end})
equal(strata, "TOOLTIP", "reload prompt remains above other windows")
equal(popup.timeout, 0, "reload prompt does not expire")
equal(popup.hideOnEscape, true, "reload prompt can be dismissed")
tests = tests + 1
options:OpenConfigWindow()
equal(engineCalls.toggle, 1, "default options entry opens the standalone engine")
options:RefreshIfShown()
equal(engineCalls.refresh, 1, "profile refresh reaches standalone settings")
options:HideFrame()
equal(engineCalls.hide, 1, "shared hide closes standalone settings")
equal(env.QuestieConfigFrame, nil, "entry points never allocate a second settings window")
tests = tests + 1
env.string = setmetatable({trim = function(value) return value:match("^%s*(.-)%s*$") end}, {__index = string})
local messages, commands = {}, {}
env.print = function(message) messages[#messages + 1] = message end
env.Questie.Colorize = function(_, value) return value end
env.Questie.RegisterChatCommand = function(_, command, callback) commands[command] = callback end
loadModule("Modules/QuestieSlash.lua")
local slash = loader:ImportModule("QuestieSlash")
slash.RegisterSlashCommands()
equal(commands.questie, slash.HandleCommands, "primary slash command uses the real dispatcher")
local before = engineCalls.toggle
commands.questie("")
commands.questie("options")
equal(engineCalls.toggle, before + 2, "both settings slash commands reach the standalone engine")
commands.questie("oldoptions")
equal(engineCalls.toggle, before + 2, "removed settings command does not open a window")
equal(#messages, 1, "removed settings command reports invalid input")
assert(messages[1]:find("Invalid command", 1, true), "removed settings command follows normal invalid-command handling")
equal(env.QuestieConfigFrame, nil, "slash commands never allocate the obsolete settings frame")
tests = tests + 1
do
    local combat, poi, checked, enabled, queued, hints = false, nil, nil, nil, nil, 0
    local buttons = {}
    env.GetCVar = function(name) assert(name == "questPOI"); return poi end
    env.SetCVar = function(name, value) assert(name == "questPOI"); poi = value end
    env.InCombatLockdown = function() return combat end
    env.WorldMapQuestShowObjectives = {SetChecked = function(_, value) checked = value end}
    env.Questie.SetIcons, quest.SmoothReset = noop, noop
    loader:ImportModule("QuestieIconVisibility").SetBoth = function(_, kind, value)
        assert(kind == "objective")
        enabled = value
    end
    loader:ImportModule("QuestieCombatQueue").Queue = function(_, callback) queued = callback end
    loader:ImportModule("JourneyHints").Initialize = function() hints = hints + 1 end
    loader:ImportModule("QuestieLib").AddonPath = ""
    local engine = loader:ImportModule("QuestieOptionsEngine")
    engine.StyleActionButton = function(_, action) action.frame.styled = true end
    engine.SetActionButtonSelected = function(_, action, value) action.frame.selected = value end
    env.UIParent = {GetWidth = function() return 640 end, GetHeight = function() return 480 end}
    env.CreateFrame = function(kind, name)
        local f = setmetatable({shown = true}, {__index = function() return noop end})
        function f:SetScript(event, fn) self[event] = fn end
        function f:SetSize(w, h) self.w, self.h = w, h end
        function f:GetWidth() return self.w end
        function f:GetHeight() return self.h end
        function f:SetScale(value) self.scale = value end
        function f:CreateFontString() return {SetPoint = noop, SetText = noop, SetWidth = noop, GetStringHeight = function() return 20 end} end
        function f:SetNormalTexture(path) self.texture = path end
        function f:Hide() self.shown = false end
        function f:Show() self.shown = true end
        if name then env[name] = f end
        if kind == "Button" then buttons[#buttons + 1] = f end
        return f
    end
    loadModule("Modules/Tutorial/ChooseObjectiveType.lua")
    loadModule("Modules/Tutorial/Tutorial.lua")
    local tutorial = loader:ImportModule("Tutorial")
    tutorial.Initialize()
    assert(#buttons == 0 and hints == 1, "no chooser without questPOI")
    poi, combat = "0", true
    tutorial.Initialize()
    assert(queued and #buttons == 0 and hints == 1, "defer both tutorials during combat")
    combat = false
    queued()
    local frame = env.QuestieTutorialChooseObjectiveType
    assert(frame.scale < 1 and #buttons == 6 and hints == 2)
    combat = true
    frame:OnEvent("PLAYER_REGEN_DISABLED")
    buttons[2].OnClick()
    assert(not frame.shown and not env.Questie.db.global.tutorialObjectiveTypeChosen)
    combat = false
    frame:OnEvent("PLAYER_REGEN_ENABLED")
    assert(frame.shown)
    for i, theme in ipairs({"questie", "pfquest", "blizzard"}) do
        local button, preview = buttons[i * 2 - 1], buttons[i * 2]
        assert(button.styled and preview.texture:match("%.blp$"))
        preview.OnEnter()
        assert(button.selected)
        preview.OnLeave()
        assert(not button.selected)
        for _, target in ipairs({button, preview}) do
            frame:Show()
            env.Questie.db.global.tutorialObjectiveTypeChosen = nil
            poi = theme == "blizzard" and "0" or "1"
            target.OnClick()
            assert(not frame.shown and env.Questie.db.global.tutorialObjectiveTypeChosen)
            equal(profile.iconTheme, theme, "selected preset")
            equal(checked, theme == "blizzard", "map checkbox")
            equal(poi, checked and "1" or "0", "objective CVar")
            equal(enabled, not checked, "Questie objective visibility")
        end
    end
    tutorial.Initialize()
    assert(#buttons == 6 and not frame.shown and hints == 3)
    tests = tests + 1
end
print("3.3.5 options regression tests passed (" .. tests .. " groups)")
