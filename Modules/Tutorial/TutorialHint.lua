---@class TutorialHint
local TutorialHint = QuestieLoader:CreateModule("TutorialHint")
local l10n = QuestieLoader:ImportModule("l10n")
local Lib = QuestieLoader:ImportModule("QuestieLib")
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

local pointerCoords = {
    TOP = {0, 0, 0, 1, 1, 0, 1, 1},
    BOTTOM = {0, 1, 0, 0, 1, 1, 1, 0},
    LEFT = {1, 0, 0, 0, 1, 1, 0, 1},
    RIGHT = {0, 1, 1, 1, 0, 0, 1, 0},
}

local function PlaceHint(hint)
    local anchor = hint.anchor
    local scale = anchor:GetEffectiveScale() / UIParent:GetEffectiveScale()
    local x, y = anchor:GetCenter()
    if not x then return end
    x, y = x * scale, y * scale
    if hint.side and x == hint.x and y == hint.y then return end
    hint.x, hint.y = x, y
    local side = hint.preferredSide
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
    hint:ClearAllPoints()
    hint:SetPoint(opposite[side], anchor, side, horizontal and gap or 0, horizontal and 0 or gap)
    local edge = opposite[side]
    local cx, cy = hint:GetCenter()
    if not cx then return end
    -- Keep the tip aligned with the target when the screen edge shifts the panel.
    local limit = (horizontal and hint:GetHeight() or hint:GetWidth()) / 2 - 16
    local offset = math.max(-limit, math.min(limit, horizontal and y - cy or x - cx))
    hint.pointer:ClearAllPoints()
    hint.pointer:SetTexCoord(unpack(pointerCoords[edge]))
    hint.pointer:SetPoint("CENTER", hint, edge, horizontal and 0 or offset, horizontal and offset or 0)
    hint.side = side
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

    frame.pointer = frame:CreateTexture(nil, "OVERLAY")
    frame.pointer:SetTexture(Lib.AddonPath .. "Modules\\Tutorial\\HintPointer.tga")
    frame.pointer:SetSize(20, 20)

    frame.message = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    frame.message:SetPoint("TOP", 0, -16)
    frame.message:SetWidth(frame:GetWidth() - 32)
    frame:SetScript("OnUpdate", function(self)
        if not self.anchor:IsVisible() or InCombatLockdown() then
            TutorialHint.Hide()
        else
            PlaceHint(self)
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

    hint.preferredSide, hint.side = side, nil
    hint:Show()
    PlaceHint(hint)
    return true
end
