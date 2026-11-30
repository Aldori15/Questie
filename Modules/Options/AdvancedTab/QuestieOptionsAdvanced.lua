-------------------------
--Import modules.
-------------------------
---@type QuestieQuest
local QuestieQuest = QuestieLoader:ImportModule("QuestieQuest");
---@type QuestiePartyObjectives
local QuestiePartyObjectives = QuestieLoader:ImportModule("QuestiePartyObjectives")
---@type QuestieOptions
local QuestieOptions = QuestieLoader:ImportModule("QuestieOptions");
---@type QuestieOptionsDefaults
local QuestieOptionsDefaults = QuestieLoader:ImportModule("QuestieOptionsDefaults");
---@type QuestieOptionsUtils
local QuestieOptionsUtils = QuestieLoader:ImportModule("QuestieOptionsUtils");
---@type QuestieTracker
local QuestieTracker = QuestieLoader:ImportModule("QuestieTracker");
---@type l10n
local l10n = QuestieLoader:ImportModule("l10n")
---@type QuestieJourney
local QuestieJourney = QuestieLoader:ImportModule("QuestieJourney")
---@type QuestieProfiler
local QuestieProfiler = QuestieLoader:ImportModule("Profiler")

QuestieOptions.tabs.advanced = {...}
local optionsDefaults = QuestieOptionsDefaults:Load()
local _GetLanguages
local pendingLocaleSelection

local function _UpdatePartyObjectives()
    QuestiePartyObjectives:Update()
end

local function _GetAutomaticLocale()
    if QUESTIE_LOCALES_OVERRIDE ~= nil then
        return l10n:GetFallbackLocale(QUESTIE_LOCALES_OVERRIDE.locale)
    end

    return l10n:GetFallbackLocale(GetLocale())
end

