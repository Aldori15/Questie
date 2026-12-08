local JourneyList = QuestieLoader:CreateModule("JourneyList")
local EntityData = QuestieLoader:ImportModule("JourneyEntityData")
local SearchResults = QuestieLoader:ImportModule("QuestieSearchResults")
local l10n = QuestieLoader:ImportModule("l10n")

local ROW_HEIGHT = 25
local unpack = unpack or table.unpack
local defaultIconCoords = {0, 1, 0, 1}

function JourneyList.Create(parent, onClick)
    local list = CreateFrame("Frame", nil, parent)
    local slider = CreateFrame("Slider", "QuestieJourneyListScrollBar", list, "UIPanelScrollBarTemplate")
    slider:SetPoint("TOPRIGHT", -5, -18)
    slider:SetPoint("BOTTOMRIGHT", -5, 18)
    slider:SetWidth(16)
    slider:SetValueStep(1)
    slider:SetMinMaxValues(0, 0)
    list:EnableMouseWheel(true)
    local frames, rows, selected = {}, {}, nil
    local pendingItems = {}

    local function ShowTooltip(row)
        local data = row.data
        if not data then return end
        if data.completion then
            local summary = data.completion
            GameTooltip:SetOwner(row, "ANCHOR_RIGHT")
            GameTooltip:SetText(l10n("%d/%d eligible one-time quests completed", summary.completed, summary.total))
            GameTooltip:Show()
        elseif data.kind == "history" and data.entry.Event == "Quest" then
            SearchResults.ShowTooltip(row, "quest", data.entry.Quest, nil, data.note)
        elseif data.id then
            SearchResults.ShowTooltip(row, data.kind, data.id, data.text, data.note)
        end
    end

    local function HideTooltip(row)
        if GameTooltip:GetOwner() == row then GameTooltip:Hide() end
    end

    local function UpdateCompletion(row, summary, width)
        local bar = row.completionBar
        if summary then
            if not bar then
                bar = CreateFrame("StatusBar", nil, row)
                bar:SetPoint("RIGHT", -6, 0)
                bar:SetHeight(14)
                bar:SetStatusBarTexture("Interface\\Buttons\\WHITE8X8")
                bar:SetStatusBarColor(0.32, 0.58, 0.37)
                local track = bar:CreateTexture(nil, "BACKGROUND")
                track:SetAllPoints(bar)
                track:SetTexture(0.16, 0.17, 0.18, 1)
                bar.text = bar:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                bar.text:SetPoint("CENTER")
                row.completionBar = bar
            end
            bar:SetWidth(math.max(64, math.min(132, width * 0.28)))
            bar:SetMinMaxValues(0, summary.total)
            bar:SetValue(summary.completed)
            bar.text:SetText(summary.completed .. "/" .. summary.total)
            bar:Show()
        elseif bar then
            bar:Hide()
        end
        row.note:ClearAllPoints()
        if summary then
            row.note:SetPoint("RIGHT", bar, "LEFT", -8, 0)
        else
            row.note:SetPoint("RIGHT", -6, 0)
        end
    end

    local function Refresh()
        pendingItems = {}
        local count = math.max(0, math.floor(list:GetHeight() / ROW_HEIGHT))
        local limit = math.max(0, #rows - count)
        slider:SetMinMaxValues(0, limit)
        if limit > 0 then slider:Show() else slider:Hide() end
        local offset = math.floor(slider:GetValue() + 0.5)
        for index = 1, count do
            local row = frames[index]
            if not row then
                row = CreateFrame("Button", nil, list)
                row:SetPoint("TOPLEFT", 4, -(index - 1) * ROW_HEIGHT)
                row:SetHeight(ROW_HEIGHT)
                row:SetHighlightTexture("Interface\\QuestFrame\\UI-QuestTitleHighlight", "ADD")
                row.icon = row:CreateTexture(nil, "ARTWORK")
                row.icon:SetSize(18, 18)
                row.icon:SetPoint("LEFT", 5, 0)
                row.text = row:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
                row.text:SetJustifyH("LEFT")
                if row.text.SetWordWrap then row.text:SetWordWrap(false) end
                row.note = row:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
                row:SetScript("OnClick", function(self, button) onClick(self.data, button) end)
                row:SetScript("OnEnter", ShowTooltip)
                row:SetScript("OnLeave", HideTooltip)
                row:SetScript("OnHide", HideTooltip)
                frames[index] = row
            end

            local data = rows[offset + index]
            if row.data ~= data then HideTooltip(row) end
            row.data = data
            if data then
                row:SetPoint("TOPRIGHT", list, "TOPRIGHT", limit > 0 and -25 or -4, -(index - 1) * ROW_HEIGHT)
                if row.icon:SetTexture(data.art or data.icon) == false and data.art then
                    row.icon:SetTexture(data.icon)
                end
                row.icon:SetTexCoord(unpack(data.iconCoords or defaultIconCoords))
                local width = list:GetWidth()
                UpdateCompletion(row, data.completion, width)
                local note = data.note or (data.searchResult and EntityData.ShowId(data.kind) and tostring(data.id))
                row.note:SetText(width >= 245 and note or "")
                row.text:ClearAllPoints()
                row.text:SetPoint("LEFT", (data.icon and 28 or 6) + (data.indent or 0), 0)
                row.text:SetPoint("RIGHT", row.note, "LEFT", -6, 0)
                row.text:SetText(data.text)
                if data.header then
                    row.text:SetTextColor(1, 0.79, 0.23)
                elseif data.searchResult then
                    row.text:SetTextColor(EntityData.Color(data.kind, data.id))
                    if data.kind == "item" and not GetItemInfo(data.id) then pendingItems[data.id] = true end
                else
                    row.text:SetTextColor(0.94, 0.94, 0.94)
                end
                if data.key == selected then row:LockHighlight() else row:UnlockHighlight() end
                row:Show()
            else
                row:Hide()
            end
        end
        for index = count + 1, #frames do frames[index]:Hide() end
    end

    function list:SetRows(newRows, selectedKey, scroll)
        rows, selected = newRows, selectedKey
        if scroll ~= nil then
            slider:SetMinMaxValues(0, math.max(0, #rows - math.floor(self:GetHeight() / ROW_HEIGHT)))
            slider:SetValue(scroll)
        end
        Refresh()
    end

    function list:GetOffset() return slider:GetValue() end

    list:SetScript("OnSizeChanged", Refresh)
    list:SetScript("OnMouseWheel", function(_, delta) slider:SetValue(slider:GetValue() - delta * 3) end)
    slider:SetScript("OnValueChanged", Refresh)
    list:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    list:SetScript("OnEvent", function(self, _, id, success)
        if success == false or not pendingItems[tonumber(id)] or not self:IsVisible() then return end
        self:SetScript("OnUpdate", function()
            self:SetScript("OnUpdate", nil)
            Refresh()
            local owner = GameTooltip:GetOwner()
            if owner and owner:GetParent() == self then ShowTooltip(owner) end
        end)
    end)
    return list
end
