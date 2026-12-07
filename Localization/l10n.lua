---@class l10n
---@field continentLookup table
---@field zoneLookup table
---@field zoneCategoryLookup table
---@field questCategoryLookup table
local l10n = QuestieLoader:CreateModule("l10n")
local _l10n = {}
l10n.translations = {}

l10n.itemLookup = {}
l10n.npcNameLookup = {}
l10n.objectNameLookup = {}
l10n.objectLookup = {}
l10n.questLookup = {}

---@type QuestieDB
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")

local locale = 'enUS'
local supportedLocals = {
    ['enUS'] = true,
    ['esES'] = true,
    ['esMX'] = true,
    ['ptBR'] = true,
    ['frFR'] = true,
    ['deDE'] = true,
    ['ruRU'] = true,
    ['zhCN'] = true,
    ['zhTW'] = true,
    ['koKR'] = true,
}

function l10n:InitializeLocaleOverride()
    local overridingLocale = QUESTIE_LOCALES_OVERRIDE.locale
    supportedLocals[overridingLocale] = true
    l10n.itemLookup[overridingLocale] = QUESTIE_LOCALES_OVERRIDE.itemLookup
    l10n.questLookup[overridingLocale] = QUESTIE_LOCALES_OVERRIDE.questLookup
    l10n.npcNameLookup[overridingLocale] = QUESTIE_LOCALES_OVERRIDE.npcNameLookup
    l10n.objectLookup[overridingLocale] = QUESTIE_LOCALES_OVERRIDE.objectLookup

    for id, _ in pairs(l10n.translations) do
        if QUESTIE_LOCALES_OVERRIDE.translations[id] ~= nil then
            l10n.translations[id][overridingLocale] = QUESTIE_LOCALES_OVERRIDE.translations[id]
        else
            l10n.translations[id][overridingLocale] = false
        end
    end
end

function l10n:CompactTranslations()
    for _, translationEntry in pairs(l10n.translations) do
        if type(translationEntry) == "table" then
            for translationLocale in pairs(translationEntry) do
                if translationLocale ~= locale then
                    translationEntry[translationLocale] = nil
                end
            end
        end
    end
end

local function GetLookupEntries(lookup)
    if type(lookup) == "function" then
        return lookup() or {}
    end

    return lookup or {}
end

local function ReleaseUnusedLookupLocales(lookup)
    for lookupLocale in pairs(lookup) do
        if lookupLocale ~= locale then
            lookup[lookupLocale] = nil
        end
    end
end

local function GetLoadedRecords(data)
    -- Cached startup keeps deferred source chunks until cleanup. Only a fresh
    -- compilation has materialized records that need localization.
    if type(data) == "table" and not data.__questieSourceChunks then
        return data
    end
    return {}
end

