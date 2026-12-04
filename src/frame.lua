local Components = require("src/core/components")
local clamp = require("src/core/math").clamp
local DragFeedback = require("src/core/drag_feedback")
local DragBounds = require("src/core/drag_bounds")
local Snap = require("src/core/snap")
local Cursor = require("src/core/cursor")
local Resize = require("src/core/resize")
local InterfaceMouse = require("src/core/mouse")
local NativeInterfaceSettings = require("src/core/native_interface_settings")
local WorldMap = require("src/core/world_map")

local Frame = {}
Frame.__index = Frame

local DEFAULT_DRAG_HANDLE_HEIGHT = 12
local MIN_WIDTH = 220
local MIN_HEIGHT = 140
local EDGE_OFFSETS = { left = 0, top = 0, right = 0, bottom = 0 }
local dragSequence = 0

local function dragHandleHeight(self)
    return self.dragHandleHeight
end

local function copyOptions(options)
    local copy = {}
    for key, value in pairs(options or {}) do
        copy[key] = value
    end
    -- The shell uses the host's legacy category so its internal mount point is
    -- category 0, which can safely host an auto-managed SimpleView.
    copy.categoryID = nil
    copy._categoryPolicy = "legacy"
    return copy
end

local function buildFrame(parent, options)
    options = options or {}
    local self = setmetatable({}, Frame)
    self.parent = parent
    self.interfaceID = parent.interfaceID
    self.dragHandleHeight = clamp(options.dragHandleHeight or DEFAULT_DRAG_HANDLE_HEIGHT, 0, 32)
    self.onClose = options.onClose
    self.onPositionChange = options.onPositionChange
    self.destroyOnClose = options.destroyOnClose == true
    self.minWidth = options.minWidth or MIN_WIDTH
    self.minHeight = options.minHeight or MIN_HEIGHT
    self.maxWidth = options.maxWidth
    self.maxHeight = options.maxHeight
    self.respectInterfaceLock = options.respectInterfaceLock ~= false
    self.snapToEdges = options.snapToEdges ~= false
    self.locked = false
    self.isFrame = true

    self.root = Components.newContent(parent, copyOptions(options))
    self.root.clickthrough = true
    self.root:SetPos(options.x or 80, options.y or 80, options.xAnchor or 0, options.yAnchor or 0)
    self.root:SetSize(
        clamp(options.width or 480, self.minWidth, self.maxWidth),
        clamp(options.height or 340, self.minHeight, self.maxHeight)
    )
    self.root:MoveToFront()

    self.mountPoint = Components.new(ui.Layer, self.root, { _categoryPolicy = "legacy" })
    self.mountPoint.clickthrough = true
    self.mountPoint:SetPos(0, 0)
    self.mountPoint:SetSize(0, 0, 1.0, 1.0)

    self.dragHandle = Components.new(ui.Layer, parent, { _categoryPolicy = "legacy" })
    self.dragHandle.clickthrough = false
    self.dragHandle:SetPos(self.root.x, self.root.y)
    self.dragHandle:SetSize(self.root.width, dragHandleHeight(self))
    Cursor.apply(self.dragHandle, config.Cursor.TOPLEVEL_V2_MOVE, true)

    local dragStart
    local expanded = false
    local function stopDrag(notify)
        local drag = dragStart
        dragStart = nil
        expanded = false
        if self.resize then self.resize:SetEnabled(not self.locked) end
        if self.dragFeedback then
            self.dragFeedback:Destroy()
            self.dragFeedback = nil
        end
        InterfaceMouse.EndCapture(self.dragHandle)
        if self.root and ui.Interfaces:GetInterface(self.interfaceID) ~= nil then
            self.dragHandle:SetPos(self.root.x, self.root.y)
            self.dragHandle:SetSize(self.root.width, dragHandleHeight(self))
            if notify and drag and drag.changed and self.onPositionChange then
                self.onPositionChange(self, self.root.x, self.root.y)
            end
        end
        return false
    end
    self._stopDrag = stopDrag

    self.dragHandle:Subscribe(ui.Hook.ONCLICK, function(component, x, y)
        if self.locked then
            self.root:MoveToFront()
            self.dragHandle:MoveToFront()
            return false
        end
        if self.resize then self.resize:SetEnabled(false) end
        InterfaceMouse.BeginScreenCapture(component, x, y)
        local mouse = InterfaceMouse.GetPosition(component, x, y)
        dragStart = {
            mouseX = mouse and mouse.x or 0,
            mouseY = mouse and mouse.y or 0,
            frameX = self.root.x,
            frameY = self.root.y,
        }
        self.root:MoveToFront()
        self.dragHandle:MoveToFront()
        return false
    end)
    self.dragHandle:Subscribe(ui.Hook.ONHOLD, function(component, x, y)
        if not dragStart then return false end
        local mouse = InterfaceMouse.GetPosition(component, x, y)
        if not mouse then return false end
        if not expanded then
            expanded = true
            dragStart.mouseX, dragStart.mouseY = mouse.x, mouse.y
            dragStart.frameX, dragStart.frameY = self.root.x, self.root.y
            self.dragHandle:SetPos(0, 0)
            self.dragHandle:SetSize(0, 0, 1.0, 1.0)
            self.dragFeedback = DragFeedback.new(parent, self.root)
            if self.snapToEdges then
                local ok, positions = pcall(Snap.start, self)
                if ok then dragStart.snapPositions = positions end
            end
        end
        local xNext = dragStart.frameX + mouse.x - dragStart.mouseX
        local yNext = dragStart.frameY + mouse.y - dragStart.mouseY
        if dragStart.snapPositions then
            xNext, yNext = Snap.apply(dragStart.snapPositions, xNext, yNext, self.root.width, self.root.height)
        end
        xNext = clamp(xNext, 0, parent.width - self.root.width)
        yNext = clamp(yNext, 0, parent.height - self.root.height)
        if xNext ~= self.root.x or yNext ~= self.root.y then
            self.root:SetPos(xNext, yNext)
            dragStart.changed = true
            if self.dragBounds then self.dragBounds:RememberPosition() end
        end
        if self.dragFeedback then self.dragFeedback:Update() end
        return false
    end)
    self.dragHandle:Subscribe(ui.Hook.ONRELEASE, function() return stopDrag(true) end)
    self.dragHandle:Subscribe(ui.Hook.ONDRAGCOMPLETE, function() return stopDrag(true) end)

    self.dragBounds = DragBounds.new(parent, self.root, function(dx, dy)
        if dragStart then
            dragStart.frameX = dragStart.frameX + dx
            dragStart.frameY = dragStart.frameY + dy
        end
        if not expanded then
            self.dragHandle:SetPos(self.root.x, self.root.y)
            self.dragHandle:SetSize(self.root.width, dragHandleHeight(self))
        end
        if self.dragFeedback then self.dragFeedback:Update() end
    end, EDGE_OFFSETS)

    if options.resizable == true then
        self.resizeOutline = DragFeedback.newPosition(parent, self.root)
        self.resize = Resize.new(parent, self.root, {
            minWidth = self.minWidth,
            minHeight = self.minHeight,
            maxWidth = self.maxWidth,
            maxHeight = self.maxHeight,
            edgeOffsets = EDGE_OFFSETS,
            isVisible = function() return self.root.hidden ~= true and self.root.visibleGlobal ~= false end,
            onBegin = function()
                if self._stopDrag then self._stopDrag() end
                self:Show()
            end,
            setRect = function(x, y, width, height)
                self.root:SetPos(x, y)
                self:SetSize(width, height)
            end,
        })
    end

    if self.resizeOutline then
        dragSequence = dragSequence + 1
        self.indicatorEventID = "prettyui_frame_indicators_" .. dragSequence
        Event.Logic.Subscribe(self.indicatorEventID, function()
            if not self.root or ui.Interfaces:GetInterface(self.interfaceID) == nil then return end
            local hidden = self.locked or self.root.hidden == true
            self.resizeOutline:Update()
            Components.setHidden(self.resizeOutline.active, hidden)
        end)
    end
    if self.resizeOutline then self.resizeOutline.active:MoveToFront() end

    Snap.register(self)
    NativeInterfaceSettings.watchMovementLock(self, Frame._SetLocked)
    WorldMap.watch(self, function(suspended)
        if suspended then
            self:_stopDrag()
            if self.resize then self.resize:Cancel() end
        elseif self.dragBounds then
            self.dragBounds:Refresh()
        end
    end)
    return self
