---@class QuestieFrame
local QuestieFrame = QuestieLoader:CreateModule("QuestieFrame")
local _QuestieFrame = QuestieFrame.private
local QuestieWaypoints = QuestieLoader:ImportModule("QuestieWaypoints")
---@type QuestieMap
local QuestieMap = QuestieLoader:ImportModule("QuestieMap")
---@type QuestieDBMIntegration
local QuestieDBMIntegration = QuestieLoader:ImportModule("QuestieDBMIntegration")
---@type QuestieDB
local QuestieDB = QuestieLoader:ImportModule("QuestieDB")
---@type QuestieLink
local QuestieLink = QuestieLoader:ImportModule("QuestieLink")
---@type QuestieQuest
local QuestieQuest = QuestieLoader:ImportModule("QuestieQuest")
---@type QuestieIconVisibility
local QuestieIconVisibility = QuestieLoader:ImportModule("QuestieIconVisibility")
---@type QuestieLib
local QuestieLib = QuestieLoader:ImportModule("QuestieLib")
---@type TrackerUtils
local TrackerUtils = QuestieLoader:ImportModule("TrackerUtils")
local QuestiePlayer = QuestieLoader:ImportModule("QuestiePlayer")

--- COMPATIBILITY ---
local C_Map = QuestieCompat.C_Map
local WorldMapFrame = QuestieCompat.WorldMapFrame

local HBDPins = QuestieCompat.HBDPins or LibStub("HereBeDragonsQuestie-Pins-2.0")

local NON_MONO_OBJECTIVE_GLOW_ALPHA = 0.45
local reducedObjectiveGlowIconTypes = {
    [3] = true, -- Questie.ICON_TYPE_EVENT
    [5] = true, -- Questie.ICON_TYPE_TALK
    [17] = true, -- Questie.ICON_TYPE_INTERACT
    [19] = true, -- Questie.ICON_TYPE_MOUNT_UP
}

local function GetObjectiveGlowAlpha(frame, alpha)
    alpha = alpha or frame.texture.a or 1

    if frame.data and reducedObjectiveGlowIconTypes[frame.data.Icon] then
        return alpha * NON_MONO_OBJECTIVE_GLOW_ALPHA
    end

    return alpha
end

---@class IconTexture : Texture
---@field r number
---@field g number
---@field b number
---@field a number
---@field OLDSetVertexColor function
---@field questBadge Texture?

