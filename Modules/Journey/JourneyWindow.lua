local JourneyWindow = QuestieLoader:CreateModule("JourneyWindow")
local Journey = QuestieLoader:ImportModule("QuestieJourney")
local Browser = QuestieLoader:ImportModule("JourneyBrowser")
local Hints = QuestieLoader:ImportModule("JourneyHints")
local JourneyList = QuestieLoader:ImportModule("JourneyList")
local DB = QuestieLoader:ImportModule("QuestieDB")
local Details = QuestieLoader:ImportModule("QuestDetailsFrame")
local SearchResults = QuestieLoader:ImportModule("QuestieSearchResults")
local EntityData = QuestieLoader:ImportModule("JourneyEntityData")
local Options = QuestieLoader:ImportModule("QuestieOptions")
local OptionsEngine = QuestieLoader:ImportModule("QuestieOptionsEngine")
local Lib = QuestieLoader:ImportModule("QuestieLib")
local l10n = QuestieLoader:ImportModule("l10n")

local AceGUI = LibStub("AceGUI-3.0")
local getTime = QuestieLoader.GetProfilerTime
local timer = QuestieCompat.C_Timer

local function Backdrop(frame, shade)
    frame:SetBackdrop({bgFile = "Interface\\Buttons\\WHITE8X8", edgeFile = "Interface\\Tooltips\\UI-Tooltip-Border",
        edgeSize = 16, insets = {left = 4, right = 4, top = 4, bottom = 4}})
    frame:SetBackdropColor(shade, shade, shade + 0.01, 1)
    frame:SetBackdropBorderColor(0.45, 0.45, 0.45)
end

-- Daily turn-ins are independent of Journey's one-time quest totals.
local function CreateDailyProgress(parent, list)
    local panel = CreateFrame("Frame", nil, parent)
    panel:SetPoint("TOPLEFT", 12, -10)
    panel:SetPoint("TOPRIGHT", -12, -10)
    panel:SetHeight(30)
    panel:Hide()

    local reset = panel:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    reset:SetPoint("TOPRIGHT", 0, 0)
    local count = panel:CreateFontString(nil, "OVERLAY", "GameFontNormalSmall")
    count:SetPoint("TOPLEFT", 0, 0)
    count:SetPoint("RIGHT", reset, "LEFT", -8, 0)
    count:SetJustifyH("LEFT")
    if count.SetWordWrap then count:SetWordWrap(false) end

    local bar = CreateFrame("Frame", nil, panel)
    bar:SetPoint("BOTTOMLEFT", 0, 5)
    bar:SetPoint("BOTTOMRIGHT", 0, 5)
    bar:SetHeight(6)
    local track = bar:CreateTexture(nil, "BACKGROUND")
    track:SetAllPoints(bar)
    track:SetTexture(0.16, 0.17, 0.18, 1)

    -- The 3.3.5 status bar can retain a stale fill offset when its anchors move.
    local fill = bar:CreateTexture(nil, "ARTWORK")
    fill:SetPoint("LEFT", bar, "LEFT")
    fill:SetHeight(6)
    fill:SetTexture(0.32, 0.58, 0.37, 1)
    fill:Hide()

    local lastDone, lastLimit
    local function ResizeFill()
        local width = bar:GetWidth()
        if not lastDone or lastDone == 0 or width <= 0 then
            fill:Hide()
            return
        end
        fill:SetWidth(width * math.min(lastDone, lastLimit) / lastLimit)
        fill:Show()
    end
    bar:SetScript("OnSizeChanged", ResizeFill)

    local function Update()
        local done = GetDailyQuestsCompleted and GetDailyQuestsCompleted()
        local limit = GetMaxDailyQuests and GetMaxDailyQuests()
        if not done or done < 0 or not limit or limit <= 0 then
            return false
        end
        if done ~= lastDone or limit ~= lastLimit then
            lastDone, lastLimit = done, limit
            count:SetText(l10n("Daily quests  %d/%d  (%d remaining)", done, limit, math.max(0, limit - done)))
            ResizeFill()
        end
        local seconds = GetQuestResetTime and QuestieCompat.GetQuestResetTime()
        if seconds and seconds >= 0 then
            local clock = string.format("%02d:%02d:%02d", math.floor(seconds / 3600),
                math.floor(seconds / 60) % 60, math.floor(seconds % 60))
            reset:SetText(l10n("Resets in %s", clock))
        else
            reset:SetText("")
        end
        return true
    end

    -- Only visible frames receive OnUpdate. Refresh the header without rebuilding the list.
    local elapsed = 0
    panel:SetScript("OnUpdate", function(_, delta)
        elapsed = elapsed + delta
        if elapsed >= 1 then
            elapsed = 0
            Update()
        end
    end)
    return function(overview)
        if overview and Update() then
            panel:Show()
            list:SetPoint("TOPLEFT", 6, -40)
        else
            panel:Hide()
            list:SetPoint("TOPLEFT", 6, -7)
        end
    end
