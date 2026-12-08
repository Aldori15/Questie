local JourneyList = QuestieLoader:CreateModule("JourneyList")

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

    local function Refresh()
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
                row.note:SetPoint("RIGHT", -6, 0)
                row:SetScript("OnClick", function(self, button) onClick(self.data, button) end)
                frames[index] = row
            end

            local data = rows[offset + index]
            row.data = data
            if data then
                row:SetPoint("TOPRIGHT", list, "TOPRIGHT", limit > 0 and -25 or -4, -(index - 1) * ROW_HEIGHT)
                if row.icon:SetTexture(data.art or data.icon) == false and data.art then
                    row.icon:SetTexture(data.icon)
                end
                row.icon:SetTexCoord(unpack(data.iconCoords or defaultIconCoords))
                row.note:SetText(list:GetWidth() >= 245 and data.note or "")
                row.text:ClearAllPoints()
                row.text:SetPoint("LEFT", (data.icon and 28 or 6) + (data.indent or 0), 0)
                row.text:SetPoint("RIGHT", row.note, "LEFT", -6, 0)
                row.text:SetText(data.text)
                if data.header then
                    row.text:SetTextColor(1, 0.79, 0.23)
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
    return list
end