---@param frameId number
---@param OnEnter function
---@return IconFrame
function QuestieFrame.CreateIconFrame(frameId, OnEnter)
    ---@class IconFrame : Button
    ---@field isManualIcon boolean
    ---@field data table
    local newFrame = CreateFrame("Button", "QuestieFrame" .. frameId)
    newFrame.frameId = frameId;

    -- Add the frames to the ignore list of the Minimap Button Bag (MBB) addon
    -- This is quite ugly but the only thing we can do currently from our side
    -- Check #1504
    if MBB_Ignore then
        tinsert(MBB_Ignore, newFrame:GetName())
    end
    newFrame.isSkinned = true -- prevents ElvUI_Enhanced_MinimapButtonGrabber from hidding our pins

    newFrame:SetSize(16, 16)
    newFrame:EnableMouse(true)

    -- Textures remain within one frame and use sublayers only for their
    -- internal ordering. Icon-to-icon ordering is handled by frame levels.
    ---@type IconTexture
    local newTexture = newFrame:CreateTexture(nil, "OVERLAY", nil, 0)
    newTexture:SetAllPoints(newFrame)

    local overlayTexture = newFrame:CreateTexture(nil, "OVERLAY", nil, 1)
    overlayTexture:SetAllPoints(newFrame)
    overlayTexture:Hide()

    ---@type IconTexture
    local glowTexture = newFrame:CreateTexture(nil, "ARTWORK", nil, -1)
    glowTexture:SetPoint("CENTER", newFrame, 0, 0)
    glowTexture:SetSize(18, 18)
    glowTexture:SetTexture(Questie.icons["glow"])
    glowTexture:Hide()

    newFrame.texture = newTexture;
    newFrame.texture.OLDSetVertexColor = newFrame.texture.SetVertexColor;
    newFrame.texture.SetVertexColor = _QuestieFrame.SetVertexColor
    newFrame.texture:SetVertexColor(1, 1, 1, 1);

    newFrame.overlayTexture = overlayTexture

    newFrame.glowTexture = glowTexture
    newFrame.glowTexture.OLDSetVertexColor = newFrame.glowTexture.SetVertexColor;
    newFrame.glowTexture.SetVertexColor = _QuestieFrame.SetVertexColor
    newFrame.glowTexture:SetVertexColor(1, 1, 1, 1);

    newFrame:SetScript("OnEnter", OnEnter);        --Script Toolip
    newFrame:SetScript("OnLeave", _QuestieFrame.OnLeave) --Script Exit Tooltip
    newFrame:RegisterForClicks("RightButtonUp", "LeftButtonUp")
    newFrame:SetScript("OnClick", _QuestieFrame.OnClick);

    newFrame.GlowUpdate = _QuestieFrame.GlowUpdate
    newFrame.SetHoverHighlight = _QuestieFrame.SetHoverHighlight
    newFrame:SetScript("OnSizeChanged", _QuestieFrame.OnSizeChanged)
    newFrame.BaseOnShow = _QuestieFrame.BaseOnShow
    newFrame.BaseOnHide = _QuestieFrame.BaseOnHide

    newFrame.UpdateTexture = _QuestieFrame.UpdateTexture
    newFrame.SetQuestIcon = _QuestieFrame.SetQuestIcon
    newFrame.Unload = _QuestieFrame.Unload

    -- functions for fake hide/unhide
    newFrame.FadeOut = _QuestieFrame.FadeOut
    newFrame.FadeIn = _QuestieFrame.FadeIn
    newFrame.FakeHide = _QuestieFrame.FakeHide
    newFrame.FakeShow = _QuestieFrame.FakeShow
    newFrame.OnShow = _QuestieFrame.OnShow
    newFrame.OnHide = _QuestieFrame.OnHide
    newFrame.ShouldBeHidden = _QuestieFrame.ShouldBeHidden

    newFrame.data = nil
    newFrame:Hide()

    return newFrame
end

---@param self IconTexture
---@param r number
---@param g number
---@param b number
---@param a number?
function _QuestieFrame.SetVertexColor(self, r, g, b, a)
    self:OLDSetVertexColor(r, g, b, a)
    -- Save colors on the texture so glow updates avoid GetVertexColor calls.
    self.r = r or 1
    self.g = g or 1
    self.b = b or 1
    self.a = a or 1
    if self.questBadge then self.questBadge:SetAlpha(self.a) end
end

function QuestieFrame.ResetHoverHighlights(self)
    if self.data then
        if QuestieWaypoints.SetHighlighted then QuestieWaypoints.SetHighlighted(self.data, false) end

        if self.data.touchedPins then
            for i = #self.data.touchedPins, 1, -1 do
                local entry = self.data.touchedPins[i]
                local icon = entry.icon;
                if icon.data == entry.data then
                    icon.texture:SetVertexColor(unpack(entry.color));
                end
            end
            self.data.touchedPins = nil;
        end
    end
end

function _QuestieFrame:OnLeave()
    if WorldMapTooltip then
        WorldMapTooltip:Hide()
        WorldMapTooltip._Rebuild = nil
        WorldMapTooltip.ShownAsMapIcon = false
    end
    if GameTooltip then
        GameTooltip:Hide()
        GameTooltip._Rebuild = nil
        GameTooltip.ShownAsMapIcon = false
    end

    QuestieFrame.ResetHoverHighlights(self)

    QuestieCompat.SetupTooltip(self, true)
