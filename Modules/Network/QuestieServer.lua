---@class QuestieServer
local QuestieServer = QuestieLoader:CreateModule("QuestieServer")
local Integrations = QuestieLoader:ImportModule("QuestieServerIntegrations")

local PREFIX, PROTOCOL_VERSION = "QSTSVR", "23"

-- Shared with the correction generators. Decisions apply to the current area,
-- never to every location in these zones. Keep the module's profiles in sync.
local phaseZones = {
    [0] = {[85] = "Tirisfal Glades", [1497] = "Undercity"},
    [1] = {[1637] = "Orgrimmar"},
    [571] = {[65] = "Dragonblight", [66] = "Zul'Drak", [67] = "Storm Peaks",
        [210] = "Icecrown", [394] = "Grizzly Hills", [3537] = "Borean Tundra"},
    [609] = {[4298] = "Death knight starting area"},
}
local phaseAreas = {
    [0] = {[4281] = "Acherus"},
    [571] = {[4477] = "Shadow Vault"},
}
-- Includes composite masks from audited creature and gameobject spawn data.
local phaseMasks = {1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 16, 19, 32, 35, 51, 64, 65, 66, 71,
    128, 129, 131, 175, 192, 193, 194, 195, 196, 197, 198, 204, 231, 243, 255, 256, 257,
    384, 448, 449, 510, 511, 65535, 2147483647, 4294967295}
local phaseMaskSet = {}
for _, mask in ipairs(phaseMasks) do phaseMaskSet[mask] = true end

local function PhaseRegion(map, area, zone)
    if area == 0 then return nil end
    return (phaseAreas[map] and phaseAreas[map][area]) or (phaseZones[map] and phaseZones[map][zone])
end
local frame, snapshot, assembly, watchToken, pendingUntil, lastReplyAt
local catalog
local patrol, patrolAssembly
local patrolLastToken, patrolLastSequence
local Patrol = QuestieLoader:ImportModule("QuestieServerPatrol")
local serverInfo, infoReceived
local snapshotToken, snapshotSequence, pendingRenewal
local forceSnapshot, subscriptionsDirty = false, false
local iccContextPending = false
local questStateCache
local phaseContextPending = false
local giverContextPending = false
local lastRequestAt = -2
local snapshotCount, heartbeatCount = 0, 0
local catalogCount, catalogReuseCount = 0, 0
local requestSequence, lastSequence, nextRequestAt = 0, 0, 0
local nextPreferenceCheck, previousPreferences = 0, nil
local subscriptions = {}
-- Permanent wire bit positions, independent of the server's configuration flags.
local CAPABILITIES = {
    [0] = "EVENTS", [1] = "VALUES", [2] = "SCOURGE", [3] = "QUELDANAS",
    [4] = "KALUAK", [5] = "HEARTBEAT", [6] = "QUESTPOOLS", [7] = "WINTERGRASP",
    [8] = "ICC", [9] = "RESETS", [10] = "PHASES", [11] = "PATROLS",
    [12] = "QUESTXP", [13] = "QUESTREP", [14] = "QUESTMONEY",
    [15] = "QUESTDISABLES", [16] = "QUESTGIVERS", [17] = "QUESTGIVERTEMPLATES",
    [18] = "QUESTCONDITIONS",
    [19] = "QUESTMINLEVELS",
}

