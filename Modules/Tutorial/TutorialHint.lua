---@class TutorialHint
local TutorialHint = QuestieLoader:CreateModule("TutorialHint")
local l10n = QuestieLoader:ImportModule("l10n")
local OptionsEngine = QuestieLoader:ImportModule("QuestieOptionsEngine")

local hint
local opposite = {LEFT = "RIGHT", RIGHT = "LEFT", TOP = "BOTTOM", BOTTOM = "TOP"}

function TutorialHint.Hide()
    if not hint then return end
    hint:Hide()
    hint:ClearAllPoints()
    hint.anchor, hint.onGotIt, hint.onSkip = nil, nil, nil
end

local function AddButton(frame, text, point, offset, action)
    local button = CreateFrame("Button", nil, frame)
    button:SetPoint(point, offset, 12)
    local label = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("CENTER")
    label:SetText(text)
    OptionsEngine:StyleActionButton({frame = button})
    button:SetScript("OnClick", function()
        local callback = frame[action]
        TutorialHint.Hide()
        if callback then callback() end
    end)
    return button, label:GetStringWidth()
end

local function CreateHint()
    local frame = CreateFrame("Frame", nil, UIParent)
    frame:Hide()
    frame:SetFrameStrata("FULLSCREEN_DIALOG")
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 16, insets = {left = 4, right = 4, top = 4, bottom = 4},
    })
    frame:SetBackdropColor(0.07, 0.07, 0.08, 0.98)
    frame:SetBackdropBorderColor(1, 0.82, 0)

    local skip, skipWidth = AddButton(frame, l10n("Skip tutorial"), "BOTTOMLEFT", 12, "onSkip")
    local accept, acceptWidth = AddButton(frame, l10n("Got it"), "BOTTOMRIGHT", -12, "onGotIt")
    local width = math.max(138, math.ceil(math.max(skipWidth, acceptWidth)) + 20)
    skip:SetSize(width, 23)
    accept:SetSize(width, 23)
    frame:SetWidth(2 * width + 36)

    frame.message = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.message:SetPoint("TOP", 0, -16)
    frame.message:SetWidth(frame:GetWidth() - 32)
    frame:SetScript("OnUpdate", function(self)
        if not self.anchor:IsVisible() or InCombatLockdown() then
            TutorialHint.Hide()
        end
    end)
    return frame
end

---@param side "LEFT"|"RIGHT"|"TOP"|"BOTTOM"
function TutorialHint.Show(anchor, text, side, onGotIt, onSkip)
    TutorialHint.Hide()
    if not anchor or not anchor:IsVisible() or InCombatLockdown() then return false end

    if not anchor:GetLeft() or not anchor:GetTop() then return false end
    hint = hint or CreateHint()
    hint.message:SetText(text)
    hint:SetHeight(hint.message:GetStringHeight() + 64)
    hint.anchor, hint.onGotIt, hint.onSkip = anchor, onGotIt, onSkip

    local scale = anchor:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local space = {
        LEFT = anchor:GetLeft() * scale,
        RIGHT = UIParent:GetWidth() - anchor:GetRight() * scale,
        TOP = UIParent:GetHeight() - anchor:GetTop() * scale,
        BOTTOM = anchor:GetBottom() * scale,
    }
    local horizontal = side == "LEFT" or side == "RIGHT"
    local size = horizontal and hint:GetWidth() or hint:GetHeight()
    if space[side] < size + 8 and space[opposite[side]] > space[side] then
        side = opposite[side]
    end
    local gap = (side == "LEFT" or side == "BOTTOM") and -8 or 8
    hint:SetPoint(opposite[side], anchor, side, horizontal and gap or 0, horizontal and 0 or gap)
    hint:Show()
    return true
end