end

function _QuestieFrame:OnClick(button)
    if self and self.UiMapID and WorldMapFrame and WorldMapFrame:IsShown() and not IsModifierKeyDown() and not self.miniMapIcon then
        if button == "RightButton" then
            local currentMapParent = WorldMapFrame:GetMapID()
            if currentMapParent then
                local mapInfo = C_Map.GetMapInfo(currentMapParent)
                currentMapParent = mapInfo.parentMapID

                if currentMapParent and currentMapParent > 0 then
                    WorldMapFrame:SetMapID(currentMapParent)
                end
            end
        else
            if self.UiMapID ~= WorldMapFrame:GetMapID() then
                WorldMapFrame:SetMapID(self.UiMapID);
            end
        end
    else
        -- This will work in either the WorldMapFrame or the MiniMapFrame as long as there is an icon
        if self and self.UiMapID and button == "LeftButton" then
            local frameData = self.data
            if ChatEdit_GetActiveWindow() and frameData.QuestData then
                ChatEdit_InsertLink(QuestieLink:GetQuestInsertStringById(frameData.Id))
            else
                if frameData.Type == "available" and IsShiftKeyDown() then
                    StaticPopupDialogs["QUESTIE_CONFIRMHIDE"]:SetQuest(frameData.Id)
                    StaticPopup_Show("QUESTIE_CONFIRMHIDE")
                elseif frameData.Type == "manual" and IsShiftKeyDown() and not frameData.ManualTooltipData.disableShiftToRemove then
                    QuestieMap:UnloadManualFrames(frameData.id)
                end
            end
        end
    end

    -- TomTom integration
    if self and self.UiMapID and IsControlKeyDown() and TomTom and TomTom.AddWaypoint then
        local title = self.data.Name
        local questId = self.data.QuestData and self.data.Id
        local objectiveIndex = self.data.ObjectiveData and self.data.ObjectiveData.Index
        TrackerUtils:SetTomTomTarget(title, self.AreaID, self.x, self.y, questId, objectiveIndex)
    end

    -- Make sure we don't break the map ping feature - this allows us to ping our own icons.
    if self.miniMapIcon and button == "RightButton" and not IsModifierKeyDown() then
        local _, _, _, x, y = self:GetPoint()
        Minimap:PingLocation(x, y)
    end
end

local function ResizeHoverTextures(self)
    local width, height = self:GetWidth(), self:GetHeight()
    self.texture:SetSize(width * 1.2, height * 1.2)
    self.overlayTexture:SetSize(width * 1.2, height * 1.2)
    self.glowTexture:SetSize(width * 1.8, height * 1.8)
end

local function ResizeQuestBadge(self)
    if self.texture.questBadge then
        local scale = 0.62 * (self.questHovered and 1.2 or 1)
        self.questBadge:SetSize(self:GetWidth() * scale, self:GetHeight() * scale)
    end
end

function _QuestieFrame:OnSizeChanged()
    if self.questHovered then ResizeHoverTextures(self) end
    ResizeQuestBadge(self)
end

function _QuestieFrame:GlowUpdate()
    if self.questHovered then
        local alpha = GetObjectiveGlowAlpha(self)
        if self.glowTexture.a ~= alpha then self.glowTexture:SetVertexColor(1, 1, 1, alpha) end
        return
    end
    if self.glowTexture:IsShown() then
        --Due to this always being 1:1 we can assume that if one isn't correct, the other isn't either
        --We can also assume that both change at the same time so we only check one.
        if (self.glowTexture:GetWidth() ~= self:GetWidth() * 1.13) then
            self.glowTexture:SetSize(self:GetWidth() * 1.13, self:GetHeight() * 1.13)
        end
        if self.data and self.data.ObjectiveData and self.data.ObjectiveData.Color then
            local glowAlpha = GetObjectiveGlowAlpha(self)
            --Due to us now saving the alpha inside of the texture we don't need to check the main texture anymore.
            --The question is is it faster to get and compare or just set straight up?
            if (self.glowTexture.r ~= self.data.ObjectiveData.Color[1] or self.glowTexture.g ~= self.data.ObjectiveData.Color[2] or self.glowTexture.b ~= self.data.ObjectiveData.Color[3] or glowAlpha ~= self.glowTexture.a) then
                self.glowTexture:SetVertexColor(self.data.ObjectiveData.Color[1], self.data.ObjectiveData.Color[2], self.data.ObjectiveData.Color[3], glowAlpha)
            end
        end
    end
