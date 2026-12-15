local fixture = require("tests/reload_leak_fixture").new()
local Window = require("src/window")
local nativeIndex = getmetatable(fixture.root()).__index
local rectangles = setmetatable({}, { __mode = "k" })
local wrappers = {}
local rectangleWrites, created = 0, 0
getmetatable(fixture.root()).__index = function(handle, key)
    local value = nativeIndex(handle, key)
    if key ~= "SetPos" and key ~= "SetSize" then return value end
    if not wrappers[value] then
        wrappers[value] = function(component, ...)
            if rectangles[component] then rectangleWrites = rectangleWrites + 1 end
            return value(component, ...)
        end
    end
    return wrappers[value]
end
local rectangleNew = ui.Rectangle.new
ui.Rectangle.new = function(...)
    local rectangle = rectangleNew(...)
    rectangles[rectangle] = true
    created = created + 1
    return rectangle
end
config.Font.MUSEO_SANS_15PT_REGULAR.GetStringLineCount = function(_, text, width)
    return math.max(1, math.ceil(#text * 7 / math.max(1, width)))
end

local window = Window.new(fixture.root(), {
    title = "Wrapped layout",
    width = 400,
    height = 300,
    resizable = true,
    rowBackgroundColours = { 1, 2 },
})
local before = created
local count = 24
local first
for _ = 1, count do
    local label = window:AddText({ text = string.rep("Wrapped paragraph text. ", 8) })
    first = first or label
end
window:RefreshRowBackgrounds()
assert(#window.rowBackgrounds == count, "every wrapped paragraph must have its backdrop")
assert(created - before <= count * 2, "wrapped construction must not repeatedly recreate earlier backdrops")
assert(first.height > 24, "the scenario must exercise automatic multiline height changes")

local oldRectangles = rectangleWrites
window:RefreshLayout()
window:RefreshRowBackgrounds()
assert(rectangleWrites == oldRectangles, "unchanged backdrops must not trigger native geometry updates")

-- Equal screen coordinates can still hide a changed anchoring mode.
local x, y = first.x, first.y
first:SetPos(x + first.width * 0.5, y, 0, 0, 0.5, 0)
window:RefreshLayout()
assert(first.position.xSelfPc == 0 and first.x == x, "reflow must restore the managed self anchor")
first:SetPos(x - first.parent.width * 0.5, y, 0.5, 0)
window:RefreshLayout()
assert(first.position.xParentPc == 0 and first.x == x, "reflow must restore the managed parent anchor")

window.rowBackgroundColours = { 10, 20 }
window.rowBackgroundEdgeToEdge = true
window:RefreshRowBackgrounds()
assert(window.rowBackgrounds[1].rgba == 10 and window.rowBackgrounds[2].rgba == 20)
assert(window.rowBackgrounds[1].x == 0 and window.rowBackgrounds[1].y == 0)
local last = window.rowBackgrounds[#window.rowBackgrounds]
assert(last.y + last.height == math.max(window.contentHeight, window._scroll.height))
assert(last.size.width == 0 and last.size.widthParentPc == 1, "edge backdrops must retain parent-relative width")
for _, entry in ipairs(window._managedFlowEntries) do
    entry.placement.rowBackgroundGroup = "paragraphs"
end
window:RefreshRowBackgrounds()
assert(#window.rowBackgrounds == 1 and last.destroyed, "merged regions must remove surplus native backdrops")
local grouped = window.rowBackgrounds[1]
window.rowBackgroundColours = nil
window:RefreshRowBackgrounds()
assert(#window.rowBackgrounds == 0 and grouped.destroyed, "disabling backdrops must remove their native controls")
window.rowBackgroundColours = { 30 }
window:RefreshRowBackgrounds()
assert(#window.rowBackgrounds == 1 and window.rowBackgrounds[1].rgba == 30)
window:Destroy()
assert(fixture.retained() == 0 and fixture.activeCallbacks() == 0 and fixture.eventCount() == 0)
print("wrapped_layout_test: construction budget, stable geometry, anchors, style changes and teardown passed")