end

function Frame.new(parent, options)
    return Components.withBatch(parent, function() return buildFrame(parent, options or {}) end)
end

function Frame:Mount(content)
    assert(content ~= nil, "Frame:Mount expects a component or view")
    assert(self.mountedContent == nil, "Frame already has mounted content")
    local root = content.root or content
    assert(
        Components.sameComponent(root.parent, self.mountPoint),
        "Create content under frame.mountPoint before calling Frame:Mount"
    )
    self.mountedContent = content
    root:SetPos(0, 0)
    root:SetSize(0, 0, 1.0, 1.0)
    if content._scroll then content._scroll:Refresh() end
    if content.RefreshLayout then content:RefreshLayout() end
    return content
end

function Frame:SetSize(width, height)
    self.root:SetSize(
        clamp(math.floor(width), self.minWidth, self.maxWidth),
        clamp(math.floor(height), self.minHeight, self.maxHeight)
    )
    if self.dragBounds then self.dragBounds:RememberPosition() end
    if self.resizeOutline then self.resizeOutline:Update() end
    if self.resize then self.resize:Refresh() end
    if self.mountedContent then
        if self.mountedContent._scroll then self.mountedContent._scroll:Refresh() end
        if self.mountedContent.RefreshLayout then self.mountedContent:RefreshLayout() end
    end