end

local function ApplyGlow(self)
    if self.questHovered then
        self.glowTexture:SetVertexColor(1, 1, 1, GetObjectiveGlowAlpha(self))
        self.glowTexture:Show()
        return
    end
    local data = self.data

    if ((self.miniMapIcon and Questie.db.profile.alwaysGlowMinimap) or ((not self.miniMapIcon) and Questie.db.profile.alwaysGlowMap)) and
        data and data.ObjectiveData and
        data.ObjectiveData.Color and
        (data.Type and (data.Type ~= "available" and data.Type ~= "complete")
        ) then
        self.glowTexture:SetSize(self:GetWidth() * 1.13, self:GetHeight() * 1.13)
        local _, _, _, alpha = self.texture:GetVertexColor()
        self.glowTexture:SetVertexColor(data.ObjectiveData.Color[1], data.ObjectiveData.Color[2], data.ObjectiveData.Color[3], GetObjectiveGlowAlpha(self, alpha))
        self.glowTexture:Show()
    else
        self.glowTexture:Hide()
    end
end

function _QuestieFrame:SetHoverHighlight(highlighted)
    if highlighted == (self.questHovered == true) then return end
    self.questHovered = highlighted or nil
    self.texture:ClearAllPoints()
    self.overlayTexture:ClearAllPoints()
    if highlighted then
        -- Resize only the artwork so the minimap anchor and click area stay in place.
        self.texture:SetPoint("CENTER", self)
        self.overlayTexture:SetPoint("CENTER", self)
        ResizeHoverTextures(self)
    else
        self.texture:SetAllPoints(self)
        self.overlayTexture:SetAllPoints(self)
    end
    ResizeQuestBadge(self)
    if self:IsShown() then ApplyGlow(self) end
end

function _QuestieFrame:BaseOnShow()
    if QuestieWaypoints.OwnerChanged then QuestieWaypoints.OwnerChanged(self) end
    local questId = self.data and not self.isManualIcon and self.data.Id
    local highlighted = questId and not self._needsUnload and QuestieMap.IsQuestHovered
        and QuestieMap:IsQuestHovered(questId)
    if (highlighted == true) ~= (self.questHovered == true) then
        self:SetHoverHighlight(highlighted == true)
    else
        ApplyGlow(self)
    end
end

function _QuestieFrame:BaseOnHide()
    if QuestieWaypoints.OwnerChanged then QuestieWaypoints.OwnerChanged(self) end
    self.glowTexture:Hide()
end

function _QuestieFrame:SetQuestIcon(texture)
    local target = self.texture.questBadge or self.texture
    target:SetTexture(texture)
end

local function ClearQuestBadge(self)
    if self.texture.questBadge then
        self.questBadge:Hide()
        self.questBadge:SetTexture(nil)
        self.texture.questBadge = nil
    end
end