local function Split(value, separator)
    local fields, first = {}, 1
    while true do
        local position = string.find(value, separator, first, true)
        if not position then
            fields[#fields + 1] = string.sub(value, first)
            return fields
        end
        fields[#fields + 1] = string.sub(value, first, position - 1)
        first = position + #separator
    end
end

local function ParseCapabilities(value)
    local words = Split(value, ".")
    if #words > 4 or (#words > 1 and words[#words] == "00000000") then return nil end
    local caps = {}
    for index, raw in ipairs(words) do
        if #raw ~= 8 or raw:find("[^0-9A-F]") then return nil end
        local word = tonumber(raw, 16)
        for bitIndex = 0, 31 do
            if word % 2 == 1 then
                local cap = CAPABILITIES[(index - 1) * 32 + bitIndex]
                if not cap then return nil end
                caps[cap] = true
            end
            word = math.floor(word / 2)
        end
    end
    return caps
end

local function Integer(value, maximum)
    if not value or not string.match(value, "^%d+$") or #value > 16 then return nil end
    local number = tonumber(value)
    if number > maximum then return nil end
    return number
end

local function CatalogId(value)
    return value and #value == 64 and not value:find("[^0-9A-F]")
end

-- Only stable metadata belongs to the catalog. Live selections and progress are
-- rebuilt for every complete batch, including batches reusing this metadata.
local sharedFields = {"eventDefinitions", "poolMembers", "disabledQuests", "resets"}
local sharedCapabilities = {"EVENTS", "VALUES", "SCOURGE", "QUELDANAS", "KALUAK", "HEARTBEAT",
    "QUESTPOOLS", "WINTERGRASP", "RESETS", "PATROLS", "QUESTDISABLES"}
local function SharedRow(row)
    local kind, property = row:match("^([^:]+):([^:]+)")
    return kind == "E" or kind == "Q" or kind == "D"
        or (kind == "P" and property == "QUEST_RESETS")
end

local function CopySharedState(source, target)
    for _, key in ipairs(sharedFields) do target[key] = source[key] end
end

local function Fresh()
    return snapshot and GetTime() - lastReplyAt < 30
end

local function CatalogMatches(id, caps)
    if not Fresh() or not catalog or catalog.id ~= id then return false end
    for _, name in ipairs(sharedCapabilities) do
        if (caps[name] == true) ~= (catalog.caps[name] == true) then return false end
    end
    return true
end

function QuestieServer:HasCapability(capability)
    return Fresh() and snapshot.caps[capability] == true or false
end

---@return table|nil Fresh effective quest XP rates, aura multiplier and server level cap.
function QuestieServer:GetQuestXPRates()
    if self:HasCapability("QUESTXP") then return snapshot.questXP end
end

---@return table|nil Fresh global/grey-quest rates, aura modifier, RAF multiplier and faction rates.
function QuestieServer:GetQuestReputationRates()
    if self:HasCapability("QUESTREP") then return snapshot.questReputation end
end

---@return table|nil Fresh ordinary/max-level quest money rates and the server level cap.
function QuestieServer:GetQuestMoneyRates()
    if self:HasCapability("QUESTMONEY") then return snapshot.questMoney end
end

-- The server sends IEEE-754 float bits as unsigned integers. Decode exactly,
-- rejecting sign, infinity/NaN and multipliers outside the shared 0..1000 bound.
local function RewardMultiplier(raw)
    local bits = Integer(raw, 2147483647)
    if not bits then return nil end
    local exponent, fraction = math.floor(bits / 8388608), bits % 8388608
    if exponent == 255 then return nil end
    local value = exponent == 0 and math.ldexp(fraction, -149)
        or math.ldexp(8388608 + fraction, exponent - 150)
    if value > 1000 then return nil end
    return value
end

-- Accepted patrol samples survive an area-only handshake, but cannot renew
-- their own five-second lifetime or the main state snapshot.
function QuestieServer:GetPatrolPositions()
    if not self:HasCapability("PATROLS") or not patrol or GetTime() - patrol.receivedAt >= 5 then return nil end
    local context = snapshot.phaseContext
    if context and (context.map ~= patrol.map or context.zone ~= patrol.zone) then return nil end
    return patrol
end

local function Coordinate(value)
    if not value or #value > 18 or not value:match("^%-?%d+%.%d+$") then return nil end
    local number = tonumber(value)
    if not number or math.abs(number) > 20000 then return nil end
    return number
end

local function HandlePatrol(fields)
    if not QuestieServer:HasCapability("PATROLS") or assembly or forceSnapshot
        or snapshotToken ~= watchToken then return end
    local anchor = Integer(fields[4], 9007199254740991)
    local sequence = Integer(fields[5], 9007199254740991)
    if anchor ~= snapshotSequence or not sequence or sequence < 1
        or (patrolLastToken == watchToken and sequence <= patrolLastSequence) then return end
    local now = GetTime()
    if fields[1] == "MBEGIN" and #fields == 11 then
        if patrolAssembly and patrolAssembly.token == watchToken and sequence <= patrolAssembly.sequence then return end
        local map, instance, zone = Integer(fields[6], 65535), Integer(fields[7], 4294967295), Integer(fields[8], 65535)
        local rows, parts = Integer(fields[9], 64), Integer(fields[10], 64)
        local status = fields[11]
        if not map or not instance or not zone or not rows or not parts or parts > rows
            or (rows == 0) ~= (parts == 0) or (status ~= "READY" and status ~= "OVERFLOW")
            or (status == "OVERFLOW" and rows ~= 0) then return end
        patrolAssembly = {token = watchToken, anchor = anchor, sequence = sequence, map = map, instance = instance,
            zone = zone, rowCount = rows, partCount = parts, parts = {}, status = status, untilTime = now + 2}
    elseif patrolAssembly and patrolAssembly.token == watchToken and patrolAssembly.anchor == anchor
        and patrolAssembly.sequence == sequence and now <= patrolAssembly.untilTime then
        if fields[1] == "MPART" and #fields == 7 then
            local index = Integer(fields[6], patrolAssembly.partCount)
            if not index or index < 1 or patrolAssembly.parts[index] or fields[7] == "" or #fields[7] > 150 then
                patrolAssembly = nil; return
            end
            patrolAssembly.parts[index] = fields[7]
        elseif fields[1] == "MEND" and #fields == 5 then
            local batch = patrolAssembly
            patrolAssembly = nil
            local result = {map = batch.map, instance = batch.instance, zone = batch.zone, status = batch.status,
                positions = {}, byEntry = {}, count = 0, receivedAt = now}
            for index = 1, batch.partCount do
                if not batch.parts[index] then return end
                for _, row in ipairs(Split(batch.parts[index], ";")) do
                    local values = Split(row, ":")
                    if #values ~= 4 then return end
                    local entry, spawn = Integer(values[1], 4294967295), Integer(values[2], 4294967295)
                    local nativeX, nativeY = Coordinate(values[3]), Coordinate(values[4])
                    if not entry or entry == 0 or not spawn or spawn == 0 or result.positions[spawn]
                        or not nativeX or not nativeY then return end
                    -- AC's native axes are reversed relative to HBD world coordinates.
                    local position = {entry = entry, spawn = spawn, worldX = nativeY, worldY = nativeX}
                    result.positions[spawn] = position
                    result.byEntry[entry] = result.byEntry[entry] or {}
                    table.insert(result.byEntry[entry], position)
                    result.count = result.count + 1
                    if result.count > batch.rowCount then return end
                end
            end
            if result.count ~= batch.rowCount then return end
            patrolLastToken, patrolLastSequence, patrol = watchToken, sequence, result
            Patrol.needsUpdate = true
        end
    end
end

---@return table|nil Reset deadlines and an advancing server clock, in Unix seconds.
function QuestieServer:GetQuestResetTimes()
    if not self:HasCapability("RESETS") then return nil end
    return {weekly = snapshot.resets.weekly, monthly = snapshot.resets.monthly,
        serverTime = snapshot.serverTime + GetTime() - snapshot.receivedAt}
end

---@return boolean|nil nil means unknown/unsupported, false means confirmed inactive.
function QuestieServer:IsEventActive(id)
    if not self:HasCapability("EVENTS") then return nil end
    local event = snapshot.events[id]
    if event then return event.active end
    return nil
end

---@return number[]|nil Sorted active event IDs, or nil when the catalog is unavailable.
function QuestieServer:GetActiveEvents()
    if not self:HasCapability("EVENTS") then return nil end
    local events = {}
    for id, event in pairs(snapshot.events) do
        if event.active then events[#events + 1] = id end
    end
    table.sort(events)
    return events
end

function QuestieServer:IsHolidayActive(id)
    if not self:HasCapability("EVENTS") then return nil end
    local result
    for _, event in pairs(snapshot.events) do
        if event.holiday == id and event.main then
            if event.active then return true end
            result = false
        end
    end
    return result
end

function QuestieServer:WatchWorldState(id)
    assert(type(id) == "number" and id >= 0 and id <= 4294967295 and id == math.floor(id), "uint32 required")
    if subscriptions[id] then return end
    local count = 0
    for _ in pairs(subscriptions) do count = count + 1 end
    assert(count < 16, "server bridge supports 16 worldstate subscriptions")
    subscriptions[id] = true
    subscriptionsDirty = true
    nextRequestAt = 0
end

-- Raw persistent values are decimal strings: Lua numbers cannot represent every uint64.
function QuestieServer:GetWorldStateRaw(id)
    if self:HasCapability("VALUES") then return snapshot.values[id] end
    return nil
end

function QuestieServer:GetWorldState(id)
    local raw = self:GetWorldStateRaw(id)
    if raw and (#raw < 16 or (#raw == 16 and raw <= "9007199254740991")) then return tonumber(raw) end
    return nil
end

function QuestieServer:GetProgressValue(id, capability)
    if self:HasCapability(capability) then return snapshot.ui[id] end
    return nil
end

function QuestieServer:IsScourgeInvasionActive()
    if self:HasCapability("SCOURGE") then return snapshot.scourge end
    return nil
end

---@return boolean|nil nil means unsupported or Clearwater's AI has not been observed.
function QuestieServer:IsKaluakDerbyFinished()
    if self:HasCapability("KALUAK") then return snapshot.kaluakFinished end
    return nil
end

---@return boolean|nil nil means no authoritative pool membership is known.
function QuestieServer:IsPooledQuestActive(questId)
    if self:HasCapability("QUESTPOOLS") then
        local quest = snapshot.poolQuests[questId]
        if quest then return quest.active end
    end
    return nil
end

function QuestieServer:GetQuestPoolId(questId)
    if self:HasCapability("QUESTPOOLS") then
        local quest = snapshot.poolQuests[questId]
        if quest then return quest.pool end
    end
    return nil
end

---@return number[]|nil All reported members, optionally restricted to one pool.
function QuestieServer:GetPooledQuests(poolId)
    if not self:HasCapability("QUESTPOOLS") then return nil end
    local ids = {}
    for id, quest in pairs(snapshot.poolQuests) do
        if not poolId or quest.pool == poolId then ids[#ids + 1] = id end
    end
    table.sort(ids)
    return ids
end

---@return boolean|nil nil means the server does not report quest disables.
function QuestieServer:IsQuestDisabled(questId)
    if not self:HasCapability("QUESTDISABLES") then return nil end
    return snapshot.disabledQuests[questId] == true
end

function QuestieServer:GetDisabledQuests()
    if not self:HasCapability("QUESTDISABLES") then return nil end
    local ids = {}
    for id in pairs(snapshot.disabledQuests) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
end

function QuestieServer:GetQuestgiverStateKey()
    if not Fresh() then return "unknown" end
    local ids = {}
    if self:HasCapability("QUESTGIVERTEMPLATES") then
        for npcId in pairs(snapshot.giverTemplates) do ids[#ids + 1] = "N:" .. npcId end
    end
    if not giverContextPending and self:HasCapability("QUESTGIVERS") and next(snapshot.giverSpawns) then
        ids[#ids + 1] = "G:" .. snapshot.giverMap .. ":" .. snapshot.giverZone
        for npcId, spawns in pairs(snapshot.giverSpawns) do
            for spawnId, active in pairs(spawns) do
                ids[#ids + 1] = npcId .. ":" .. spawnId .. ":" .. (active and "1" or "0")
            end
        end
    end
    if #ids == 0 then return "unknown" end
    table.sort(ids)
    return table.concat(ids, ",")
end

function QuestieServer:GetQuestgiverStateKeys()
    local keys = {}
    if not Fresh() then return keys end
    if snapshot.caps.QUESTGIVERTEMPLATES then
        for npcId in pairs(snapshot.giverTemplates) do keys[npcId] = {"N"} end
    end
    if not giverContextPending and snapshot.caps.QUESTGIVERS then
        local context = "G:" .. snapshot.giverMap .. ":" .. snapshot.giverZone
        local negative = {}
        for _, unit in pairs(snapshot.giverUnits) do
            if not unit.active then negative[unit.entry] = true end
        end
        for npcId, spawns in pairs(snapshot.giverSpawns) do
            local parts = keys[npcId] or {}
            parts[#parts + 1] = context
            if negative[npcId] then parts[#parts + 1] = "U:0" end
            for spawnId, active in pairs(spawns) do
                parts[#parts + 1] = spawnId .. ":" .. (active and "1" or "0")
            end
            keys[npcId] = parts
        end
    end
    for npcId, parts in pairs(keys) do
        table.sort(parts)
        keys[npcId] = table.concat(parts, ",")
    end
    return keys
end

---@return boolean|nil false means the loaded server template lacks the questgiver flag.
function QuestieServer:GetNPCQuestgiverTemplateState(npcId)
    if not self:HasCapability("QUESTGIVERTEMPLATES") then return nil end
    if snapshot.giverTemplates[npcId] then return false end
    return nil
end

---@return boolean|nil Explicit local spawn state takes precedence over the global template.
function QuestieServer:GetNPCQuestgiverState(npcId, zone, spawnId, mapId)
    if not giverContextPending and self:HasCapability("QUESTGIVERS") and spawnId and zone == snapshot.giverZone
        and (not mapId or mapId == snapshot.giverMap) then
        local player = QuestieLoader:ImportModule("QuestiePlayer")
        if player:GetCurrentZoneId() == zone then
            local spawns = snapshot.giverSpawns[npcId]
            if spawns and spawns[spawnId] ~= nil then return spawns[spawnId] end
        end
    end
    if self:GetNPCQuestgiverTemplateState(npcId) == false then
        local db = QuestieLoader:ImportModule("QuestieDB")
        local flags = db.QueryNPCSingle and db.QueryNPCSingle(npcId, "npcFlags")
        -- Templates already lacking the static flag may rely on scripted grants.
        if flags and flags % 4 >= 2 then return false end
    end
    return nil
end

function QuestieServer:GetNPCQuestgiverUnitState(npcId, guid)
    if giverContextPending or not self:HasCapability("QUESTGIVERS") or type(guid) ~= "string" then return nil end
    local player = QuestieLoader:ImportModule("QuestiePlayer")
    if player:GetCurrentZoneId() ~= snapshot.giverZone then return nil end
    local unit = snapshot.giverUnits[guid:gsub("^0[xX]", ""):upper()]
    if unit and unit.entry == npcId then return unit.active end
    return nil
end

function QuestieServer:HasNPCQuestgiverRestrictions(npcId)
    if self:GetNPCQuestgiverState(npcId) == false then return true end
    if giverContextPending or not self:HasCapability("QUESTGIVERS") then return false end
    local player = QuestieLoader:ImportModule("QuestiePlayer")
    if player:GetCurrentZoneId() ~= snapshot.giverZone then return false end
    for _, unit in pairs(snapshot.giverUnits) do
        if unit.entry == npcId and not unit.active then return true end
    end
    return false
end

function QuestieServer:GetUnavailableQuestgiverSpawns(npcId)
    if giverContextPending or not self:HasCapability("QUESTGIVERS") then return nil end
    local ids = {}
    for spawnId, active in pairs(snapshot.giverSpawns[npcId] or {}) do
        if not active then ids[#ids + 1] = spawnId end
    end
    table.sort(ids)
    return ids
end

---@return table|nil A copy of public battlefield state; nil means unsupported/expired.
function QuestieServer:GetWintergraspState()
    if not self:HasCapability("WINTERGRASP") then return nil end
    local state = snapshot.wintergrasp
    return {loaded = state.loaded, enabled = state.enabled, battle = state.battle, defender = state.defender}
end

---@return table|nil Current local phase context; never reused across area transitions.
function QuestieServer:GetPhaseContext()
    if phaseContextPending or not self:HasCapability("PHASES") then return nil end
    local state = snapshot.phaseContext
    return {map = state.map, area = state.area, mask = state.mask, zone = state.zone}
end

function QuestieServer:GetPhaseRegion(context)
    if not context then return nil end
    return PhaseRegion(context.map, context.area, context.zone)
end

function QuestieServer:GetPhaseVisibilityKey()
    local context = self:GetPhaseContext()
    if not self:GetPhaseRegion(context) then return "unknown" end
    local parts = {tostring(context.map), tostring(context.area), tostring(context.zone), tostring(context.mask)}
    local visibility = snapshot.phaseVisibility[context.area] or {}
    for _, mask in ipairs(phaseMasks) do
        parts[#parts + 1] = tostring(visibility[mask])
    end
    return table.concat(parts, ":")
end

function QuestieServer:GetPhaseVisibilityState()
    local context = self:GetPhaseContext()
    if not self:GetPhaseRegion(context) then return nil end
    local state = {map = context.map, area = context.area, hidden = {}}
    for mask, visible in pairs(snapshot.phaseVisibility[context.area] or {}) do
        if visible == false then
            state.hidden[mask] = true
        end
    end
    return state
end

---@return boolean|nil Server visibility decision, or nil outside the supported region.
function QuestieServer:GetSpawnPhaseVisibility(map, region, mask)
    local context = self:GetPhaseContext()
    if not context or context.map ~= map or context.area ~= region then return nil end
    return snapshot.phaseVisibility[region] and snapshot.phaseVisibility[region][mask]
end

---@return boolean|nil Scripted faction/pool gate only, not character eligibility.
function QuestieServer:IsWintergraspQuestActive(questId)
    if self:HasCapability("WINTERGRASP") then return snapshot.wintergraspQuests[questId] end
    return nil
end

function QuestieServer:GetWintergraspQuests()
    if not self:HasCapability("WINTERGRASP") or not snapshot.wintergrasp.loaded then return nil end
    local ids = {}
    for id in pairs(snapshot.wintergraspQuests) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
end

---@return table|nil Current raid context only; never reused after an instance transition.
function QuestieServer:GetICCState()
    if iccContextPending or not self:HasCapability("ICC") then return nil end
    local state = snapshot.icc
    return {loaded = state.loaded, inside = state.inside, instance = state.instance,
        difficulty = state.difficulty, family = state.family, respiteReady = state.respiteReady, team = state.team}
end

---@return boolean|nil Scripted family, difficulty and unlock gate; not character eligibility.
function QuestieServer:IsICCQuestActive(questId)
    if not iccContextPending and self:HasCapability("ICC") and snapshot.icc.loaded and snapshot.icc.inside then
        return snapshot.iccQuests[questId]
    end
    return nil
end

function QuestieServer:GetICCQuests()
    local state = self:GetICCState()
    if not state or not state.loaded or not state.inside then return nil end
    local ids = {}
    for id in pairs(snapshot.iccQuests) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
end

function QuestieServer:IsQuestConditionRestricted(questId)
    if not self:HasCapability("QUESTCONDITIONS") then return nil end
    return snapshot.conditionQuests[questId] == true
end

function QuestieServer:GetConditionRestrictedQuests()
    if not self:HasCapability("QUESTCONDITIONS") then return nil end
    local ids = {}
    for id in pairs(snapshot.conditionQuests) do ids[#ids + 1] = id end
    table.sort(ids)
    return ids
end

-- Combine independent live gates. A selected quest cannot bypass a faction gate,
-- raid-instance gate or inactive direct pool membership.
local function QuestAvailabilityState(questId)
    local caps = snapshot.caps
    if caps.QUESTDISABLES and snapshot.disabledQuests[questId] then return false end
    if caps.QUESTCONDITIONS and snapshot.conditionQuests[questId] then return false end
    local pool, wintergrasp, icc
    if caps.QUESTPOOLS then
        local quest = snapshot.poolQuests[questId]
        if quest then pool = quest.active end
    end
    if caps.WINTERGRASP then wintergrasp = snapshot.wintergraspQuests[questId] end
    if caps.ICC and not iccContextPending and snapshot.icc.loaded and snapshot.icc.inside then
        icc = snapshot.iccQuests[questId]
    end
    if pool == false or wintergrasp == false or icc == false then return false end
    if pool == true or wintergrasp == true or icc == true then return true end
    return nil
end

function QuestieServer:GetQuestAvailabilityState(questId)
    if not Fresh() then return nil end
    return QuestAvailabilityState(questId)
end

local function Nonempty(members)
    return members and next(members) and members or nil
end

local function SameLiveQuests(left, right, pooled)
    if left == right then return true end
    if not left or not right then return false end
    for id, value in pairs(left) do
        local previous = right[id]
        if pooled then
            if not previous or value.pool ~= previous.pool or value.active ~= previous.active then return false end
        elseif value ~= previous then
            return false
        end
    end
    for id in pairs(right) do if left[id] == nil then return false end end
    return true
end

-- Only changed minimums are transmitted. Zero is a valid override.
function QuestieServer:GetQuestMinLevel(id)
    if snapshot and snapshot.minLevels and Fresh() then return snapshot.minLevels[id] end
end

function QuestieServer:GetQuestMinLevelKey()
    if Fresh() then return snapshot.minLevels end
end

local function QuestStates()
    if not Fresh() then questStateCache = nil; return nil end
    local caps = snapshot.caps
    local wintergrasp = caps.WINTERGRASP and snapshot.wintergrasp.loaded
    local icc = caps.ICC and not iccContextPending and snapshot.icc.loaded and snapshot.icc.inside
    if not (caps.QUESTPOOLS or caps.QUESTDISABLES or caps.QUESTCONDITIONS or wintergrasp or icc) then
        questStateCache = nil
        return nil
    end
    local pool = Nonempty(caps.QUESTPOOLS and snapshot.poolQuests)
    local disabled = Nonempty(caps.QUESTDISABLES and snapshot.disabledQuests)
    local conditions = Nonempty(caps.QUESTCONDITIONS and snapshot.conditionQuests)
    wintergrasp = Nonempty(wintergrasp and snapshot.wintergraspQuests)
    icc = Nonempty(icc and snapshot.iccQuests)
    -- Live rows are rebuilt even when their catalog is reused. Compare complete
    -- selections before rebuilding the sorted union for an unrelated update.
    if questStateCache and SameLiveQuests(pool, questStateCache.pool, true)
        and SameLiveQuests(wintergrasp, questStateCache.wintergrasp)
        and questStateCache.icc == icc and questStateCache.disabled == disabled and questStateCache.conditions == conditions then
        return questStateCache
    end
    local ids, seen = {}, {}
    local function add(members)
        for id in pairs(members or {}) do
            if not seen[id] then ids[#ids + 1], seen[id] = id, true end
        end
    end
    add(pool); add(wintergrasp); add(icc); add(disabled); add(conditions)
    table.sort(ids)
    local parts = {}
    for _, id in ipairs(ids) do
        local quest = pool and pool[id]
        parts[#parts + 1] = id .. ":" .. tostring(quest and quest.pool or nil) .. ":" .. tostring(QuestAvailabilityState(id))
    end
    questStateCache = {pool = pool, wintergrasp = wintergrasp, icc = icc, disabled = disabled,
        conditions = conditions, ids = ids, key = table.concat(parts, ";")}
    return questStateCache
end

function QuestieServer:GetQuestStateKey()
    local state = QuestStates()
    return state and state.key or "unknown"
end

function QuestieServer:GetStateControlledQuests()
    local state = QuestStates()
    if not state then return nil end
    local ids = {}
    for index, id in ipairs(state.ids) do ids[index] = id end
    return ids
end

local function Request()
    local now = GetTime()
    if pendingUntil or now < nextRequestAt or now - lastRequestAt < 2 then return end
    local name = UnitName("player")
    if not name then return end
    lastRequestAt = now
    if QuestieServer:HasCapability("HEARTBEAT")
        and snapshotToken == watchToken and not forceSnapshot and not subscriptionsDirty then
        -- Keep the token and acknowledged snapshot stable; renewing must not force
        -- another copy of the event catalog. The server's subscription lease is 45s.
        pendingUntil, pendingRenewal = now + 5, true
        nextRequestAt = now + 20
        SendAddonMessage(PREFIX, "ACK~" .. PROTOCOL_VERSION .. "~" .. watchToken .. "~" .. tostring(snapshotSequence), "WHISPER", name)
        return
    end
    requestSequence = requestSequence + 1
    watchToken = "qs" .. tostring(math.floor(now * 1000)) .. tostring(requestSequence)
    lastSequence, assembly = 0, nil
    infoReceived = false
    pendingUntil = now + 5
    pendingRenewal, forceSnapshot, subscriptionsDirty = false, false, false
    nextRequestAt = now + (Fresh() and 20 or 60)
    local ids = {}
    for id in pairs(subscriptions) do ids[#ids + 1] = id end
    table.sort(ids)
    local request = "WATCH~" .. PROTOCOL_VERSION .. "~" .. watchToken .. "~" .. table.concat(ids, ",") .. "~"
    local known = Fresh() and catalog and catalog.id or "-"
    if #request + #known > 240 then known = "-" end
    SendAddonMessage(PREFIX, request .. known, "WHISPER", name)
end

local function ParseRows(batch)
    local result = {caps = batch.caps, events = {}, eventDefinitions = {}, values = {}, ui = {}, poolQuests = {}, poolMembers = {},
        wintergraspQuests = {}, iccQuests = {}, disabledQuests = {}, giverSpawns = {}, giverUnits = {}, giverTemplates = {},
        phaseVisibility = {}, reputationFactions = {}, conditionQuests = {}}
    local count, reputationFactionCount, giverCount, templateCount = 0, 0, 0, 0
    local conditionCount, activeCount, selectedCount = 0, 0, 0
    local minCount, lastMinId, minRows = 0, 0, 0
    local activeEvents, selectedQuests = {}, {}
    if batch.reuseCatalog then CopySharedState(catalog.state, result) end
    local common = {}
    CopySharedState(result, common)
    local wireCount = 0
    for index = 1, batch.partCount do
        if not batch.parts[index] then return nil end
        for _, row in ipairs(Split(batch.parts[index], ";")) do
            wireCount = wireCount + 1
            if SharedRow(row) ~= (wireCount <= batch.catalogRows) then return nil end
            count = count + 1
            local fields = Split(row, ":")
            local kind, id = fields[1], Integer(fields[2], 4294967295)
            if kind == "P" and result.caps.QUESTXP and fields[2] == "QUEST_XP"
                and #fields == 6 and not result.questXP then
                local normal, dungeonFinder, aura = RewardMultiplier(fields[3]), RewardMultiplier(fields[4]), RewardMultiplier(fields[5])
                local maxLevel = Integer(fields[6], 255)
                if not normal or not dungeonFinder or not aura or not maxLevel or maxLevel == 0 then return nil end
                result.questXP = {normal = normal, dungeonFinder = dungeonFinder, aura = aura, maxLevel = maxLevel}
            elseif kind == "P" and result.caps.QUESTMONEY and fields[2] == "QUEST_MONEY"
                and #fields == 5 and not result.questMoney then
                local normal, bonus = RewardMultiplier(fields[3]), RewardMultiplier(fields[4])
                local maxLevel = Integer(fields[5], 255)
                if not normal or not bonus or not maxLevel or maxLevel == 0 then return nil end
                result.questMoney = {normal = normal, bonus = bonus, maxLevel = maxLevel}
            elseif kind == "P" and result.caps.QUESTREP and fields[2] == "QUEST_REP"
                and #fields == 8 and not result.questReputation then
                local gain, lowLevel, raf = RewardMultiplier(fields[3]), RewardMultiplier(fields[4]), RewardMultiplier(fields[6])
                local aura = fields[5]:match("^%-?%d+$") and #fields[5] <= 6 and tonumber(fields[5])
                local grayLevel, factionCount = Integer(fields[7], 255), Integer(fields[8], 256)
                if not gain or not lowLevel or not raf or not aura or math.abs(aura) > 10000
                    or not grayLevel or not factionCount then return nil end
                result.questReputation = {gain = gain, lowLevel = lowLevel, auraModifier = aura,
                    recruitAFriend = raf, grayLevel = grayLevel, factionCount = factionCount,
                    factions = result.reputationFactions}
            elseif kind == "T" and result.caps.QUESTREP and #fields == 7 and id and id > 0 then
                if result.reputationFactions[id] or reputationFactionCount >= 256 then return nil end
                local rates = {}
                for field = 3, 7 do
                    local value = RewardMultiplier(fields[field])
                    if not value then return nil end
                    rates[#rates + 1] = value
                end
                result.reputationFactions[id] = rates
                reputationFactionCount = reputationFactionCount + 1
            elseif kind == "P" and result.caps.PHASES and fields[2] == "PHASE_CONTEXT"
                and #fields == 6 and not result.phaseContext then
                local map, area, mask = Integer(fields[3], 65535), Integer(fields[4], 65535), Integer(fields[5], 4294967295)
                local zone = Integer(fields[6], 65535)
                if not map or not area or not mask or not zone then return nil end
                result.phaseContext = {map = map, area = area, mask = mask, zone = zone}
            elseif kind == "F" and result.caps.PHASES and #fields == 4 and id and id <= 65535 then
                local mask = Integer(fields[3], 4294967295)
                if not phaseMaskSet[mask]
                    or not string.match(fields[4], "^[01]$") then return nil end
                result.phaseVisibility[id] = result.phaseVisibility[id] or {}
                if result.phaseVisibility[id][mask] ~= nil then return nil end
                result.phaseVisibility[id][mask] = fields[4] == "1"
            elseif kind == "P" and result.caps.RESETS and fields[2] == "QUEST_RESETS"
                and #fields == 4 and not result.resets then
                local weekly, monthly = Integer(fields[3], 4294967295), Integer(fields[4], 4294967295)
                if not weekly or weekly == 0 or not monthly or monthly == 0 then return nil end
                result.resets = {weekly = weekly, monthly = monthly}
            elseif kind == "P" and result.caps.RESETS and fields[2] == "SERVER_TIME"
                and #fields == 3 and not result.serverTime then
                local serverTime = Integer(fields[3], 4294967295)
                if not serverTime or serverTime == 0 then return nil end
                result.serverTime = serverTime
            elseif kind == "E" and result.caps.EVENTS and #fields == 4 and id and id > 0 and id <= 65535 then
                local holiday = Integer(fields[3], 4294967295)
                if not holiday or not string.match(fields[4], "^[01]$") or result.eventDefinitions[id] then return nil end
                result.eventDefinitions[id] = {holiday = holiday, main = fields[4] == "1"}
            elseif kind == "Q" and result.caps.QUESTPOOLS and #fields == 3 and id and id > 0 then
                local pool = Integer(fields[3], 4294967295)
                if not pool or pool < 1 or result.poolMembers[id] then return nil end
                result.poolMembers[id] = pool
            elseif kind == "P" and result.caps.EVENTS and fields[2] == "EVENT_COUNT"
                and #fields == 3 and result.eventCount == nil then
                result.eventCount = Integer(fields[3], 4096)
                if not result.eventCount then return nil end
            elseif kind == "A" and result.caps.EVENTS and #fields == 2 and id and id > 0 and id <= 65535 then
                if activeEvents[id] or not result.eventDefinitions[id] then return nil end
                activeEvents[id], activeCount = true, activeCount + 1
            elseif kind == "P" and result.caps.QUESTPOOLS and fields[2] == "POOL_COUNT"
                and #fields == 3 and result.poolCount == nil then
                result.poolCount = Integer(fields[3], 4096)
                if not result.poolCount then return nil end
            elseif kind == "S" and result.caps.QUESTPOOLS and #fields == 2 and id and id > 0 then
                if selectedQuests[id] or not result.poolMembers[id] then return nil end
                selectedQuests[id], selectedCount = true, selectedCount + 1
            elseif kind == "P" and result.caps.QUESTGIVERS and fields[2] == "QG_CONTEXT"
                and #fields == 4 and not result.giverZone then
                local map, zone = Integer(fields[3], 65535), Integer(fields[4], 65535)
                if not map or not zone or zone == 0 then return nil end
                result.giverMap, result.giverZone = map, zone
            elseif kind == "P" and result.caps.QUESTGIVERTEMPLATES and fields[2] == "QGT_COUNT"
                and #fields == 3 and result.giverTemplateCount == nil then
                result.giverTemplateCount = Integer(fields[3], 4095)
                if not result.giverTemplateCount then return nil end
            elseif kind == "N" and result.caps.QUESTGIVERTEMPLATES and #fields == 2 and id and id > 0 then
                if result.giverTemplates[id] then return nil end
                result.giverTemplates[id] = true
                templateCount = templateCount + 1
            elseif kind == "G" and result.caps.QUESTGIVERS and #fields == 5 and id and id > 0 then
                local spawnId, guid = Integer(fields[3], 4294967295), fields[5]
                if not spawnId or spawnId == 0 or giverCount >= 64 or not fields[4]:match("^[01]$")
                    or #guid ~= 16 or not guid:match("^[0-9A-F]+$")
                    or (guid:sub(1, 4) ~= "F130" and guid:sub(1, 4) ~= "F150")
                    or tonumber(guid:sub(5, 10), 16) ~= id or result.giverUnits[guid] then return nil end
                local active = fields[4] == "1"
                result.giverUnits[guid] = {entry = id, active = active}
                result.giverSpawns[id] = result.giverSpawns[id] or {}
                result.giverSpawns[id][spawnId] = result.giverSpawns[id][spawnId] == true or active
                giverCount = giverCount + 1
            elseif kind == "P" and result.caps.QUESTMINLEVELS and fields[2] == "MIN_COUNT"
                and #fields == 3 and not result.minCount then
                result.minCount = Integer(fields[3], 32768)
                if not result.minCount then return nil end
            elseif kind == "L" and result.caps.QUESTMINLEVELS and #fields == 2 then
                minRows = minRows + 1
                if minRows > 256 then return nil end
                result.minLevels = result.minLevels or {}
                for _, range in ipairs(Split(fields[2], ",")) do
                    local first, last, level = range:match("^(%d+)%-(%d+)=(%d+)$")
                    first, last, level = Integer(first, 4294967295), Integer(last, 4294967295), Integer(level, 255)
                    if not first or not last or not level or first <= lastMinId or last < first then return nil end
                    minCount = minCount + last - first + 1
                    if minCount > 32768 then return nil end
                    for questId = first, last do result.minLevels[questId] = level end
                    lastMinId = last
                end
            elseif kind == "P" and result.caps.QUESTCONDITIONS and fields[2] == "QC_COUNT"
                and #fields == 3 and result.conditionCount == nil then
                result.conditionCount = Integer(fields[3], 512)
                if not result.conditionCount then return nil end
            elseif kind == "C" and result.caps.QUESTCONDITIONS and #fields == 2 and id and id > 0 then
                if result.conditionQuests[id] or conditionCount >= 512 then return nil end
                result.conditionQuests[id] = true
                conditionCount = conditionCount + 1
            elseif kind == "D" and result.caps.QUESTDISABLES and #fields == 2 and id and id > 0 then
                if result.disabledQuests[id] then return nil end
                result.disabledQuests[id] = true
            elseif kind == "R" and result.caps.WINTERGRASP and #fields == 3 and id and id > 0 then
                if not string.match(fields[3], "^[01]$") or result.wintergraspQuests[id] ~= nil then return nil end
                result.wintergraspQuests[id] = fields[3] == "1"
            elseif kind == "I" and result.caps.ICC and #fields == 3 and id and id > 0 then
                if not string.match(fields[3], "^[01]$") or result.iccQuests[id] ~= nil then return nil end
                result.iccQuests[id] = fields[3] == "1"
            elseif kind == "P" and result.caps.ICC and #fields == 7
                and fields[2] == "ICC_STATE" and not result.icc then
                if fields[3] == "?" and fields[4] == "?" and fields[5] == "?"
                    and fields[6] == "?" and fields[7] == "?" then
                    result.icc = {loaded = false}
                else
                    local instance, difficulty, family, team = Integer(fields[3], 4294967295),
                        Integer(fields[4], 3), Integer(fields[5], 4294967295), Integer(fields[7], 1)
                    if not instance or not difficulty or not family or not team
                        or not string.match(fields[6], "^[01]$") then return nil end
                    if instance == 0 and (difficulty ~= 0 or family ~= 0 or fields[6] ~= "0" or team ~= 0) then return nil end
                    result.icc = {loaded = true, inside = instance > 0, instance = instance,
                        difficulty = difficulty, family = family, respiteReady = fields[6] == "1", team = team}
                end
            elseif kind == "P" and result.caps.WINTERGRASP and #fields == 5
                and fields[2] == "WG_STATE" and not result.wintergrasp then
                if fields[3] == "?" and fields[4] == "?" and fields[5] == "?" then
                    result.wintergrasp = {loaded = false}
                elseif string.match(fields[3], "^[01]$") and string.match(fields[4], "^[01]$")
                    and string.match(fields[5], "^[01]$") then
                    result.wintergrasp = {loaded = true, enabled = fields[3] == "1",
                        battle = fields[4] == "1", defender = tonumber(fields[5])}
                else
                    return nil
                end
            elseif kind == "W" and result.caps.VALUES and #fields == 3 and id and subscriptions[id] then
                local raw = fields[3]
                if not string.match(raw, "^%d+$") or #raw > 20
                    or (#raw == 20 and raw > "18446744073709551615") or result.values[id] then return nil end
                result.values[id] = raw
            elseif kind == "U" and (result.caps.SCOURGE or result.caps.QUELDANAS) and #fields == 3 and id then
                if not string.match(fields[3], "^%-?%d+$") or #fields[3] > 11 or result.ui[id] ~= nil then return nil end
                local value = tonumber(fields[3])
                if value < -2147483648 or value > 2147483647 then return nil end
                result.ui[id] = value
            elseif kind == "P" and result.caps.SCOURGE and #fields == 3 and fields[2] == "SC_ACTIVE"
                and string.match(fields[3], "^[01]$") and result.scourge == nil then
                result.scourge = fields[3] == "1"
            elseif kind == "P" and result.caps.KALUAK and #fields == 3 and fields[2] == "KA_FINISHED"
                and (fields[3] == "0" or fields[3] == "1" or fields[3] == "?") and not result.kaluakReported then
                result.kaluakReported = true
                if fields[3] ~= "?" then result.kaluakFinished = fields[3] == "1" end
            else
                return nil
            end
            if wireCount == batch.catalogRows then CopySharedState(result, common) end
        end
    end
    if count ~= batch.rowCount then return nil end
    if result.caps.EVENTS and result.eventCount ~= activeCount then return nil end
    if result.caps.QUESTPOOLS and result.poolCount ~= selectedCount then return nil end
    for id, event in pairs(result.eventDefinitions) do
        result.events[id] = {holiday = event.holiday, main = event.main, active = activeEvents[id] == true}
    end
    for id, pool in pairs(result.poolMembers) do
        result.poolQuests[id] = {pool = pool, active = selectedQuests[id] == true}
    end
    batch.catalogState = common
    if result.caps.QUESTCONDITIONS and result.conditionCount ~= conditionCount then return nil end
    if result.caps.QUESTMINLEVELS and result.minCount ~= minCount then return nil end
    if result.minLevels and snapshot and SameLiveQuests(result.minLevels, snapshot.minLevels) then
        result.minLevels = snapshot.minLevels
    end
    if result.caps.QUESTXP and not result.questXP then return nil end
    if result.caps.QUESTMONEY and not result.questMoney then return nil end
    if result.caps.QUESTREP and (not result.questReputation
        or result.questReputation.factionCount ~= reputationFactionCount) then return nil end
    if result.caps.PHASES then
        local context = result.phaseContext
        if not context then return nil end
        if PhaseRegion(context.map, context.area, context.zone) then
            local visibility = result.phaseVisibility[context.area]
            if not visibility then return nil end
            for _, mask in ipairs(phaseMasks) do
                if visibility[mask] == nil then return nil end
            end
            for area in pairs(result.phaseVisibility) do
                if area ~= context.area then return nil end
            end
        elseif next(result.phaseVisibility) then
            return nil
        end
    end
    if result.caps.QUESTGIVERS and not result.giverZone then return nil end
    if result.caps.QUESTGIVERTEMPLATES and (not result.caps.QUESTGIVERS
        or result.giverTemplateCount ~= templateCount) then return nil end
    if result.caps.RESETS and (not result.resets or not result.serverTime) then return nil end
    if result.caps.SCOURGE and result.scourge == nil then return nil end
    if result.caps.KALUAK and not result.kaluakReported then return nil end
    if result.caps.WINTERGRASP and (not result.wintergrasp
        or (not result.wintergrasp.loaded and next(result.wintergraspQuests))) then return nil end
    if result.caps.ICC then
        local state = result.icc
        if not state then return nil end
        if not state.loaded or not state.inside then
            if next(result.iccQuests) then return nil end
        elseif not next(result.iccQuests) or (state.family ~= 0 and result.iccQuests[state.family] == nil) then
            return nil
        end
    end
    if result.caps.QUELDANAS and (not result.ui[3426] or result.ui[3426] < 0 or result.ui[3426] > 3) then return nil end
    if result.caps.VALUES then
        for id in pairs(subscriptions) do if not result.values[id] then return nil end end
    end
    return result
end

local function HandleInfo(fields)
    -- The diagnostic envelope is independent of the quest-state protocol. Only
    -- accept one reply to a current full WATCH; it cannot keep state alive.
    local now = GetTime()
    if (#fields ~= 7 and #fields ~= 9) or fields[2] ~= "1" or fields[3] ~= watchToken or not pendingUntil
        or now > pendingUntil or pendingRenewal or infoReceived then return end
    local protocol = Integer(fields[4], 65535)
    if not protocol or protocol < 1 or tostring(protocol) ~= fields[4] then return end
    for index = 5, 6 do
        if #fields[index] < 1 or #fields[index] > 64 or not string.match(fields[index], "^[%w._%+%-]+$") then return end
    end
    local status = fields[7]
    local compatible = fields[4] == PROTOCOL_VERSION
    if status == "MISMATCH" then
        if compatible then return end
    elseif status == "READY" or status == "DISABLED" then
        if not compatible then return end
    else
        return
    end
    if #fields == 9 then
        if status ~= "READY" or (fields[8] ~= "unknown" and not fields[8]:match("^%d%d%d%d%-%d%d%-%d%d$"))
            or #fields[9] > 64 or not fields[9]:match("^[%w ._+%-%(%)%/:]+$") then return end
    end
    infoReceived = true
    serverInfo = {protocol = fields[4], version = fields[5], revision = fields[6], status = status, receivedAt = now,
        commitDate = fields[8], worldDB = fields[9]}
    if status == "READY" then
        pendingUntil = assembly and assembly.untilTime or lastRequestAt + 30
    else
        local hadSnapshot = snapshot ~= nil
        catalog = nil
        snapshot, lastReplyAt, snapshotToken, snapshotSequence = nil, nil, nil, nil
        pendingUntil, pendingRenewal, assembly, watchToken = nil, false, nil, nil
        forceSnapshot, nextRequestAt = true, now + 60
        if hadSnapshot then Integrations:Refresh() end
    end
end

-- Manual diagnostics only. Replies never update the snapshot or saved completion state.
local pendingQuest, questRequest, nextQuestRequest = nil, 0, 0
local questStates = {
    NONE = "no active attempt", ACTIVE = "in progress", COMPLETE = "objectives complete, awaiting turn-in",
    REWARDED = "rewarded", FAILED = "failed", UNKNOWN = "unknown",
}
local questPeriods = {D = "today", W = "this week", M = "this month", S = "this season"}

local function PrintQuestStatus(id)
    local disabled = QuestieServer:IsQuestDisabled(id)
    local status = disabled == nil and "disable status unknown" or (disabled and "disabled" or "not disabled")
    if QuestieServer:IsQuestConditionRestricted(id) then status = status .. ", blocked by server conditions" end
    local minimum = QuestieServer:GetQuestMinLevel(id)
    if minimum then status = status .. ", minimum level override " .. minimum end
    Questie:Print("[Server bridge] Quest " .. id .. ": " .. status)

    local complete = Questie.db.char and Questie.db.char.complete
    local saved = complete and complete[id] == true
    local raw = QuestieCompat.HasRawServerQuestCompletion
    local log = QuestieCompat.GetQuestLogIndexByID
    Questie:Print("[Server bridge] Questie " .. id .. ": saved complete " .. (complete and (saved and "yes" or "no") or "unknown")
        .. ", client completion cache " .. (raw and (raw(id) and "yes" or "no") or "unknown")
        .. ", in quest log " .. (log and (log(id) and "yes" or "no") or "unknown"))

    local now = GetTime()
    if not Fresh() or not watchToken or snapshotToken ~= watchToken then
        Questie:Print("[Server bridge] Live quest status unavailable. Check /qserver.")
        return
    end
    if pendingQuest or now < nextQuestRequest then
        Questie:Print("[Server bridge] Please wait before requesting another live quest status.")
        return
    end
    questRequest = questRequest + 1
    nextQuestRequest = now + 0.75
    pendingQuest = {token = watchToken, request = tostring(questRequest), id = tostring(id), deadline = now + 5}
    SendAddonMessage(PREFIX, "QUEST~" .. PROTOCOL_VERSION .. "~" .. watchToken .. "~" .. questRequest .. "~" .. id,
        "WHISPER", UnitName("player"))
end

local function HandleQuestStatus(fields)
    local pending = pendingQuest
    if not pending or pending.token ~= watchToken or fields[4] ~= pending.request or fields[5] ~= pending.id
        or GetTime() >= pending.deadline or not Fresh() then return end
    local prefix = "[Server bridge] Live quest " .. pending.id .. ": "
    if #fields == 6 and fields[6] == "MISSING" then
        pendingQuest = nil
        Questie:Print(prefix .. "quest ID not found on this server")
        return
    end
    local status, history, cycle = questStates[fields[6]], fields[7], fields[8]
    if #fields ~= 8 or not status or (history ~= "0" and history ~= "1") then return end
    local detail = ""
    if cycle == "R" then
        detail = ", repeatable"
    elseif cycle ~= "N" then
        local period, done = cycle:match("^([DWMS])([01])$")
        if not period then return end
        detail = ", completed " .. questPeriods[period] .. " " .. (done == "1" and "yes" or "no")
    end
    pendingQuest = nil
    local complete = Questie.db.char and Questie.db.char.complete
    if cycle == "N" and complete and (complete[tonumber(pending.id)] == true) ~= (history == "1") then
        detail = " (differs from Questie's saved completion)"
    end
    Questie:Print(prefix .. status .. ", reward on record " .. (history == "1" and "yes" or "no") .. detail)
end

local function HandleMessage(message, distribution, sender)
    if distribution ~= "WHISPER" or sender ~= UnitName("player") or not watchToken
        or type(message) ~= "string" or #message > 240 then return end
    local fields = Split(message, "~")
    if fields[1] == "INFO" then HandleInfo(fields); return end
    if fields[2] ~= PROTOCOL_VERSION or fields[3] ~= watchToken then return end
    if fields[1] == "QUEST" then HandleQuestStatus(fields); return end
    if fields[1] == "MBEGIN" or fields[1] == "MPART" or fields[1] == "MEND" then HandlePatrol(fields); return end
    local sequence = Integer(fields[4], 9007199254740991)
    if not sequence or sequence <= lastSequence then return end
    local now = GetTime()
    if fields[1] == "ALIVE" and #fields == 5 then
        -- A heartbeat only confirms an already complete, fresh snapshot. It cannot
        -- create state, finish a partial batch, or revive expired information.
        if assembly or forceSnapshot or not Fresh() or snapshotToken ~= watchToken
            or not QuestieServer:HasCapability("HEARTBEAT") then return end
        local confirmed = Integer(fields[5], 9007199254740991)
        if not confirmed or confirmed < 1 then return end
        if confirmed ~= snapshotSequence then
            -- We missed a changed snapshot. Ask for a complete replacement instead
            -- of extending the lifetime of stale quest availability.
            forceSnapshot, pendingUntil, pendingRenewal, nextRequestAt = true, nil, false, 0
            return
        end
        lastSequence, lastReplyAt = sequence, now
        heartbeatCount = heartbeatCount + 1
        if pendingRenewal then pendingUntil, pendingRenewal = nil, false end
    elseif fields[1] == "BEGIN" and #fields == 9 then
        if pendingUntil and now > pendingUntil then return end
        if assembly and sequence <= assembly.sequence then return end
        local rows, parts = Integer(fields[6], 4096), Integer(fields[7], 1024)
        if not rows or not parts or (rows == 0) ~= (parts == 0) or parts > rows then return end
        local caps = ParseCapabilities(fields[5])
        if not caps then return end
        local id, reuse = fields[8], fields[9] == "R"
        if not CatalogId(id) then return end
        local shared = reuse and 0 or Integer(fields[9], rows)
        if not shared then return end
        if reuse and not CatalogMatches(id, caps) then
            forceSnapshot, pendingUntil, pendingRenewal, assembly, nextRequestAt = true, nil, false, nil, 0
            return
        end
        if rows + (reuse and catalog.rowCount or 0) > 4096 then return end
        assembly = {sequence = sequence, caps = caps, rowCount = rows, partCount = parts, parts = {}, untilTime = now + 5, catalogId = id, catalogRows = shared, reuseCatalog = reuse}
        if pendingUntil then pendingUntil = assembly.untilTime end
    elseif assembly and sequence == assembly.sequence and now <= assembly.untilTime then
        if fields[1] == "PART" and #fields == 6 then
            local index = Integer(fields[5], assembly.partCount)
            if not index or index < 1 or assembly.parts[index] or #fields[6] > 150 or fields[6] == "" then
                assembly = nil
                return
            end
            assembly.parts[index] = fields[6]
        elseif fields[1] == "END" and #fields == 4 then
            local batch = assembly
            if batch.reuseCatalog and not CatalogMatches(batch.catalogId, batch.caps) then
                forceSnapshot, pendingUntil, pendingRenewal, assembly, nextRequestAt = true, nil, false, nil, 0
                return
            end
            local result = ParseRows(batch)
            assembly = nil
            if not result then return end
            if not batch.reuseCatalog then
                catalog = {id = batch.catalogId, rowCount = batch.catalogRows, state = batch.catalogState, caps = batch.caps}
                catalogCount = catalogCount + 1
            else
                catalogReuseCount = catalogReuseCount + 1
            end
            result.wireRows, result.wireParts = batch.rowCount, batch.partCount
            snapshot, lastSequence, lastReplyAt = result, sequence, now
            snapshot.receivedAt = now
            iccContextPending = false
            phaseContextPending = false
            giverContextPending = false
            snapshotToken, snapshotSequence = watchToken, sequence
            snapshotCount = snapshotCount + 1
            pendingUntil, pendingRenewal, forceSnapshot = nil, false, false
            nextRequestAt = math.min(nextRequestAt, now + 20, lastRequestAt + 20)
            Integrations:Refresh()
        end
    end
end

-- Hashes identify source commits only. Fork ancestry and SQL contents cannot
-- be inferred from two revision strings, even when the prefixes match.
local function QuestSourceStatus()
    local source = QuestieLoader:ImportModule("QuestieDB").questSourceRevision
    if type(source) ~= "string" or (#source ~= 40 and #source ~= 64) or not source:match("^%x+$") then
        return "unknown"
    end
    local label = source:sub(1, 12)
    if not serverInfo then return label end
    local revision = serverInfo.revision:match("^(%x+)%+?$")
    if not revision or #revision < 7 or #revision > #source then return label end
    if source:sub(1, #revision):lower() == revision:lower() then
        return label .. " (same base revision)"
    end
    return label .. " (different revision, compatible forks may differ)"
end

function QuestieServer:PrintVersions()
    local addonVersion = GetAddOnMetadata(QuestieCompat.addonName or "Questie-335", "Version") or "unknown"
    Questie:Print("[Server bridge] Client: Questie " .. addonVersion .. "; protocol " .. PROTOCOL_VERSION)
    if serverInfo then
        Questie:Print("[Server bridge] Server: mod-questie-bridge " .. serverInfo.version .. "; protocol "
            .. serverInfo.protocol .. "; AC revision " .. serverInfo.revision .. " (last handshake "
            .. math.floor(GetTime() - serverInfo.receivedAt) .. "s ago)")
    else
        Questie:Print("[Server bridge] Server version information unavailable.")
    end
    Questie:Print("[Server bridge] Quest DB source: " .. QuestSourceStatus())
    if serverInfo and serverInfo.worldDB then
        local modified = serverInfo.revision:sub(-1) == "+" and " (local changes)" or ""
        Questie:Print("[Server bridge] Server commit date: " .. serverInfo.commitDate .. modified
            .. ", World DB: " .. serverInfo.worldDB)
    end
end

function QuestieServer:PrintStatus(poolId)
    self:PrintVersions()
    if not Fresh() then
        if serverInfo and serverInfo.status == "MISMATCH" then
            Questie:Print("[Server bridge] Last handshake: protocol mismatch; client requires " .. PROTOCOL_VERSION
                .. ", server provides " .. serverInfo.protocol .. ". Install matching Questie and module builds.")
        elseif serverInfo and serverInfo.status == "DISABLED" then
            Questie:Print("[Server bridge] Last handshake: bridge disabled or no state capabilities enabled.")
        elseif pendingUntil then
            Questie:Print("[Server bridge] Waiting for a complete server snapshot.")
        elseif not serverInfo then
            Questie:Print("[Server bridge] No bridge response; module may be absent or communication unavailable.")
        end
        Questie:Print("[Server bridge] No fresh server state; using existing calendar and manual settings.")
        return
    end
    local caps = {}
    for cap in pairs(snapshot.caps) do caps[#caps + 1] = cap end
    table.sort(caps)
    Questie:Print("[Server bridge] Live state (" .. math.floor(GetTime() - lastReplyAt) .. "s): " .. table.concat(caps, ", "))
    Questie:Print("[Server bridge] Updates this session: " .. snapshotCount .. " snapshots, " .. heartbeatCount .. " heartbeats")
    Questie:Print("[Server bridge] Catalogs: " .. catalogCount .. " full, " .. catalogReuseCount .. " reused; last update: " .. snapshot.wireRows .. " rows, " .. snapshot.wireParts .. " parts")
    local disabled = self:GetDisabledQuests()
    if disabled then Questie:Print("[Server bridge] Disabled quests: " .. #disabled) end
    if self:HasCapability("QUESTGIVERS") then
        local count = 0
        for _, spawns in pairs(snapshot.giverSpawns) do
            for _, active in pairs(spawns) do if not active then count = count + 1 end end
        end
        Questie:Print("[Server bridge] Questgivers: " .. count .. " unavailable observed NPC spawns in zone " .. snapshot.giverZone)
    end
    if self:HasCapability("QUESTGIVERTEMPLATES") then
        Questie:Print("[Server bridge] Restricted questgiver templates: " .. snapshot.giverTemplateCount)
    end
    local poolQuests = self:GetPooledQuests(poolId)
    if not poolQuests then
        Questie:Print("[Server bridge] Quest pool selection unavailable.")
    else
        local db = QuestieLoader:ImportModule("QuestieDB")
        local pools, selected, unknown = {}, 0, 0
        for _, id in ipairs(poolQuests) do
            pools[self:GetQuestPoolId(id)] = true
            local active = self:IsPooledQuestActive(id)
            if active then selected = selected + 1 end
            local name = db.QueryQuestSingle(id, "name")
            if not name then unknown = unknown + 1 end
            if poolId then
                Questie:Print("[Server bridge] Pool " .. poolId .. ": " .. id .. " "
                    .. (active and "selected" or "inactive") .. " - " .. (name or "unknown to Questie"))
            end
        end
        local poolCount = 0
        for _ in pairs(pools) do poolCount = poolCount + 1 end
        Questie:Print("[Server bridge] Quest pools: " .. poolCount .. " pools, " .. #poolQuests
            .. " quests, " .. selected .. " selected, " .. unknown .. " unknown to Questie")
        if poolId then
            if #poolQuests == 0 then Questie:Print("[Server bridge] No reported quest members for pool " .. poolId) end
            return
        end
    end
    local events = self:GetActiveEvents()
    if not events then
        Questie:Print("[Server bridge] Event activity unavailable.")
    elseif #events == 0 then
        Questie:Print("[Server bridge] Active event IDs: none")
    else
        for first = 1, #events, 20 do
            Questie:Print("[Server bridge] Active event IDs (" .. #events .. "): "
                .. table.concat(events, ", ", first, math.min(first + 19, #events)))
        end
    end
    Questie:Print("[Server bridge] Fishing 15/62/90: " .. tostring(self:IsEventActive(15)) .. "/"
        .. tostring(self:IsEventActive(62)) .. "/" .. tostring(self:IsEventActive(90))
        .. "; winner: " .. tostring(self:GetWorldState(198)) .. "; Scourge: " .. tostring(self:IsScourgeInvasionActive())
        .. "; Quel'Danas phase (0-3): " .. tostring(self:GetProgressValue(3426, "QUELDANAS")))
    Questie:Print("[Server bridge] Kalu'ak turn-ins 63: " .. tostring(self:IsEventActive(63))
        .. "; derby finished: " .. tostring(self:IsKaluakDerbyFinished()))
    self:PrintWintergraspStatus(false)
    if self:HasCapability("ICC") then self:PrintICCStatus(false) end
    if self:HasCapability("RESETS") then self:PrintResetStatus() end
    if self:HasCapability("PHASES") then self:PrintPhaseStatus() end
    if self:HasCapability("PATROLS") then self:PrintPatrolStatus() end
    if self:HasCapability("QUESTXP") then self:PrintXPStatus() end
    if self:HasCapability("QUESTREP") then self:PrintReputationStatus() end
    if self:HasCapability("QUESTMONEY") then self:PrintMoneyStatus() end
end

function QuestieServer:PrintMoneyStatus()
    local rates = self:GetQuestMoneyRates()
    if not rates then
        Questie:Print("[Server bridge] Quest money rates unavailable; using generated rewards at default rates.")
        return
    end
    Questie:Print(string.format("[Server bridge] Quest money: normal %.6gx; max-level bonus %.6gx; server level cap %d.",
        rates.normal, rates.bonus, rates.maxLevel))
end

function QuestieServer:PrintReputationStatus(factionId)
    local rates = self:GetQuestReputationRates()
    if not rates then
        Questie:Print("[Server bridge] Quest reputation rates unavailable; using generated faction rates and racial bonuses.")
        return
    end
    Questie:Print(string.format("[Server bridge] Quest reputation: gain %.6gx; grey quests %.6gx (level <= %d); reputation auras %+d%%; RAF %.6gx; %d faction rate overrides.",
        rates.gain, rates.lowLevel, rates.grayLevel, rates.auraModifier, rates.recruitAFriend, rates.factionCount))
    if factionId then
        local faction = rates.factions[factionId] or {1, 1, 1, 1, 1}
        Questie:Print(string.format("[Server bridge] Faction %d quest rates: normal %.6gx; daily %.6gx; weekly %.6gx; monthly %.6gx; repeatable %.6gx.",
            factionId, faction[1], faction[2], faction[3], faction[4], faction[5]))
    end
end

function QuestieServer:PrintXPStatus()
    local rates = self:GetQuestXPRates()
    if not rates then
        Questie:Print("[Server bridge] Quest XP rates unavailable; using generated XP and equipped-item bonuses.")
        return
    end
    Questie:Print(string.format("[Server bridge] Quest XP: normal %.6gx; dungeon finder %.6gx; quest-XP auras %.6gx; server level cap %d.",
        rates.normal, rates.dungeonFinder, rates.aura, rates.maxLevel))
end

function QuestieServer:PrintPatrolStatus(entry)
    local state = self:GetPatrolPositions()
    if not state then
        Questie:Print("[Server bridge] Live patrol positions unavailable; using the usual locations and patrol lines.")
        return
    end
    Questie:Print(string.format("[Server bridge] Patrols: map %d; zone %d; %d live questgiver spawns; sample %.1fs old.",
        state.map, state.zone, state.count, GetTime() - state.receivedAt))
    if state.status == "OVERFLOW" then
        Questie:Print("[Server bridge] Patrol limit exceeded; using the usual locations.")
    end
    if entry then
        local positions = state.byEntry[entry] or {}
        if #positions == 0 then
            Questie:Print("[Server bridge] NPC " .. entry .. ": no loaded, visible moving questgiver in your current zone.")
        else
            for _, position in ipairs(positions) do
                Questie:Print(string.format("[Server bridge] NPC %d; spawn %d; world X %.3f, Y %.3f.",
                    entry, position.spawn, position.worldY, position.worldX))
            end
        end
    end
end

function QuestieServer:PrintResetStatus()
    local resets = self:GetQuestResetTimes()
    if not resets then
        Questie:Print("[Server bridge] Server quest reset timing unavailable; using Questie's fallback schedule.")
        return
    end
    for _, period in ipairs({"weekly", "monthly"}) do
        local remaining = math.max(0, math.ceil(resets[period] - resets.serverTime))
        Questie:Print("[Server bridge] " .. period:gsub("^%l", string.upper)
            .. " quest reset: " .. resets[period] .. " (Unix seconds); in " .. remaining .. "s")
    end
end

function QuestieServer:PrintPhaseStatus()
    local context = self:GetPhaseContext()
    if not context then
        Questie:Print("[Server bridge] Phase visibility unavailable; using Questie's usual locations.")
        return
    end
    Questie:Print("[Server bridge] Phase context: map " .. context.map .. "; zone " .. context.zone
        .. "; area " .. context.area .. "; mask " .. context.mask)
    local region = self:GetPhaseRegion(context)
    if not region then
        Questie:Print("[Server bridge] Outside supported story regions; using Questie's usual locations.")
        return
    end
    Questie:Print("[Server bridge] Story-phase locations: " .. region .. "; current subarea only.")
    local visible, hidden = {}, {}
    for _, mask in ipairs(phaseMasks) do
        local list = self:GetSpawnPhaseVisibility(context.map, context.area, mask) and visible or hidden
        list[#list + 1] = tostring(mask)
    end
    Questie:Print("[Server bridge] Visible spawn masks: " .. table.concat(visible, ", "))
    Questie:Print("[Server bridge] Hidden spawn masks: " .. table.concat(hidden, ", "))
end

function QuestieServer:PrintICCStatus(detailed)
    local state = self:GetICCState()
    if not state or not state.loaded then
        Questie:Print("[Server bridge] ICC weekly selection unavailable" .. (iccContextPending and "; updating raid context." or "."))
        return
    end
    if not state.inside then
        Questie:Print("[Server bridge] ICC: outside the raid; using existing quest availability.")
        return
    end
    local difficulties = {[0] = "10-player Normal", [1] = "25-player Normal",
        [2] = "10-player Heroic", [3] = "25-player Heroic"}
    local db = QuestieLoader:ImportModule("QuestieDB")
    local family = state.family == 0 and "not selected (defeat Lord Marrowgar)"
        or (db.QueryQuestSingle(state.family, "name") or ("unknown family " .. state.family))
    Questie:Print("[Server bridge] ICC: instance " .. state.instance .. "; " .. difficulties[state.difficulty]
        .. "; weekly family: " .. family)
    if state.family == 24872 and not state.respiteReady then
        Questie:Print("[Server bridge] ICC: Respite unlock pending; rescue Valithria Dreamwalker.")
    end
    if detailed then
        for _, id in ipairs(self:GetICCQuests()) do
            Questie:Print("[Server bridge] ICC quest " .. id .. " "
                .. (self:GetQuestAvailabilityState(id) and "permitted" or "inactive")
                .. " - " .. (db.QueryQuestSingle(id, "name") or "unknown to Questie"))
        end
    end
end

function QuestieServer:PrintWintergraspStatus(detailed)
    local state = self:GetWintergraspState()
    if not state then
        Questie:Print("[Server bridge] Wintergrasp state unavailable.")
        return
    end
    if not state.loaded then
        Questie:Print("[Server bridge] Wintergrasp: battlefield not initialized; quest gates unknown.")
        return
    end
    local teams = {[0] = "Alliance", [1] = "Horde"}
    Questie:Print("[Server bridge] Wintergrasp: enabled " .. tostring(state.enabled)
        .. "; battle " .. tostring(state.battle) .. "; defender " .. teams[state.defender]
        .. "; attacker " .. teams[1 - state.defender])
    if detailed then
        local db = QuestieLoader:ImportModule("QuestieDB")
        for _, id in ipairs(self:GetWintergraspQuests()) do
            Questie:Print("[Server bridge] Wintergrasp quest " .. id .. " "
                .. (self:GetQuestAvailabilityState(id) and "permitted" or "inactive")
                .. " - " .. (db.QueryQuestSingle(id, "name") or "unknown to Questie"))
        end
    end
end

function QuestieServer:Initialize()
    if frame then return end
    Integrations:Initialize()
    frame = CreateFrame("Frame")
    frame:RegisterEvent("CHAT_MSG_ADDON")
    frame:RegisterEvent("PLAYER_ENTERING_WORLD")
    frame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    frame:RegisterEvent("ZONE_CHANGED")
    frame:RegisterEvent("ZONE_CHANGED_INDOORS")
    frame:SetScript("OnEvent", function(_, event, prefix, message, distribution, sender)
        if event == "CHAT_MSG_ADDON" and prefix == PREFIX then
            HandleMessage(message, distribution, sender)
        elseif event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA"
            or event == "ZONE_CHANGED" or event == "ZONE_CHANGED_INDOORS" then
            local _, instanceType = IsInInstance()
            local refreshICC = (event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA")
                and snapshot and snapshot.caps.ICC and (snapshot.icc.inside or instanceType == "raid")
            local majorTransition = event == "PLAYER_ENTERING_WORLD" or event == "ZONE_CHANGED_NEW_AREA"
            local phase = snapshot and snapshot.phaseContext
            local refreshPhases = snapshot and snapshot.caps.PHASES
                and (majorTransition or (phase and PhaseRegion(phase.map, phase.area, phase.zone)))
            local refreshPatrol = majorTransition and snapshot and snapshot.caps.PATROLS
            local refreshQuestgivers = majorTransition and snapshot and snapshot.caps.QUESTGIVERS
            if majorTransition then patrol, patrolAssembly = nil, nil end
            if refreshICC or refreshPhases or refreshPatrol or refreshQuestgivers then
                -- Clear old local context immediately. A new WATCH/token prevents
                -- an in-flight reply or heartbeat from restoring the previous area/raid.
                iccContextPending = refreshICC or iccContextPending
                phaseContextPending = refreshPhases or phaseContextPending
                giverContextPending = refreshQuestgivers or giverContextPending
                pendingUntil, pendingRenewal, assembly, watchToken = nil, false, nil, nil
                forceSnapshot, nextRequestAt = true, 0
                Integrations:Refresh()
            end
        end
    end)
    frame:SetScript("OnUpdate", function()
        local now = GetTime()
        if pendingQuest and (now >= pendingQuest.deadline or pendingQuest.token ~= watchToken or not Fresh()) then
            Questie:Print("[Server bridge] No live reply for quest " .. pendingQuest.id .. ". Check /qserver and the bridge version.")
            pendingQuest = nil
        end
        if pendingUntil and now >= pendingUntil then
            pendingUntil, assembly, watchToken = nil, nil, nil
            if pendingRenewal or subscriptionsDirty then
                -- A server restart/config change can remove the subscription.
                -- A failed renewal recovers through a new full WATCH request.
                forceSnapshot, nextRequestAt = true, 0
            end
            pendingRenewal = false
        end
        if assembly and now > assembly.untilTime then assembly = nil end
        if patrolAssembly and now > patrolAssembly.untilTime then patrolAssembly = nil end
        if snapshot and not Fresh() then
            catalog = nil
            snapshot, lastReplyAt, snapshotToken, snapshotSequence = nil, nil, nil, nil
            pendingUntil, pendingRenewal, assembly = nil, false, nil
            forceSnapshot, nextRequestAt = true, 0
            Integrations:Refresh()
        end
        if now >= nextPreferenceCheck then
            nextPreferenceCheck = now + 1
            local profile = Questie.db.profile
            local preferences = tostring(profile.showEventQuests) .. ":" .. tostring(profile.showScourgeInvasionQuests)
                .. ":" .. tostring(profile.showSunsReachQuests) .. ":" .. tostring(profile.isleOfQuelDanasPhase)
            if previousPreferences and previousPreferences ~= preferences then Integrations:Refresh() end
            previousPreferences = preferences
        end
        if Patrol.needsUpdate and now >= (Patrol.nextCheck or 0) and Patrol.Update then Patrol:Update(now) end
        Request()
    end)
    SLASH_QUESTIESERVER1 = "/qserver"
    SlashCmdList.QUESTIESERVER = function(command)
        command = command or ""
        if command:match("^%s*$") then self:PrintStatus(); return end
        if command:match("^%s*versions%s*$") then self:PrintVersions(); return end
        if command:match("^%s*wintergrasp%s*$") then self:PrintWintergraspStatus(true); return end
        if command:match("^%s*icc%s*$") then self:PrintICCStatus(true); return end
        if command:match("^%s*resets%s*$") then self:PrintResetStatus(); return end
        if command:match("^%s*phases%s*$") then self:PrintPhaseStatus(); return end
        if command:match("^%s*patrol%s*$") then self:PrintPatrolStatus(); return end
        if command:match("^%s*xp%s*$") then self:PrintXPStatus(); return end
        if command:match("^%s*money%s*$") then self:PrintMoneyStatus(); return end
        if command:match("^%s*levels%s*$") then
            local count = self:HasCapability("QUESTMINLEVELS") and snapshot.minCount
            Questie:Print("[Server bridge] Minimum quest levels: " .. (count and (count .. " override(s)") or "unavailable"))
            return
        end
        if command:match("^%s*conditions%s*$") then
            local ids = self:GetConditionRestrictedQuests()
            Questie:Print("[Server bridge] Quest conditions: " .. (ids and (#ids .. " restricted quest(s): " .. table.concat(ids, ", ")) or "unknown/unavailable"))
            return
        end
        local factionId = Integer(command:match("^%s*rep%s+(%d+)%s*$"), 4294967295)
        if command:match("^%s*rep%s*$") or (factionId and factionId > 0) then
            self:PrintReputationStatus(factionId); return
        end
        local patrolEntry = Integer(command:match("^%s*patrol%s+(%d+)%s*$"), 4294967295)
        if patrolEntry and patrolEntry > 0 then self:PrintPatrolStatus(patrolEntry); return end
        local giverId = Integer(command:match("^%s*giver%s+(%d+)%s*$"), 4294967295)
        if giverId and giverId > 0 then
            local template = self:GetNPCQuestgiverTemplateState(giverId)
            Questie:Print("[Server bridge] NPC " .. giverId .. " template: " .. (template == false and "restricted" or "unknown/unrestricted"))
            local ids = self:GetUnavailableQuestgiverSpawns(giverId)
            if not ids then
                Questie:Print("[Server bridge] NPC " .. giverId .. ": unknown")
            elseif #ids == 0 then
                Questie:Print("[Server bridge] NPC " .. giverId .. ": no unavailable spawns reported; unobserved spawns remain unknown")
            else
                Questie:Print("[Server bridge] NPC " .. giverId .. ": " .. #ids .. " unavailable observed spawn(s): " .. table.concat(ids, ", "))
            end
            return
        end
        local questId = Integer(command:match("^%s*quest%s+(%d+)%s*$"), 4294967295)
        if questId and questId > 0 then PrintQuestStatus(questId); return end
        local id = Integer(command:match("^%s*pool%s+(%d+)%s*$"), 4294967295)
        if id and id > 0 then self:PrintStatus(id); return end
        Questie:Print("[Server bridge] Usage: /qserver, /qserver versions, /qserver quest <quest ID>, /qserver levels, /qserver giver <NPC ID>, /qserver pool <pool ID>, /qserver wintergrasp, /qserver icc, /qserver resets, /qserver phases, /qserver patrol [NPC ID], /qserver xp, /qserver rep [faction ID], or /qserver money")
    end
    Request()
end
