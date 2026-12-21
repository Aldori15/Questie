unpack = unpack or table.unpack
local hint, frame, combat = {}, nil, false
local buttons = {}
local function noop() end
local options = {StyleActionButton = function(_, widget) widget.frame.styled = true end}
local skipWidth = 80
QuestieLoader = {
    CreateModule = function() return hint end,
    ImportModule = function(_, name)
        if name == "QuestieLib" then return {AddonPath = ""} end
        if name == "QuestieOptionsEngine" then return options end
        return function(text) return text end
    end,
}
UIParent = {
    GetWidth = function() return 1024 end,
    GetHeight = function() return 768 end,
    GetEffectiveScale = function() return 1 end,
}
function InCombatLockdown() return combat end

function CreateFrame(kind, _, parent, template)
    local f = {
        SetSize = noop, SetFrameStrata = noop, EnableMouse = noop,
        SetBackdrop = noop, SetBackdropColor = noop, SetBackdropBorderColor = noop,
        SetScript = function(self, event, fn) self[event] = fn end,
        SetText = function(self, text) self.text = text end,
        SetPoint = function(self, point, relative, side) self.side = side end,
    }
    if kind == "Button" then
        assert(not template)
        function f:SetSize(width, height) self.width, self.height = width, height end
        function f:CreateFontString(_, _, font)
            assert(font == "GameFontHighlightSmall")
            return {SetPoint = noop, SetText = function(_, text) f.text = text end,
                GetStringWidth = function() return f.text == "Skip tutorial" and skipWidth or 42 end}
        end
        table.insert(buttons, f)
        return f
    end
    assert(not frame, "reuse the hint frame")
    frame = f
    function f:GetCenter() return 156, 730 end
    function f:CreateTexture()
        return {
            SetTexture = function(_, path)
                local file = assert(io.open(path:gsub("\\", "/"), "rb"))
                assert(file:seek("end") == 18 + 32 * 32 * 4)
                file:close()
            end,
            SetSize = noop, ClearAllPoints = noop,
            SetTexCoord = function(self, ...) self.coords = {...} end,
            SetPoint = function(self, _, _, edge, x, y) self.edge, self.x, self.y = edge, x, y end,
        }
    end
    function f:SetClampedToScreen(value) self.clamped = value end
    function f:SetWidth(value) self.width = value end
    function f:GetWidth() return self.width end
    function f:SetHeight(value) self.height = value end
    function f:GetHeight() return self.height end
    function f:Show() self.visible = true end
    function f:Hide() self.visible = false end
    function f:ClearAllPoints() self.side = nil end
    function f:CreateFontString()
        return {SetText = f.SetText, SetPoint = noop, SetWidth = noop,
            GetStringHeight = function(self) return #self.text > 40 and 36 or 12 end}
    end
    return f
end

dofile("Modules/Tutorial/TutorialHint.lua")
local anchor = {
    visible = false,
    IsVisible = function(self) return self.visible end,
    GetEffectiveScale = function() return 0.5 end,
    GetCenter = function(self) return self:GetLeft() + 20, self:GetTop() - 20 end,
    GetLeft = function() return 200 end,
    GetRight = function() return 240 end,
    GetTop = function() return 1520 end,
    GetBottom = function() return 1480 end,
}
local skipped, accepted = 0, 0
local function skip() skipped = skipped + 1 end
local function accept()
    accepted = accepted + 1
    assert(not frame.visible)
    hint.Show(anchor, string.rep("Long text ", 10), "TOP", nil, skip)
end

assert(not hint.Show(anchor, "Hidden", "LEFT") and not frame)
anchor.visible = true
assert(hint.Show(anchor, "First", "LEFT", accept, skip))
assert(frame.visible and frame.clamped and frame.side == "RIGHT")
assert(frame.pointer.edge == "LEFT" and frame.pointer.y == 20)
local height = frame.height
assert(#buttons == 2 and buttons[1].text == "Skip tutorial" and buttons[2].text == "Got it")
assert(frame.width == 312)
for _, button in ipairs(buttons) do
    assert(button.styled and button.width == 138 and button.height == 23)
end
buttons[2].OnClick()
assert(accepted == 1 and skipped == 0)
assert(frame.visible and frame.side == "BOTTOM" and frame.height > height)
assert(frame.pointer.edge == "TOP" and frame.pointer.x == -46)
anchor.GetTop = function() return 200 end
frame:OnUpdate()
assert(frame.pointer.edge == "BOTTOM")
buttons[1].OnClick()
assert(not frame.visible and skipped == 1 and accepted == 1)

assert(hint.Show(anchor, "Again", "BOTTOM", accept, skip))
anchor.visible = false
frame:OnUpdate()
assert(not frame.visible and not frame.anchor and not frame.side)
anchor.visible = true
assert(hint.Show(anchor, "Again", "RIGHT", accept, skip))
anchor.GetLeft = function() return 1900 end
anchor.GetRight = function() return 1940 end
frame:OnUpdate()
assert(frame.pointer.edge == "RIGHT")
combat = true
frame:OnUpdate()
assert(not frame.visible and not hint.Show(anchor, "In combat", "RIGHT"))
assert(skipped == 1 and accepted == 1, "hiding must not advance or skip the tutorial")
combat, frame, buttons, skipWidth = false, nil, {}, 171.5
dofile("Modules/Tutorial/TutorialHint.lua")
assert(hint.Show(anchor, "Long translation", "RIGHT"))
assert(buttons[1].width == 192 and buttons[2].width == 192 and frame.width == 420)
print("PASS: tutorial hint placement, reuse, callbacks, visibility and combat")