function _QuestieFrame:UpdateTexture(texture)
    --Different settings depending on noteType
    local globalScale
    local objectiveColor
    local alpha

    if (self.miniMapIcon) then
        globalScale = Questie.db.profile.globalMiniMapScale;
        objectiveColor = Questie.db.profile.questMinimapObjectiveColors;
        -- Keep the current minimap alpha when only swapping icon texture.
        -- This avoids waiting for movement/fade ticks after level-threshold icon updates.
        alpha = self.texture.a or 1;
    else
        globalScale = Questie.db.profile.globalScale;
        objectiveColor = Questie.db.profile.questObjectiveColors;
        alpha = 1;
    end

    local pinTexture
    if self.data.StarterType == "Object" then
        pinTexture = Questie.icons.object
    elseif self.data.StarterType == "itemFromMonster" or self.data.StarterType == "itemFromObject" then
        pinTexture = Questie.icons.loot
    end

    if pinTexture then
        if not self.questBadge then
            self.questBadge = self:CreateTexture(nil, "OVERLAY")
            self.questBadge:SetPoint("TOPRIGHT", self.texture, "TOPRIGHT")
        end
        self.texture:SetTexture(pinTexture)
        self.texture.questBadge = self.questBadge
        self.questBadge:Show()
    else
        ClearQuestBadge(self)
    end
    self:SetQuestIcon(texture)

    if not pinTexture and self.data.TexCoords then
        self.texture:SetTexCoord(unpack(self.data.TexCoords))
    else
        self.texture:SetTexCoord(0, 1, 0, 1)
    end
    --self.data.Icon = texture;
    local colors = { 1, 1, 1 }

    local overlayTexture
    if self.data.isRaidQuest then
        overlayTexture = "raid_overlay.blp"
    elseif self.data.isDungeonQuest then
        overlayTexture = "dungeon_overlay.blp"
    end

    if overlayTexture then
        self.overlayTexture:SetTexture(QuestieLib.AddonPath .. "Icons\\" .. overlayTexture)
        self.overlayTexture:Show()
    else
        self.overlayTexture:Hide()
        self.overlayTexture:SetTexture(nil)
    end

    if self.data.IconColor ~= nil and objectiveColor then
        colors = self.data.IconColor
    end
    self.texture:SetVertexColor(colors[1], colors[2], colors[3], alpha);

    if self.data.IconScale then
        local scale = 16 * ((self.data:GetIconScale() or 1) * (globalScale or 0.7));
        self:SetSize(scale, scale)
    else
        self:SetSize(16, 16)
    end
    ResizeQuestBadge(self)

    -- Party member objectives (quests the local player does not have) are dimmed so they are
    -- visually distinct from the player's own quest icons. Frame alpha composes with the
    -- texture/minimap fade alpha. Runs on every draw, so recycled frames reset to 1.
    if self.data.ObjectiveData and self.data.ObjectiveData.IsPartyObjective then
        self:SetAlpha(0.5)
    else
        self:SetAlpha(1)
    end
end

