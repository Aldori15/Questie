-- Run from the addon root with Lua 5.1 or 5.2+. Real Ace schema validation,
-- callback dispatch and profiles; native frames/AceGUI controls are strict stand-ins.
local function equal(actual, expected, label)
    assert(actual == expected, label .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end
local function noop() end
local env = setmetatable({}, {__index = _G})
env._G, env.unpack = env, unpack or table.unpack
env.tinsert, env.tremove, env.format, env.strmatch = table.insert, table.remove, string.format, string.match
env.wipe = function(t) for key in pairs(t) do t[key] = nil end end
local s = {frames = {}, widgets = {}, combat = false, errors = {}, hiddenPanels = 0, journey = false}
local function compile(source, name)
    if setfenv then return setfenv(assert(loadstring(source, name)), env) end
    return assert(load(source, name, "t", env))
end
local function loadFile(path)
    local file = assert(io.open(path, "r"))
    local source = file:read("*a")
    file:close()
    return compile(source, "@" .. path)()
end
env.loadstring = compile
env.geterrorhandler = function() return function(message) s.errors[#s.errors + 1] = message end end
env.InCombatLockdown = function() return s.combat end
env.IsAddOnLoaded = function() return false end
env.UnitName, env.GetRealmName = function() return "Tester" end, function() return "Realm" end
env.UnitClass, env.UnitRace = function() return "Warrior", "WARRIOR" end, function() return "Human", "Human" end
env.UnitFactionGroup, env.GetLocale = function() return "Alliance" end, function() return "enUS" end
env.GetBuildInfo = function() return "3.3.5", "12340", "", 30300 end
env.CloseSpecialWindows = function() return false end
env.CloseDropDownMenus = function()
    s.menuShown, s.submenuShown = false, false
    s.menuCloses = (s.menuCloses or 0) + 1
end
env.UISpecialFrames, env.StaticPopupDialogs = {}, {}
env.ACCEPT, env.CANCEL, env.OKAY, env.STATICPOPUP_NUMDIALOGS = "Accept", "Cancel", "Okay", 4
env.NORMAL_FONT_COLOR_CODE, env.FONT_COLOR_CODE_CLOSE, env.ERR_NOT_IN_COMBAT = "|cffffffff", "|r", "In combat"
env.NORMAL_FONT_COLOR = {r = 1, g = 1, b = 1}
env.GameFontHighlight, env.GameFontHighlightLarge, env.GameFontHighlightSmall = {}, {}, {}
local frameMethods = {}
for _, name in ipairs({"SetPoint", "SetAllPoints", "SetFrameStrata", "SetClampedToScreen", "SetMovable",
    "EnableMouse", "SetBackdrop", "SetBackdropColor", "SetBackdropBorderColor", "RegisterForDrag",
    "StartMoving", "StopMovingOrSizing", "SetJustifyH", "SetVertexColor", "ClearAllPoints"}) do
    frameMethods[name] = noop
end
function frameMethods:SetToplevel(value) self.toplevel = value end
function frameMethods:Raise() self.raised = true end
function frameMethods:SetWidth(value) self.width = value end
function frameMethods:SetPoint(point, ...) self.points[point] = {...} end
function frameMethods:ClearAllPoints() self.points = {} end
function frameMethods:SetHeight(value) self.height = value end
function frameMethods:SetSize(width, height) self.width, self.height = width, height end
function frameMethods:GetWidth() return self.width or 100 end
function frameMethods:GetHeight() return self.height or 100 end
function frameMethods:SetMinMaxValues(minimum, maximum) self.minimum, self.maximum = minimum, maximum end
function frameMethods:SetValueStep(value) self.valueStep = value end
function frameMethods:GetValue() return self.value or 0 end
function frameMethods:SetValue(value)
    self.value = value
    if self.scripts.OnValueChanged then self.scripts.OnValueChanged(self, value) end
end
function frameMethods:EnableMouseWheel(value) self.mouseWheel = value end
function frameMethods:SetScrollChild(value) self.scrollChild = value end
function frameMethods:SetScale(value) self.scale = value end
function frameMethods:SetParent(value) self.parent = value end
function frameMethods:GetParent() return self.parent end
function frameMethods:SetFrameLevel(value) self.frameLevel = value end
function frameMethods:GetFrameLevel() return self.frameLevel or (self.parent and self.parent:GetFrameLevel() + 1) or 0 end
function frameMethods:SetNormalFontObject(value) self.normalFont = value end
function frameMethods:SetHighlightFontObject(value)
    self.highlightFontWrites = (self.highlightFontWrites or 0) + 1
    assert((type(value) == "string" and value ~= "") or (type(value) == "table" and value.nativeFont),
        "Usage: SetHighlightFontObject(fontname)")
    self.highlightFont = value
end
function frameMethods:SetDisabledFontObject(value) self.disabledFont = value end
function frameMethods:GetName() return self.name end
function frameMethods:SetOwner(owner) self.owner = owner end
function frameMethods:GetOwner() return self.owner end
function frameMethods:AddLine(text) self.lines = self.lines or {}; self.lines[#self.lines + 1] = text end
function frameMethods:GetFrameStrata() return "DIALOG" end
function frameMethods:SetText(value)
    self.text = value
    if self.scripts.OnTextChanged then self.scripts.OnTextChanged(self) end
end
function frameMethods:GetText() return self.text or "" end
function frameMethods:SetAutoFocus(value) self.autoFocus = value end
function frameMethods:ClearFocus() self.hasFocus = false end
function frameMethods:SetTextColor(...) self.textColor = {...} end
function frameMethods:SetJustifyV(value) self.justifyV = value end
function frameMethods:SetTexture(value) self.texture = value end
function frameMethods:SetAlpha(value) self.alpha = value end
function frameMethods:GetAlpha() return self.alpha == nil and 1 or self.alpha end
function frameMethods:SetBackdrop(value) self.backdrop = value end
function frameMethods:GetBackdrop() return self.backdrop end
function frameMethods:SetBackdropColor(...) self.backdropColor = {...} end
function frameMethods:GetBackdropColor() return env.unpack(self.backdropColor or {1, 1, 1, 1}) end
function frameMethods:SetBackdropBorderColor(...) self.borderColor = {...} end
function frameMethods:GetBackdropBorderColor() return env.unpack(self.borderColor or {1, 1, 1, 1}) end
function frameMethods:GetNormalTexture() return self.normalTexture end
function frameMethods:GetPushedTexture() return self.pushedTexture end
function frameMethods:GetDisabledTexture() return self.disabledTexture end
function frameMethods:GetHighlightTexture() return self.highlightTexture end
function frameMethods:GetNormalFontObject() return self.normalFont end
function frameMethods:GetHighlightFontObject() return self.highlightFont end
function frameMethods:GetDisabledFontObject() return self.disabledFont end
function frameMethods:GetFontString()
    if not self.fontString then self.fontString = self:CreateFontString() end
    return self.fontString
end
function frameMethods:EnableMouse(value) self.mouseEnabled = value end
function frameMethods:SetHighlightTexture(value) self.highlightTexture = value end
function frameMethods:Enable()
    local changed = self.disabled
    self.disabled = false
    if changed and self.scripts.OnEnable then self.scripts.OnEnable(self) end
end
function frameMethods:Disable()
    local changed = not self.disabled
    self.disabled = true
    if changed and self.scripts.OnDisable then self.scripts.OnDisable(self) end
end
function frameMethods:IsEnabled() return not self.disabled end
function frameMethods:RegisterEvent(event) self.events[event] = true end
function frameMethods:SetScript(event, callback) self.scripts[event] = callback end
function frameMethods:GetScript(event) return self.scripts[event] end
function frameMethods:HookScript(event, callback)
    local previous = self.scripts[event]
    self.scripts[event] = function(...)
        if previous then previous(...) end
        callback(...)
    end
end
function frameMethods:Show() self.shown = true end
function frameMethods:Hide()
    local shown = self.shown
    self.shown = false
    if shown and self.scripts.OnHide then self.scripts.OnHide(self) end
end
function frameMethods:IsShown() return self.shown end
function frameMethods:CreateTexture() return env.CreateFrame("Texture", nil, self) end
function frameMethods:CreateFontString() return env.CreateFrame("FontString", nil, self) end
env.CreateFrame = function(kind, name, parent, template)
    assert(kind == "Frame" or kind == "Button" or kind == "GameTooltip" or kind == "Texture" or kind == "FontString"
        or kind == "ScrollFrame" or kind == "Slider" or kind == "EditBox",
        "unexpected native frame type: " .. tostring(kind))
    local frame = setmetatable({kind = kind, name = name, parent = parent, scripts = {}, points = {}, events = {}, shown = true},
        {__index = frameMethods})
    s.frames[#s.frames + 1] = frame
    if name then env[name] = frame end
    if template == "UIPanelButtonTemplate" then
        for _, key in ipairs({"normalTexture", "pushedTexture", "disabledTexture", "highlightTexture"}) do
            frame[key] = env.CreateFrame("Texture", nil, frame)
        end
        frame.normalFont, frame.highlightFont, frame.disabledFont = {nativeFont = true}, {nativeFont = true}, {nativeFont = true}
    elseif template == "UIPanelScrollBarTemplate" then
        frame:SetScript("OnMouseDown", function() frame.nativeDrags = (frame.nativeDrags or 0) + 1 end)
        for _, suffix in ipairs({"ScrollUpButton", "ScrollDownButton"}) do
            local arrow = env.CreateFrame("Button", name .. suffix, frame)
            arrow:SetScript("OnMouseDown", function()
                arrow.nativePresses = (arrow.nativePresses or 0) + 1
                frame:SetValue(frame:GetValue() + 1)
            end)
        end
    end
    return frame
end
env.UIParent = env.CreateFrame("Frame")
env.GameTooltip = env.CreateFrame("GameTooltip")
env.UIParent:SetSize(1024, 768)
env.InterfaceOptionsFramePanelContainer = env.CreateFrame("Frame")
env.InterfaceOptionsFrame, env.GameMenuFrame, env.ColorPickerFrame =
    env.CreateFrame("Frame"), env.CreateFrame("Frame"), env.CreateFrame("Frame")
env.HideUIPanel = function(frame) s.hiddenPanels = s.hiddenPanels + 1; frame:Hide() end
env.InterfaceOptions_AddCategory = function(category) s.category = category end
env.StaticPopup_Show = function(name) s.popup = assert(env.StaticPopupDialogs[name]); return env.CreateFrame("Frame") end

loadFile("Libs/LibStub/LibStub.lua")
loadFile("Libs/CallbackHandler-1.0/CallbackHandler-1.0.lua")
loadFile("Libs/AceDB-3.0/AceDB-3.0.lua")
loadFile("Libs/AceDBOptions-3.0/AceDBOptions-3.0.lua")
local gui = env.LibStub:NewLibrary("AceGUI-3.0", 35)
local widgetMethods = {}
function widgetMethods:SetUserData(key, value) self.userdata[key] = value end
function widgetMethods:GetUserData(key) return self.userdata[key] end
function widgetMethods:GetUserDataTable() return self.userdata end
function widgetMethods:SetCallback(event, callback) self.callbacks[event] = callback end
function widgetMethods:Fire(event, ...)
    local callback = self.callbacks[event]
    if callback then return callback(self, event, ...) end
end
function widgetMethods:AddChild(child) child.parent = self; self.children[#self.children + 1] = child end
function widgetMethods:SetLayout(layout) self.layout = layout end
function widgetMethods:SetDisabled(value) self.disabled = value end
function widgetMethods:SetText(value) self.text = value end
function widgetMethods:SetLabel(value) self.label = value end
function widgetMethods:SetTitle(value) self.title = value end
function widgetMethods:SetValue(value) self.value = value end
function widgetMethods:SetList(value) self.list = value end
function widgetMethods:SetWidth(value) self.frame:SetWidth(value) end
function widgetMethods:SetHeight(value) self.frame:SetHeight(value) end
function widgetMethods:SetColor(...) self.color = {...} end
function widgetMethods:SetHasAlpha(value) self.alphaEnabled = value end
function widgetMethods:SetType(value) self.checkType = value end
function widgetMethods:SetSliderValues(...) self.range = {...} end
function widgetMethods:SetIsPercent(value) self.percent = value end
function widgetMethods:SetImage(value) self.image = value end
function widgetMethods:SetImageSize(...) self.imageSize = {...} end
function widgetMethods:Show() self.frame:Show() end
for _, name in ipairs({"SetTriState", "SetDescription", "SetFontObject", "SetStatusTable", "PauseLayout",
    "ResumeLayout", "DoLayout", "PerformLayout", "SetFullWidth", "SetRelativeWidth"}) do widgetMethods[name] = noop end
local function widget(kind)
    local value = setmetatable({type = kind, userdata = {}, callbacks = {}, children = {},
        frame = env.CreateFrame("Frame")}, {__index = widgetMethods})
    value.events = value.callbacks
    value.frame:SetSize(170, 20)
    if kind == "CheckBox" then value.highlight = value.frame:CreateTexture() end
    if kind == "ColorPicker" then
        value.frame:SetScript("OnClick", function()
            env.ColorPickerFrame.func = function() value:Fire("OnValueChanged", 0.4, 0.3, 0.2, 0.1) end
            env.ColorPickerFrame.opacityFunc, env.ColorPickerFrame.cancelFunc =
                env.ColorPickerFrame.func, env.ColorPickerFrame.func
            env.ColorPickerFrame:Show()
        end)
    end
    s.widgets[#s.widgets + 1] = value
    return value
end
gui.WidgetRegistry = {}
gui.RegisterWidgetType = function(_, name, constructor) gui.WidgetRegistry[name] = constructor end
gui.RegisterAsContainer = function(_, value)
    value.userdata, value.callbacks, value.children = {}, {}, {}
    value.events = value.callbacks
    setmetatable(value, {__index = widgetMethods})
    s.widgets[#s.widgets + 1] = value
    return value
end
gui.RegisterAsWidget = function(_, value)
    value.frame.obj = value
    return gui:RegisterAsContainer(value)
end
gui.GetNextWidgetNum = function() s.widgetNumber = (s.widgetNumber or 0) + 1; return s.widgetNumber end
gui.Create = function(_, kind)
    if gui.WidgetRegistry[kind] then
        local value = gui.WidgetRegistry[kind]()
        if value.OnAcquire then value:OnAcquire() end
        return value
    end
    assert(({ScrollFrame = true, InlineGroup = true, SimpleGroup = true, CheckBox = true, Slider = true,
        Dropdown = true, Button = true, Icon = true, ColorPicker = true, Label = true, InteractiveLabel = true,
        EditBox = true, Heading = true, LSM30_Font = true})[kind], "unsupported AceGUI widget: " .. kind)
    return widget(kind)
end
gui.ClearFocus = function() s.focusCleared = (s.focusCleared or 0) + 1 end
gui.GetWidgetVersion = function() return 1 end
do
    local file = assert(io.open("Libs/AceGUI-3.0/AceGUI-3.0.lua", "r"))
    local source = file:read("*a"):gsub("\r\n", "\n")
    file:close()
    local release = assert(source:match("(function AceGUI:Release%(widget%).-\nend)"))
    local children = assert(source:match("(WidgetContainerBase.ReleaseChildren = function%(self%).-\n\tend)"))
    env._releaseGui, env._releaseContainers = gui, widgetMethods
    compile([[
        local AceGUI, WidgetContainerBase = _releaseGui, _releaseContainers
        local UIParent = UIParent
        local delWidget = function(widget) widget.released = true end
        local safecall = function(callback, ...)
            if not callback then return end
            local ok, result = pcall(callback, ...)
            if not ok then geterrorhandler()(result) end
            return result
        end
    ]] .. release .. "\n" .. children, "production AceGUI release lifecycle")()
    env._releaseGui, env._releaseContainers = nil, nil
end
env.PlaySound = noop
loadFile("Libs/AceGUI-3.0/widgets/AceGUIWidget-Button.lua")
loadFile("Libs/AceGUI-3.0/widgets/AceGUIContainer-ScrollFrame.lua")
loadFile("Libs/AceConfig-3.0/AceConfigRegistry-3.0/AceConfigRegistry-3.0.lua")
loadFile("Libs/AceConfig-3.0/AceConfigDialog-3.0/AceConfigDialog-3.0.lua")
local registry, dialog = env.LibStub("AceConfigRegistry-3.0"), env.LibStub("AceConfigDialog-3.0")
env.LibStub:NewLibrary("AceConfig-3.0", 3).RegisterOptionsTable = function(_, ...) return registry:RegisterOptionsTable(...) end
loadFile("Modules/Libs/QuestieLoader.lua")
local loader = env.QuestieLoader
local l10n = loader:CreateModule("l10n")
setmetatable(l10n, {__call = function(_, value) return value end})
loader:CreateModule("QuestieLib").AddonPath = "Interface/AddOns/Questie-335/"
loader:CreateModule("QuestieOptions").HideFrame = function() s.optionsHidden = true end
loader:ImportModule("QuestieEventHandler").CancelWindowRestores = noop
local journey = loader:CreateModule("QuestieJourney")
journey.IsShown = function() return s.journey end
journey.ToggleJourneyWindow = function() s.journey = not s.journey end
journey.OpenTab = function(_, tab)
    s.journeyBuilt = 1
    s.journeyTab, s.journey = tab, true
end
local db = env.LibStub("AceDB-3.0"):New({}, {profile = {enabled = true}}, "Default")
db:SetProfile("Spare"); db:SetProfile("Default")
env.Questie = {db = db}
local fonts = {Default = "font/default.ttf", Custom = "font/custom.ttf"}
local values, writes, executions = {inherited = true, font = "Default", level = 0.75}, {}, 0
local disabled = false
local handler = {
    Get = function(_, info) return values[info[#info]] end,
    Set = function(_, info, value) values[info[#info]] = value; writes[#writes + 1] = info[#info] end,
    Disabled = function() return disabled end,
    Execute = function() executions = executions + 1 end,
}
local schema = {type = "group", name = "Questie", handler = handler, args = {
    controls = {type = "group", name = function() return db:GetCurrentProfile() .. " controls" end, order = 1, args = {
        inheritedGroup = {type = "group", inline = true, name = "Inherited", disabled = "Disabled",
            get = "Get", set = "Set", args = {
                inherited = {type = "toggle", name = "Inherited", order = 1},
            }},
        font = {type = "select", dialogControl = "LSM30_Font", name = "Font", order = 2,
            values = fonts, get = "Get", set = "Set"},
        level = {type = "range", name = "Opacity", order = 3, min = 0, max = 1, step = 0.05,
            isPercent = true, get = "Get", set = "Set"},
        color = {type = "color", name = "Color", order = 4, hasAlpha = true,
            get = function() return 0.1, 0.2, 0.3, 0.4 end,
            set = function(_, ...) s.color = {...} end},
        flags = {type = "multiselect", name = "Flags", order = 5, values = {[0] = "Critical", [1] = "Info"},
            get = function(_, key) return key == 0 end,
            set = function(_, key, checked) s.flag = {key, checked} end},
        execute = {type = "execute", name = "Execute", order = 6, func = "Execute", confirm = true},
    }},
    profiles = env.LibStub("AceDBOptions-3.0"):GetOptionsTable(db),
    hidden = {type = "group", name = "Hidden", order = 2, hidden = function() return not s.showHidden end,
        args = {description = {type = "description", name = "Hidden content"}}},
}}
local originalSet = schema.args.controls.args.inheritedGroup.set
-- Include the complete production tab schemas, not just representative controls.
env.Questie.Debug = noop
env.Questie.Colorize = function(_, value) return value end
env.Questie.GetIconNameFromPath = function() return "default" end
env.Questie.icons = setmetatable({}, {__index = function(_, key) return "icon/" .. key end})
env.Questie.LOWLEVEL_NONE, env.Questie.LOWLEVEL_ALL, env.Questie.LOWLEVEL_OFFSET, env.Questie.LOWLEVEL_RANGE = 1, 2, 3, 4
env.IsMacClient, env.GetExpansionLevel = function() return false end, function() return 2 end
env.GetCVar, env.InCombatLockdown = function() return "0" end, function() return s.combat end
env.QuestieCompat = {C_Timer = {}, CALENDAR_WEEKDAY_NAMES = {"Sunday", "Monday", "Tuesday", "Wednesday", "Thursday", "Friday", "Saturday"}}
local function combineBits(a, b, mode)
    local result, place = 0, 1

    while a > 0 or b > 0 do
        local x, y = a % 2 == 1, b % 2 == 1

        if (mode == "and" and x and y)
            or (mode == "or" and (x or y))
            or (mode == "xor" and x ~= y) then
            result = result + place
        end

        a = math.floor(a / 2)
        b = math.floor(b / 2)
        place = place * 2
    end

    return result
end

env.bit = bit or bit32 or {
    band = function(a, b) return combineBits(a, b, "and") end,
    bor = function(a, b) return combineBits(a, b, "or") end,
    bxor = function(a, b) return combineBits(a, b, "xor") end,
}
l10n.GetFallbackLocale = function(_, locale) return locale end
loader:ImportModule("QuestieIconVisibility").IsEnabled = function() return true end
loader:ImportModule("QuestieIconVisibility").IsEnabledAnywhere = function() return true end
env.QuestLogScrollFrameScrollBar = env.QuestLogScrollFrameScrollBar or {}
loadFile("Modules/Tracker/TrackerUtils.lua")
loader:ImportModule("TrackerUtils").IsVoiceOverLoaded = function() return false end
local media = env.LibStub:NewLibrary("LibSharedMedia-3.0", 1)
media.MediaType = {SOUND = "sound"}
media.HashTable = function() return fonts end
media.List = function() return {} end
loader:ImportModule("QuestieOptions").tabs = {}
loader:ImportModule("IsleOfQuelDanas").localizedPhaseNames = {[1] = "Phase 1", [2] = "Phase 2"}
local sourceFile = assert(io.open("Modules/Options/QuestieOptions.lua", "r"))
local controllerSource = sourceFile:read("*a"):gsub("\r\n", "\n")
sourceFile:close()
for _, method in ipairs({"GetProfileValue", "SetProfileValue", "RefreshIfShown"}) do
    local code = assert(controllerSource:match("(function QuestieOptions:" .. method .. "%([^%)]*%).-\nend)"))
    compile('local QuestieOptions = QuestieLoader:ImportModule("QuestieOptions")\n'
        .. 'local QuestieOptionsEngine = QuestieLoader:ImportModule("QuestieOptionsEngine")\n'
        .. code, "production option handlers")()
end
loadFile("Modules/Options/QuestieOptionsDefaults.lua")
db:RegisterDefaults(loader:ImportModule("QuestieOptionsDefaults"):Load())
loadFile("Modules/Options/QuestieOptionsUtils.lua")
local actualTabs = {general = "General", map = "Map", icons = "Icons", tracker = "Tracker",
    auto = "Auto", nameplate = "Nameplate", advanced = "Advanced"}
for key, name in pairs(actualTabs) do
    loadFile("Modules/Options/" .. name .. "Tab/QuestieOptions" .. name .. ".lua")
    schema.args["actual_" .. key] = loader:ImportModule("QuestieOptions").tabs[key]:Initialize()
    schema.args["actual_" .. key].order = 20
end
local popupNames = {"QUESTIE_RELOAD", "QUESTIE_LANG_CHANGED_RELOAD", "QUESTIE_RESET_CONFIRM",
    "QUESTIE_JOURNEY_RESET_CONFIRM", "QUESTIE_RECOMPILE_DATABASE_CONFIRM"}
s.accepted = {}
for _, name in ipairs(popupNames) do
    env.StaticPopupDialogs[name] = {OnAccept = function(self, value)
        s.accepted[name] = (s.accepted[name] or 0) + 1
        equal(self, s, "popup callback retains its receiver")
        equal(value, "pending", "popup callback retains its arguments")
        return name
    end}
end
local unrelatedAccept = function() s.unrelatedAccepted = true end
env.StaticPopupDialogs.UNRELATED = {OnAccept = unrelatedAccept}
registry:RegisterOptionsTable("Questie", schema)
loadFile("Modules/Libs/utf8.lua")
loadFile("Modules/Options/QuestieOptionsSearch.lua")
loadFile("Modules/Options/QuestieOptionsEngine.lua")
local engine = loader:ImportModule("QuestieOptionsEngine")
engine:Initialize(schema)
local cloned = registry:GetOptionsTable("QuestieSettings")("dialog", "AceConfigDialog-3.0")
local timers = {}
env.QuestieCompat.C_Timer.NewTimer = function(delay, callback)
    equal(delay, 0.15, "search debounce delay")
    local timer = {callback = callback, Cancel = function(self) self.cancelled = true end}
    timers[#timers + 1] = timer
    return timer
end
local function tick()
    local pending = timers
    timers = {}
    for _, timer in ipairs(pending) do
        if not timer.cancelled then timer.callback() end
    end
    for _, frame in ipairs(s.frames) do
        local update = frame:GetScript("OnUpdate")
        if update then update(frame) end
    end
    assert(not next(s.errors), s.errors[1])
end
local function control(key, value)
    for index = #s.widgets, 1, -1 do
        local widget = s.widgets[index]
        local path = widget:GetUserData("path")
        if not widget.released and path and path[#path] == key
            and (value == nil or widget:GetUserData("value") == value) then return widget end
    end
    error("missing rendered control: " .. key)
end

-- Exercise the shipped layout algorithm with the controls produced by the real
-- dialog. Uniform control heights isolate wrapping/column alignment from fonts.
local flow
do
    local file = assert(io.open("Libs/AceGUI-3.0/AceGUI-3.0.lua", "r"))
    local source = file:read("*a"):gsub("\r\n", "\n")
    file:close()
    local layout = assert(source:match('(local layoutrecursionblock = nil.-AceGUI:RegisterLayout%("Flow".+)$'))
    local previous = env._layoutCapture
    env._layoutCapture = {RegisterLayout = function(_, name, callback)
        equal(name, "Flow", "the actual AceGUI Flow layout is loaded")
        flow = callback
    end}
    compile('local AceGUI = _layoutCapture\nlocal math_max = math.max\nlocal safecall = function(fn, ...) if fn then return fn(...) end end\n' .. layout,
        "production AceGUI Flow")()
    env._layoutCapture = previous
end
local function geometry(children, width)
    local content = env.CreateFrame("Frame")
    content:SetWidth(width)
    content.obj = {LayoutFinished = noop}
    local proxies, frames = {}, {}
    for _, child in ipairs(children) do
        local frame = env.CreateFrame("Frame")
        frame:SetSize(child.frame.width or 170, 20)
        local proxy = {frame = frame, width = child.width, relWidth = child.relWidth,
            SetWidth = function(_, value) frame:SetWidth(value) end}
        proxies[#proxies + 1], frames[child] = proxy, frame
    end
    flow(content, proxies)
    local function position(frame)
        if frame == content then return 0, 0 end
        local p = assert(frame.points.TOPLEFT, "Flow positions each visible control")
        local x, y = position(p[1])
        if p[2] == "TOPRIGHT" then x = x + p[1]:GetWidth() end
        return x + (p[3] or 0), y + (p[4] or 0)
    end
    return function(child)
        local frame = assert(frames[child], "control belongs to the tested row")
        local x, y = position(frame)
        return x, y, frame:GetWidth()
    end
end
local function near(actual, expected, label)
    assert(math.abs(actual - expected) < 0.001,
        label .. ": expected " .. expected .. ", got " .. actual)
end
local groups = 0
do
    local option = cloned.args.actual_tracker.args.group_tracker.args.showPlayButtons
    local utils, tracker = loader:ImportModule("TrackerUtils"), loader:ImportModule("QuestieTracker")
    local oldLoaded, oldUpdate = utils.IsVoiceOverLoaded, tracker.Update
    local updates = 0
    tracker.Update = function(_, force)
        equal(force, true, "playback preference immediately redraws the tracker")
        updates = updates + 1
    end
    equal(option.get(), true, "existing profiles inherit enabled playback from AceDB defaults")
    equal(option.hidden(), true, "playback option is hidden without compatible VoiceOver")
    utils.IsVoiceOverLoaded = function() return true end
    equal(option.hidden(), false, "compatible VoiceOver exposes the playback option")
    option.set(nil, false)
    equal(option.get(), false, "playback preference can be disabled")
    equal(option.hidden(), false, "disabled playback leaves its option available for reenabling")
    option.set(nil, true)
    equal(option.get(), true, "playback preference can be enabled")
    equal(updates, 2, "each playback preference change requests a redraw")
    utils.IsVoiceOverLoaded, tracker.Update = oldLoaded, oldUpdate
    local oldTranslations = l10n.translations
    l10n.translations = {}
    loadFile("Localization/Translations/Options/Tracker.lua")
    for _, key in ipairs({option.name(), option.desc()}) do
        for _, locale in ipairs({"enUS", "deDE", "esES", "esMX", "frFR", "koKR", "ptBR", "ruRU", "zhCN", "zhTW"}) do
            assert(l10n.translations[key][locale], "playback option translation missing: " .. key .. " / " .. locale)
        end
    end
    l10n.translations = oldTranslations
    groups = groups + 1
end
assert(cloned ~= schema and cloned.args ~= schema.args, "standalone schema is independent")
equal(cloned.handler, handler, "handler identity is preserved")
equal(cloned.args.profiles.handler, schema.args.profiles.handler, "real AceDBOptions handler is preserved")
equal(cloned.args.controls.args.font.values, fonts, "SharedMedia lists retain identity")
equal(schema.args.controls.args.inheritedGroup.set, originalSet, "legacy schema callbacks are not replaced")
equal(schema.args.controls.args.inheritedGroup.args.inherited.disabled, nil, "legacy disabled inheritance is untouched")
equal(cloned.args.profiles.args.new.get, false, "explicit false getter survives cloning")
groups = groups + 1

for _, name in ipairs(popupNames) do
    local pendingAccept = env.StaticPopupDialogs[name].OnAccept
    s.combat = true
    pendingAccept(s, "pending")
    equal(s.accepted[name], nil, "pending Questie popup is blocked during combat: " .. name)
    s.combat = false
    equal(pendingAccept(s, "pending"), name, "Questie popup preserves callback result outside combat")
    equal(s.accepted[name], 1, "Questie popup runs once outside combat: " .. name)
end
equal(env.StaticPopupDialogs.UNRELATED.OnAccept, unrelatedAccept, "other addons' popup callbacks remain untouched")
s.combat = true
env.StaticPopupDialogs.UNRELATED.OnAccept()
equal(s.unrelatedAccepted, true, "unrelated popup is not intercepted by Questie's guard")
s.combat = false
groups = groups + 1

engine:ShowFrame()
assert(engine:IsShown() and s.optionsHidden, "standalone settings use the shared window close entry point")
equal(env.QuestieSettingsFrame.heading.text, "Default controls", "sidebar selects first visible category")
assert(env.QuestieSettingsFrame.toplevel, "settings stacks as a top-level window")
assert(env.QuestieSettingsFrame.scale <= 1, "native settings frame fits the screen")
equal(control("font").list, fonts, "real AceConfig renders the media selector")
equal(control("font").value, "Default", "method getter resolves inherited handler")
equal(control("color").color[4], 0.4, "real AceConfig preserves RGBA getter returns")
assert(control("level").percent and control("level").range[3] == 0.05, "real AceConfig preserves percentage slider precision")
equal(control("flags", 0).value, true, "zero-key multiselect renders its checked state")
control("flags", 0):Fire("OnValueChanged", false)
equal(s.flag[1], 0, "zero-key multiselect dispatches the original key")
equal(s.flag[2], false, "multiselect dispatches the selected state")
control("font"):Fire("OnValueChanged", "Custom")
equal(values.font, "Custom", "real AceConfig invokes the cloned method setter")
groups = groups + 1

disabled = true
engine:RefreshStates()
equal(control("inherited").disabled, true, "cloned controls retain ancestor method disabled state")
disabled = false
s.combat = true
engine:RefreshStates()
assert(control("font").disabled and control("color").disabled, "combat disables editable controls")
control("font"):Fire("OnValueChanged", "Default")
equal(values.font, "Custom", "already-open callbacks cannot write during combat")
s.combat = false
engine:RefreshStates()
control("execute"):Fire("OnClick")
assert(s.popup and s.popup.OnAccept, "real AceConfig opens its confirmation dialog")
s.combat = true
s.popup.OnAccept()
equal(executions, 0, "delayed confirmation cannot execute after combat begins")
s.combat = false
engine:RefreshStates()
control("execute"):Fire("OnClick")
s.popup.OnAccept()
equal(executions, 1, "confirmed method action executes outside combat")
groups = groups + 1

local color = control("color")
color.frame:GetScript("OnClick")(color.frame)
env.ColorPickerFrame.func()
equal(s.color[4], 0.1, "owned color picker dispatches RGBA changes")
local oldPicker = env.ColorPickerFrame.func
engine:SelectCategory("profiles")
assert(not env.ColorPickerFrame:IsShown() and env.ColorPickerFrame.func ~= oldPicker,
    "navigation detaches an owned color callback before controls are released")
local selected = control("choose")
selected:Fire("OnValueChanged", "Spare")
equal(db:GetCurrentProfile(), "Spare", "real AceDBOptions profile setter runs through cloned method callback")
tick()
equal(env.QuestieSettingsFrame.heading.text, "Profiles", "profile refresh preserves the current category")
engine:SelectCategory("controls")
equal(env.QuestieSettingsFrame.heading.text, "Spare controls", "category labels reflect current profile")
for _, change in ipairs({function() db:CopyProfile("Default") end, function() db:ResetProfile() end}) do
    local rendered = #s.widgets
    change(); tick()
    assert(#s.widgets > rendered, "profile copy/reset notification refreshes the standalone view")
end
groups = groups + 1

local before = #s.widgets
registry:NotifyChange("Questie")
registry:NotifyChange("Questie")
tick()
assert(#s.widgets > before, "legacy registry notifications refresh the standalone view")
s.showHidden = true
registry:NotifyChange("QuestieSettings")
tick()
engine:SelectCategory("hidden")
equal(env.QuestieSettingsFrame.heading.text, "Hidden", "newly visible categories can be selected")
s.showHidden = false
engine:RefreshStates()
equal(env.QuestieSettingsFrame.heading.text, "Spare controls", "hiding the selected category chooses a visible fallback")
color = control("color")
color.frame:GetScript("OnClick")(color.frame)
local foreign = function() end
env.ColorPickerFrame.func = foreign
local hidden = s.hiddenPanels
engine:HideFrame()
equal(env.ColorPickerFrame.func, foreign, "closing settings preserves another addon's color picker callback")
equal(s.hiddenPanels, hidden, "closing settings does not hide another addon's color picker")
assert(not engine:IsShown(), "standalone settings close")
before = #s.widgets
registry:NotifyChange("QuestieSettings"); tick()
equal(#s.widgets, before, "hidden settings do not rerender on notifications")
engine:ToggleConfigWindow()
assert(engine:IsShown(), "toggle reopens settings")
engine:ToggleConfigWindow()
assert(not engine:IsShown(), "toggle closes settings")
groups = groups + 1
engine:ShowFrame()
local renderedTabs = 0
for key in pairs(actualTabs) do
    engine:SelectCategory("actual_" .. key)
    tick()
    assert(engine:IsShown(), "production tab renders in the standalone frame: " .. key)
    if key == "tracker" then
        local fontSelectors = 0
        for _, widget in ipairs(s.widgets) do
            if not widget.released and widget.type == "LSM30_Font" then fontSelectors = fontSelectors + 1 end
        end
        equal(fontSelectors, 4, "all four production Tracker font selectors render")
    elseif key == "icons" then
        control("iconOverridesToggle"):Fire("OnClick")
        tick()
        assert(control("iconTypeSlay"), "production icon override notification reveals its controls")
    end
    renderedTabs = renderedTabs + 1
end
equal(renderedTabs, 7, "all production tab definitions validate and render through the real AceConfigDialog")
groups = groups + 1

do
    engine:SelectCategory("actual_tracker"); tick()
    local tracker = loader:ImportModule("QuestieTracker")
    local oldUpdate = tracker.Update
    tracker.Update = function(_, force) equal(force, true, "sorting refreshes immediately") end
    local zoneSort, questSort = control("zoneSort"), control("questSort")
    local at = geometry(zoneSort.parent.children, 548)
    local zoneX, zoneY = at(zoneSort)
    local questX, questY = at(questSort)
    assert(questX > zoneX and questY == zoneY, "sort dropdowns share a row")
    local reverseZoneX, reverseZoneY = at(control("reverseZones"))
    local reverseQuestX, reverseQuestY = at(control("reverseQuests"))
    assert(reverseZoneX == zoneX and reverseQuestX == questX and reverseZoneY == reverseQuestY and reverseZoneY < zoneY,
        "each reverse control is under its own dropdown")

    zoneSort:Fire("OnValueChanged", "none"); tick()
    assert(not pcall(control, "reverseZones"), "None hides reverse zone sorting")
    at = geometry(control("questSort").parent.children, 548)
    near(at(control("reverseQuests")), questX, "quest reverse keeps its column with no zone sort")
    control("questSort"):Fire("OnValueChanged", "complete"); tick()
    control("zoneSort"):Fire("OnValueChanged", "alphabetical"); tick()
    equal(control("questSort").value, "complete", "changing the zone sort preserves the quest sort")
    assert(control("reverseZones"), "selecting a zone sort restores its reverse control")
    tracker.Update = oldUpdate
    groups = groups + 1
end

for _, width in ipairs({548, 568, 708}) do
    engine:SelectCategory("actual_general"); tick()
    local at = geometry(control("questCompleteSound").parent.children, width)
    local previousY
    for _, key in ipairs({"questCompleteSound", "objectiveCompleteSound", "objectiveProgressSound"}) do
        local x, y = at(control(key))
        near(x, 0, "sound row begins at the left edge at " .. width)
        if previousY then assert(y < previousY, "each sound selection starts a separate row") end
        local buttonX, buttonY = at(control(key .. "Button"))
        local choiceX, choiceY = at(control(key .. "Choice"))
        near(buttonX, 204, "sound preview keeps its column")
        near(choiceX, 289, "sound selector keeps its column")
        near(buttonY, y, "sound preview stays with its toggle")
        near(choiceY, y, "sound selector stays with its toggle")
        previousY = y
    end
    engine:SelectCategory("actual_icons"); tick()
    at = geometry(control("showNormalQuestsMap").parent.children, width)
    previousY = nil
    for _, key in ipairs({"showNormalQuests", "showEventQuests", "showRepeatableQuests", "showTrivialRepeatableQuests",
        "showPvPQuests", "showDungeonQuests", "showRaidQuests", "showCompleteQuests", "showObjectivesToggle", "showItemStartQuests"}) do
        local x, y = at(control(key .. "Label"))
        local mapX, mapY = at(control(key .. "Map"))
        local miniX, miniY = at(control(key .. "Minimap"))
        near(x, 0, "quest icon labels keep their left column")
        near(mapX, 272, "quest world-map checkboxes keep their column")
        near(miniX, 348.5, "quest minimap checkboxes keep their column")
        near(mapY, y, "world-map checkbox remains on its labeled row")
        near(miniY, y, "minimap checkbox remains on its labeled row")
        if previousY then assert(y < previousY, "quest icon categories never run together") end
        previousY = y
    end
    if width <= 568 then
        local firstX, firstY = at(control("townsfolkOptions"))
        local _, middleY = at(control("professionOptions"))
        local lastX, lastY, lastWidth = at(control("vendorOptions"))
        near(middleY, firstY, "profession button shares the Other Icons row")
        near(lastY, firstY, "vendor button shares the Other Icons row")
        if width == 548 then
            assert(math.abs(firstX - (width - lastX - lastWidth)) < 6,
                "Other Icons buttons remain centered in the narrower content area")
        end
        local rootAt = geometry(control("show_icons").parent.children, width)
        near(rootAt(control("show_icons")), 0, "Enable Icons begins at the left edge")
        near(rootAt(control("hideMapIconsForUntrackedToggle")), 0,
            "Hide untracked icons aligns with Enable Icons")
        at = geometry(control("iconTypeSlay").parent.children, width)
        local function row(keys)
            local firstY
            for index, key in ipairs(keys) do
                local x, y = at(control(key))
                near(x, (index - 1) * (170 * (#keys == 3 and 1 or 1.5)), "override columns align without spacer offsets")
                if firstY then near(y, firstY, "related override controls share a row") else firstY = y end
            end
        end
        row({"iconTypeSlay", "iconTypeLoot", "iconTypeObject"})
        row({"iconTypeEvent", "iconTypeTalk", "iconTypeInteract"})
        row({"iconTypeAvailable", "iconTypeComplete", "iconTypeAvailableGray"})
        row({"iconTypeRepeatable", "iconTypeRepeatableComplete"})
        row({"iconTypeEventQuest", "iconTypeEventQuestComplete"})
        row({"iconTypePVPQuest", "iconTypePVPQuestComplete"})
        engine:SelectCategory("actual_nameplate"); tick()
        for _, key in ipairs({"nameplateEnabled", "nameplateShowObjectiveText", "nameplateObjectiveTextTargetOnly",
            "nameplateScale", "nameplateTextScale", "nameplateTargetFrameEnabled", "nameplateTargetFrameScale"}) do
            local widget = control(key)
            at = geometry(widget.parent.children, width)
            local x, _, measuredWidth = at(widget)
            near(x, 0, "nameplate controls do not inherit empty spacer offsets")
            near(measuredWidth, width, "long nameplate controls fill their own row")
        end
        for _, pair in ipairs({{"nameplateX", "nameplateY"}, {"nameplateTextX", "nameplateTextY"},
            {"nameplateTargetFrameX", "nameplateTargetFrameY"}}) do
            at = geometry(control(pair[1]).parent.children, width)
            local x, y = at(control(pair[1]))
            local rightX, rightY = at(control(pair[2]))
            near(x, 0, "nameplate X starts its row")
            near(rightX, 204, "nameplate Y follows the X slider")
            near(y, rightY, "nameplate coordinate pairs stay together")
        end
    end
end
local baselinePanel = gui:Create("QuestieSettingsPanel")
dialog:Open("Questie", baselinePanel, "actual_general")
local oldAt = geometry(control("questCompleteSound").parent.children, 708)
local _, oldToggleY = oldAt(control("questCompleteSound"))
local _, oldPreviewY = oldAt(control("questCompleteSoundButton"))
assert(oldToggleY ~= oldPreviewY, "the source sound schema reproduces the wider-row wrapping regression")
dialog:Open("Questie", baselinePanel, "actual_icons")
oldAt = geometry(control("showNormalQuestsMap").parent.children, 708)
local _, oldLabelY = oldAt(control("showNormalQuestsLabel"))
local _, oldMapY = oldAt(control("showNormalQuestsMap"))
assert(oldLabelY ~= oldMapY, "the source matrix reproduces split category rows")
baselinePanel:ReleaseChildren()
equal(schema.args.actual_general.args.sound_options_group.args.soundLineBreak.width, 0.1,
    "source sound layout remains unchanged")
equal(schema.args.actual_icons.args.iconOverrides.args.iconTypeSlay.width, 0.796,
    "source override widths remain unchanged")
equal(schema.args.actual_nameplate.args.nameplate_options_group.args.nameplateDescSpacer.hidden, nil,
    "source nameplate spacer definitions remain unchanged")
equal(schema.args.actual_nameplate.args.nameplate_options_group.args.nameplateScale.width, 2.7,
    "source nameplate slider width remains unchanged")
groups = groups + 1

local settingsFrame = env.QuestieSettingsFrame
equal(settingsFrame:GetWidth(), 820, "standalone window uses the narrower presentation")
local journeyButton = settingsFrame.journeyButton
local sidebar = journeyButton:GetParent()
equal(sidebar:GetParent(), settingsFrame, "Journey belongs to the settings sidebar")
equal(sidebar.points.BOTTOMLEFT[1], 12, "sidebar keeps its lower window anchor")
equal(journeyButton.points.BOTTOMLEFT[1], 9, "Journey is inset inside the sidebar")
equal(journeyButton.points.BOTTOMLEFT[2], 12, "Journey remains at the sidebar bottom")
equal(journeyButton.mouseEnabled, true, "Journey button receives mouse input")
local settingsPanel
for _, widget in ipairs(s.widgets) do
    if widget.type == "QuestieSettingsPanel" and widget.frame:GetParent() == settingsFrame then settingsPanel = widget.frame end
end
assert(settingsPanel, "standalone settings use their own Ace container")
equal(settingsPanel:GetParent(), settingsFrame, "settings pane belongs to the window")
equal(settingsPanel.points.BOTTOMRIGHT[1], -24, "settings pane keeps its right window anchor")
equal(settingsPanel.points.BOTTOMRIGHT[2], 42, "settings pane remains above the footer")
engine:ShowFrame()
env.Questie.started = false
env.Questie.Print = function(_, message) s.waitMessage = message end
journeyButton:GetScript("OnClick")()
equal(s.waitMessage, "Please wait a moment for Questie to finish loading", "Journey waits for addon initialization")
assert(engine:IsShown() and not s.journeyBuilt, "startup clicks do not build Journey before its data is ready")
env.Questie.started = true
s.combat = true
engine:RefreshStates()
assert(journeyButton.disabled, "Journey is disabled in combat")
journeyButton:GetScript("OnClick")()
assert(engine:IsShown() and not s.journeyBuilt, "already-pending Journey clicks cannot run in combat")
s.combat = false
engine:RefreshStates()
assert(not journeyButton.disabled, "Journey becomes clickable after combat")
journeyButton:GetScript("OnClick")()
equal(s.journeyBuilt, 1, "Journey builds its tabs before selecting one")
equal(s.journeyTab, "journey", "settings opens the Journey tab")
assert(s.journey and not engine:IsShown(), "Journey button opens Journey and closes settings")
journeyButton:GetScript("OnClick")()
assert(s.journey, "a repeated Journey action does not close an already shown window")
s.journey = false
groups = groups + 1

local file = assert(io.open("Modules/QuestieEventHandler.lua", "r"))
local eventSource = file:read("*a"):gsub("\r\n", "\n")
file:close()
local combatSource = assert(eventSource:match(
    "(local journeyHiddenByCombat.-function _EventHandler:PlayerRegenEnabled%(%).-\nend)"))
local combatModule = loader:ImportModule("QuestieEventHandler")
local events = combatModule.private
env._settingsCombatEvents = combatModule
loader:ImportModule("QuestieTracker").HandleCombatStarted = noop
loader:ImportModule("QuestieTracker").HandleCombatEnded = noop
compile([[
    local QuestieEventHandler = _settingsCombatEvents
    local _EventHandler = QuestieEventHandler.private
    local QuestieTracker = QuestieLoader:ImportModule("QuestieTracker")
    local QuestieJourney = QuestieLoader:ImportModule("QuestieJourney")
]] .. combatSource, "production settings combat events")()
for _, priorJourney in ipairs({false, true}) do
    for _, closeDuringCombat in ipairs({false, true}) do
        engine:HideFrame(); s.journey = priorJourney
        s.combat = true
        events:PlayerRegenDisabled()
        engine:ShowFrame()
        if closeDuringCombat then engine:HideFrame() end
        s.combat = false
        events:PlayerRegenEnabled()
        equal(engine:IsShown(), not closeDuringCombat, "combat end preserves the user's new settings window state")
        assert(not s.journey, "selecting settings cancels restoration of an earlier Journey window")
    end
end
engine:HideFrame(); s.journey = true
events:PlayerRegenDisabled()
assert(not s.journey, "combat hides Journey")
events:PlayerRegenEnabled()
assert(s.journey, "ordinary combat restores the previously hidden Journey window")
equal(env.QuestieConfigFrame, nil, "combat handling does not create a legacy settings window")
groups = groups + 1

local hide = assert(controllerSource:match("(function QuestieOptions:HideFrame%(%).-\nend)"))
compile([[
    local QuestieOptions = QuestieLoader:ImportModule("QuestieOptions")
    local QuestieOptionsEngine = QuestieLoader:ImportModule("QuestieOptionsEngine")
]] .. hide, "production settings hide")()
file = assert(io.open("Modules/Journey/QuestieJourney.lua", "r"))
local journeySource = file:read("*a"):gsub("\r\n", "\n")
file:close()
local toggle = assert(journeySource:match("(function QuestieJourney:ToggleJourneyWindow%(%).-\nend)"))
local show = assert(journeySource:match("(function QuestieJourney:Show%([^)]*%).-\nend)"))
local hideJourney = assert(journeySource:match("(function QuestieJourney:HideJourneyWindow%(%).-\nend)"))
env.Questie.started, env.PlaySound = true, noop
env.UnitAffectingCombat = function() return false end
env.QuestieCompat.RequestCompletedQuestRefresh = noop
env.QuestieJourneyFrame = env.CreateFrame("Frame")
env.QuestieJourneyFrame:Hide()
journey.IsShown = function() return env.QuestieJourneyFrame:IsShown() end
journey.BuildMainFrame = noop
compile([[
    local QuestieJourney = QuestieLoader:ImportModule("QuestieJourney")
    local QuestieOptions = QuestieLoader:ImportModule("QuestieOptions")
    local l10n = QuestieLoader:ImportModule("l10n")
]] .. show .. "\n" .. hideJourney .. "\n" .. toggle, "production Journey toggle")()
engine:ShowFrame()
journey:ToggleJourneyWindow()
assert(journey:IsShown() and not engine:IsShown(),
    "real Journey toggle closes settings before opening Journey")
journey:ToggleJourneyWindow()
equal(journey:IsShown(), false, "real Journey toggle can close Journey again")
groups = groups + 1

engine:ShowFrame(); engine:SelectCategory("controls"); tick()
local skinHost = control("execute").parent
local textureKeys = {"normalTexture", "pushedTexture", "disabledTexture", "highlightTexture"}
local function sameColor(actual, expected, label)
    for index = 1, 4 do near(actual[index], expected[index], label .. " component " .. index) end
end
local function mouse(button, event, ...)
    local callback = assert(button:GetScript(event), "button keeps its " .. event .. " handler")
    callback(button, ...)
end
for _, existingBackdrop in ipairs({false, true}) do
    local buttonWidget = gui:Create("Button") -- The shipped Ace widget, not a synthetic control.
    local button = buttonWidget.frame
    local nativeBackdrop = existingBackdrop and {bgFile = "another/background", edgeFile = "another/border"} or nil
    local nativeBackground, nativeBorder = {0.6, 0.5, 0.4, 0.3}, {0.2, 0.3, 0.4, 0.5}
    button:SetBackdrop(nativeBackdrop)
    button:SetBackdropColor(env.unpack(nativeBackground))
    button:SetBackdropBorderColor(env.unpack(nativeBorder))
    local normalFont, hoverFont, disabledFont = button:GetNormalFontObject(), button:GetHighlightFontObject(), button:GetDisabledFontObject()
    local clickHandler = button:GetScript("OnClick")
    local alpha = {}
    for index, key in ipairs(textureKeys) do alpha[key] = index / 4; button[key]:SetAlpha(alpha[key]) end
    local clicks, enters, releases = 0, 0, 0
    buttonWidget:SetCallback("OnClick", function() clicks = clicks + 1 end)
    buttonWidget:SetCallback("OnEnter", function() enters = enters + 1 end)
    buttonWidget.OnRelease = function(self)
        equal(self, buttonWidget, "prior release method receives its widget")
        equal(button:GetBackdrop(), nativeBackdrop, "native backdrop is restored before prior release runs")
        releases = releases + 1
    end
    skinHost:AddChild(buttonWidget)
    button:Show()
    local styledBackdrop = assert(button:GetBackdrop(), "settings buttons receive a flat backdrop")
    equal(styledBackdrop.edgeSize, 1, "settings buttons use a thin border")
    equal(button:GetNormalFontObject(), normalFont, "normal native gold font is preserved")
    equal(button:GetDisabledFontObject(), disabledFont, "disabled native font is preserved")
    equal(button:GetHighlightFontObject(), hoverFont, "native hover font is untouched")
    equal(button:GetScript("OnClick"), clickHandler, "skinning does not replace the Ace click handler")
    for _, key in ipairs(textureKeys) do equal(button[key]:GetAlpha(), 0, "native art is hidden: " .. key) end
    local resting = {button:GetBackdropColor()}
    mouse(button, "OnEnter")
    equal(enters, 1, "native Ace hover callback still fires")
    local hovered = {button:GetBackdropColor()}
    assert(hovered[2] > resting[2], "hover visibly brightens the flat button")
    mouse(button, "OnMouseDown", "LeftButton")
    local pressed = {button:GetBackdropColor()}
    assert(pressed[1] < hovered[1], "pressed state darkens the flat button")
    mouse(button, "OnMouseUp", "LeftButton")
    sameColor({button:GetBackdropColor()}, hovered, "mouse-up restores hover appearance")
    mouse(button, "OnClick", "LeftButton")
    equal(clicks, 1, "native Ace click still dispatches its original callback")
    buttonWidget:SetDisabled(true)
    local disabledColor = {button:GetBackdropColor()}
    assert(disabledColor[1] < resting[1], "disabled appearance is visibly muted")
    buttonWidget:SetDisabled(false)
    sameColor({button:GetBackdropColor()}, hovered, "enabling restores hover appearance")
    mouse(button, "OnLeave")
    sameColor({button:GetBackdropColor()}, resting, "leaving restores normal appearance")
    mouse(button, "OnMouseDown", "LeftButton")
    button:Hide()
    sameColor({button:GetBackdropColor()}, resting, "hiding clears pressed appearance")
    skinHost:ReleaseChildren()
    equal(releases, 1, "prior release method runs once")
    equal(button:GetBackdrop(), nativeBackdrop, "release restores the original backdrop, including nil")
    sameColor({button:GetBackdropColor()}, nativeBackground, "release restores native background color")
    sameColor({button:GetBackdropBorderColor()}, nativeBorder, "release restores native border color")
    equal(button:GetHighlightFontObject(), hoverFont, "release leaves the native hover font untouched")
    equal(button.highlightFontWrites, nil, "skinning never calls the native hover-font setter")
    for _, key in ipairs(textureKeys) do equal(button[key]:GetAlpha(), alpha[key], "release restores native art alpha: " .. key) end
    buttonWidget.parent = gui:Create("SimpleGroup")
    buttonWidget:OnAcquire()
    mouse(button, "OnEnter"); mouse(button, "OnMouseDown", "LeftButton")
    buttonWidget:SetDisabled(true); buttonWidget:SetDisabled(false)
    mouse(button, "OnMouseUp", "LeftButton"); mouse(button, "OnLeave")
    equal(button:GetBackdrop(), nativeBackdrop, "pooled widget stays unstyled outside Questie")
    sameColor({button:GetBackdropColor()}, nativeBackground, "inactive hooks do not recolor a pooled widget")
    skinHost:AddChild(buttonWidget)
    equal(button:GetBackdrop().edgeSize, 1, "a reused widget can be styled for another settings cycle")
    skinHost:ReleaseChildren()
    equal(releases, 2, "restyling does not duplicate the prior release chain")
    equal(button:GetBackdrop(), nativeBackdrop, "second release restores the native backdrop again")
    equal(button:GetHighlightFontObject(), hoverFont, "restyling leaves the native hover font untouched")
end
local alreadySkinned = gui:Create("Button")
alreadySkinned.frame.isSkinned = true
local skinBackdrop = {bgFile = "external/skin"}
alreadySkinned.frame:SetBackdrop(skinBackdrop)
skinHost:AddChild(alreadySkinned)
equal(alreadySkinned.frame:GetBackdrop(), skinBackdrop, "an externally skinned button retains its backdrop")
for _, key in ipairs(textureKeys) do equal(alreadySkinned.frame[key]:GetAlpha(), 1, "external skin texture alpha is untouched") end
equal(alreadySkinned.frame:GetScript("OnMouseDown"), nil, "external skin does not receive Questie hooks")
skinHost:ReleaseChildren()
equal(alreadySkinned.frame:GetBackdrop(), skinBackdrop, "release leaves an external skin untouched")
groups = groups + 1

local strictFont = gui:Create("Button").frame
for _, value in ipairs({false, {unsupportedFont = true}}) do
    local ok, message = pcall(strictFont.SetHighlightFontObject, strictFont, value or nil)
    assert(not ok and tostring(message):find("Usage: SetHighlightFontObject", 1, true),
        "native font setter rejects nil and unsupported values")
end
for _, value in ipairs({false, {unsupportedFont = true}}) do
    local buttonWidget = gui:Create("Button")
    local native = buttonWidget.frame
    native.highlightFont = value or nil
    local before = native:GetHighlightFontObject()
    skinHost:AddChild(buttonWidget)
    mouse(native, "OnEnter"); mouse(native, "OnLeave")
    skinHost:ReleaseChildren()
    equal(native.highlightFontWrites, nil, "styling/releasing never round-trips a native font getter")
    equal(native:GetHighlightFontObject(), before, "unsupported font getter values remain untouched")
end
groups = groups + 1

local menuCalls = {}
local menu = loader:ImportModule("QuestieMenu")
for _, method in ipairs({"ShowTownsfolk", "ShowProfessions", "ShowVendors"}) do
    menu[method] = function(_, page)
        equal(page, 1, "Other Icons menu opens at its first page")
        menuCalls[method] = (menuCalls[method] or 0) + 1
        s.menuShown = true
    end
end
engine:SelectCategory("actual_icons"); tick()
for _, key in ipairs({"townsfolkOptions", "professionOptions", "vendorOptions"}) do
    local button = control(key).frame
    mouse(button, "OnClick", "LeftButton")
end
for _, method in ipairs({"ShowTownsfolk", "ShowProfessions", "ShowVendors"}) do
    equal(menuCalls[method], 1, "Other Icons dispatches its real option callback: " .. method)
end
for iteration = 1, 6 do
    mouse(control("iconOverridesToggle").frame, "OnClick", "LeftButton")
    tick()
    local visible = not cloned.args.actual_icons.args.iconOverrides.hidden()
    equal(pcall(control, "iconTypeSlay"), visible, "override controls are rebuilt only while the section is expanded")
    for _, widget in ipairs(s.widgets) do
        if not widget.released then
            local count, last = 0, 0
            for index in pairs(widget.children) do
                count, last = count + 1, math.max(last, index)
            end
            equal(count, last, "repeated release/rebuild leaves dense Ace child arrays")
        end
    end
end
groups = groups + 1
for _, key in ipairs({"townsfolkOptions", "professionOptions", "vendorOptions"}) do
    engine:ShowFrame()
    engine:SelectCategory("actual_icons"); tick()
    mouse(control(key).frame, "OnClick", "LeftButton")
    assert(s.menuShown, "Other Icons flyout remains open after its button redraw")
    s.submenuShown = true
    engine:RefreshStates(); tick()
    assert(s.menuShown and s.submenuShown, "refreshing settings does not dismiss an active flyout")
    engine:SelectCategory("actual_tracker"); tick()
    assert(not s.menuShown and not s.submenuShown, "switching categories dismisses flyout and submenus")
    engine:SelectCategory("actual_icons"); tick()
    mouse(control(key).frame, "OnClick", "LeftButton")
    assert(s.menuShown, "flyout can reopen after changing categories")
    s.submenuShown = true
    engine:HideFrame()
    assert(not s.menuShown and not s.submenuShown, "closing settings dismisses flyout and submenus")
end
groups = groups + 1
engine:ShowFrame(); engine:SelectCategory("actual_icons"); tick()
local activeScroll
for index = #s.widgets, 1, -1 do
    local widget = s.widgets[index]
    if widget.type == "ScrollFrame" and not widget.released then activeScroll = widget; break end
end
assert(activeScroll and activeScroll.scrollframe and activeScroll.scrollbar,
    "settings use the shipped Ace scroll container")
activeScroll.scrollframe:SetHeight(100)
activeScroll.content:SetHeight(2000)
activeScroll.scrollBarShown = true
activeScroll.scrollbar:SetValue(100)
local function dismissByInput(frame, event, ...)
    s.menuShown, s.submenuShown = true, true
    local before = s.menuCloses
    mouse(frame, event, ...)
    assert(not s.menuShown and not s.submenuShown, "scroll input closes the flyout and its submenus")
    equal(s.menuCloses, before + 1, "one input closes dropdowns once")
end
local previousValue = activeScroll.scrollbar:GetValue()
dismissByInput(activeScroll.scrollframe, "OnMouseWheel", 1)
assert(activeScroll.scrollbar:GetValue() ~= previousValue, "the native Ace wheel handler still moves the scroll position")
dismissByInput(activeScroll.scrollbar, "OnMouseDown", "LeftButton")
equal(activeScroll.scrollbar.nativeDrags, 1, "scrollbar drag preserves its native handler")
for _, suffix in ipairs({"ScrollUpButton", "ScrollDownButton"}) do
    local arrow = assert(env[activeScroll.scrollbar:GetName() .. suffix])
    dismissByInput(arrow, "OnMouseDown", "LeftButton")
    equal(arrow.nativePresses, 1, "scroll arrow preserves its native handler")
end
s.menuShown, s.submenuShown = true, true
local before = s.menuCloses
activeScroll.scrollbar:SetValue(200)
activeScroll:FixScroll()
assert(s.menuShown and s.submenuShown, "programmatic scroll positioning does not dismiss menus")
equal(s.menuCloses, before, "scroll value/layout callbacks do not close dropdowns")
-- Real Ace release clears owner userdata. Reacquire the same container for a foreign app.
gui:Release(activeScroll)
activeScroll.parent = gui:Create("SimpleGroup")
activeScroll:OnAcquire()
activeScroll:SetStatusTable({scrollvalue = 0})
activeScroll.scrollframe:SetHeight(100); activeScroll.content:SetHeight(2000)
activeScroll.scrollBarShown = true
s.menuShown, s.submenuShown = true, true
before = s.menuCloses
mouse(activeScroll.scrollframe, "OnMouseWheel", 1)
mouse(activeScroll.scrollbar, "OnMouseDown", "LeftButton")
for _, suffix in ipairs({"ScrollUpButton", "ScrollDownButton"}) do
    mouse(env[activeScroll.scrollbar:GetName() .. suffix], "OnMouseDown", "LeftButton")
end
assert(s.menuShown and s.submenuShown, "foreign pooled scroll containers leave other menus open")
equal(s.menuCloses, before, "inactive settings hooks do not close a foreign app's menus")
groups = groups + 1

-- Hiding controls must dismiss their own tooltips without relying on OnLeave.
local function hoverOption()
    engine:ShowFrame(); engine:SelectCategory("actual_icons"); tick()
    local widget = control("alwaysGlowMap")
    widget:Fire("OnEnter")
    equal(dialog.tooltip:GetOwner(), widget.frame, "real Ace tooltip belongs to the option frame")
    assert(dialog.tooltip:IsShown(), "hovered option tooltip is visible")
    return widget
end
local hovered = hoverOption()
engine:HideFrame()
assert(not dialog.tooltip:IsShown(), "closing settings hides the option tooltip without OnLeave")
hovered = hoverOption()
engine:SelectCategory("actual_tracker"); tick()
assert(not dialog.tooltip:IsShown(), "changing category dismisses the released option's tooltip")
hovered = hoverOption()
hovered.frame:Hide()
assert(not dialog.tooltip:IsShown(), "hiding an individual option dismisses its tooltip")
hovered = hoverOption()
local child = env.CreateFrame("Button", nil, hovered.frame)
env.GameTooltip:SetOwner(child); env.GameTooltip:Show()
hovered.frame:Hide()
assert(not env.GameTooltip:IsShown(), "child-owned tooltips follow their hidden settings control")
hovered = hoverOption()
env.GameTooltip:SetOwner(env.UIParent); env.GameTooltip:Show()
dialog.tooltip:SetOwner(env.UIParent); dialog.tooltip:Show()
engine:HideFrame()
assert(env.GameTooltip:IsShown(), "closing settings preserves unrelated tooltip ownership")
assert(dialog.tooltip:IsShown(), "closing settings preserves another Ace application's tooltip")

hovered = hoverOption()
gui:Release(hovered)
assert(not dialog.tooltip:IsShown(), "release hides tooltip before Ace clears owner userdata")
hovered:SetUserData("appName", "ForeignAddon")
hovered.parent = nil
hovered.frame:Show()
env.GameTooltip:SetOwner(hovered.frame); env.GameTooltip:Show()
dialog.tooltip:SetOwner(hovered.frame); dialog.tooltip:Show()
hovered.frame:Hide()
assert(env.GameTooltip:IsShown(), "pooled controls used by other addons ignore the settings cleanup hook")
assert(dialog.tooltip:IsShown(), "foreign pooled controls preserve their own Ace tooltip behavior")
env.GameTooltip:Hide()
dialog.tooltip:Hide()
groups = groups + 1
engine:ShowFrame(); engine:SelectCategory("actual_tracker"); tick()
local indentControl = assert(control("objectiveIndent"), "tracker exposes objective indent dropdown")
local tracker = loader:ImportModule("QuestieTracker")
local oldTrackerUpdate = tracker.Update
local indentUpdates = 0
tracker.Update = function(_, force)
    equal(force, true, "changing the indent forces a layout update")
    indentUpdates = indentUpdates + 1
end
equal(db.profile.trackerObjectiveIndent, "standard", "existing profiles inherit the standard indent")
indentControl:Fire("OnValueChanged", "compact"); tick()
equal(db.profile.trackerObjectiveIndent, "compact", "indent dropdown saves the compact preference")
assert(control("objectiveIndent")):Fire("OnValueChanged", "standard"); tick()
equal(indentUpdates, 2, "indent changes redraw the tracker immediately")
tracker.Update = oldTrackerUpdate

do
    local tracker = loader:ImportModule("QuestieTracker")
    local oldUpdate = tracker.Update
    local updates = 0
    tracker.Update = function(_, force)
        equal(force, true, "changing the collapse default forces a layout update")
        updates = updates + 1
    end
    local collapseControl = assert(control("collapseQuestsByDefault"), "tracker exposes collapse by default")
    equal(db.profile.collapseQuestsByDefault, false, "existing profiles default to expanded quests")
    db.char.questsWithCollapseDefault[42] = true
    collapseControl:Fire("OnValueChanged", true); tick()
    equal(db.profile.collapseQuestsByDefault, true, "enabling saves the collapse default")
    equal(db.char.questsWithCollapseDefault[42], nil, "enabling reapplies the default to this character's quests")
    db.char.collapsedQuests[42] = true
    assert(control("collapseQuestsByDefault")):Fire("OnValueChanged", false); tick()
    equal(db.profile.collapseQuestsByDefault, false, "disabling saves the collapse default")
    equal(db.char.collapsedQuests[42], true, "disabling preserves the current collapse state")
    equal(updates, 2, "the tracker redraws after toggling the collapse default")
    db.char.collapsedQuests[42] = nil
    tracker.Update = oldUpdate
end

local shareControl = assert(control("shareQuest"), "tracker exposes share shortcut control")
local priorUntrack = db.profile.trackerbindUntrack
local priorOpen = db.profile.trackerbindOpenQuestLog
equal(db.profile.trackerbindShareQuest, "disabled", "sharing defaults disabled")
shareControl:Fire("OnValueChanged", "altright"); tick()
equal(db.profile.trackerbindShareQuest, "altright", "share setting uses real Ace callback")
equal(db.profile.trackerbindUntrack, priorUntrack, "share setting preserves untrack binding")
equal(db.profile.trackerbindOpenQuestLog, priorOpen, "share setting preserves quest log binding")
assert(control("shareQuest")):Fire("OnValueChanged", priorUntrack); tick()
equal(db.profile.trackerbindShareQuest, priorUntrack, "new shortcut assignment takes the chosen click")
equal(db.profile.trackerbindUntrack, "disabled", "Ace callback disables the previous owner")
local tomtomOption = loader:ImportModule("QuestieOptions").tabs.tracker:Initialize().args.group_tracker.args.setTomTom
equal(tomtomOption.hidden(), true, "TomTom binding is hidden without its API")
env.TomTom = {AddWaypoint = function() end}
equal(tomtomOption.hidden(), false, "usable TomTom API reveals the binding")
env.TomTom = nil
groups = groups + 1

engine:ShowFrame()
engine:SelectCategory("controls")
local search = settingsFrame.searchBox
search:SetText("zzzz")
search:SetText("UNEXPLORED areas")
equal(settingsFrame.heading.text, db:GetCurrentProfile() .. " controls", "typing does not immediately rebuild the panel")
tick()
control("hideUnexploredMapIconsToggle")
equal(settingsFrame.heading.text, "Icons", "cross-tab search selects the matching category")
assert(not pcall(control, "showNormalQuestsMap"), "unmatched grid rows are filtered")
search:SetText("minimap available normal quests")
tick()
local grid = control("showNormalQuestsMap").parent
local at = geometry(grid.children, 708)
local _, labelY = at(control("showNormalQuestsLabel"))
local _, mapY = at(control("showNormalQuestsMap"))
local _, minimapY = at(control("showNormalQuestsMinimap"))
equal(labelY, mapY, "filtered grid label and map toggle stay together")
equal(mapY, minimapY, "filtered grid keeps both surfaces aligned")
control("mapHeader")
control("minimapHeader")
assert(not pcall(control, "hideUnexploredMapIconsToggle"), "unmatched controls in the same tab are filtered")
assert(schema.args.actual_icons.args.quest_icon_toggles_group.args.showNormalQuestsMap.dialogHidden == nil,
    "only the popup schema is filtered")

local opacity = cloned.args.controls.args.level
opacity.desc = "Äußerst НАСТРОЙКИ"
search:SetText("äußerst настройки")
tick()
control("level")
equal(settingsFrame.heading.text, db:GetCurrentProfile() .. " controls", "localized descriptions match case-insensitively")
opacity.desc = nil
search:SetText("Available AQ War Effort Quests")
tick()
equal(settingsFrame.heading.text, "No matching options", "hidden options are excluded")
search:SetText("")
tick()
control("level")
search:SetText("unexplored areas")
engine:HideFrame()
tick()
engine:ShowFrame()
equal(search:GetText(), "", "closing clears pending queries")
control("level")
groups = groups + 1
assert(not next(s.errors), s.errors[1])
print("Standalone options engine: " .. groups .. " groups passed (real Ace validation, callbacks, profiles and native frame lifecycle)")
