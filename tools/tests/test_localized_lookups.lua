-- Run from the addon root with Lua 5.1 or newer.
local db, l10n = {}, {}
QuestieLoader = {
    CreateModule = function() return l10n end,
    ImportModule = function(_, name) return name == "QuestieDB" and db or l10n end,
}
function UnitFactionGroup() return "Alliance" end

dofile("Localization/l10n.lua")

local count = 0
local catalogs = {Item = "itemLookup", Npc = "npcNameLookup", Object = "objectLookup", Quest = "questLookup"}
for kind, lookup in pairs(catalogs) do
    dofile("Database/AzerothCore/acore" .. kind .. "DB.lua")
    local ids = {}
    local compile = loadstring or load
    for _, chunk in ipairs(db[kind:lower() .. "Data"]) do
        for id in pairs(assert(compile(chunk))()) do
            ids[id] = true
        end
    end

    local folder = "lookup" .. kind .. "s"
    local path = "Localization/lookups/" .. folder .. "/"
    local seen = {}
    for line in io.lines(path .. folder .. ".xml") do
        local locale = line:match('file="(%w+)%.lua"')
        if locale then
            local file = locale .. ".lua"
            assert(not seen[locale], path .. file .. " loaded twice")
            seen[locale] = true
            function GetLocale() return locale end
            dofile(path .. file)
            local entries = assert(l10n[lookup][locale], path .. file)
            for id, value in pairs(entries) do
                local context = path .. file .. " ID " .. id
                assert(ids[id], context .. " missing from generated database")
                local name = type(value) == "table" and value[1] or value
                assert(type(name) == "string" and #name < 256, context .. " invalid name")
                count = count + 1
            end
            l10n[lookup][locale] = nil
        end
    end
    assert(next(seen), path .. " has no locale files")
end
print("Verified " .. count .. " localized records against the generated database")
