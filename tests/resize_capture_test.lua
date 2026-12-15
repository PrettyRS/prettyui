local fixture = require("tests/reload_leak_fixture").new()
local Components = require("src/core/components")
local Resize = require("src/core/resize")
local parent = fixture.root()
parent:SetSize(4000, 2000)
local root = Components.new(ui.Layer, parent)
root:SetPos(1097, 335)
root:SetSize(893, 585)
local controller = Resize.new(parent, root, {
    setRect = function(x, y, width, height)
        root:SetPos(x, y)
        root:SetSize(width, height)
    end,
})

-- The client recomputes hook coordinates relative to the live capture surface.
-- Raw pixels also include interface scaling and the parent's global offset.
local function send(handle, hook, x, y, scale)
    local origin = parent.xyGlobal
    fixture.pointer.x = (origin.x + x) * scale / 100
    fixture.pointer.y = (origin.y + y) * scale / 100
    return fixture.fire(fixture.alias(handle), hook, "prettyui_control", x - handle.x, y - handle.y)
end

local function expectRectangle(direction, amount)
    local west, east = direction:find("w", 1, true), direction:find("e", 1, true)
    local north, south = direction:find("n", 1, true), direction:find("s", 1, true)
    assert(root.x == 1097 + (west and amount or 0), direction .. ": opposite horizontal edge shifts")
    assert(root.y == 335 + (north and amount or 0), direction .. ": opposite vertical edge shifts")
    assert(root.width == 893 + (east and amount or west and -amount or 0), direction .. ": width jumps")
    assert(root.height == 585 + (south and amount or north and -amount or 0), direction .. ": height jumps")
end

local function gesture(direction, scale)
    game.options.InterfaceScale.setting = scale
    root:SetPos(1097, 335)
    root:SetSize(893, 585)
    controller:Refresh()
    local handle = controller.handles[direction]
    local x, y = handle.x + 2, handle.y + 2
    -- Replay the reported press: handle=(1985,890), hook=(0,26), mouse=(1985,916).
    if direction == "se_v" then
        x, y = handle.x, handle.y + 26
    end
    assert(send(handle, ui.Hook.ONCLICK, x, y, scale) == false)
    for _ = 1, 3 do
        assert(send(handle, ui.Hook.ONHOLD, x, y, scale) == false)
        assert(controller.dragState.captureExpanded and handle.x == 0 and handle.y == 0)
        expectRectangle(direction, 0)
        controller:Refresh()
    end
    for _, amount in ipairs({ 1, 2, 1, 0, -1 }) do
        assert(send(handle, ui.Hook.ONHOLD, x + amount, y + amount, scale) == false)
        expectRectangle(direction, amount)
        controller:Refresh()
        assert(send(handle, ui.Hook.ONHOLD, x + amount, y + amount, scale) == false)
        expectRectangle(direction, amount)
    end
    assert(send(handle, ui.Hook.ONRELEASE, x - 1, y - 1, scale) == false)
    assert(controller.dragState == nil and controller.feedback == nil)
    expectRectangle(direction, -1)
    assert(handle.width < parent.width and handle.height < parent.height, "release must restore the edge hitbox")
end

for _, offset in ipairs({ 0, 72 }) do
    parent:SetPos(offset, offset / 2)
    for _, scale in ipairs({ 100, 150, 300 }) do
        for direction in pairs(controller.handles) do
            gesture(direction, scale)
        end
    end
end

controller:Destroy()
Components.destroy(root)
assert(fixture.retained() == 0 and fixture.activeCallbacks() == 0 and fixture.eventCount() == 0)
print(
    "resize_capture_test: native trace replay, stationary holds, one-unit reversals, all edges, scaling and aliases passed"
)
