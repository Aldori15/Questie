-- Run from the addon root with Lua 5.1 or 5.2.
local ticker, hasQuest, currentTick
local profile = {}
local function noop() end
local modules = {
    TrackerLinePool = {SetAllItemButtonAlpha = noop},
    QuestieTracker = {HasQuest = function() return hasQuest end},
}
local env = setmetatable({
    Questie = {db = {profile = profile, char = {}}},
    QuestieLoader = {
        CreateModule = function() ticker = {}; return ticker end,
        ImportModule = function(_, name) return assert(modules[name]) end,
    },
    QuestieCompat = {C_Timer = {NewTicker = function(_, callback)
        assert(not currentTick, "fade animations share a single ticker")
        currentTick = callback
        return {Cancel = function() currentTick = nil end}
    end}},
}, {__index = _G})
if setfenv then
    setfenv(assert(loadfile("Modules/Tracker/TrackerFadeTicker.lua")), env)()
else
    assert(loadfile("Modules/Tracker/TrackerFadeTicker.lua", "t", env))()
end

local baseFrame = {SetAlpha = function(self, value) self.alpha = value end}
local function finish()
    for _ = 1, 20 do
        if not currentTick then return end
        currentTick()
    end
    assert(not currentTick, "fade animation stops at its endpoint")
end

ticker.Initialize(baseFrame, {})
finish()
assert(baseFrame.alpha == 1, "default profile stays opaque")
profile.trackerFadeTracker = true
ticker.RefreshTrackerAlpha()
assert(baseFrame.alpha == 0, "enabling while idle hides the tracker immediately")
hasQuest = true
ticker.Unfade()
currentTick()
assert(baseFrame.alpha > 0 and baseFrame.alpha < 1, "hover starts the fade-in")
finish()
assert(baseFrame.alpha == 1, "hover restores full opacity")
ticker.Fade()
finish()
assert(baseFrame.alpha == 0, "leaving the tracker fades the entire frame")

hasQuest = false
profile.alwaysShowTracker = true
ticker.Unfade()
finish()
assert(baseFrame.alpha == 1, "hover restores an empty always-shown tracker")
ticker.Fade()
currentTick()
profile.trackerFadeTracker = false
ticker.RefreshTrackerAlpha()
finish()
assert(baseFrame.alpha == 1, "turning off the feature restores opacity even mid-fade")

env.Questie.db.profile = {trackerFadeTracker = true, alwaysShowTracker = true}
ticker.RefreshTrackerAlpha()
assert(baseFrame.alpha == 0, "switching to a fade-enabled profile applies the idle opacity")
env.Questie.db.profile = {}
ticker.RefreshTrackerAlpha()
assert(baseFrame.alpha == 1, "switching to a fade-disabled profile restores opacity")

print("Tracker fade passed (hover, empty tracker, profile switching and mid-fade toggle)")
