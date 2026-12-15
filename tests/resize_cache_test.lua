local fixture = require("tests/reload_leak_fixture").new()
local Components = require("src/core/components")
local Resize = require("src/core/resize")
local parent = fixture.root()
local root = Components.new(ui.Layer, parent)
root:SetPos(100, 100)
root:SetSize(300, 200)
local visible = true
local controller = Resize.new(parent, root, {
    isVisible = function() return visible end,
    setRect = function(x, y, width, height)
        root:SetPos(x, y)
        root:SetSize(width, height)
    end,
})

local handles = setmetatable({}, { __mode = "k" })
for _, handle in pairs(controller.handles) do
    handles[handle] = true
end
local meta = getmetatable(root)
local nativeIndex = meta.__index
local reads = 0
meta.__index = function(handle, key)
    local value = nativeIndex(handle, key)
    if handles[handle] and type(value) ~= "function" then reads = reads + 1 end
    return value
end
for _ = 1, 24 do
    controller:Refresh()
end
assert(reads <= 24, "unchanged resize geometry must not repeatedly inspect native handle properties")

-- A cached refresh must still raise the hit areas above a newly added sibling.
local sibling = Components.new(ui.Layer, parent)
controller:Refresh()
local children = parent.children
assert(children[#children] == controller.handles.se_h, "cached refresh must retain resize input z-order")

root:SetPos(150, 160)
root:SetSize(320, 220)
controller:Refresh()
local east = controller.handles.e
assert(east.x == 465 and east.y == 190 and east.width == 10 and east.height == 160)
root:SetSize(20, 20)
controller:Refresh()
assert(east.hidden and not east.enabled, "zero-length straight edges must remain inactive")
controller:Refresh()
assert(east.hidden and not east.enabled)
root:SetSize(320, 220)
controller:Refresh()
assert(not east.hidden and east.enabled)

visible = false
controller:Refresh()
for _, handle in pairs(controller.handles) do
    assert(handle.hidden and not handle.enabled)
end
visible = true
controller:Refresh()
controller:SetEnabled(false)
for _, handle in pairs(controller.handles) do
    assert(handle.hidden and not handle.enabled)
end
controller:SetEnabled(true)
assert(not east.hidden and east.enabled)

-- Capture temporarily overrides one cached handle; release must restore it.
fixture.fire(east, ui.Hook.ONCLICK, "prettyui_control", 2, 20)
fixture.fire(east, ui.Hook.ONHOLD, "prettyui_control", 32, 20)
assert(controller.dragState and controller.dragState.captureExpanded)
controller:Refresh()
assert(east.width == parent.width and east.height == parent.height)
fixture.fire(east, ui.Hook.ONRELEASE, "prettyui_control", 32, 20)
assert(controller.dragState == nil and east.width == 10 and east.height == root.height - 60)

controller:Destroy()
Components.destroy(root)
Components.destroy(sibling)
assert(fixture.retained() == 0 and fixture.activeCallbacks() == 0 and fixture.eventCount() == 0)
print("resize_cache_test: native read budget, z-order, geometry, visibility, tiny edges and capture restoration passed")