function _QuestieFrame:Unload()
    self._hidden_by_flash = nil
    if self.questHovered then self:SetHoverHighlight(false) end
    if QuestieWaypoints.RemoveOwner then QuestieWaypoints.RemoveOwner(self) end
    if QuestieWaypoints.OwnerChanged then QuestieWaypoints.OwnerChanged(self) end
    if self.serverPatrolTracked then
        QuestieLoader:ImportModule("QuestieServerPatrol"):Unregister(self)
    end
    if not self._loaded then
        self._needsUnload = true
        return -- icon is still in the draw queue
    end
    self._needsUnload = nil
    self._loaded = nil
    --Questie.Debug(Questie.DEBUG_SPAM, "[_QuestieFrame:Unload]")
    self:SetScript("OnShow", nil)
    self:SetScript("OnHide", nil)
    self.isManualIcon = false

    -- Reset questIdFrames so they won't be toggled again
    local frameName = self:GetName()
    if frameName and self.data.Id and QuestieMap.questIdFrames[self.data.Id] and QuestieMap.questIdFrames[self.data.Id][frameName] then
        QuestieMap.questIdFrames[self.data.Id][frameName] = nil
    end

    --We are reseting the frames, making sure that no data is wrong.
    if self ~= nil and self.hidden and self._show ~= nil and self._hide ~= nil then -- restore state to normal (toggle questie)
        self.hidden = false
        self.Show = self._show;
        self.Hide = self._hide;
        self._show = nil
        self._hide = nil
    end
    self.shouldBeShowing = nil
    self.faded = nil
    HBDPins:RemoveMinimapIcon(Questie, self)
    HBDPins:RemoveWorldMapIcon(Questie, self)
    QuestieDBMIntegration:UnregisterHudQuestIcon(tostring(self))

    ClearQuestBadge(self)
    self.texture:SetVertexColor(1, 1, 1, 1)
    self.texture:SetTexCoord(0, 1, 0, 1)
    if self.overlayTexture then
        self.overlayTexture:Hide()
        self.overlayTexture:SetTexture(nil)
    end
    self.miniMapIcon = nil;
    self.minimapTwin = nil
    self.waypointOwner = nil

    if self.OnHide then self:OnHide() end -- the event might trigger after OnHide=nil even if its set after self:Hide()
    self:Hide()
    self.glowTexture:Hide()
    self.data = nil -- Just to be safe
    self.x = nil
    self.y = nil
    self.AreaID = nil
    self.UiMapID = nil
    self.lastGlowFade = nil
    self.worldX = nil
    self.worldY = nil
end

function _QuestieFrame:FadeOut()
    if QuestieWaypoints.OwnerChanged then QuestieWaypoints.OwnerChanged(self) end
    if not self.faded then
        self.faded = true
        local r, g, b = self.texture:GetVertexColor()
        self.texture:SetVertexColor(r, g, b, Questie.db.profile.iconFadeLevel)
        r, g, b = self.glowTexture:GetVertexColor()
        self.glowTexture:SetVertexColor(r, g, b, GetObjectiveGlowAlpha(self, Questie.db.profile.iconFadeLevel))
    end
end

function _QuestieFrame:FadeIn()
    if QuestieWaypoints.OwnerChanged then QuestieWaypoints.OwnerChanged(self) end
    if self.faded then
        self.faded = nil
        local r, g, b = self.texture:GetVertexColor()
        self.texture:SetVertexColor(r, g, b, 1)
        r, g, b = self.glowTexture:GetVertexColor()
        self.glowTexture:SetVertexColor(r, g, b, GetObjectiveGlowAlpha(self, 1))
    end
end

--- This is needed because HBD will show the icons again after switching zones and stuff like that
function _QuestieFrame:FakeHide()
    if QuestieWaypoints.OwnerChanged then QuestieWaypoints.OwnerChanged(self) end
    if not self.hidden then
        self.shouldBeShowing = self:IsShown();
        self._show = self.Show;
        self.Show = function()
            self.shouldBeShowing = true;
        end
        self:Hide();
        self._hide = self.Hide;
        self.Hide = function()
            self.shouldBeShowing = false;
        end
        self.hidden = true
    end
end

--- This is needed because HBD will show the icons again after switching zones and stuff like that
function _QuestieFrame:FakeShow()
    if QuestieWaypoints.OwnerChanged then QuestieWaypoints.OwnerChanged(self) end
    if self.hidden then
        self.hidden = false
        self.Show = self._show;
        self.Hide = self._hide;
        self._show = nil
        self._hide = nil
        if self.shouldBeShowing then
            self:Show();
        end
        if self.miniMapIcon and HBDPins.RequestMinimapPinRefresh then
            HBDPins:RequestMinimapPinRefresh(self)
        end
    end
end