end

local function Button(parent, text, width, onClick, tooltip)
    local button = CreateFrame("Button", nil, parent)
    button:SetSize(width, 23)
    button:SetNormalFontObject("GameFontHighlightSmall")
    button:SetDisabledFontObject("GameFontDisableSmall")
    local label = button:CreateFontString(nil, "OVERLAY", "GameFontHighlightSmall")
    label:SetPoint("LEFT", 6, 0)
    label:SetPoint("RIGHT", -6, 0)
    if label.SetWordWrap then label:SetWordWrap(false) end
    button:SetFontString(label)
    button:SetText(text)
    button:SetScript("OnClick", onClick)
    if tooltip then
        button:SetScript("OnEnter", function(self)
            GameTooltip:SetOwner(self, "ANCHOR_TOP")
            GameTooltip:SetText(tooltip)
            GameTooltip:Show()
        end)
        button:SetScript("OnLeave", function() GameTooltip:Hide() end)
    end
    button.action = {frame = button}
    OptionsEngine:StyleActionButton(button.action)
    return button
end

local function Label(container, text)
    local label = AceGUI:Create("Label")
    label:SetFullWidth(true)
    label:SetText(text)
    container:AddChild(label)
end

local function RenderDetails(container, row, refresh)
    if not row then return end
    local kind, id = row.kind, row.id
    if kind == "history" then
        local entry = row.entry
        Label(container, row.text .. "\n" .. date("%Y-%m-%d %H:%M", entry.Timestamp))
        if entry.Event == "Quest" then
            kind, id = "quest", entry.Quest
        elseif entry.Event == "Note" then
            Label(container, entry.Note)
        end
    end
    if kind == "quest" then
        local quest = DB.GetQuest(id)
        if quest then Details:Draw(container, quest) end
    elseif kind == "item" then
        SearchResults:ItemDetailsFrame(container, id, refresh)
    elseif kind == "npc" or kind == "object" then
        SearchResults:SpawnDetailsFrame(container, id, kind)
    end
end

local function Page(source)
    return {source = source, trail = {}, forward = {}, collapsed = {}}
end

local function SearchQuery(text)
    local query = text:match("^%s*(.-)%s*$")
    return query:match("^%[%s*(.-)%s*%]$") or query
end