function QuestieOptions.tabs.advanced:Initialize()
    -- This needs to be called inside of the Init process for l10n to be fully loaded
    StaticPopupDialogs["QUESTIE_LANG_CHANGED_RELOAD"] = {
        button1 = l10n('Reload UI'),
        button2 = l10n('Cancel'),
        OnAccept = function()
            if not pendingLocaleSelection then
                return
            end

            local effectiveLocale = pendingLocaleSelection == 'auto' and _GetAutomaticLocale()
                or l10n:GetFallbackLocale(pendingLocaleSelection)

            l10n:SetUILocale(effectiveLocale)
            Questie.db.global.questieLocale = effectiveLocale
            Questie.db.global.questieLocaleDiff = pendingLocaleSelection ~= 'auto'
            Questie.db.global.dbIsCompiled = false
            pendingLocaleSelection = nil
            ReloadUI()
        end,
        OnCancel = function()
            pendingLocaleSelection = nil
        end,
        text = l10n('The database needs to be updated to change language. Press reload to apply the new language'),
        OnShow = function(self)
            self:SetFrameStrata("TOOLTIP")
        end,
        timeout = 0,
        whileDead = true,
        hideOnEscape = true,
        preferredIndex = 3
    }

    return {
        name = function() return l10n('Advanced'); end,
        type = "group",
        order = 7,
        args = {
            map_options = {
                type = "header",
                order = 1,
                name = function() return l10n('Advanced Settings'); end,
            },
            enableIconLimit = {
                type = "toggle",
                order = 1.1,
                name = function() return l10n('Enable Icon Limit'); end,
                desc = function() return l10n('Enable the limit of icons drawn per type.'); end,
                width = "full",
                get = function (info) return QuestieOptions:GetProfileValue(info); end,
                set = function (info, value)
                    QuestieOptions:SetProfileValue(info, value)
                    QuestieOptionsUtils:Delay(0.5, QuestieQuest.SmoothReset, l10n('Setting icon limit value to %s : Redrawing!', value))
                end,
            },
            iconLimit = {
                type = "range",
                order = 1.2,
                name = function() return l10n('Icon Limit'); end,
                desc = function() return l10n('Limits the amount of icons drawn per type. ( Default: %s )', optionsDefaults.profile.iconLimit); end,
                width = 1.5,
                min = 1,
                max = 5000,
                step = 10,
                disabled = function() return (not Questie.db.profile.enableIconLimit); end,
                get = function(info) return QuestieOptions:GetProfileValue(info); end,
                set = function (info, value)
                    QuestieOptions:SetProfileValue(info, value)
                    QuestieOptionsUtils:Delay(0.5, QuestieQuest.SmoothReset, l10n('Setting icon limit value to %s : Redrawing!', value))
                end,
            },
            iconSpacer = QuestieOptionsUtils:HorizontalSpacer(1.3, 0.3),
            objectiveFilterDistance = {
                type = "range",
                order = 1.4,
                name = function() return l10n("Objective icon filter distance"); end,
                desc = function() return l10n("Minimum distance between two objective icons in the same zone.\n\nSet to 0 to show all icons. Higher values reduce icon clutter."); end,
                width = 1.5,
                disabled = function() return (not Questie.db.profile.enabled); end,
                min = 0,
                max = 5,
                step = 1,
                get = function(info) return QuestieOptions:GetProfileValue(info); end,
                set = function(info, value)
                    QuestieOptions:SetProfileValue(info, value)
                    QuestieOptionsUtils:Delay(0.5, QuestieQuest.SmoothReset, l10n("Setting objective filter distance to %s : Redrawing!", value))
                end,
            },
            spawnFilterDistance = {
                type = "range",
                order = 1.41,
                name = function() return l10n("Available quest filter distance"); end,
                desc = function() return l10n("How far away a spawn starting a quest needs to be inside a zone before another spawn of the same creature or object is added.\n\nWARNING! Setting this to lower values may result in a lot of icons being drawn and can impact map performance!"); end,
                width = 1.5,
                disabled = function() return (not Questie.db.profile.enabled); end,
                min = 1,
                max = 100,
                step = 1,
                get = function(info) return QuestieOptions:GetProfileValue(info); end,
                set = function(info, value)
                    QuestieOptions:SetProfileValue(info, value)
                    QuestieOptionsUtils:Delay(0.5, QuestieQuest.SmoothReset, l10n("Setting icon limit value to %s : Redrawing!", value))
                end,
            },
            iconSpacer2 = QuestieOptionsUtils:HorizontalSpacer(1.42, 0.3),
            availableIconLimit = {
                type = "range",
                order = 1.43,
                name = function() return l10n("Available quest icon limit"); end,
                desc = function() return l10n("This setting limits the number of icons starting a single quest.\n\nSetting to zero means there is no limit (except through other settings).\n\nWARNING! Setting this to 0 may result in a lot of icons being drawn and can impact map performance!"); end,
                width = 1.5,
                disabled = function() return (not Questie.db.profile.enabled); end,
                min = 0,
                max = 500,
                step = 1,
                get = function(info) return QuestieOptions:GetProfileValue(info); end,
                set = function(info, value)
                    QuestieOptions:SetProfileValue(info, value)
                    QuestieOptionsUtils:Delay(0.5, QuestieQuest.SmoothReset, l10n("Setting icon limit value to %s : Redrawing!", value))
                end,
            },
            partyIconLimit = {
                type = "range",
                order = 1.44,
                name = function() return l10n("Party icon limit"); end,
                desc = function() return l10n("Limits the total number of party members' quest icons drawn on the map. (Default: %s)", optionsDefaults.profile.partyIconLimit); end,
                width = 1.5,
                disabled = function() return not Questie.db.profile.showPartyQuestObjectives; end,
                min = 0,
                max = 1000,
                step = 10,
                get = function(info) return QuestieOptions:GetProfileValue(info); end,
                set = function(info, value)
                    QuestieOptions:SetProfileValue(info, value)
                    QuestieOptionsUtils:Delay(0.5, _UpdatePartyObjectives, l10n("Setting icon limit value to %s : Redrawing!", value), "party")
                end,
            },
            iconSpacer3 = QuestieOptionsUtils:HorizontalSpacer(1.45, 0.3),
            partyObjectiveFilterDistance = {
                type = "range",
                order = 1.46,
                name = function() return l10n("Party objective icon filter distance"); end,
                desc = function() return l10n("Minimum distance between pins for the same party objective in a zone. Set to 0 to disable distance filtering."); end,
                width = 1.5,
                disabled = function() return not Questie.db.profile.showPartyQuestObjectives; end,
                min = 0,
                max = 5,
                step = 1,
                get = function(info) return QuestieOptions:GetProfileValue(info); end,
                set = function(info, value)
                    QuestieOptions:SetProfileValue(info, value)
                    QuestieOptionsUtils:Delay(0.5, _UpdatePartyObjectives, l10n("Setting filter distance to %s : Redrawing!", value), "party")
                end,
            },
            Spacer_A = QuestieOptionsUtils:Spacer(2.9),
            locale_header = {
                type = "header",
                order = 3,
                name = function() return l10n('Localization Settings'); end,
            },
            locale_dropdown = {
                type = "select",
                order = 3.1,
                values = _GetLanguages,
                style = 'dropdown',
                name = function() return l10n('Select UI Locale'); end,
                get = function()
                    if not Questie.db.global.questieLocaleDiff then
                        return 'auto'
                    end

                    return l10n:GetUILocale()
                end,
                set = function(_, lang)
                    local currentSelectedLocale = Questie.db.global.questieLocaleDiff and l10n:GetUILocale() or 'auto'
                    if lang == currentSelectedLocale then
                        return
                    end

                    local currentEffectiveLocale = currentSelectedLocale == 'auto' and _GetAutomaticLocale()
                        or l10n:GetFallbackLocale(currentSelectedLocale)
                    local newEffectiveLocale = lang == 'auto' and _GetAutomaticLocale()
                        or l10n:GetFallbackLocale(lang)

                    if currentEffectiveLocale == newEffectiveLocale then
                        l10n:SetUILocale(newEffectiveLocale)
                        Questie.db.global.questieLocale = newEffectiveLocale
                        Questie.db.global.questieLocaleDiff = lang ~= 'auto'
                        return
                    end

                    pendingLocaleSelection = lang
                    StaticPopup_Show("QUESTIE_LANG_CHANGED_RELOAD")
                end,
            },
            Spacer_C = QuestieOptionsUtils:Spacer(3.9),
            reset_header = {
                type = "header",
                order = 4,
                name = function() return l10n('Reset Questie'); end,
            },
            Spacer_D = QuestieOptionsUtils:Spacer(22),
            reset_text = {
                type = "description",
                order = 4.1,
                name = function() return l10n('Hitting this button will reset all of the Questie configuration settings back to their default values. (Excluding Localization)'); end,
                fontSize = "medium",
            },
            questieReset = {
                type = "execute",
                order = 4.2,
                name = function() return l10n("Reset Questie"); end,
                desc = function() return l10n("Reset Questie to the default values for all settings."); end,
                func = function()
                    StaticPopup_Show("QUESTIE_RESET_CONFIRM")
                end,
            },
            Spacer_E = QuestieOptionsUtils:Spacer(4.3),
            questieJourneyReset = {
                type = "execute",
                order = 4.4,
                name = function() return l10n("Reset Questie Journey"); end,
                desc = function() return l10n("Clear the Journey of the current character"); end,
                func = function(_,_)
                    StaticPopup_Show("QUESTIE_JOURNEY_RESET_CONFIRM")
                end,
            },
            Spacer_Browse = QuestieOptionsUtils:Spacer(4.4),
            journeyBrowseCharacters = {
                type = "execute",
                order = 4.46,
                name = function() return l10n("Import Journey data") end,
                desc = function() return l10n("Browse other characters on this account and import their journey data.") end,
                func = function() QuestieJourney:ShowCharacterBrowserFrame() end,
            },
            Spacer_E = QuestieOptionsUtils:Spacer(4.5),
            recompileDatabase = {
                type = "execute",
                order = 4.6,
                name = function() return l10n('Recompile Database'); end,
                desc = function() return l10n('Forces a recompile of the Questie database. This will also reload the UI.'); end,
                func = function (_, _)
                    StaticPopup_Show("QUESTIE_RECOMPILE_DATABASE_CONFIRM")
                end,
            },
            Spacer_F = QuestieOptionsUtils:Spacer(4.7),
            openProfiler = {
                type = "execute",
                order = 4.8,
                name = function() return l10n('Open Profiler'); end,
                desc = function() return l10n('Open the Questie profiler, this is useful for tracking down the source of lag / frame spikes.'); end,
                func = function (_, _)
                    -- Preserve stopped session results when reopening the window.
                    QuestieProfiler:OpenUI()
                end,
            },
            Spacer_G = QuestieOptionsUtils:Spacer(4.9),
            github_text = {
                type = "description",
                order = 4.8,
                name = function() return Questie:Colorize(l10n('Questie-335 is under active development for World of Warcraft: Wotlk 3.3.5a, targeting AzerothCore for data accuracy. Please check GitHub for the latest changes or to report issues.'), 'purple'); end,
                fontSize = "medium",
            },
            HeaderDev = {
                type = "header",
                order = 5,
                name = l10n('Developer Options'),
            },
            bugWorkarounds = {
                type = "toggle",
                order = 5.01,
                name = function() return l10n('Enable bug workarounds'); end,
                desc = function() return l10n('When enabled, Questie will hotfix vanilla UI bugs.'); end,
                width = "full",
                get = function() return Questie.db.profile.bugWorkarounds; end,
                set = function (_, value)
                    Questie.db.profile.bugWorkarounds = value
                end
            },
            showItemIDs = {
                type = "toggle",
                order = 5.02,
                name = function() return l10n('Show Item IDs'); end,
                desc = function() return l10n('When this is checked, the ID of items will shown in tooltips.'); end,
                disabled = function() return (not Questie.db.profile.enableTooltips); end,
                width = "full",
                get = function() return Questie.db.profile.enableTooltipsItemID; end,
                set = function (_, value)
                    Questie.db.profile.enableTooltipsItemID = value
                end
            },
            showNPCIDs = {
                type = "toggle",
                order = 5.03,
                name = function() return l10n('Show NPC IDs'); end,
                desc = function() return l10n('When this is checked, the ID of NPCs will be shown in tooltips.'); end,
                disabled = function() return (not Questie.db.profile.enableTooltips); end,
                width = "full",
                get = function() return Questie.db.profile.enableTooltipsNPCID; end,
                set = function (_, value)
                    Questie.db.profile.enableTooltipsNPCID = value
                end
            },
            showObjectIDs = {
                type = "toggle",
                order = 5.04,
                name = function() return l10n('Show Object IDs'); end,
                desc = function() return l10n('When this is checked, the ID of objects will be shown in tooltips. These are guesses and only show the first matching ID in the QuestieDB.'); end,
                disabled = function() return (not Questie.db.profile.enableTooltips); end,
                width = "full",
                get = function() return Questie.db.profile.enableTooltipsObjectID; end,
                set = function (_, value)
                    Questie.db.profile.enableTooltipsObjectID = value
                end
            },
            showSpellIDs = {
                type = "toggle",
                order = 5.045,
                name = function() return l10n('Show Spell IDs'); end,
                desc = function() return l10n('When this is checked, spell IDs will be shown in spell, buff and debuff tooltips.'); end,
                disabled = function() return (not Questie.db.profile.enableTooltips); end,
                width = "full",
                get = function() return Questie.db.profile.enableTooltipsSpellID; end,
                set = function (_, value)
                    Questie.db.profile.enableTooltipsSpellID = value
                end
            },
            showQuestIDs = {
                type = "toggle",
                order = 5.05,
                name = function() return l10n('Show Quest IDs'); end,
                desc = function() return l10n('When this is checked, the ID of quests will show in tooltips and the tracker.'); end,
                disabled = function() return (not Questie.db.profile.enableTooltips); end,
                width = "full",
                get = function() return Questie.db.profile.enableTooltipsQuestID; end,
                set = function (_, value)
                    Questie.db.profile.enableTooltipsQuestID = value
                    QuestieTracker:Update()
                end
            },
            debugEnabled = {
                type = "toggle",
                order = 5.06,
                name = function() return l10n('Enable Debug'); end,
                desc = function() return l10n('Enable or disable debug functionality.'); end,
                width = "full",
                get = function () return Questie.db.profile.debugEnabled; end,
                set = function (_, value)
                    Questie.db.profile.debugEnabled = value
                    if Questie.db.profile.debugEnabled then
                        QuestieLoader:PopulateGlobals()
                    end
                end,
            },
            skipValidation = {
                type = "toggle",
                order = 5.07,
                name = function() return l10n('Skip Validation'); end,
                desc = function() return l10n('Skip database validation upon recompile. Validation is only present with debug enabled in the first place.'); end,
                width = "full",
                disabled = function() return not Questie.db.profile.debugEnabled; end,
                get = function () return Questie.db.profile.skipValidation; end,
                set = function (_, value)
                    Questie.db.profile.skipValidation = value
                end,
            },
            debugEnabledPrint = {
                type = "toggle",
                order = 5.08,
                disabled = function() return not Questie.db.profile.debugEnabled; end,
                name = function() return l10n('Enable Debug-PRINT'); end,
                desc = function() return l10n('Enable or disable debug print functionality.'); end,
                width = "full",
                get = function () return Questie.db.profile.debugEnabledPrint; end,
                set = function (_, value)
                    Questie.db.profile.debugEnabledPrint = value
                end,
            },
            debugLevel = {
                type = "multiselect",
                values = {
                    [0] = l10n("DEBUG_CRITICAL"),
                    [1] = l10n("DEBUG_ELEVATED"),
                    [2] = l10n("DEBUG_INFO"),
                    [3] = l10n("DEBUG_DEVELOP"),
                    [4] = l10n("DEBUG_SPAM"),
                },
                order = 5.09,
                name = function() return l10n('Debug level to print'); end,
                width = "normal",
                disabled = function() return not (Questie.db.profile.debugEnabledPrint and Questie.db.profile.debugEnabled); end,
                get = function(_, key)
                    --Questie.Debug(Questie.DEBUG_SPAM, "Debug Key:", key, math.pow(2, key), state.option.values[key])
                    --Questie.Debug(Questie.DEBUG_SPAM, "Debug Level:", Questie.db.profile.debugLevel, bit.band(Questie.db.profile.debugLevel, math.pow(2, key)))
                    return bit.band(Questie.db.profile.debugLevel, math.pow(2, key)) > 0
                end,
                set = function (_, value)
                    local currentValue = Questie.db.profile.debugLevel
                    local flag = math.pow(2, value)
                    --Questie.Debug(Questie.DEBUG_SPAM, "Setting Debug:", currentValue, flag, bit.band(currentValue, flag)>0)
                    -- When current debug level is active, remove it
                    if (bit.band(currentValue, flag) > 0) then
                        Questie.db.profile.debugLevel = bit.bxor(flag, currentValue)
                    -- When current debug level is inactive, add it
                    else
                        Questie.db.profile.debugLevel = bit.bor(flag, currentValue)
                    end
                end,
            },
            compat_header = {
                type = "header",
                order = 6,
                name = "3.3.5 Compatibility Settings",
            },
            initDelay = {
                type = "range",
                order = 6.1,
                name = "Init rate delay",
                desc = "Init rate delay",
                width = "full",
                min = 0.1,
                max = 1,
                step = 0.01,
                hidden = function() return not Questie.db.profile.debugEnabled; end,
                get = function(info) return QuestieOptions:GetProfileValue(info)*10; end,
                set = function (info, value)
                    QuestieOptions:SetProfileValue(info, value/10)
                end,
            },
            useQuestieLinks = {
                type = "toggle",
                order = 6.3,
                name = "Use Questie Links",
                desc = "Use Questie Links",
                width = "full",
                get = function (info) return QuestieOptions:GetProfileValue(info); end,
                set = function (info, value)
                    QuestieOptions:SetProfileValue(info, value)
                    StaticPopup_Show("QUESTIE_RELOAD")
                end,
            },
            resetDailyQuests = {
                type = "toggle",
                order = 6.4,
                name = "Reset Daily Quests",
                desc = "Reset Daily Quests",
                width = 1.65,
                get = function (info) return QuestieOptions:GetProfileValue(info); end,
                set = function (info, value)
                    QuestieOptions:SetProfileValue(info, value)
                    Questie.db.profile.dailyResetTime = nil
                    StaticPopup_Show("QUESTIE_RELOAD")
                end,
            },
            weeklyResetDay = {
                type = "select",
                order = 6.5,
                values = QuestieCompat.CALENDAR_WEEKDAY_NAMES,
                style = 'dropdown',
                disabled = function() return not Questie.db.profile.resetDailyQuests end,
                name = "Weekly Reset Day",
                desc = "Weekly Reset Day",
                width = 1.6,
                get = function (info) return QuestieOptions:GetProfileValue(info) end,
                set = function (info, value)
                    QuestieOptions:SetProfileValue(info, value)
                    Questie.db.profile.weeklyResetTime = nil
                    Questie.db.char.weeklyResetTime = nil
                    StaticPopup_Show("QUESTIE_RELOAD")
                end,
            },
        },
    }
