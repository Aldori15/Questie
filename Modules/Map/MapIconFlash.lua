---@class MapIconFlash
local MapIconFlash = QuestieLoader:CreateModule("MapIconFlash")
local QuestieMap = QuestieLoader:ImportModule("QuestieMap")
local QuestieWaypoints = QuestieLoader:ImportModule("QuestieWaypoints")
local C_Timer = QuestieCompat.C_Timer
local WorldMapFrame = QuestieCompat.WorldMapFrame
local pendingFlash

local function CancelPendingFlash()
    if pendingFlash then
        pendingFlash:Cancel()
        pendingFlash = nil
    end
end

local function _RefreshWorldMapPins()
    if QuestieCompat.HBDPins and QuestieCompat.HBDPins.UpdateWorldMap then
        QuestieCompat.HBDPins.UpdateWorldMap(true)
    end
end

local objectiveFlashTicker
local objectiveFlashRestore

local function IsolateTargets(targets)
    local hidden, patrolData = {}, {}
    for _, target in pairs(targets) do patrolData[target.data] = true end
    local function HideIcon(frameName)
        local icon = _G[frameName]
        if icon and not icon.miniMapIcon and not targets[icon] and icon:IsShown() then
            hidden[icon] = icon.data
            icon._hidden_by_flash = true
            icon:Hide()
        end
    end
    for _, framelist in pairs(QuestieMap.questIdFrames) do
        for _, frameName in pairs(framelist) do HideIcon(frameName) end
    end
    for _, entries in pairs(QuestieMap.manualFrames or {}) do
        for _, framelist in pairs(entries) do
            for _, frameName in pairs(framelist) do HideIcon(frameName) end
        end
    end

    if QuestieWaypoints.SetSolo then QuestieWaypoints.SetSolo(patrolData) end
    return hidden
end

local function Play(frames, solo, shouldContinue)
    CancelPendingFlash()
    if objectiveFlashRestore then objectiveFlashRestore() end

    local targets = {}
    for _, frame in pairs(frames) do
        if not frame.miniMapIcon and frame.data then
            targets[frame] = {data = frame.data, width = frame:GetWidth(), height = frame:GetHeight()}
        end
    end
    if not next(targets) then return end
    local hidden = solo and IsolateTargets(targets)

    local function RestoreSizes()
        for frame, target in pairs(targets) do
            if not target.restored then
                if frame.data == target.data then
                    frame:SetWidth(target.width)
                    frame:SetHeight(target.height)
                end
                target.restored = true
            end
        end
    end
    local ticker
    local function RestoreFlash()
        if objectiveFlashTicker ~= ticker then return end
        ticker:Cancel()
        RestoreSizes()
        objectiveFlashTicker, objectiveFlashRestore = nil, nil
        if not solo then return end
        for frame, data in pairs(hidden) do
            if frame.data == data and frame._hidden_by_flash then
                frame._hidden_by_flash = nil
                frame:Show()
            end
        end
        if QuestieWaypoints.SetSolo then QuestieWaypoints.SetSolo(nil) end
        _RefreshWorldMapPins()
    end

    local flashW, growing, flashDone, finishing = 1, true, 0, false
    ticker = C_Timer.NewTicker(0.065, function()
        if objectiveFlashTicker ~= ticker or finishing then return end
        if shouldContinue and not shouldContinue() then
            RestoreFlash()
            return
        end
        for frame, target in pairs(targets) do
            if frame.data == target.data then
                frame:SetWidth(target.width + flashW)
                frame:SetHeight(target.height + flashW)
            end
        end
        if growing then
            flashW = flashW + (16 - flashW) / 2 + 0.06
            if flashW >= 9.5 then growing = false end
        else
            flashW = flashW - 2
            if flashW < 1 then
                growing = true
                flashDone = flashDone + 1
                if flashDone == 2 then
                    finishing = true
                    C_Timer.After(0.1, function()
                        if objectiveFlashTicker ~= ticker then return end
                        ticker:Cancel()
                        RestoreSizes()
                    end)
                    C_Timer.After(0.5, RestoreFlash)
                end
            end
        end
    end)
    objectiveFlashTicker, objectiveFlashRestore = ticker, RestoreFlash
end

function MapIconFlash.FlashFrames(frames, shouldContinue)
    Play(frames, true, shouldContinue)
end

function MapIconFlash.Pulse(frames)
    Play(frames, false)
end

---A frame may be queued or on another map, but must belong to a visible icon type.
function MapIconFlash.IsFlashable(frame)
    return frame and not frame.miniMapIcon and frame.data and frame.UiMapID
        and not frame.hidden and not frame._needsUnload
end

---Find the closest map with a target pin. If the player is on another continent,
---fall back to a stable map ID.
function MapIconFlash.GetTargetMap(frames)
    local hbd = QuestieCompat.HBD
    local playerX, playerY, playerInstance
    if hbd then playerX, playerY, playerInstance = hbd:GetPlayerWorldPosition() end
    local bestMap, bestDistance
    for _, frame in pairs(frames) do
        if MapIconFlash.IsFlashable(frame) then
            local mapId = frame.UiMapID
            local distance = math.huge
            if playerX and playerY and frame.x and frame.y then
                local x, y, instance = hbd:GetWorldCoordinatesFromZone(frame.x / 100, frame.y / 100, mapId)
                if x and y and instance == playerInstance then
                    distance = (x - playerX)^2 + (y - playerY)^2
                end
            end
            if not bestMap or distance < bestDistance or (distance == bestDistance and mapId < bestMap) then
                bestMap, bestDistance = mapId, distance
            end
        end
    end
    return bestMap
end

---Open Journey's target map and wait for its queued world map pins.
function MapIconFlash.OpenMapAndFlash(frames, mapId)
    if not mapId or InCombatLockdown() then return false end
    CancelPendingFlash()
    if objectiveFlashRestore then objectiveFlashRestore() end

    WorldMapFrame:Show()
    WorldMapFrame:SetMapID(mapId)

    local function IsOnTargetMap()
        return WorldMapFrame:IsShown() and WorldMapFrame:GetMapID() == mapId
    end
    if not IsOnTargetMap() then return false end

    local candidates = {}
    for _, frame in pairs(frames) do
        if MapIconFlash.IsFlashable(frame) and frame.UiMapID == mapId then
            candidates[frame] = frame.data
        end
    end
    if not next(candidates) then return true end

    local function TryFlash(lastCheck)
        if not IsOnTargetMap() then return true end
        local targets, stillQueued = {}, false
        for frame, data in pairs(candidates) do
            if frame.data == data and MapIconFlash.IsFlashable(frame) and frame.UiMapID == mapId then
                if not frame._loaded then
                    stillQueued = true
                elseif frame:IsShown() then
                    targets[#targets + 1] = frame
                end
            end
        end
        if stillQueued and not lastCheck then return false end
        if #targets > 0 then MapIconFlash.FlashFrames(targets, IsOnTargetMap) end
        return true
    end

    if not TryFlash(false) then
        local checks = 0
        pendingFlash = C_Timer.NewTicker(0.05, function(ticker)
            if pendingFlash ~= ticker then return end
            checks = checks + 1
            if TryFlash(checks >= 40) then CancelPendingFlash() end
        end)
    end
    return true
end
