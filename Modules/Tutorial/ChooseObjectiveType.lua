---@type Tutorial
local Tutorial = QuestieLoader:ImportModule("Tutorial")
local l10n = QuestieLoader:ImportModule("l10n")
local OptionsEngine = QuestieLoader:ImportModule("QuestieOptionsEngine")
local OptionsUtils = QuestieLoader:ImportModule("QuestieOptionsUtils")
local QuestieLib = QuestieLoader:ImportModule("QuestieLib")

local function AddChoice(frame, theme, image, text, x)
    local function Choose()
        if InCombatLockdown() then return end
        OptionsUtils.ExecuteTheme(nil, theme)
        Questie.db.global.tutorialObjectiveTypeChosen = true
        frame:UnregisterAllEvents()
        frame:Hide()
    end

    local button = CreateFrame("Button", nil, frame)
    button:SetSize(220, 26)
    button:SetPoint("BOTTOM", x, 18)
    local label = button:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    label:SetPoint("CENTER")
    label:SetText(l10n(text))
    local action = {frame = button}
    OptionsEngine:StyleActionButton(action)
    button:SetScript("OnClick", Choose)

    local preview = CreateFrame("Button", nil, frame)
    preview:SetSize(220, 220)
    preview:SetPoint("BOTTOM", button, "TOP", 0, 10)
    preview:SetNormalTexture(QuestieLib.AddonPath .. "Modules\\Tutorial\\" .. image .. ".blp")
    preview:SetScript("OnClick", Choose)
    preview:SetScript("OnEnter", function() OptionsEngine:SetActionButtonSelected(action, true) end)
    preview:SetScript("OnLeave", function() OptionsEngine:SetActionButtonSelected(action, false) end)
end

---@return Frame
function Tutorial.CreateChooseObjectiveTypeFrame()
    local frame = CreateFrame("Frame", "QuestieTutorialChooseObjectiveType", UIParent)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetClampedToScreen(true)
    frame:EnableMouse(true)
    frame:SetMovable(true)
    frame:RegisterForDrag("LeftButton")
    frame:SetScript("OnDragStart", frame.StartMoving)
    frame:SetScript("OnDragStop", frame.StopMovingOrSizing)
    frame:SetBackdrop({
        bgFile = "Interface\\Buttons\\WHITE8X8",
        edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 16,
        insets = {left = 4, right = 4, top = 4, bottom = 4},
    })
    frame:SetBackdropColor(0.07, 0.07, 0.08, 0.98)
    frame:SetBackdropBorderColor(1, 0.82, 0)

    local title = frame:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("TOP", 0, -18)
    title:SetText(l10n("Welcome to Questie"))
    local prompt = frame:CreateFontString(nil, "OVERLAY", "GameFontHighlight")
    prompt:SetPoint("TOP", title, "BOTTOM", 0, -10)
    prompt:SetWidth(700)
    prompt:SetText(l10n("Click a preview or its button to choose how quest objectives appear on your map."))
    frame:SetSize(740, 320 + title:GetStringHeight() + prompt:GetStringHeight())
    frame:SetScale(math.min(1, (UIParent:GetWidth() - 24) / frame:GetWidth(), (UIParent:GetHeight() - 24) / frame:GetHeight()))

    AddChoice(frame, "questie", "onlyQuestie", "Questie Objectives", -240)
    AddChoice(frame, "pfquest", "pfQuest", "pfQuest Objectives", 0)
    AddChoice(frame, "blizzard", "onlyBlizzard", "Blizzard Objectives", 240)

    frame:RegisterEvent("PLAYER_REGEN_DISABLED")
    frame:RegisterEvent("PLAYER_REGEN_ENABLED")
    frame:SetScript("OnEvent", function(self, event)
        if event == "PLAYER_REGEN_DISABLED" then self:Hide() else self:Show() end
    end)
    return frame
end
