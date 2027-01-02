local Components = require("src/core/components")
local Lifetime = require("src/core/component_lifetime")
local clamp = require("src/core/math").clamp
local Sprites = require("src/core/sprites")
local ContentMethods = require("src/core/content_methods")
local Text = require("src/text")
local Tooltip = require("src/tooltip")
local Layout = require("src/core/layout")
local InterfaceMouse = require("src/core/mouse")
local Scroll = require("src/core/scroll")
local RowBackgrounds = require("src/core/row_backgrounds")
local DragFeedback = require("src/core/drag_feedback")
local DragBounds = require("src/core/drag_bounds")
local Snap = require("src/core/snap")
local Cursor = require("src/core/cursor")
local Resize = require("src/core/resize")
local NativeInterfaceSettings = require("src/core/native_interface_settings")
local WorldMap = require("src/core/world_map")

local Window = {}
Window.__index = Window

local BORDER = 8
local CORNER_SIZE = 16
local TITLE_HEIGHT = 32
local TITLE_LEFT_WIDTH = 28
local TITLE_INNER_WIDTH = 64
local TITLE_RIGHT_WIDTH = 64
local CLOSE_SIZE = 20
local CLOSE_RIGHT = 8
local MIN_WIDTH = 220
local MIN_HEIGHT = 140

-- Offsets used to compensate for the window's visible edge sitting 2 units inside its box
local EDGE_STRIP = 2
local TITLED_EDGE_OFFSETS = { left = EDGE_STRIP, top = 0, right = EDGE_STRIP, bottom = EDGE_STRIP }
local UNTITLED_EDGE_OFFSETS = { left = EDGE_STRIP, top = EDGE_STRIP, right = EDGE_STRIP, bottom = EDGE_STRIP }

local function sprite(parent, spriteID)
    local component = Components.new(ui.Sprite, parent)
    component.spriteID = spriteID
    component.clickthrough = false
    return component
end

local function beginDragCapture(self, dragStart, mouse)
    dragStart.mouseX = mouse.x
    dragStart.mouseY = mouse.y
    dragStart.windowX = self.root.x
    dragStart.windowY = self.root.y
    self.dragFeedback = DragFeedback.new(self.parent, self.root)
    self.titleDrag:SetPos(0, 0)
    self.titleDrag:SetSize(0, 0, 1.0, 1.0)
    self.titleDrag:MoveToFront()
    if self.snapToEdges then
        local ok, positions = pcall(Snap.start, self)
        if ok then dragStart.snapPositions = positions end
    end
end

local function mountContent(self, parent, options, top)
    local parentTooltipContext = Tooltip.getContext(parent)
    local tooltipParent = parentTooltipContext and parentTooltipContext.parent or parent
    Scroll.attach(self, self.root, {
        x = BORDER,
        y = top,
        width = -BORDER * 2,
        height = -top - BORDER,
        widthAnchor = 1.0,
        heightAnchor = 1.0,
        contentHeight = options.contentHeight,
        scrollable = options.scrollable,
        scrollStep = options.scrollStep,
        _onScrollWheel = options._onScrollWheel,
        overlayParent = tooltipParent,
        ownerWindow = self,
        isVisible = function() return self.root.hidden ~= true end,
        position = function(scrollRoot)
            local rootX = self.root.x or 0
            local rootY = self.root.y or 0
            if parentTooltipContext then
                rootX, rootY = parentTooltipContext.position(self.root)
            end
            return rootX + (scrollRoot.x or 0), rootY + (scrollRoot.y or 0)
        end,
    })

    if self.closeButton then
        self.closeButton:MoveToFront()
    end

    self.tooltipContext = Tooltip.registerContext(self.content, tooltipParent, function(target)
        local rootX, rootY = self._scroll:_AbsolutePosition()
        return rootX + (target.x or 0), rootY + (target.y or 0) - self._scroll.scrollY
    end, parentTooltipContext)
    self.tooltipContext.ownerWindow = self
    Layout.configure(self, options.layout or options.textLayout)
    Tooltip.bind(self, self.root, parent, options.tooltip)
end