function JourneyWindow.Create(initialSource)
    local sizes = Questie.db.char.journeyWindow
    local frame = CreateFrame("Frame", "QuestieJourneyFrame", UIParent)
    frame:Hide()
    frame:SetSize(sizes.width or 860, sizes.height or 560)
    frame:SetPoint("CENTER")
    frame:SetFrameStrata("DIALOG")
    frame:SetToplevel(true)
    frame:SetClampedToScreen(true)
    frame:SetMovable(true)
    frame:SetResizable(true)
    frame:SetMinResize(550, 400)
    frame:EnableMouse(true)
    Backdrop(frame, 0.055)
    table.insert(UISpecialFrames, frame:GetName())

    local header = CreateFrame("Frame", nil, frame)
    header:SetPoint("TOPLEFT", 10, -8)
    header:SetPoint("TOPRIGHT", -40, -8)
    header:SetHeight(44)
    header:EnableMouse(true)
    header:RegisterForDrag("LeftButton")
    header:SetScript("OnDragStart", function() frame:StartMoving() end)
    header:SetScript("OnDragStop", function() frame:StopMovingOrSizing() end)
    local portrait = header:CreateTexture(nil, "ARTWORK")
    portrait:SetTexture(Lib.AddonPath .. "Icons\\questie_portrait.blp")
    portrait:SetSize(40, 40)
    portrait:SetPoint("LEFT", 5, 0)
    local banner = header:CreateTexture(nil, "BACKGROUND")
    banner:SetPoint("TOPLEFT", -3, 4)
    banner:SetPoint("BOTTOMRIGHT", 30, -3)
    banner:SetTexture(Browser.Art("banner"))
    -- Crop the transparent padding in the converted BLP.
    banner:SetTexCoord(0, 608 / 1024, 0, 138 / 256)
    banner:SetAlpha(0.45)
    local title = header:CreateFontString(nil, "OVERLAY", "GameFontNormalLarge")
    title:SetPoint("LEFT", portrait, "RIGHT", 9, 0)
    title:SetText(l10n("%s's Journey", UnitName("player")))
    local close = Button(frame, "x", 24, function() frame:Hide() end, CLOSE or "Close")
    close:SetPoint("TOPRIGHT", -12, -18)
    local settings = Button(header, l10n("Questie Options"), 128, function()
        Hints.Advance("settings")
        frame:Hide()
        Options:OpenConfigWindow()
    end)
    settings:SetPoint("RIGHT", -5, 0)

    local toolbar, navigation = CreateFrame("Frame", nil, frame), CreateFrame("Frame", nil, frame)
    toolbar:SetPoint("TOPLEFT", 14, -55)
    toolbar:SetPoint("TOPRIGHT", -14, -55)
    toolbar:SetHeight(26)
    navigation:SetPoint("TOPLEFT", toolbar, "BOTTOMLEFT", 0, -5)
    navigation:SetPoint("TOPRIGHT", toolbar, "BOTTOMRIGHT", 0, -5)
    navigation:SetHeight(27)

    local overview = {kind = "overview", title = OVERVIEW or "Overview"}
    local history = Page({kind = "history", title = l10n("My Journey")})
    local tabs = {Page(initialSource or Browser.Zone() or overview)}
    local active = tabs[1]
    local draftSearch, lastBrowsePage = nil, active
    local function RemoveTab(page)
        for index, tab in ipairs(tabs) do
            if tab == page then table.remove(tabs, index); break end
        end
        if page == draftSearch then draftSearch = nil end
    end
    local job, refreshTimer, searchTimer, rendering, shownRow, refreshAfterJob
    local rows, searchResults = {}, {}
    local questGroups
    local completion, completionJob, recountCompletion
    local completionWorker = CreateFrame("Frame", nil, frame)
    local Refresh, Navigate, SelectTab, OpenSource

    local search = CreateFrame("EditBox", nil, toolbar, "InputBoxTemplate")
    search:SetSize(145, 23)
    search:SetAutoFocus(false)
    search:SetTextInsets(6, 22, 0, 0)
    local searchButton = Button(toolbar, SEARCH or l10n("Search"), 62, function() search:GetScript("OnEnterPressed")(search) end)
    searchButton:SetPoint("RIGHT", 0, 0)
    search:SetPoint("RIGHT", searchButton, "LEFT", -6, 0)
    local clearSearch = Button(search, "X", 18, nil, CLEAR or "Clear")
    clearSearch:SetHeight(17)
    clearSearch:SetPoint("RIGHT", -3, 0)
    local clearLabel = clearSearch:GetFontString()
    clearLabel:SetPoint("LEFT", 2, 0)
    clearLabel:SetPoint("RIGHT", -2, 0)
    clearSearch:Hide()

    local questsButton = Button(toolbar, l10n("Quests"), 82, function()
        Hints.Interact("zone")
        SelectTab(tabs[1])
    end)
    questsButton:SetPoint("LEFT")
    local historyButton = Button(toolbar, l10n("My Journey"), 110, function() SelectTab(history) end)
    historyButton:SetPoint("LEFT", questsButton, "RIGHT", 4, 0)
    local note = Button(navigation, l10n("Add New Adventure Note"), 156, function() Journey.private:ShowNotePopup() end)
    note:SetPoint("LEFT")
    local import = Button(navigation, l10n("Import"), 64, function() Journey:ShowCharacterBrowserFrame() end)
    import:SetPoint("LEFT", note, "RIGHT", 4, 0)
    local back = Button(navigation, "<", 26, function() Navigate(active.trail, active.forward) end, PREV or "Back")
    back:SetPoint("LEFT")
    local nextPage = Button(navigation, ">", 26, function() Navigate(active.forward, active.trail) end, NEXT or "Forward")
    nextPage:SetPoint("LEFT", back, "RIGHT", 2, 0)
    local plus = Button(navigation, "+", 27, function() OpenSource(overview, true) end, overview.title)
    plus:SetPoint("LEFT", nextPage, "RIGHT", 5, 0)

    local tabBar = CreateFrame("Frame", nil, navigation)
    tabBar:SetPoint("TOPLEFT", plus, "TOPRIGHT", 8, 0)
    tabBar:SetPoint("BOTTOMRIGHT", navigation, "BOTTOMRIGHT", 0, 0)
    local status = frame:CreateFontString(nil, "OVERLAY", "GameFontDisableSmall")
    status:SetPoint("BOTTOMLEFT", 18, 9)
    local searchBar = CreateFrame("Frame", nil, frame)
    searchBar:SetPoint("TOPLEFT", navigation, "BOTTOMLEFT", 0, -4)
    searchBar:SetPoint("TOPRIGHT", navigation, "BOTTOMRIGHT", 0, -4)
    searchBar:SetHeight(26)
    local searchTabs = {}

    local left, right = CreateFrame("Frame", nil, frame), CreateFrame("Frame", nil, frame)
    Backdrop(left, 0.034)
    Backdrop(right, 0.034)
    left:SetPoint("TOPLEFT", navigation, "BOTTOMLEFT", 0, -6)
    left:SetPoint("BOTTOMLEFT", 14, 27)
    right:SetPoint("TOPLEFT", left, "TOPRIGHT", 8, 0)
    right:SetPoint("BOTTOMRIGHT", -14, 27)
    local detail = AceGUI:Create("ScrollFrame")
    detail:SetLayout("Flow")
    detail.frame:SetParent(right)
    detail.frame:SetPoint("TOPLEFT", 10, -8)
    detail.frame:SetPoint("BOTTOMRIGHT", -7, 8)
    detail.frame:Show()

    local function DrawDetails(row, preserveScroll)
        shownRow = row
        local scroll = preserveScroll and detail.scrollbar:GetValue() or 0
        detail:PauseLayout()
        detail:ReleaseChildren()
        RenderDetails(detail, row, function()
            if shownRow == row and frame:IsShown() then DrawDetails(row, true) end
        end)
        detail:ResumeLayout()
        detail:DoLayout()
        detail.scrollbar:SetValue(scroll)
        detail:SetScroll(scroll)
        if row and (row.kind == "npc" or row.kind == "object" or row.kind == "item") then
            EntityData.Start(function()
                if shownRow and frame:IsShown() then DrawDetails(shownRow, true) end
            end)
        end
    end

    local list
    local function UpdateListStatus()
        local summary = active.source.kind == "all" and completion and completion["all:0"]
        if #rows == 0 then
            status:SetText(NO_RESULTS_FOUND or l10n("No Quests found"))
        elseif summary and summary.total > 0 then
            status:SetText(l10n("%d/%d eligible one-time quests completed", summary.completed, summary.total))
        else
            status:SetText("")
        end
    end

    local function RequestCompletion()
        if completionJob then
            recountCompletion = true
            return
        end
        local steps, deadline
        completionJob = coroutine.create(function()
            return Browser.BuildCompletion(function()
                steps = steps + 1
                if steps >= 160 or (deadline and getTime() >= deadline) then coroutine.yield() end
            end)
        end)
        completionWorker:SetScript("OnUpdate", function(self)
            if job or InCombatLockdown() then return end
            steps, deadline = 0, getTime and getTime() + 0.002
            local ok, result = coroutine.resume(completionJob)
            if ok and coroutine.status(completionJob) ~= "dead" then return end
            completionJob = nil
            self:SetScript("OnUpdate", nil)
            if not ok then
                recountCompletion = nil
                geterrorhandler()(result)
                return
            end
            completion = result
            Browser.ApplyCompletion(rows, completion)
            list:SetRows(rows, active.selected)
            if active.source.kind == "all" then UpdateListStatus() end
            if recountCompletion then
                recountCompletion = nil
                RequestCompletion()
            end
        end)
    end

    local function ShowRows(newRows, offset, refreshDetails)
        rows = newRows
        Browser.ApplyCompletion(rows, completion)
        local selected, matchingEntity
        for _, row in ipairs(rows) do
            if row.key == active.selected then selected = row; break end
            if active.selection and row.kind == "quest" and active.selection.kind == "quest" and row.id == active.selection.id then
                matchingEntity = row
            end
        end
        selected = selected or matchingEntity
        if not selected and not active.selected then
            for _, row in ipairs(rows) do
                if row.kind then selected = row; break end
            end
        end
        if selected then active.selected, active.selection = selected.key, selected end
        list:SetRows(rows, active.selected, offset)
        if (selected or shownRow) and (refreshDetails or not selected or not shownRow or selected.key ~= shownRow.key) then
            DrawDetails(selected, offset == nil)
        end
    end

    list = JourneyList.Create(left, function(row)
        if row.collapsed ~= nil then
            active.collapsed[row.key] = not row.collapsed
            ShowRows(Browser.GetQuestRows(questGroups, active.collapsed))
        elseif row.source then
            if active.source.kind == "group" and active.source.id == Journey.questCategoryKeys.DUNGEONS then
                Hints.Advance("dungeon")
            end
            OpenSource(row.source, active.source.kind == "overview")
        elseif row.kind then
            active.selected, active.selection = row.key, row
            list:SetRows(rows, row.key)
            DrawDetails(row)
        end
    end)
    list:SetPoint("TOPLEFT", 6, -7)
    list:SetPoint("BOTTOMRIGHT", -6, 7)

    local function UpdateSearchTabs()
        if active.source.kind ~= "search" then searchBar:Hide(); return end
        searchBar:Show()
        for _, definition in ipairs(Browser.searchTypes) do
            local kind = definition.kind
            local matches = searchResults[kind]
            local text = l10n(definition.label)
            searchTabs[kind]:SetText(matches and (text .. " (" .. #matches .. ")") or text)
            OptionsEngine:SetActionButtonSelected(searchTabs[kind].action, (active.source.resultKind or "quest") == kind)
        end
    end

    local function ShowSearchRows(offset)
        rows = searchResults[active.source.resultKind or "quest"] or {}
        local selected = rows[1]
        for _, row in ipairs(rows) do
            if row.key == active.selected then selected = row; break end
        end
        active.selected, active.selection = selected and selected.key, selected
        list:SetRows(rows, active.selected, offset)
        if shownRow ~= selected then DrawDetails(selected) end
        if #rows > 0 then
            status:SetText("")
        elseif job then
            status:SetText(SEARCHING or l10n("Search") .. "…")
        else
            status:SetText(NO_RESULTS_FOUND or l10n("No Quests found"))
        end
    end

    for index, definition in ipairs(Browser.searchTypes) do
        local kind = definition.kind
        local button = Button(searchBar, l10n(definition.label), 113, function()
            active.source.resultKind = kind
            active.selected, active.selection = nil, nil
            UpdateSearchTabs()
            ShowSearchRows(0)
        end)
        button:SetPoint("LEFT", (index - 1) * 117, 0)
        searchTabs[kind] = button
    end

    local layoutDaily = CreateDailyProgress(left, list)
    local tabButtons, split = {}, nil
    local function LayoutPanes()
        local directory = active.source.kind == "overview" or (active.source.kind == "group" and active.source.id ~= Journey.questCategoryKeys.CLASS)
            or active.source.kind == "reputation"
        local width = frame:GetWidth() - 36
        local ratio = math.max(180 / width, math.min(sizes.divider or 0.44, 1 - 230 / width))
        left:SetPoint("TOPLEFT", active.source.kind == "search" and searchBar or navigation, "BOTTOMLEFT", 0, -6)
        left:SetWidth(directory and width + 8 or width * ratio)
        layoutDaily(active.source.kind == "overview")
        if directory then right:Hide(); split:Hide() else right:Show(); split:Show() end
    end

    local function UpdateControls()
        local isHistory = active == history
        LayoutPanes()
        UpdateSearchTabs()
        if #active.trail > 0 then back:Enable() else back:Disable() end
        if #active.forward > 0 then nextPage:Enable() else nextPage:Disable() end
        if isHistory then
            note:Show(); import:Show(); back:Hide(); nextPage:Hide(); plus:Hide()
        else
            note:Hide(); import:Hide(); back:Show(); nextPage:Show(); plus:Show()
        end
        OptionsEngine:SetActionButtonSelected(historyButton.action, isHistory)
        OptionsEngine:SetActionButtonSelected(questsButton.action, not isHistory)
        local width = math.max(0, math.min(158, math.floor(tabBar:GetWidth() / #tabs) - 4))
        for index, page in ipairs(tabs) do
            local button = tabButtons[index]
            if not button then
                button = Button(tabBar, "", 100, function(self) SelectTab(self.page) end)
                button.close = Button(button, "X", 22, function(self)
                    if #tabs == 1 then return end
                    local closing = self:GetParent().page
                    RemoveTab(closing)
                    if closing == active then SelectTab(tabs[#tabs]) else UpdateControls() end
                end, CLOSE or "Close")
                button.close:SetHeight(19)
                local closeLabel = button.close:GetFontString()
                closeLabel:SetPoint("LEFT", 2, 0)
                closeLabel:SetPoint("RIGHT", -2, 0)
                button.close:SetPoint("RIGHT", -2, 0)
                tabButtons[index] = button
            end
            button.page = page
            button:ClearAllPoints()
            button:SetPoint("LEFT", (index - 1) * (width + 4), 0)
            button:SetWidth(width)
            button:SetText(page.source.title)
            local label = button:GetFontString()
            label:SetPoint("RIGHT", #tabs > 1 and -28 or -6, 0)
            if #tabs > 1 then button.close:Show() else button.close:Hide() end
            OptionsEngine:SetActionButtonSelected(button.action, active == page)
            if isHistory then button:Hide() else button:Show() end
        end
        for index = #tabs + 1, #tabButtons do tabButtons[index]:Hide() end
    end

    Refresh = function(reset)
        if not frame:IsShown() then return end
        local page = active
        local oldOffset = page.offset or 0
        local searching = page.source.kind == "search"
        local broadQuestList = page.source.kind == "all" or page.source.kind == "recommended"
        local stepLimit = broadQuestList and getTime and 512 or 150
        if searching then searchResults = {} end
        if reset then
            rows = {}
            questGroups = nil
            list:SetRows(rows, nil, 0)
            DrawDetails(nil)
        end
        UpdateControls()
        Hints.PageChanged(page.source)
        local deadline, steps
        job = coroutine.create(function()
            if searching then
                Browser.Search(page.source.query, function()
                    steps = steps + 1
                    if steps >= 3072 or (deadline and steps % 64 == 0 and getTime() >= deadline) then coroutine.yield() end
                end, function(kind, matches)
                    searchResults[kind] = matches
                    if not page.source.resultKind and #matches > 0 then page.source.resultKind = kind end
                    UpdateSearchTabs()
                    if (page.source.resultKind or "quest") == kind then ShowSearchRows(reset and oldOffset or nil) end
                end)
                return
            end
            return Browser.Build(page.source, page.collapsed, function()
                steps = steps + 1
                if steps >= stepLimit or (deadline and getTime() >= deadline) then coroutine.yield() end
            end)
        end)
        status:SetText(SEARCHING or l10n("Search") .. "…")
        local function RunJob()
            deadline = getTime and getTime() + (searching and 0.006 or 0.004)
            steps = 0
            local ok, result, groups = coroutine.resume(job)
            if ok and coroutine.status(job) ~= "dead" then return end
            job = nil
            frame:SetScript("OnUpdate", nil)
            if not ok then
                status:SetText("")
                geterrorhandler()(result)
                return
            end
            if searching then
                ShowSearchRows()
                if refreshAfterJob then
                    refreshAfterJob = nil
                    frame:RequestRefresh()
                end
                return
            end
            questGroups = groups
            ShowRows(result, reset and oldOffset or nil, true)
            UpdateListStatus()
            if refreshAfterJob then
                refreshAfterJob = nil
                frame:RequestRefresh()
            end
        end
        frame:SetScript("OnUpdate", RunJob)
        if searching then RunJob() end
    end

    local function SaveOffset()
        if active.source.kind == "search" and job and not searchResults[active.source.resultKind or "quest"] then return end
        active.offset = list:GetOffset()
    end

    local function CancelSearchTimer()
        if searchTimer then searchTimer:Cancel(); searchTimer = nil end
    end

    local function SyncSearch()
        CancelSearchTimer()
        rendering = true
        search:SetText(active.source.query or "")
        rendering = false
    end

    SelectTab = function(page)
        if active == page then return end
        SaveOffset()
        draftSearch = nil
        active = page
        if active ~= history and active.source.kind ~= "search" then lastBrowsePage = active end
        SyncSearch()
        Refresh(true)
    end

    local function SaveSource(stack)
        stack[#stack + 1] = {source = active.source, selected = active.selected, selection = active.selection,
            offset = list:GetOffset(), collapsed = active.collapsed}
    end

    Navigate = function(from, to)
        local target = table.remove(from)
        if not target then return end
        SaveSource(to)
        active.source, active.selected, active.selection = target.source, target.selected, target.selection
        active.offset, active.collapsed = target.offset, target.collapsed
        SyncSearch()
        Refresh(true)
    end

    local function AddTab(source)
        if #tabs == 4 then
            for index = #tabs, 1, -1 do
                if tabs[index] ~= active and tabs[index] ~= lastBrowsePage then
                    table.remove(tabs, index)
                    break
                end
            end
        end
        local page = Page(source)
        tabs[#tabs + 1] = page
        return page
    end

    OpenSource = function(source, newTab, selected)
        if active == history then SelectTab(tabs[1]) end
        if newTab or active.source.kind == "search" then
            for _, tab in ipairs(tabs) do
                local candidate = tab.source
                if candidate.kind == source.kind and candidate.id == source.id
                    and (not source.entity or candidate.entity.key == source.entity.key) then
                    SelectTab(tab)
                    return
                end
            end
            SaveOffset()
            draftSearch = nil
            active = AddTab(source)
        else
            SaveSource(active.trail)
            active.source, active.collapsed, active.forward, active.offset = source, {}, {}, 0
        end
        lastBrowsePage = active
        active.selected, active.selection = selected, nil
        SyncSearch()
        Refresh(true)
    end

    function frame:OpenSource(source, newTab) OpenSource(source, newTab) end
    function frame:OpenHistory() SelectTab(history) end
    function frame:FocusSearch()
        if active == history then SelectTab(tabs[1]) end
        search:SetFocus()
    end
    function frame:OpenEntity(kind, id)
        local lookup = ({quest = DB.QueryQuestSingle, npc = DB.QueryNPCSingle, object = DB.QueryObjectSingle, item = EntityData.ItemName})[kind]
        local name = lookup and lookup(id, "name")
        if name then
            local key = kind .. ":" .. id
            OpenSource({kind = "entity", title = name, entity = {key = key, id = id, kind = kind, text = name}}, false, key)
        end
    end
    function frame:RequestRefresh(completionChanged)
        if not self:IsShown() then return end
        if completionChanged then RequestCompletion() end
        if refreshTimer then return end
        refreshTimer = timer.NewTimer(0.15, function()
            refreshTimer = nil
            if job then
                refreshAfterJob = true
            elseif active.source.kind == "search" then
                list:SetRows(rows, active.selected)
                if shownRow then DrawDetails(shownRow, true) end
            else
                Refresh()
            end
        end)
    end

    local function EndSearch()
        for _, page in ipairs(tabs) do
            if page == lastBrowsePage and page.source.kind ~= "search" then SelectTab(page); return end
        end
        for _, page in ipairs(tabs) do
            if page.source.kind ~= "search" then SelectTab(page); return end
        end
        SelectTab(AddTab(overview))
    end

    local function RunSearch()
        CancelSearchTimer()
        local text = search:GetText()
        if active == history then
            active.source.query = text:match("^%s*(.-)%s*$")
            Refresh(true)
            return
        end
        local query = SearchQuery(text)
        if query ~= "" then
            local queryKey = query:lower()
            for _, page in ipairs(tabs) do
                if page.source.kind == "search" and page.source.query:lower() == queryKey then
                    if page ~= active then
                        if active == draftSearch then RemoveTab(active) end
                        SelectTab(page)
                    end
                    return
                end
            end
            local source = {kind = "search", query = query, title = (SEARCH or l10n("Search")) .. " - " .. query}
            if active ~= draftSearch then
                SaveOffset()
                draftSearch = AddTab(source)
                active = draftSearch
            end
            active.source, active.selected, active.selection, active.offset = source, nil, nil, 0
            Refresh(true)
        elseif active.source.kind == "search" then
            if active == draftSearch then RemoveTab(active) end
            EndSearch()
        end
    end
    search:HookScript("OnEditFocusGained", function() Hints.Interact("search") end)
    search:SetScript("OnTextChanged", function(self, userInput)
        if self:GetText() ~= "" then clearSearch:Show() else clearSearch:Hide() end
        if rendering or not userInput then return end
        CancelSearchTimer()
        searchTimer = timer.NewTimer(0.2, RunSearch)
    end)
    search:SetScript("OnEnterPressed", function(self)
        RunSearch()
        draftSearch = nil
        self:ClearFocus()
    end)
    search:SetScript("OnEditFocusLost", function()
        if frame:IsShown() and searchTimer then RunSearch() end
        draftSearch = nil
    end)
    search:SetScript("OnEscapePressed", function(self) self:ClearFocus() end)
    clearSearch:SetScript("OnClick", function()
        search:SetText("")
        RunSearch()
        search:ClearFocus()
    end)

    local grip = CreateFrame("Button", nil, frame)
    grip:SetSize(18, 18)
    grip:SetPoint("BOTTOMRIGHT", -5, 5)
    grip:SetNormalTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Up")
    grip:SetHighlightTexture("Interface\\ChatFrame\\UI-ChatIM-SizeGrabber-Highlight")
    grip:SetScript("OnMouseDown", function() frame:StartSizing("BOTTOMRIGHT") end)
    grip:SetScript("OnMouseUp", function()
        frame:StopMovingOrSizing()
        sizes.width, sizes.height = frame:GetSize()
    end)

    split = CreateFrame("Button", nil, frame)
    split:SetPoint("TOPLEFT", left, "TOPRIGHT")
    split:SetPoint("BOTTOMRIGHT", right, "BOTTOMLEFT")
    split:RegisterForClicks("LeftButtonUp")
    split:SetScript("OnMouseDown", function(self)
        self:SetScript("OnUpdate", function()
            local cursorX = GetCursorPosition() / frame:GetEffectiveScale()
            sizes.divider = math.max(0.2, math.min((cursorX - left:GetLeft()) / (frame:GetWidth() - 36), 0.75))
            LayoutPanes()
        end)
    end)
    split:SetScript("OnMouseUp", function(self) self:SetScript("OnUpdate", nil) end)
    split:SetScript("OnDoubleClick", function() sizes.divider = nil; LayoutPanes() end)
    frame:SetScript("OnSizeChanged", UpdateControls)
    Hints.Bind({window = frame, list = list, quests = questsButton, search = search, plus = plus,
        history = historyButton, settings = settings})
    frame:SetScript("OnShow", function()
        frame:SetScale(math.min(1, (UIParent:GetWidth() - 24) / frame:GetWidth(), (UIParent:GetHeight() - 24) / frame:GetHeight()))
        SyncSearch()
        Refresh(true)
        RequestCompletion()
    end)
    frame:SetScript("OnHide", function()
        Hints.PageChanged(nil)
        SaveOffset()
        CancelSearchTimer()
        search:ClearFocus()
        frame:SetScript("OnUpdate", nil)
        completionWorker:SetScript("OnUpdate", nil)
        completionJob, recountCompletion = nil, nil
        split:SetScript("OnUpdate", nil)
        job, refreshAfterJob = nil, nil
        if refreshTimer then refreshTimer:Cancel(); refreshTimer = nil end
        if Journey.private.notePopup then Journey.private.notePopup:Hide() end
        if Journey.HideCharacterBrowserFrame then Journey:HideCharacterBrowserFrame() end
    end)
    frame:RegisterEvent("QUEST_LOG_UPDATE")
    frame:RegisterEvent("ZONE_CHANGED_NEW_AREA")
    frame:RegisterEvent("GET_ITEM_INFO_RECEIVED")
    frame:SetScript("OnEvent", function(_, event, id, success)
        if event == "GET_ITEM_INFO_RECEIVED" then
            if success ~= false and shownRow and shownRow.kind == "item" and shownRow.id == tonumber(id) and frame:IsShown() then
                DrawDetails(shownRow, true)
            end
        else
            frame:RequestRefresh()
        end
    end)
    return frame
end