end

StaticPopupDialogs["QUESTIE_RESET_CONFIRM"] = {
    text = "",
    button1 = YES,
    button2 = NO,
    OnAccept = function(self)
        for k,v in pairs(optionsDefaults.profile) do
            Questie.db.profile[k] = v
        end

        if (not Questie.db.profile.enabled) then
            Questie.db.profile.enabled = true
        end

        Questie.db.profile.enabled = optionsDefaults.profile.enabled
        Questie.db.profile.lowLevelStyle = optionsDefaults.profile.lowLevelStyle
        Questie.db.profile.migrationVersion = nil
        Questie.db.profile.minimap.hide = optionsDefaults.profile.minimap.hide

        Questie.db.global.dbIsCompiled = false

        Questie.db.char.hidden = nil
        Questie.db.global.unavailableQuestsDeterminedByTalking = {}
        Questie.db.global.unavailableQuestSyncState = {}

        ReloadUI()
    end,
    OnShow = function(self)
        local confirmText = l10n("Are you sure you want to reset Questie to default settings?")
        local textField = self.text or self.Text
        if textField then
            textField:SetText(confirmText)
        end
        self:SetFrameStrata("TOOLTIP")
        self:SetFrameLevel(1000)
        self:Raise()
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

StaticPopupDialogs["QUESTIE_JOURNEY_RESET_CONFIRM"] = {
    text = "", -- we set it in OnShow
    button1 = YES,
    button2 = NO,
    OnAccept = function(self)
        Questie.db.char.journey = nil
        ReloadUI()
    end,
    OnShow = function(self)
        local confirmText = l10n("Are you sure you want to reset the Questie Journey for this character?")
        local textField = self.text or self.Text
        if textField then
            textField:SetText(confirmText)
        end
        self:SetFrameStrata("TOOLTIP")
        self:SetFrameLevel(1000)
        self:Raise()
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

StaticPopupDialogs["QUESTIE_RECOMPILE_DATABASE_CONFIRM"] = {
    text = "", -- we set it in OnShow
    button1 = YES,
    button2 = NO,
    OnAccept = function(self)
        Questie.db.global.dbIsCompiled = false
        ReloadUI()
    end,
    OnShow = function(self)
        local confirmText = l10n("Questie database recompile\n\nThis will reload the WoW UI and then take some time to complete. You will see a message in chat when the process has completed.\n\nThe recompile process should be done while not in combat, or Questie may malfunction!\n\nAre you sure you want to recompile the Questie database?")
        local textField = self.text or self.Text
        if textField then
            textField:SetText(confirmText)
        end
        self:SetFrameStrata("TOOLTIP")
        self:SetFrameLevel(1000)
        self:Raise()
    end,
    timeout = 0,
    whileDead = true,
    hideOnEscape = true,
    preferredIndex = 3,
}

_GetLanguages = function()
    local languages = {
        ["auto"] = l10n("Automatic") .. " (" .. _GetAutomaticLocale() .. ")",
        ["enUS"] = "English",
        ["deDE"] = "Deutsch",
        ["esES"] = "Español (España)",
        ["esMX"] = "Español (América Latina)",
        ["frFR"] = "Français",
        ["koKR"] = "한국어",
        ["ptBR"] = "Português",
        ["ruRU"] = "Русский",
        ["zhCN"] = "简体中文",
        ["zhTW"] = "繁體中文",
    }
    if QUESTIE_LOCALES_OVERRIDE ~= nil then
        languages[QUESTIE_LOCALES_OVERRIDE.locale] = QUESTIE_LOCALES_OVERRIDE.localeName
    end
    return languages
end