local function buildWindow(parent, options)
    options = options or {}

    local self = setmetatable({}, Window)
    self.parent = parent
    self.interfaceID = parent.interfaceID
    self.title = options.title
    self.edgeOffsets = self.title ~= nil and TITLED_EDGE_OFFSETS or UNTITLED_EDGE_OFFSETS
    self.onClose = options.onClose
    self.hideCloseButton = options.hideCloseButton == true
    self.onPositionChange = options.onPositionChange
    self.destroyOnClose = options.destroyOnClose == true
    self.minWidth = options.minWidth or MIN_WIDTH
    self.minHeight = options.minHeight or MIN_HEIGHT
    self.maxWidth = options.maxWidth
    self.maxHeight = options.maxHeight
    self.useNativeTransparency = options.useNativeTransparency == true
    self.respectInterfaceLock = options.respectInterfaceLock ~= false
    self.snapToEdges = options.snapToEdges ~= false
    self.locked = false
    self.overlays = {}
    self.overlayOrder = {}
    self.rowBackgroundColours = options.rowBackgroundColours or options.rowBackgroundColors or {}
    self.rowBackgroundEdgeToEdge = options.rowBackgroundEdgeToEdge == true
    self.rowBackgrounds = {}

    self.root = Components.newContent(parent, options)
    Tooltip.own(self, self.root, parent)
    self.root.clickthrough = false
    self.root:SetPos(options.x or 80, options.y or 80, options.xAnchor or 0, options.yAnchor or 0)
    self.root:SetSize(
        clamp(options.width or 480, self.minWidth, self.maxWidth),
        clamp(options.height or 340, self.minHeight, self.maxHeight)
    )
    self.contentWidth = self.root.width - BORDER * 2
    self.root:MoveToFront()

    local top = self.title and TITLE_HEIGHT or BORDER
    local sideTop = self.title and TITLE_HEIGHT or CORNER_SIZE

    self.background = sprite(self.root, Sprites.WINDOW_BACKGROUND)
    self.background:SetPos(BORDER, top)
    self.background:SetSize(-BORDER * 2, -top - BORDER, 1.0, 1.0)
    self.background.isTiling = true

    self.leftBorder = sprite(self.root, Sprites.BORDER_LEFT)
    self.leftBorder:SetPos(0, sideTop)
    self.leftBorder:SetSize(BORDER, -sideTop - CORNER_SIZE, 0, 1.0)

    self.rightBorder = sprite(self.root, Sprites.BORDER_LEFT)
    self.rightBorder:SetPos(-BORDER, sideTop, 1.0)
    self.rightBorder:SetSize(BORDER, -sideTop - CORNER_SIZE, 0, 1.0)
    self.rightBorder.isFlippedHorizontally = true

    self.bottomBorder = sprite(self.root, Sprites.BORDER_BOTTOM)
    self.bottomBorder:SetPos(CORNER_SIZE, -BORDER, 0, 1.0)
    self.bottomBorder:SetSize(-CORNER_SIZE * 2, BORDER, 1.0)
    self.bottomBorder.isTiling = true

    self.bottomLeft = sprite(self.root, Sprites.BORDER_CORNER)
    self.bottomLeft:SetPos(0, -CORNER_SIZE, 0, 1.0)
    self.bottomLeft:SetSize(CORNER_SIZE, CORNER_SIZE)

    self.bottomRight = sprite(self.root, Sprites.BORDER_CORNER)
    self.bottomRight:SetPos(-CORNER_SIZE, -CORNER_SIZE, 1.0, 1.0)
    self.bottomRight:SetSize(CORNER_SIZE, CORNER_SIZE)
    self.bottomRight.isFlippedHorizontally = true

    if self.title then
        self.titleLeft = sprite(self.root, Sprites.TITLEBAR_LEFT)
        self.titleLeft:SetSize(TITLE_LEFT_WIDTH, TITLE_HEIGHT)

        self.titleCentreLeft = sprite(self.root, Sprites.TITLEBAR_CENTRE_LEFT)
        self.titleCentreLeft:SetPos(TITLE_LEFT_WIDTH, 0)
        self.titleCentreLeft:SetSize(TITLE_INNER_WIDTH, TITLE_HEIGHT)

        self.titleCentre = sprite(self.root, Sprites.TITLEBAR_CENTRE)
        self.titleCentre:SetPos(TITLE_LEFT_WIDTH + TITLE_INNER_WIDTH, 0)
        self.titleCentre:SetSize(
            -(TITLE_LEFT_WIDTH + TITLE_INNER_WIDTH + TITLE_INNER_WIDTH + TITLE_RIGHT_WIDTH),
            TITLE_HEIGHT,
            1.0
        )
        self.titleCentre.isTiling = true

        self.titleCentreRight = sprite(self.root, Sprites.TITLEBAR_CENTRE_RIGHT)

        if self.hideCloseButton then
            self.titleCentreRight:SetPos(-TITLE_LEFT_WIDTH - 100, 0, 1.0)
            self.titleCentreRight:SetSize(100, TITLE_HEIGHT)
            self.titleCentreRight.isTiling = true

            self.titleRight = sprite(self.root, Sprites.TITLEBAR_LEFT)
            self.titleRight.isFlippedHorizontally = true
            self.titleRight:SetPos(-TITLE_LEFT_WIDTH, 0, 1.0)
            self.titleRight:SetSize(TITLE_LEFT_WIDTH, TITLE_HEIGHT)
        else
            self.titleCentreRight:SetPos(-(TITLE_INNER_WIDTH + TITLE_RIGHT_WIDTH), 0, 1.0)
            self.titleCentreRight:SetSize(TITLE_INNER_WIDTH, TITLE_HEIGHT)

            self.titleRight = sprite(self.root, Sprites.TITLEBAR_RIGHT)
            self.titleRight:SetPos(-TITLE_RIGHT_WIDTH, 0, 1.0)
            self.titleRight:SetSize(TITLE_RIGHT_WIDTH, TITLE_HEIGHT)
        end

        self.titleLeft:MoveToFront()
        self.titleRight:MoveToFront()

        self.titleText = Text.title(self.root, {
            text = self.title,
            x = 12,
            y = 2,
            width = -48,
            height = TITLE_HEIGHT - 4,
            colour = 0xF4E4B8FF,
            font = id.Font.CINZEL_13PT_BOLD,
            alignHorizontal = ui.AlignMode.CENTRE,
        })

        self.titleDrag = Components.new(ui.Layer, self.parent, {
            _categoryPolicy = Components.policyOf(self.root),
        })
        self.titleDrag:MoveToFront()
        self.titleDrag:SetPos(self.root.x, self.root.y)
        self.titleDrag:SetSize(self.root.width - CLOSE_SIZE - 14, TITLE_HEIGHT)
        self.titleDrag.clickthrough = false
        Cursor.apply(self.titleDrag, config.Cursor.TOPLEVEL_V2_MOVE, true)

        local dragStart = nil
        local captureExpanded = false

        local function stopDrag(notify)
            local drag = dragStart
            dragStart = nil
            if self.resize then self.resize:SetEnabled(not self.locked) end
            captureExpanded = false
            if self.dragFeedback then
                self.dragFeedback:Destroy()
                self.dragFeedback = nil
            end
            InterfaceMouse.EndCapture(self.titleDrag)
            if
                self.root
                and self.titleDrag
                and Lifetime.available(Lifetime.scope(self.root))
                and Lifetime.available(Lifetime.scope(self.titleDrag))
            then
                self.titleDrag:SetPos(self.root.x, self.root.y)
                self.titleDrag:SetSize(self.root.width - CLOSE_SIZE - 14, TITLE_HEIGHT)
                self:_SyncOverlays(false)
                if notify == true and drag and drag.positionChanged and self.onPositionChange then
                    self.onPositionChange(self, self.root.x, self.root.y)
                end
            end
            return false
        end
        self._stopDrag = stopDrag
        local function finishDrag()
            return stopDrag(true)
        end

        local function moveDrag(component, x, y)
            local mouse = InterfaceMouse.GetPosition(component, x, y)
            if not dragStart or not mouse then return false end
            if not captureExpanded then
                captureExpanded = true
                beginDragCapture(self, dragStart, mouse)
            end
            local rawX = dragStart.windowX + mouse.x - dragStart.mouseX
            local rawY = dragStart.windowY + mouse.y - dragStart.mouseY
            local snappedX, snappedY = rawX, rawY
            if dragStart.snapPositions then
                snappedX, snappedY = Snap.apply(dragStart.snapPositions, rawX, rawY, self.root.width, self.root.height)
            end
            local offsets = self.edgeOffsets
            local nextX = clamp(snappedX, -offsets.left, self.parent.width - self.root.width + offsets.right)
            local nextY = clamp(snappedY, -offsets.top, self.parent.height - self.root.height + offsets.bottom)
            if self.root.x ~= nextX or self.root.y ~= nextY then
                self.root:SetPos(nextX, nextY)
                self.dragBounds:RememberPosition()
                dragStart.positionChanged = true
            end
            self.dragFeedback:Update()
            return false
        end

        Components.subscribe(self.titleDrag, ui.Hook.ONCLICK, "prettyui_control", function(component, x, y)
            -- A locked interface still raises the window on a title click; it just stays put.
            if self.locked then
                self.root:MoveToFront()
                self.titleDrag:MoveToFront()
                return false
            end
            if self.resize then self.resize:SetEnabled(false) end
            InterfaceMouse.BeginScreenCapture(component, x, y)
            local mouse = InterfaceMouse.GetPosition(component, x, y)
            dragStart = {
                mouseX = mouse and mouse.x or 0,
                mouseY = mouse and mouse.y or 0,
                windowX = self.root.x,
                windowY = self.root.y,
            }
            self.root:MoveToFront()
            self.titleDrag:MoveToFront()
            return false
        end)
        Components.subscribe(self.titleDrag, ui.Hook.ONHOLD, "prettyui_control", moveDrag)
        Components.subscribe(self.titleDrag, ui.Hook.ONRELEASE, "prettyui_control", finishDrag)
        Components.subscribe(self.titleDrag, ui.Hook.ONDRAGCOMPLETE, "prettyui_control", finishDrag)
        self.dragBounds = DragBounds.new(self.parent, self.root, function(dx, dy)
            if dragStart then
                dragStart.windowX = dragStart.windowX + dx
                dragStart.windowY = dragStart.windowY + dy
            end
            if not captureExpanded then
                self.titleDrag:SetPos(self.root.x, self.root.y)
                self.titleDrag:SetSize(self.root.width - CLOSE_SIZE - 14, TITLE_HEIGHT)
            end
            if self.dragFeedback then self.dragFeedback:Update() end
            self:_SyncOverlays(self.root.hidden == true)
        end, self.edgeOffsets)
    else
        self.topBorder = sprite(self.root, Sprites.BORDER_BOTTOM)
        self.topBorder:SetPos(CORNER_SIZE, 0)
        self.topBorder:SetSize(-CORNER_SIZE * 2, BORDER, 1.0)
        self.topBorder.isTiling = true
        self.topBorder.isFlippedVertical = true

        self.topLeft = sprite(self.root, Sprites.BORDER_CORNER)
        self.topLeft:SetSize(CORNER_SIZE, CORNER_SIZE)
        self.topLeft.isFlippedVertical = true

        self.topRight = sprite(self.root, Sprites.BORDER_CORNER)
        self.topRight:SetPos(-CORNER_SIZE, 0, 1.0)
        self.topRight:SetSize(CORNER_SIZE, CORNER_SIZE)
        self.topRight.isFlippedHorizontally = true
        self.topRight.isFlippedVertical = true
    end

    if not self.hideCloseButton then
        self.closeButton = Components.new(ui.Layer, self.root)
        self.closeButton.clickthrough = false
        self.closeButton:SetPos(-CLOSE_SIZE - CLOSE_RIGHT, 7, 1.0)
        self.closeButton:SetSize(CLOSE_SIZE, CLOSE_SIZE)
        self.closeSprite = sprite(self.closeButton, Sprites.CLOSE)
        self.closeSprite.clickthrough = true
        self.closeSprite:SetPos(1, 1)
        self.closeSprite:SetSize(CLOSE_SIZE - 2, CLOSE_SIZE - 2)
        Components.subscribe(
            self.closeButton,
            ui.Hook.ONMOUSEOVER,
            "prettyui_control",
            function()
                self.closeSprite.spriteID = Sprites.CLOSE_ACTIVE
            end
        )
        Components.subscribe(
            self.closeButton,
            ui.Hook.ONMOUSELEAVE,
            "prettyui_control",
            function()
                self.closeSprite.spriteID = Sprites.CLOSE
            end
        )
        Components.subscribe(self.closeButton, ui.Hook.ONCLICK, "prettyui_control", function()
            self:Close()
            return false
        end)
    end

    mountContent(self, parent, options, top)
    Snap.register(self)
    if options.resizable == true then
        if not self.dragBounds then
            self.dragBounds = DragBounds.new(
                self.parent,
                self.root,
                function()
                    self:_SyncOverlays(self.root.hidden == true)
                end,
                self.edgeOffsets
            )
        end
        self.resize = Resize.new(self.parent, self.root, {
            minWidth = self.minWidth,
            minHeight = self.minHeight,
            maxWidth = self.maxWidth,
            maxHeight = self.maxHeight,
            edgeOffsets = self.edgeOffsets,
            isVisible = function()
                return self.root.hidden ~= true and self.root.visibleGlobal ~= false
            end,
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
    self:_WatchNativeTransparency()
    NativeInterfaceSettings.watchMovementLock(self, Window._SetLocked)
    WorldMap.watch(self, function(suspended)
        if suspended then
            if self._stopDrag then self._stopDrag() end
            if self.resize then self.resize:Cancel() end
            if self.content then Tooltip.hideContextTooltips(self.content) end
        elseif self.root and Lifetime.available(Lifetime.scope(self.root)) then
            if self.dragBounds then self.dragBounds:Refresh() end
            self:_SyncOverlays(self.root.hidden == true)
        end
    end)

    return self
end

function Window:_WatchNativeTransparency()
    if self.useNativeTransparency then
        NativeInterfaceSettings.watchTransparency(
            self,
            function(transparency)
                self:_SetBackgroundTransparency(transparency)
            end
        )
    else
        NativeInterfaceSettings.unwatchTransparency(self)
    end
end

function Window:_SetBackgroundTransparency(transparency)
    if self.background == nil or not Lifetime.available(Lifetime.scope(self.background)) then return end
    self.background.alpha = 1 - transparency
end

function Window:_SetLocked(locked)
    if self.locked == locked or not self.root or not Lifetime.available(Lifetime.scope(self.root)) then return end
    self.locked = locked
    if locked then
        if self._stopDrag then self._stopDrag() end
        if self.resize then self.resize:Cancel() end
    end
    if self.resize then self.resize:SetEnabled(not locked) end
    if self.titleDrag then Cursor.apply(self.titleDrag, config.Cursor.TOPLEVEL_V2_MOVE, not locked) end
end

function Window:SetUseNativeTransparency(enabled)
    self.useNativeTransparency = enabled == true
    self:_WatchNativeTransparency()
    if not self.useNativeTransparency then self:_SetBackgroundTransparency(0) end
end

function Window:SetRespectInterfaceLock(enabled)
    self.respectInterfaceLock = enabled == true
    if self.root then NativeInterfaceSettings.watchMovementLock(self, Window._SetLocked) end
end

function Window.new(parent, options)
    return Components.withBatch(parent, function()
        return buildWindow(parent, options)
    end)
end

function Window:SetSize(width, height)
    self.root:SetSize(
        clamp(math.floor(width), self.minWidth, self.maxWidth),
        clamp(math.floor(height), self.minHeight, self.maxHeight)
    )
    if self.dragBounds then self.dragBounds:RememberPosition() end
    self._scroll:Refresh()
    if self.dragFeedback then self.dragFeedback:Update() end
    if self.titleDrag and not self.dragFeedback then
        self.titleDrag:SetPos(self.root.x, self.root.y)
        self.titleDrag:SetSize(self.root.width - CLOSE_SIZE - 14, TITLE_HEIGHT)
    end
    self:_SyncOverlays(self.root.hidden == true)
end

function Window:_FitContent()
    local top = self.title and TITLE_HEIGHT or BORDER
    self:SetSize(self.root.width, self.contentHeight + top + BORDER)
    self:RefreshRowBackgrounds()
end

function Window:SetTitle(title)
    self.title = title
    if self.titleText then self.titleText.content = title or "" end
end

function Window:SetTooltip(value)
    return Tooltip.set(self, value)
end

function Window:RefreshLayout()
    Layout.refresh(self)
end

function Window:RefreshRowBackgrounds()
    self.rowBackgrounds = RowBackgrounds.apply(
        self.content,
        self._scroll.height,
        self,
        self.rowBackgroundColours,
        self.rowBackgroundEdgeToEdge,
        self.rowBackgrounds
    )
end

-- A window is a standard single-surface content host. Component definitions and
-- flow defaults live in content_methods rather than being repeated here.
ContentMethods.installSingle(Window)
Scroll.install(Window)

function Window:_RegisterOverlay(component, isVisible, layout)
    if self.overlays[component] == nil then
        self.overlayOrder[#self.overlayOrder + 1] = component
    end
    self.overlays[component] = {
        isVisible = isVisible,
        layout = layout,
    }
end

function Window:_UnregisterOverlay(component)
    if self.overlays[component] == nil then return end
    self.overlays[component] = nil
    for index = #self.overlayOrder, 1, -1 do
        if self.overlayOrder[index] == component then
            table.remove(self.overlayOrder, index)
            break
        end
    end
end

function Window:_SyncOverlays(hidden)
    if self.root == nil or not Lifetime.available(Lifetime.scope(self.root)) then return end
    for _, component in ipairs(self.overlayOrder) do
        local overlay = self.overlays[component]
        if overlay and Lifetime.available(Lifetime.scope(component)) then
            if not hidden and overlay.layout then overlay.layout() end
            Components.setHidden(component, hidden or (overlay.isVisible and not overlay.isVisible() or false))
            if not component.hidden then component:MoveToFront() end
        end
    end
    if self.resize then self.resize:Refresh() end
end

function Window:Show()
    if self.root == nil or not Lifetime.available(Lifetime.scope(self.root)) then return end
    Components.setHidden(self.root, false)
    self.root:MoveToFront()
    if self.titleDrag then
        Components.setHidden(self.titleDrag, false)
        self.titleDrag:MoveToFront()
    end
    self:_SyncOverlays(false)
end

-- Hides the window without calling onClose().
function Window:Hide()
    if self._stopDrag then self._stopDrag() end
    if self.resize then self.resize:Cancel() end
    if self.content then Tooltip.hideContextTooltips(self.content) end
    if self.root == nil or not Lifetime.available(Lifetime.scope(self.root)) then return end
    Components.setHidden(self.root, true)
    if self.titleDrag then Components.setHidden(self.titleDrag, true) end
    self:_SyncOverlays(true)
end

-- Closes the window as the player does with its close button
function Window:Close()
    if self.onClose then self.onClose(self) end
    if self.destroyOnClose then
        self:Destroy()
    else
        self:Hide()
    end
end

function Window:Destroy()
    if self._destroying then return end
    self._destroying = true
    Tooltip.releaseOwner(self)
    if self._stopDrag then self._stopDrag() end
    self._stopDrag = nil
    if self.resize then self.resize:Cancel() end
    self._destroyingManagedFlow = true
    local problem
    local function drain(callback, ...)
        local ok, failure = Components.tryCleanup(callback, ...)
        if not ok and problem == nil then problem = failure end
    end
    if self.root then drain(Tooltip.destroyOwned, self.root) end
    WorldMap.unwatch(self)
    NativeInterfaceSettings.unwatchTransparency(self)
    NativeInterfaceSettings.unwatchMovementLock(self)
    if self.resize then
        self.resize:Destroy()
        self.resize = nil
    end
    if self.dragBounds then
        self.dragBounds:Destroy()
        self.dragBounds = nil
    end
    self:_SyncOverlays(true)
    RowBackgrounds.clear(self.rowBackgrounds, self.interfaceID)
    self.rowBackgrounds = {}
    if self.content then
        drain(Tooltip.unregisterContext, self.content)
        self.tooltipContext = nil
    end
    drain(Layout.destroyManaged, self)
    Tooltip.unbind(self)
    Snap.unregister(self)
    if self._scroll then
        self._scroll:Destroy()
        self._scroll = nil
        self.viewport = nil
        self.content = nil
    end
    if self.root then
        Components.destroy(self.root, self.interfaceID)
        self.root = nil
    end
    if self.titleDrag then
        InterfaceMouse.EndCapture(self.titleDrag)
        Components.destroy(self.titleDrag, self.interfaceID)
        self.titleDrag = nil
    end
    self.overlays = {}
    self.overlayOrder = {}
    self.onClose = nil
    self.onPositionChange = nil
    if problem ~= nil then error(problem, 0) end
end

return Window