---Checks wheather the frame/icon should be hidden or not. Only for quest icons/frames.
---@return boolean @True if the frame/icon should be hidden and :FakeHide() should be called, false otherwise
function _QuestieFrame:ShouldBeHidden()
    local profile = Questie.db.profile
    local data = self.data
    local iconType = data.Type -- v6.5.1 values: available, complete, manual, monster, object, item, event. This function is not called with manual.
    local questId = data.Id
    local isMinimap = self.miniMapIcon
    local isObjective = iconType == "monster" or iconType == "object" or iconType == "event" or iconType == "item"

    if Questie.db.char.hidden and Questie.db.char.hidden[questId] then return true end

    if profile.hideUnfocusedQuestObjectiveIcons and isObjective then
        local focus = Questie.db.char.TrackerFocus
        local focusType = type(focus)
        -- Objective focus is saved as "questId objectiveIndex".
        local focusedQuestId = focusType == "number" and focus
            or (focusType == "string" and tonumber(focus:match("^(%d+)%s+%d+$")))
        if focusedQuestId and questId ~= focusedQuestId and QuestiePlayer.currentQuestlog[focusedQuestId] then
            return true
        end
    end

    --investigate quest and cache results to minimize DB lookups
    local repeatable = QuestieDB.IsRepeatable(questId)
    local event = QuestieDB.IsActiveEventQuest(questId)
    local dungeon = QuestieDB.IsDungeonQuest(questId)
    local raid = QuestieDB.IsRaidQuest(questId)
    local pvp = QuestieDB.IsPvPQuest(questId)
    local normal = not (repeatable or event or dungeon or raid or pvp)
    local trivialRepeatable = false
    if repeatable then
        local questLevel = QuestieDB.QueryQuestSingle(questId, "questLevel")
        trivialRepeatable = questLevel and QuestieDB.IsTrivial(questLevel)
    end

    if (not profile.enabled) -- all quest icons disabled
        or ((not profile.enableMapIcons) and (not isMinimap))
        or ((not profile.enableMiniMapIcons) and isMinimap)
        or ((not QuestieIconVisibility:IsEnabled("turnin", isMinimap)) and iconType == "complete")
        or (isObjective and not QuestieIconVisibility:IsEnabled("objective", isMinimap))
        or (profile.hideUnexploredMapIcons and not QuestieMap.utils.IsExplored(self.UiMapID, self.x, self.y)) -- Hides unexplored map icons
        or (profile.hideUntrackedQuestsMapIcons
            and not (iconType == "complete" and profile.showUntrackedTurnInIcons)
            and not QuestieQuest:ShouldShowQuestNotes(questId))
        or (data.ObjectiveData and data.ObjectiveData.HideIcons)
        or (data.QuestData and data.QuestData.HideIcons and iconType ~= "complete")
        or (data.IsItemStartQuestSource and (not QuestieIconVisibility:IsEnabled("itemStart", isMinimap)))
        -- Hide only available quest icons of following quests. I.e. show objectives and complete icons always (when they are in questlog).
        -- i.e. (iconType == "available")  ==  (iconType ~= "monster" and iconType ~= "object" and iconType ~= "event" and iconType ~= "item" and iconType ~= "complete"):
        or (iconType == "available"
            and (
                   profile.showAvailableQuests == false
                or ((not QuestieIconVisibility:IsEnabled("available", isMinimap)) and normal)
                or ((not QuestieIconVisibility:IsEnabled("repeatable", isMinimap)) and repeatable)
                or ((not QuestieIconVisibility:IsEnabled("trivialRepeatable", isMinimap)) and trivialRepeatable)
                or ((not QuestieIconVisibility:IsEnabled("event", isMinimap)) and event)
                or ((not QuestieIconVisibility:IsEnabled("dungeon", isMinimap)) and dungeon)
                or ((not QuestieIconVisibility:IsEnabled("raid", isMinimap)) and raid)
                or ((not QuestieIconVisibility:IsEnabled("pvp", isMinimap)) and pvp)
            -- this quest group isn't loaded at all while disabled:
            -- or ((not questieCharDB.showAQWarEffortQuests) and QuestieQuestBlacklist.AQWarEffortQuests[questId])
            )
        )
    then
        return true
    end

    return false
end
