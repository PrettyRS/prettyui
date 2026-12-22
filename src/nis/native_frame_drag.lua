-- A standalone native window has no client tab to drag. Release the inset
-- and move its actual frame while the plugin occupies the original bounds.
local Components = require("src/core/components")
local Snap = require("src/core/snap")
local Layout = require("src/nis/layout")
local Native = require("src/nis/native")
local Persistence = require("src/nis/persistence")

local FrameDrag = {}

-- A client layout refresh can replace a frame without changing its ID. Only
-- move or restore a frame that still has the position we last applied.
local function matches(current, saved, x, y)
    return current.x == x
        and current.y == y
        and current.xParentPc == saved.xParentPc
        and current.yParentPc == saved.yParentPc
        and current.xSelfPc == saved.xSelfPc
        and current.ySelfPc == saved.ySelfPc
end

local function frameFor(panel, press)
    local frame = ui.Interfaces:GetComponent(press.snapshot.frame)
    if not frame or not Components.sameComponent(frame.parent, panel.parent) then return end
    local tabs = ui.Interfaces:GetComponent(press.tab.host.spec.TABS)
    if not tabs or tabs.visible or not Components.sameComponent(tabs.parent, frame) then return end
    local pos = press.framePosition
    if pos and not matches(frame.position, pos, pos.lastX, pos.lastY) then return end
    return frame
end

local function position(frame, press, x, y)
    local pos = press.framePosition
    local dx, dy = pos.x + x - press.source.x, pos.y + y - press.source.y
    if dx == pos.lastX and dy == pos.lastY then return true end
    frame:SetPos(dx, dy, pos.xParentPc, pos.yParentPc, pos.xSelfPc, pos.ySelfPc)
    if not matches(frame.position, pos, dx, dy) then return false end
    pos.lastX, pos.lastY = dx, dy
    return true
end

local function spaces(panel, press, frame)
    -- Include the now standalone plugin as an obstacle. Only the native frame moves.
    local rects = Snap.collect(
        { parent = panel.parent },
        {},
        true,
        id.Component.TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM,
        nil,
        press.snapshot.frame
    )
    return Layout.spaces(rects, panel.parent.width, panel.parent.height, frame.width, frame.height)
end

local function start(panel, press, frame)
    local binding = panel._nisNative
    local group = binding and binding.group
    if not group or #group.members ~= 1 or group.hosts[group.current].nativeTab ~= press.tab then return false end
    local pos = frame.position
    press.framePosition = {
        x = pos.x,
        y = pos.y,
        lastX = pos.x,
        lastY = pos.y,
        xParentPc = pos.xParentPc,
        yParentPc = pos.yParentPc,
        xSelfPc = pos.xSelfPc,
        ySelfPc = pos.ySelfPc,
    }
    binding.free = press.source
    if not Native.detach(panel) then return false end
    press.spaces = spaces(panel, press, frame)
    frame:MoveToFront()
    panel.dragFeedback.origin:MoveToFront()
    panel.dragFeedback.active:MoveToFront()
    press.component:MoveToFront()
    return true
end

function FrameDrag.move(panel, press, px, py, final)
    local frame = frameFor(panel, press)
    if not frame or not frame.visibleGlobal then return false end
    local source, band = press.source, press.snapshot.tabBounds
    if frame.width ~= source.width or frame.height ~= source.height then return false end
    if not press.framePosition and not start(panel, press, frame) then return false end
    local gripX, gripY = press.pressX - source.x, press.pressY - source.y
    local x, y = math.floor(px - gripX + 0.5), math.floor(py - gripY + 0.5)
    if not position(frame, press, x, y) then return false end
    if final then press.spaces = spaces(panel, press, frame) end
    local w, h = source.width, source.height
    local target
    press.dropPanel = nil
    if not (px >= band.x and px < band.x + band.width and py >= band.y and py < band.y + band.height) then
        local other, left, top = Native.dropTarget(frame, panel.parent, px, py)
        if other then
            press.dropPanel, press.dropX, press.dropY = other, px, py
            target = { x = left, y = top }
        else
            target = Layout.fit(press.spaces, px, py, w, h, gripX / w, gripY, w, h)
        end
    end
    press.target = target
    Components.setHidden(panel.dragFeedback.active, not target)
    if target then panel.dragFeedback:SetTargetRect(target.x, target.y, w, h) end
    return true
end

local function place(panel, press, target)
    local frame = frameFor(panel, press)
    if not frame or target and not frame.visibleGlobal then return false end
    if target and press.dropPanel then return Native.dropOn(frame, press.dropPanel, press.dropX, press.dropY) end
    local rect = target or press.source
    return position(frame, press, rect.x, rect.y)
end

function FrameDrag.finish(panel, press, commit)
    press.tab:Release()
    local placed = false
    if commit and press.target then
        local ok, moved = pcall(place, panel, press, press.target)
        placed = ok and moved
    end
    if placed then
        Persistence.detach(panel)
        panel:_NotifyBoundsChange()
    else
        pcall(place, panel, press)
        if not panel._destroying then
            panel._nisNativePending = press.savedDock
            Native.register(panel)
        end
    end
    if not panel._destroying and panel.root then panel:_SyncOverlays(panel.root.hidden) end
end

return FrameDrag