local function FormatGuideDescription(metadata, records, nameKeys)
    -- The compact source field is a pattern followed by typed entity IDs,
    -- for example "Use %s on %s|i7297|n1200".
    local translations = l10n.translations[metadata:match("^[^|]+")]
    local template = translations and translations[locale]
    if type(template) ~= "string" then return nil end

    local names = {}
    for kind, id in metadata:gmatch("|([ino])(%d+)") do
        local rows = records[kind]
        local row = rows[tonumber(id)]
        local name = row and row[nameKeys[kind]]
        if not name or name == "" then return nil end
        names[#names + 1] = name
    end
    local missingName = false
    local description = template:gsub("{(%d+)}", function(index)
        local name = names[tonumber(index)]
        if not name then missingName = true end
        return name
    end)
    if not missingName then return description end
end

function l10n:Initialize()
    local itemData = GetLoadedRecords(QuestieDB.itemData)
    local questData = GetLoadedRecords(QuestieDB.questData)
    local npcData = GetLoadedRecords(QuestieDB.npcData)
    local objectData = GetLoadedRecords(QuestieDB.objectData)
    local itemLookup = GetLookupEntries(l10n.itemLookup[locale])
    local questLookup = GetLookupEntries(l10n.questLookup[locale])
    local questLookupOverrides = GetLookupEntries(l10n.questLookupOverrides)
    local npcNameLookup = GetLookupEntries(l10n.npcNameLookup[locale])
    local objectLookup = GetLookupEntries(l10n.objectLookup[locale])

    -- Load item locales
    for id, name in pairs(itemLookup) do
        if itemData[id] and name then
            itemData[id][QuestieDB.itemKeys.name] = name
        end
    end

    -- data is {<questName>, {<questDescription>,...}, {<questObjective>,...}}
    -- Load quest locales
    for id, data in pairs(questLookup) do
        if questData[id] then
            if data[1] then
                questData[id][QuestieDB.questKeys.name] = data[1]
            end
            -- TODO add details text to questDB.lua (data[2])
            if data[3] then
                -- needs to be saved as a table for tooltips to have lines
                if type(data[3]) == "string" then
                    questData[id][QuestieDB.questKeys.objectivesText] = {data[3]}
                else
                    questData[id][QuestieDB.questKeys.objectivesText] = data[3]
                end
            end
        end
    end

    -- Load custom quest locale overrides after the generated lookup table so
    -- addon-maintained custom quest translations can replace or extend it.
    for id, data in pairs(questLookupOverrides) do
        if questData[id] then
            if data[1] then
                questData[id][QuestieDB.questKeys.name] = data[1]
            end
            -- TODO add details text to questDB.lua (data[2])
            if data[3] then
                -- needs to be saved as a table for tooltips to have lines
                if type(data[3]) == "string" then
                    questData[id][QuestieDB.questKeys.objectivesText] = {data[3]}
                else
                    questData[id][QuestieDB.questKeys.objectivesText] = data[3]
                end
            end
        end
    end

    -- Load NPC locales
    for id, data in pairs(npcNameLookup) do
        if npcData[id] and data then
            if type(data) == "string" then
                npcData[id][QuestieDB.npcKeys.name] = data
            else
                npcData[id][QuestieDB.npcKeys.name] = data[1]
                npcData[id][QuestieDB.npcKeys.subName] = data[2]
            end
        end
    end

    -- Load object locales
    for id, name in pairs(objectLookup) do
        if objectData[id] and name then
            objectData[id][QuestieDB.objectKeys.name] = name
        end
    end

    -- A full-label translation takes precedence. Named patterns use the
    -- localized rows above. Only the final text is written to the compiled DB.
    local guideRecords = {i = itemData, n = npcData, o = objectData}
    local guideNameKeys = {i = QuestieDB.itemKeys.name, n = QuestieDB.npcKeys.name,
        o = QuestieDB.objectKeys.name}
    for _, quest in pairs(questData) do
        for _, objective in ipairs(quest[QuestieDB.questKeys.extraObjectives] or {}) do
            local description = objective[3]
            local translation = l10n.translations[description]
            local metadata = objective[6]
            if translation and translation[locale] then
                objective[3] = l10n(description)
            elseif type(metadata) == "string" then
                objective[3] = FormatGuideDescription(metadata, guideRecords, guideNameKeys) or description
            end
            objective[6] = nil
        end
    end

    ReleaseUnusedLookupLocales(l10n.itemLookup)
    ReleaseUnusedLookupLocales(l10n.questLookup)
    ReleaseUnusedLookupLocales(l10n.npcNameLookup)
    ReleaseUnusedLookupLocales(l10n.objectLookup)
end

local function BuildObjectNameCache(iterationsPerCycle)
    if l10n._objectCacheBuilt then return end
    Questie.Debug(Questie.DEBUG_INFO, "[l10n:BuildObjectNameCache] Building object name reverse-lookup cache...")
    local lookup = {}
    local iterations = 0
    for id in pairs(QuestieDB.ObjectPointers) do
        local objName = QuestieDB.QueryObjectSingle(id, "name")
        if objName then
            local existing = lookup[objName]
            if existing == nil then
                lookup[objName] = id
            elseif type(existing) == "number" then
                lookup[objName] = { existing, id }
            else
                existing[#existing + 1] = id
            end
        end
        if iterationsPerCycle then
            iterations = iterations + 1
            if iterations == iterationsPerCycle then
                coroutine.yield()
                -- A synchronous tooltip lookup may have completed the cache while we waited.
                if l10n._objectCacheBuilt then return end
                iterations = 0
            end
        end
    end
    -- Never expose incomplete name buckets or mark missing names before the scan finishes.
    l10n.objectNameLookup = lookup
    l10n._objectCacheBuilt = true
end

function l10n:BuildObjectNameCache()
    BuildObjectNameCache()
end

---Build the cache in the existing initialization coroutine, yielding every 250 objects.
---@async
function l10n:BuildObjectNameCacheAsync()
    BuildObjectNameCache(250)
end

function l10n:GetObjectNameLookup(name)
    if name == nil then
        return nil
    end

    local cachedEntry = l10n.objectNameLookup[name]
    if cachedEntry ~= nil then
        return cachedEntry or nil
    end

    if l10n._objectCacheBuilt then
        l10n.objectNameLookup[name] = false
        return nil
    end

    -- Cache not built yet (shouldn't happen in normal flow, but handle it).
    l10n:BuildObjectNameCache()
    if l10n.objectNameLookup[name] == nil then
        l10n.objectNameLookup[name] = false
    end
    local entry = l10n.objectNameLookup[name]
    return (entry ~= false) and entry or nil
end

local format, unpack, tostring = string.format, unpack, tostring
function _l10n:translate(key, ...)
    local args = {...}

    for i, v in ipairs(args) do
        args[i] = tostring(v);
    end

    local translationEntry = l10n.translations[key]
    if not translationEntry then
        if Questie.ShouldPrintDebug and Questie.ShouldPrintDebug(Questie.DEBUG_ELEVATED) then
            Questie.Debug(Questie.DEBUG_ELEVATED, "ERROR: Translations for '" .. tostring(key) .. "' are missing completely!")
            Questie.Debug(Questie.DEBUG_ELEVATED, debugstack())
        end
        return format(key, unpack(args))
    end

    local translationValue = translationEntry[locale]
    if (not translationValue) then
        if Questie.ShouldPrintDebug and Questie.ShouldPrintDebug(Questie.DEBUG_ELEVATED) then
            Questie.Debug(Questie.DEBUG_ELEVATED, "ERROR: Translations for '" .. tostring(key) .. "' are missing the entry for language", locale, "!")
            Questie.Debug(Questie.DEBUG_ELEVATED, debugstack())
        end
        return format(key, unpack(args))
    end

    if translationValue == true then
        -- Fallback to enUS which is the key
        return format(key, unpack(args))
    end

    return format(translationValue, unpack(args))
end

setmetatable(l10n, { __call = function(_, ...) return _l10n:translate(...) end})

function l10n:GetFallbackLocale(lang)
    if (not lang) then
        return 'enUS'
    end

    if supportedLocals[lang] then
        return lang
    elseif lang == 'enGB' then
        return 'enUS'
    elseif lang == 'enCN' then
        return 'zhCN'
    elseif lang == 'enTW' then
        return 'zhTW'
    elseif lang == 'esMX' then
        return 'esES'
    elseif lang == 'ptPT' then
        return 'ptBR'
    else
        return 'enUS'
    end
end

function l10n:SetUILocale(lang)
    if lang then
        locale = l10n:GetFallbackLocale(lang)
    else
        locale = l10n:GetFallbackLocale(GetLocale())
    end
end

function l10n:GetUILocale()
    return locale
end