end

function Frame:_SetLocked(locked)
    if self.locked == locked then return end
    self.locked = locked
    if locked then self:_stopDrag() end
    if self.resize then self.resize:SetEnabled(not locked) end
    Cursor.apply(self.dragHandle, config.Cursor.TOPLEVEL_V2_MOVE, not locked)
end

function Frame:SetRespectInterfaceLock(enabled)
    self.respectInterfaceLock = enabled == true
    if self.root then NativeInterfaceSettings.watchMovementLock(self, Frame._SetLocked) end
end

function Frame:Show()
    if not self.root or ui.Interfaces:GetInterface(self.interfaceID) == nil then return end
    Components.setHidden(self.root, false)
    Components.setHidden(self.dragHandle, false)
    self.root:MoveToFront()
    self.dragHandle:MoveToFront()
end

function Frame:Hide()
    self:_stopDrag()
    if self.resize then self.resize:Cancel() end
    if self.root and ui.Interfaces:GetInterface(self.interfaceID) ~= nil then
        Components.setHidden(self.root, true)
        Components.setHidden(self.dragHandle, true)
    end
end

function Frame:Close()
    if self.onClose then self.onClose(self) end
    if self.destroyOnClose then
        self:Destroy()
    else
        self:Hide()
    end
end

function Frame:Destroy()
    if not self.root then return end
    WorldMap.unwatch(self)
    if self.indicatorEventID then
        Event.Logic.Unsubscribe(self.indicatorEventID)
        self.indicatorEventID = nil
    end
    NativeInterfaceSettings.unwatchMovementLock(self)
    Snap.unregister(self)
    if self.resize then
        self.resize:Destroy()
        self.resize = nil
    end
    if self.dragBounds then
        self.dragBounds:Destroy()
        self.dragBounds = nil
    end
    self:_stopDrag()
    if self.mountedContent and self.mountedContent.Destroy then self.mountedContent:Destroy() end
    self.mountedContent = nil
    if self.resizeOutline then
        self.resizeOutline:Destroy()
        self.resizeOutline = nil
    end
    if ui.Interfaces:GetInterface(self.interfaceID) ~= nil then
        if self.dragHandle then
            WorldMap.untrack(self.dragHandle)
            InterfaceMouse.EndCapture(self.dragHandle)
            self.dragHandle:Destroy()
        end
        WorldMap.untrack(self.root)
        self.root:Destroy()
    end
    self.dragHandle = nil
    self.root = nil
    self.mountPoint = nil
end

return Frame
