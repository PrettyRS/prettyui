local Components = require("src/core/components")
local Lifetime = require("src/core/component_lifetime")
local PanelSurface = require("src/core/panel_surface")
local Sprites = require("src/core/sprites")
local ColourPicker = require("src/colour_picker")
local ComboBox = require("src/combo_box")
local ContentMethods = require("src/core/content_methods")
local Cursor = require("src/core/cursor")
local InterfaceMouse = require("src/core/mouse")
local List = require("src/list")
local Layout = require("src/core/layout")
local Scroll = require("src/core/scroll")
local RowBackgrounds = require("src/core/row_backgrounds")
local Slider = require("src/slider")
local TextField = require("src/text_field")
local Tabs = require("src/tabs")
local Tooltip = require("src/tooltip")
local Wheel = require("src/core/wheel")
local clamp = require("src/core/math").clamp
local DragFeedback = require("src/core/drag_feedback")
local DragBounds = require("src/core/drag_bounds")
local Resize = require("src/core/resize")
local NativeInterfaceSettings = require("src/core/native_interface_settings")
local WorldMap = require("src/core/world_map")

local Panel = {}
Panel.__index = Panel

local PanelContent = {}
PanelContent.__index = PanelContent
Scroll.install(PanelContent)
local function refreshPanelRows(panel, surface, owner, key)
    panel[key] = RowBackgrounds.apply(
        surface.content,
        surface.container.height,
        owner,
        panel.rowBackgroundColours,
        panel.rowBackgroundEdgeToEdge,
        panel[key]
    )
end

function PanelContent:RefreshRowBackgrounds()
    local panel = self._rowBackgroundPanel
    local surface = self._rowBackgroundSurface
    local key = self._rowBackgroundKey
    if panel == nil or surface == nil or key == nil then return end
    refreshPanelRows(panel, surface, self, key)
end

local BORDER_SIZE = 4
local TOGGLE_SIZE = 20
local TOGGLE_INSET = 4
local DEFAULT_WIDTH = 300
local DEFAULT_HEIGHT = 160
local DEFAULT_POPOUT_X = 80
local DEFAULT_POPOUT_Y = 80
local DRAG_EVENT_ID = "prettyui_panel_drag"
local dragPanels = {}

local function isAltDown()
    return Keyboard.IsAvailable() and not Keyboard.IsBlocked() and Keyboard.IsAltDown()
end

local function pollAltDrag()
    local active = isAltDown()
    for panel in pairs(dragPanels) do
        if panel.dockBounds then panel.dockBounds:Refresh() end
        if panel.overlayBounds then panel.overlayBounds:Refresh() end
        panel:_SetAltDragActive(active, true)
    end
end

local function registerAltDrag(panel)
    local wasEmpty = next(dragPanels) == nil
    dragPanels[panel] = true
    if wasEmpty then Event.Logic.Subscribe(DRAG_EVENT_ID, pollAltDrag) end
end

local function unregisterAltDrag(panel)
    dragPanels[panel] = nil
    if next(dragPanels) == nil then Event.Logic.Unsubscribe(DRAG_EVENT_ID) end
end

local function clampAlpha(value)
    return clamp(tonumber(value) or 1, 0, 1)
end

local function copyOptions(value)
    local copy = {}
    if type(value) == "table" then
        for key, option in pairs(value) do
            copy[key] = option
        end
    end
    return copy
end

local function createToggle(surface, panel, popoutMode)
    local button = Components.new(ui.Sprite, surface.root)
    button:SetPos(-TOGGLE_SIZE - TOGGLE_INSET, TOGGLE_INSET, 1.0)
    button:SetSize(TOGGLE_SIZE, TOGGLE_SIZE)
    button.clickthrough = false
    local hovered = false
    local pressed = false

    local function update()
        local states = popoutMode and Sprites.PANEL_POPOUT_BUTTON or Sprites.PANEL_DOCK_BUTTON
        if pressed then
            button.spriteID = states.mousedown
        elseif hovered then
            button.spriteID = states.hovered
        else
            button.spriteID = states.neutral
        end
    end

    Components.subscribe(button, ui.Hook.ONMOUSEOVER, "prettyui_control", function()
        hovered = true
        update()
        return true
    end)
    Components.subscribe(button, ui.Hook.ONMOUSELEAVE, "prettyui_control", function()
        hovered = false
        pressed = false
        update()
        return true
    end)
    Components.subscribe(button, ui.Hook.ONCLICK, "prettyui_control", function()
        pressed = true
        update()
        return false
    end)
    Components.subscribe(button, ui.Hook.ONRELEASE, "prettyui_control", function()
        local activate = pressed
        pressed = false
        update()
        if activate then panel:SetPoppedOut(popoutMode) end
        return false
    end)
    update()
    button:MoveToFront()
    return button
end

local function createDragLayer(parent, surface, panel)
    local layer = Components.new(ui.Layer, parent, {
        _categoryPolicy = Components.policyOf(surface.root),
    })
    layer:SetPos(surface.root.x, surface.root.y)
    layer:SetSize(surface.root.width, surface.root.height)
    layer.clickthrough = true
    layer.enabled = false
    Components.setHidden(layer, true)

    Components.subscribe(layer, ui.Hook.ONCLICK, "prettyui_control", function(component, x, y)
        if not isAltDown() then return true end
        panel:_BeginDrag(surface, component, x, y)
        return false
    end)
    Components.subscribe(
        layer,
        ui.Hook.ONHOLD,
        "prettyui_control",
        function(component, x, y)
            return panel:_MoveDrag(component, x, y)
        end
    )
    Components.subscribe(
        layer,
        ui.Hook.ONDRAG,
        "prettyui_control",
        function(component, x, y)
            return panel:_MoveDrag(component, x, y)
        end
    )
    Components.subscribe(
        layer,
        ui.Hook.ONRELEASE,
        "prettyui_control",
        function()
            return panel:_StopDrag(true)
        end
    )
    Components.subscribe(
        layer,
        ui.Hook.ONDRAGCOMPLETE,
        "prettyui_control",
        function()
            return panel:_StopDrag(true)
        end
    )
    return layer
end

local addPairedKeybindField

local function destroyPairedNative(owner, component, interfaceID)
    Layout.remove(owner, component)
    Components.destroy(component, interfaceID)
end

local function pairObjects(panel, dock, overlay, dockOwner, overlayOwner)
    local native = dock.root == nil
        and overlay.root == nil
        and type(dock.Destroy) == "function"
        and type(overlay.Destroy) == "function"
    local dockInterfaceID, overlayInterfaceID
    if native then
        dockInterfaceID, overlayInterfaceID = dock.interfaceID, overlay.interfaceID
    end
    dockOwner, overlayOwner = dockOwner or panel.dockOwner, overlayOwner or panel.overlayOwner
    local proxy = {}
    rawset(proxy, "dock", dock)
    rawset(proxy, "overlay", overlay)
    return setmetatable(proxy, {
        __index = function(_, key)
            if key == "dock" or key == "overlay" then return rawget(proxy, key) end
            if key == "Destroy" and native then
                return function()
                    local ok, failure = pcall(destroyPairedNative, dockOwner, dock, dockInterfaceID)
                    local otherOK, otherFailure = pcall(destroyPairedNative, overlayOwner, overlay, overlayInterfaceID)
                    if not ok then error(failure, 0) end
                    if not otherOK then error(otherFailure, 0) end
                end
            end
            local active = panel.poppedOut and overlay or dock
            local value = active[key]
            if type(value) ~= "function" then return value end
            if key == "AddKeybindField" then
                return function(_, options)
                    return addPairedKeybindField(
                        panel,
                        function(copied)
                            return pairObjects(panel, dock:AddKeybindField(copied), overlay:AddKeybindField(copied))
                        end,
                        options
                    )
                end
            end
            return function(_, ...)
                local dockResult = dock[key](dock, ...)
                local overlayResult = overlay[key](overlay, ...)
                local result = panel.poppedOut and overlayResult or dockResult
                if
                    dockResult ~= nil
                    and overlayResult ~= nil
                    and (type(dockResult) == "table" or type(dockResult) == "userdata")
                    and (type(overlayResult) == "table" or type(overlayResult) == "userdata")
                then
                    return pairObjects(panel, dockResult, overlayResult, dock, overlay)
                end
                return result
            end
        end,
        __newindex = function(_, key, value)
            dock[key] = value
            overlay[key] = value
        end,
    })
end

-- Values are detached arrays, while listening belongs only to the visible field.
-- This also handles fields created through paired tab pages and collapse sections.
addPairedKeybindField = function(panel, create, options)
    local copied = copyOptions(options)
    local onChange = copied.onChange
    local proxy
    copied.onChange = function(field, value)
        local other = field == proxy.dock and proxy.overlay or proxy.dock
        other:SetValue(value, false)
        if onChange then onChange(proxy, value) end
    end
    proxy = create(copied)
    local function active()
        return panel.poppedOut and proxy.overlay or proxy.dock
    end
    rawset(proxy, "GetValue", function()
        return active():GetValue()
    end)
    rawset(proxy, "SetValue", function(_, value, notify)
        proxy.dock:SetValue(value, false)
        proxy.overlay:SetValue(value, false)
        if notify == true and onChange then onChange(proxy, active():GetValue()) end
    end)
    rawset(proxy, "StartListening", function()
        local other = panel.poppedOut and proxy.dock or proxy.overlay
        other:CancelListening()
        return active():StartListening()
    end)
    rawset(proxy, "IsListening", function()
        return active():IsListening()
    end)
    panel._keybindFields = panel._keybindFields or setmetatable({}, { __mode = "k" })
    panel._keybindFields[proxy] = true
    rawset(proxy, "Destroy", function()
        panel._keybindFields[proxy] = nil
        proxy.dock:Destroy()
        proxy.overlay:Destroy()
    end)
    return proxy
end

local function configureOwner(surface, options, context, overlayParent)
    local owner = setmetatable({}, PanelContent)
    local scroll = Scroll.attach(owner, surface.container, {
        width = 0,
        height = 0,
        widthAnchor = 1.0,
        heightAnchor = 1.0,
        contentHeight = options.contentHeight,
        scrollable = options.scrollable,
        scrollStep = options.scrollStep,
        _onScrollWheel = options._onScrollWheel,
        clickthrough = surface.root.clickthrough == true,
        parentContext = context,
        overlayParent = overlayParent,
        isVisible = function() return surface.root.hidden ~= true end,
        position = function(scrollRoot)
            local rootX = surface.root.x or 0
            local rootY = surface.root.y or 0
            if context then
                rootX, rootY = context.position(surface.root)
            end
            return rootX + (surface.container.x or 0) + (scrollRoot.x or 0),
                rootY + (surface.container.y or 0) + (scrollRoot.y or 0)
        end,
    })
    surface.scroll = scroll
    surface.viewport = scroll.viewport
    surface.content = scroll.content
    Layout.configure(owner, options.layout or options.textLayout)
    return owner
end

-- Each surface fits its own height, keeping its width.
function PanelContent:_FitContent()
    local panel = self._rowBackgroundPanel
    local height = self.contentHeight + BORDER_SIZE * 2
    if self._rowBackgroundSurface == panel.overlay then
        panel:_SetPopoutSize(panel.popoutWidth, height)
    else
        panel:_SetDockSize(panel.dock.root.width, height)
    end
    panel:_RefreshSize()
    panel:RefreshRowBackgrounds()
end

function Panel.getSize(options)
    options = options or {}
    return options.width or DEFAULT_WIDTH, options.height or DEFAULT_HEIGHT
end

local function buildPanel(parent, options, flowManaged, overlayParent, policy)
    options = options or {}
    local parentContext = Tooltip.getContext(parent)
    local width, height = Panel.getSize(options)

    local self = setmetatable({}, Panel)
    self.parent = parent
    self.overlayParent = overlayParent
    self._dockDraggable = flowManaged ~= true
    self._canPopout = options.popout == true
    self.minWidth = options.minWidth or BORDER_SIZE * 2 + 1
    self.minHeight = options.minHeight or BORDER_SIZE * 2 + 1
    self.maxWidth = options.maxWidth
    self.maxHeight = options.maxHeight
    self.popoutClickthrough = options.popoutClickthrough == true
    self.backgroundAlpha = clampAlpha(options.backgroundAlpha)
    self.popoutBackgroundAlpha = clampAlpha(options.popoutBackgroundAlpha or options.backgroundAlpha)
    self.useNativeTransparency = options.useNativeTransparency == true
    self.respectInterfaceLock = options.respectInterfaceLock ~= false
    self.transparencyScale = 1
    self.locked = false
    self.onPopoutChange = options.onPopoutChange
    self.onPositionChange = options.onPositionChange
    self.onClose = options.onClose
    self.destroyOnClose = options.destroyOnClose == true
    self.rowBackgroundColours = options.rowBackgroundColours or options.rowBackgroundColors or {}
    self.rowBackgroundEdgeToEdge = options.rowBackgroundEdgeToEdge == true
    self.dockRowBackgrounds = {}
    self.overlayRowBackgrounds = {}
    self.poppedOut = self._canPopout and options.poppedOut == true
    self._hidden = false

    self.dock = PanelSurface.new(parent, {
        _categoryPolicy = policy,
        x = options.x or 0,
        y = options.y or 0,
        xAnchor = options.xAnchor,
        yAnchor = options.yAnchor,
        widthAnchor = options.widthAnchor,
        heightAnchor = options.heightAnchor,
        width = width,
        height = height,
        backgroundAlpha = options.backgroundAlpha,
        clickthrough = false,
    })
    self.root = self.dock.root
    self.interfaceID = self.dock.interfaceID
    Tooltip.own(self, self.root, parent)
    self.width = self.dock.root.width
    self.height = self.dock.root.height
    self.contentWidth = self.width - BORDER_SIZE * 2
    self.overlay = PanelSurface.new(overlayParent, {
        _categoryPolicy = policy,
        x = options.popoutX or DEFAULT_POPOUT_X,
        y = options.popoutY or DEFAULT_POPOUT_Y,
        xAnchor = options.popoutXAnchor,
        yAnchor = options.popoutYAnchor,
        width = options.popoutWidth or self.width,
        height = options.popoutHeight or self.height,
        backgroundAlpha = self.popoutBackgroundAlpha,
        clickthrough = self.popoutClickthrough,
    })
    -- The popout keeps its own size, so docking and popping out again does not change either surface.
    self.popoutWidth = self.overlay.root.width
    self.popoutHeight = self.overlay.root.height
    local dockTooltipParent = parentContext and parentContext.parent or parent
    self.dockOwner = configureOwner(self.dock, options, parentContext, dockTooltipParent)
    self.overlayOwner = configureOwner(self.overlay, options, nil, overlayParent)
    self.dockOwner._rowBackgroundPanel = self
    self.dockOwner._rowBackgroundSurface = self.dock
    self.dockOwner._rowBackgroundKey = "dockRowBackgrounds"
    self.overlayOwner._rowBackgroundPanel = self
    self.overlayOwner._rowBackgroundSurface = self.overlay
    self.overlayOwner._rowBackgroundKey = "overlayRowBackgrounds"
    self.content = self.dock.content
    self.overlayContent = self.overlay.content
    self.scrollable = self.dock.scroll.scrollable
    Wheel.bind(self.dock.root, options)
    Wheel.bind(self.dock.background, options)

    self.dockTooltipContext = Tooltip.registerContext(self.dock.content, dockTooltipParent, function(target)
        local rootX, rootY = self.dock.scroll:_AbsolutePosition()
        return rootX + (target.x or 0), rootY + (target.y or 0) - self.dock.scroll.scrollY
    end, parentContext)
    self.overlayTooltipContext = Tooltip.registerContext(self.overlay.content, overlayParent, function(target)
        local rootX, rootY = self.overlay.scroll:_AbsolutePosition()
        return rootX + (target.x or 0), rootY + (target.y or 0) - self.overlay.scroll.scrollY
    end, nil)

    if self._canPopout then
        self.popoutButton = createToggle(self.dock, self, true)
        self.dockButton = createToggle(self.overlay, self, false)
        Wheel.bind(self.popoutButton, options)
    end
    if self._dockDraggable then
        self.dockDragLayer = createDragLayer(self.parent, self.dock, self)
    end
    if self._canPopout then
        self.overlayDragLayer = createDragLayer(self.overlayParent, self.overlay, self)
    end
    Tooltip.bind(self, self.dock.root, parent, options.tooltip, "dockTooltip")
    Tooltip.bind(self, self.overlay.root, overlayParent, options.tooltip, "overlayTooltip")
    self:SetPopoutClickthrough(self.popoutClickthrough)
    self:SetPoppedOut(self.poppedOut, false)
    self:_SetAltDragActive(isAltDown())
    registerAltDrag(self)
    local function watchBounds(boundsParent, surface, layer)
        return DragBounds.new(boundsParent, surface.root, function(dx, dy)
            local dragging = self.dragState and self.dragState.surface == surface
            if dragging then
                self.dragState.panelX = self.dragState.panelX + dx
                self.dragState.panelY = self.dragState.panelY + dy
            end
            if not dragging or not self.dragState.captureExpanded then
                layer:SetPos(surface.root.x, surface.root.y)
                layer:SetSize(surface.root.width, surface.root.height)
            end
            if dragging and self.dragFeedback then self.dragFeedback:Update() end
            surface.scroll:_LayoutThumbDrag()
            local resize = surface == self.dock and self.dockResize or self.overlayResize
            if resize then resize:Refresh() end
        end)
    end
    if self.dockDragLayer then
        self.dockBounds = watchBounds(self.parent, self.dock, self.dockDragLayer)
    end
    if self.overlayDragLayer then
        self.overlayBounds = watchBounds(self.overlayParent, self.overlay, self.overlayDragLayer)
    end
    if self.dockBounds then self.dockBounds:Clamp() end
    if self.overlayBounds then self.overlayBounds:Clamp() end
    if options.resizable == true then
        local function createResize(resizeParent, surface)
            return Resize.new(resizeParent, surface.root, {
                minWidth = self.minWidth,
                minHeight = self.minHeight,
                maxWidth = self.maxWidth,
                maxHeight = self.maxHeight,
                isVisible = function()
                    return surface.root.hidden ~= true and surface.root.visibleGlobal ~= false
                end,
                onBegin = function()
                    self:_StopDrag()
                    surface.root:MoveToFront()
                end,
                setRect = function(x, y, newWidth, newHeight)
                    if surface == self.overlay then
                        surface.root:SetPos(x, y)
                        self:_SetPopoutSize(newWidth, newHeight)
                    else
                        local widthChanged = newWidth ~= surface.root.width
                        if self.flowOwner then
                            Layout.resizeRect(self.flowOwner, self, x, y, newWidth, newHeight)
                        else
                            surface.root:SetPos(x, y)
                        end
                        self:_SetDockSize(widthChanged and newWidth or surface.root.width, newHeight)
                    end
                    self:_RefreshSize()
                end,
            })
        end
        self.dockResize = createResize(self.parent, self.dock)
        if self._canPopout then
            self.overlayResize = createResize(self.overlayParent, self.overlay)
        end
        self:_UpdateResizeEnabled()
    end
    self:_WatchNativeTransparency()
    NativeInterfaceSettings.watchMovementLock(self, Panel._SetLocked)
    WorldMap.watch(self, function(suspended)
        if suspended then
            self:_StopDrag()
            if self.dockResize then self.dockResize:Cancel() end
            if self.overlayResize then self.overlayResize:Cancel() end
        elseif self.root and Lifetime.available(Lifetime.scope(self.root)) then
            if self.dockBounds then self.dockBounds:Refresh() end
            if self.overlayBounds then self.overlayBounds:Refresh() end
            self:_UpdateVisibility()
        end
    end)
    return self
end

function Panel:_WatchNativeTransparency()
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

function Panel:_SetBackgroundTransparency(transparency)
    self.transparencyScale = 1 - transparency
    if self.dock and Lifetime.available(Lifetime.scope(self.dock.background)) then
        self.dock.background.alpha = self.backgroundAlpha * self.transparencyScale
    end
    if self.overlay and Lifetime.available(Lifetime.scope(self.overlay.background)) then
        self.overlay.background.alpha = self.popoutBackgroundAlpha * self.transparencyScale
    end
end

function Panel:_SetLocked(locked)
    if self.locked == locked then return end
    self.locked = locked
    if locked then
        self:_StopDrag()
        if self.dockResize then self.dockResize:Cancel() end
        if self.overlayResize then self.overlayResize:Cancel() end
    end
    self:_SetAltDragActive(isAltDown())
end

function Panel:SetUseNativeTransparency(enabled)
    self.useNativeTransparency = enabled == true
    self:_WatchNativeTransparency()
    if not self.useNativeTransparency then self:_SetBackgroundTransparency(0) end
end

function Panel:SetRespectInterfaceLock(enabled)
    self.respectInterfaceLock = enabled == true
    if self.root then NativeInterfaceSettings.watchMovementLock(self, Panel._SetLocked) end
end

function Panel.new(parent, options, flowManaged)
    options = options or {}
    local context = Tooltip.getContext(parent)
    local overlayParent = options.overlayParent or (context and context.parent) or parent
    local policy = Components.policyOf(parent, options)
    if policy == "auto" then
        local policyOptions = { _categoryPolicy = policy }
        Components.checkContentParent(parent, policyOptions)
        Components.checkContentParent(overlayParent, policyOptions)
    end
    return Components.withBatch(parent, function()
        return Components.withBatch(
            overlayParent,
            function()
                return buildPanel(parent, options, flowManaged, overlayParent, policy)
            end
        )
    end)
end

function Panel:_UpdateResizeEnabled()
    local enabled = self.dragState == nil and not self.locked
    if self.dockResize then self.dockResize:SetEnabled(enabled) end
    if self.overlayResize then
        self.overlayResize:SetEnabled(enabled and (not self.popoutClickthrough or isAltDown()))
    end
end

function Panel:_SetAltDragActive(active, notify)
    local activeSurface
    if active == true and not self.locked and not self._hidden then
        if self.poppedOut and self._canPopout then
            activeSurface = self.overlay
        elseif self._dockDraggable then
            activeSurface = self.dock
        end
    end
    if self.altDragSurface == activeSurface then
        self:_UpdateResizeEnabled()
        return
    end
    self.altDragSurface = activeSurface

    local function updateLayer(layer, surface)
        if layer == nil or surface == nil or surface.root == nil then return end
        if not Lifetime.available(Lifetime.scope(surface.root)) or not Lifetime.available(Lifetime.scope(layer)) then
            return
        end
        local enabled = activeSurface == surface
        layer.enabled = enabled
        layer.clickthrough = not enabled
        Components.setHidden(layer, not enabled)
        Cursor.apply(layer, config.Cursor.TOPLEVEL_V2_MOVE, enabled)
        if enabled then
            layer:SetPos(surface.root.x, surface.root.y)
            layer:SetSize(surface.root.width, surface.root.height)
            layer:MoveToFront()
        end
    end
    updateLayer(self.dockDragLayer, self.dock)
    updateLayer(self.overlayDragLayer, self.overlay)

    if not activeSurface then
        if self.popoutButton and Lifetime.available(Lifetime.scope(self.popoutButton)) then
            self.popoutButton:MoveToFront()
        end
        if self.dockButton and Lifetime.available(Lifetime.scope(self.dockButton)) then
            self.dockButton:MoveToFront()
        end
    end
    self:_UpdateResizeEnabled()
    if self.dockResize then self.dockResize:Refresh() end
    if self.overlayResize then self.overlayResize:Refresh() end
    if self.dragState and self.dragState.surface ~= activeSurface then
        self:_StopDrag(notify)
    end
end

function Panel:_BeginDrag(surface, component, x, y)
    if surface ~= self.altDragSurface or not isAltDown() then return false end
    InterfaceMouse.BeginCapture(component)
    local mouse = InterfaceMouse.GetPosition(component, x, y)
    if not mouse then
        InterfaceMouse.EndCapture(component)
        return false
    end
    if self.dockResize then self.dockResize:SetEnabled(false) end
    if self.overlayResize then self.overlayResize:SetEnabled(false) end
    self.dragState = {
        surface = surface,
        mouseX = mouse.x,
        mouseY = mouse.y,
        panelX = surface.root.x,
        panelY = surface.root.y,
        captureExpanded = false,
    }
    surface.root:MoveToFront()
    return false
end

function Panel:_MoveDrag(component, x, y)
    if not self.dragState then return false end
    if not isAltDown() then return self:_StopDrag(true) end
    local mouse = InterfaceMouse.GetPosition(component, x, y)
    if mouse then
        local drag = self.dragState
        local parent = drag.surface == self.overlay and self.overlayParent or self.parent
        if not drag.captureExpanded then
            drag.captureExpanded = true
            drag.mouseX = mouse.x
            drag.mouseY = mouse.y
            drag.panelX = drag.surface.root.x
            drag.panelY = drag.surface.root.y
            self.dragFeedback = DragFeedback.new(parent, drag.surface.root)
            component:SetPos(0, 0)
            component:SetSize(0, 0, 1.0, 1.0)
            component:MoveToFront()
        end
        local nextX = clamp(drag.panelX + mouse.x - drag.mouseX, 0, parent.width - drag.surface.root.width)
        local nextY = clamp(drag.panelY + mouse.y - drag.mouseY, 0, parent.height - drag.surface.root.height)
        if drag.surface.root.x ~= nextX or drag.surface.root.y ~= nextY then
            drag.surface.root:SetPos(nextX, nextY)
            local bounds = drag.surface == self.overlay and self.overlayBounds or self.dockBounds
            bounds:RememberPosition()
            drag.positionChanged = true
        end
        self.dragFeedback:Update()
    end
    return false
end

function Panel:_StopDrag(notify)
    local drag = self.dragState
    if self.dragFeedback then
        self.dragFeedback:Destroy()
        self.dragFeedback = nil
    end
    local surface = drag and drag.surface or nil
    local dragLayer = surface == self.overlay and self.overlayDragLayer or self.dockDragLayer
    InterfaceMouse.EndCapture(dragLayer)
    self.dragState = nil
    if
        surface
        and surface.root
        and dragLayer
        and Lifetime.available(Lifetime.scope(surface.root))
        and Lifetime.available(Lifetime.scope(dragLayer))
    then
        dragLayer:SetPos(surface.root.x, surface.root.y)
        dragLayer:SetSize(surface.root.width, surface.root.height)
    end
    self:_UpdateResizeEnabled()
    if
        notify == true
        and drag
        and drag.positionChanged
        and self.onPositionChange
        and surface.root
        and Lifetime.available(Lifetime.scope(surface.root))
    then
        self.onPositionChange(self, surface.root.x, surface.root.y, surface == self.overlay)
    end
    return false
end

function Panel:_UpdateFlowHeight()
    local height = (self.poppedOut or self._hidden) and 0 or self.height
    if self.flowOwner then
        Layout.resize(self.flowOwner, self, height)
    elseif not self.poppedOut and not self._hidden then
        self.dock.root:SetHeight(height)
    end
end

function Panel:BindFlow(owner)
    self.flowOwner = owner
    self:_UpdateFlowHeight()
    return self
end

-- Ensures the visual state of the panel is consistent with its properties.
function Panel:_UpdateVisibility()
    Components.setHidden(self.dock.root, self._hidden or self.poppedOut)
    Components.setHidden(self.overlay.root, self._hidden or not self.poppedOut)
    self:_UpdateFlowHeight()
    self.dock.scroll:Refresh()
    self.overlay.scroll:Refresh()
    local bounds = self.poppedOut and self.overlayBounds or self.dockBounds
    if bounds then bounds:Clamp() end
    if not self._hidden then
        if self.poppedOut then
            self.overlay.root:MoveToFront()
        elseif self._dockDraggable then
            self.dock.root:MoveToFront()
        end
    end
    if self.altDragSurface then
        (self.altDragSurface == self.overlay and self.overlayDragLayer or self.dockDragLayer):MoveToFront()
    end
    self:_SetAltDragActive(isAltDown())
    if self.dockResize then self.dockResize:Refresh() end
    if self.overlayResize then self.overlayResize:Refresh() end
end

function Panel:SetPoppedOut(poppedOut, notify)
    local previous = self.poppedOut
    if previous ~= (self._canPopout and poppedOut == true) then
        if self.dockResize then self.dockResize:Cancel() end
        if self.overlayResize then self.overlayResize:Cancel() end
    end
    local listening
    for field in pairs(self._keybindFields or {}) do
        if field:IsListening() then
            listening = field
            break
        end
    end
    self.poppedOut = self._canPopout and poppedOut == true
    self:_UpdateVisibility()
    if previous ~= self.poppedOut and listening then
        listening:CancelListening()
        listening:StartListening()
    end
    if notify ~= false and previous ~= self.poppedOut and self.onPopoutChange then
        self.onPopoutChange(self, self.poppedOut)
    end
end

function Panel:TogglePopout()
    self:SetPoppedOut(not self.poppedOut)
end

-- Hides the panel without calling onClose().
function Panel:Hide()
    if not self.root or not Lifetime.available(Lifetime.scope(self.root)) then return end
    self:_StopDrag()
    if self.dockResize then self.dockResize:Cancel() end
    if self.overlayResize then self.overlayResize:Cancel() end
    Tooltip.hideContextTooltips(self.dock.content)
    Tooltip.hideContextTooltips(self.overlay.content)
    self._hidden = true
    self:_UpdateVisibility()
end

function Panel:Show()
    if not self.root or not Lifetime.available(Lifetime.scope(self.root)) then return end
    self._hidden = false
    self:_UpdateVisibility()
end

-- Closes the panel following the destroyOnClose setting.
function Panel:Close()
    if self.onClose then self.onClose(self) end
    if self.destroyOnClose then
        self:Destroy()
    else
        self:Hide()
    end
end

function Panel:SetPopoutClickthrough(clickthrough)
    self.popoutClickthrough = clickthrough == true
    self.overlay.root.clickthrough = self.popoutClickthrough
    self.overlay.background.clickthrough = self.popoutClickthrough
    self.overlay.container.clickthrough = self.popoutClickthrough
    self.overlay.container.enabled = not self.popoutClickthrough
    self.overlay.scroll:SetClickthrough(self.popoutClickthrough)
    self:_UpdateResizeEnabled()
end

function Panel:SetPopoutBackgroundAlpha(alpha)
    self.popoutBackgroundAlpha = clampAlpha(alpha)
    self.overlay.background.alpha = self.popoutBackgroundAlpha * self.transparencyScale
end

function Panel:SetSize(width, height)
    width, height = self:_ClampSize(width, height)
    self.dock.root:SetWidth(width) -- removes the widthAnchor.
    self:_SetDockSize(width, height)
    self:_SetPopoutSize(width, height)
    self:_RefreshSize()
end

function Panel:_ClampSize(width, height)
    return clamp(math.floor(width), self.minWidth or BORDER_SIZE * 2 + 1, self.maxWidth),
        clamp(math.floor(height), self.minHeight or BORDER_SIZE * 2 + 1, self.maxHeight)
end

function Panel:_SetDockSize(width, height)
    width, height = self:_ClampSize(width, height)
    if width ~= self.dock.root.width then self.dock.root:SetWidth(width) end
    self.width, self.height = width, height
    self.contentWidth = width - BORDER_SIZE * 2
    self.dockOwner.contentWidth = self.contentWidth
    self:_UpdateFlowHeight()
end

function Panel:_SetPopoutSize(width, height)
    self.popoutWidth, self.popoutHeight = self:_ClampSize(width, height)
    self.overlay.root:SetSize(self.popoutWidth, self.popoutHeight)
    self.overlayOwner.contentWidth = self.popoutWidth - BORDER_SIZE * 2
end

function Panel:_RefreshSize()
    if self.dockBounds then self.dockBounds:RememberPosition() end
    if self.overlayBounds then self.overlayBounds:RememberPosition() end
    self.dock.scroll:Refresh()
    self.overlay.scroll:Refresh()
    if self.dockBounds then self.dockBounds:Clamp() end
    if self.overlayBounds then self.overlayBounds:Clamp() end
    if self.dragFeedback then self.dragFeedback:Update() end
    if self.dragState == nil then
        if self.dockDragLayer then
            self.dockDragLayer:SetPos(self.dock.root.x, self.dock.root.y)
            self.dockDragLayer:SetSize(self.dock.root.width, self.dock.root.height)
        end
        if self.overlayDragLayer then
            self.overlayDragLayer:SetPos(self.overlay.root.x, self.overlay.root.y)
            self.overlayDragLayer:SetSize(self.overlay.root.width, self.overlay.root.height)
        end
    end
    if self.dockResize then self.dockResize:Refresh() end
    if self.overlayResize then self.overlayResize:Refresh() end
end

function Panel:SetTooltip(value)
    local dockUpdated = Tooltip.set(self, value, "dockTooltip")
    local overlayUpdated = Tooltip.set(self, value, "overlayTooltip")
    return dockUpdated and overlayUpdated
end

function Panel:SetScrollable(scrollable)
    self.dock.scroll:SetScrollable(scrollable)
    self.overlay.scroll:SetScrollable(scrollable)
    self.dockOwner.scrollable = self.dock.scroll.scrollable
    self.overlayOwner.scrollable = self.overlay.scroll.scrollable
    self.scrollable = self.dock.scroll.scrollable
end

function Panel:RefreshLayout()
    Layout.refresh(self.dockOwner)
    Layout.refresh(self.overlayOwner)
end

function Panel:RefreshRowBackgrounds()
    refreshPanelRows(self, self.dock, self.dockOwner, "dockRowBackgrounds")
    refreshPanelRows(self, self.overlay, self.overlayOwner, "overlayRowBackgrounds")
end

function Panel:ScrollToChild(child, topOffset)
    if child == nil then return end
    self.dock.scroll:ScrollToChild(child.dock, topOffset)
    self.overlay.scroll:ScrollToChild(child.overlay, topOffset)
end

-- Install the shared Add... API against both panel surfaces. The stateful methods
-- below overwrite their generated counterparts to keep dock and popout state in sync.
ContentMethods.installPaired(
    Panel,
    function(panel)
        return {
            { owner = panel.dockOwner, content = panel.dock.content },
            { owner = panel.overlayOwner, content = panel.overlay.content },
        }
    end,
    pairObjects
)

local addKeybindField = Panel.AddKeybindField

function Panel:AddKeybindField(options)
    return addPairedKeybindField(self, function(copied)
        return addKeybindField(self, copied)
    end, options)
end

local addPairedCollapseButton = Panel.AddCollapseButton

function Panel:AddCollapseButton(text, options)
    local copied = copyOptions(options)
    local onToggle = copied.onToggle
    local proxy
    local syncing = false
    copied.onToggle = function(section, expanded)
        if syncing then return end
        syncing = true
        local other = section == proxy.dock and proxy.overlay or proxy.dock
        other:SetExpanded(expanded)
        syncing = false
        if onToggle then onToggle(proxy, expanded) end
    end
    proxy = addPairedCollapseButton(self, text, copied)
    rawset(proxy, "Toggle", function()
        local active = self.poppedOut and proxy.overlay or proxy.dock
        active:Toggle()
    end)
    return proxy
end

local addPairedTimeGraph = Panel.AddTimeGraph

function Panel:AddTimeGraph(options)
    local shared = copyOptions(options)
    shared.bus = shared.bus or require("src/time_graph").CreateEventBus()
    local proxy
    local onZoom = shared.onZoom
    shared.onZoom = function(_, zoom)
        proxy.dock:SetZoom(zoom, false)
        proxy.overlay:SetZoom(zoom, false)
        if onZoom then onZoom(proxy, zoom) end
    end
    proxy = addPairedTimeGraph(self, shared)
    rawset(proxy, "SetZoom", function(_, zoom, notify)
        local dockChanged = proxy.dock:SetZoom(zoom, false)
        local overlayChanged = proxy.overlay:SetZoom(zoom, false)
        local changed = dockChanged or overlayChanged
        if changed and notify ~= false and onZoom then onZoom(proxy, proxy:GetZoom()) end
        return changed
    end)
    rawset(proxy, "ZoomIn", function() return proxy:SetZoom(proxy:GetZoom() * 2) end)
    rawset(proxy, "ZoomOut", function() return proxy:SetZoom(proxy:GetZoom() / 2) end)
    -- Both surfaces receive the same stream, including while one is hidden.
    -- A snapshot is detached data, not another paired component proxy.
    rawset(proxy, "GetSnapshot", function()
        local active = self.poppedOut and proxy.overlay or proxy.dock
        return active:GetSnapshot()
    end)
    return proxy
end

-- Caller-fed chart updates are mirrored by the normal paired methods. Snapshot
-- data must come from one surface rather than being wrapped as UI components.
for _, method in ipairs({ "AddBarChart", "AddHistogram" }) do
    local addChart = Panel[method]
    Panel[method] = function(self, options)
        local proxy = addChart(self, options)
        rawset(proxy, "GetSnapshot", function()
            local active = self.poppedOut and proxy.overlay or proxy.dock
            return active:GetSnapshot()
        end)
        return proxy
    end
end

function Panel:AddTabs(tabs, options)
    local width, height = Tabs.getSize(tabs, options)
    local proxy
    local syncing = false

    local function placedOptions(owner)
        local copied = Tabs.flowOptions(options)
        copied.onChange = function(_, index, value)
            if syncing then return end
            syncing = true
            proxy.dock:SetActive(index, false)
            proxy.overlay:SetActive(index, false)
            syncing = false
            if options and options.onChange then
                options.onChange(proxy, index, value, proxy:GetPage(index))
            end
        end
        return Layout.place(owner, copied, { width = width, height = height, fillWidth = true })
    end

    local dockOptions = placedOptions(self.dockOwner)
    local overlayOptions = placedOptions(self.overlayOwner)
    proxy = pairObjects(
        self,
        Layout.manage(self.dockOwner, Tabs.new(self.dock.content, tabs, dockOptions), dockOptions),
        Layout.manage(self.overlayOwner, Tabs.new(self.overlay.content, tabs, overlayOptions), overlayOptions)
    )
    proxy.dock:BindFlow(self.dockOwner)
    proxy.overlay:BindFlow(self.overlayOwner)
    return proxy
end

function Panel:AddColourPicker(options)
    local proxy
    local syncing = false
    local function placedOptions(owner)
        local copied = copyOptions(options)
        copied.onChange = function(_, colour)
            if syncing then return end
            syncing = true
            proxy.dock:SetValue(colour, false)
            proxy.overlay:SetValue(colour, false)
            syncing = false
            if options and options.onChange then options.onChange(proxy, colour) end
        end
        local width, height = ColourPicker.getSize(copied)
        return Layout.place(owner, copied, { width = width, height = height })
    end
    local dockOptions = placedOptions(self.dockOwner)
    local overlayOptions = placedOptions(self.overlayOwner)
    proxy = pairObjects(
        self,
        Layout.manage(self.dockOwner, ColourPicker.new(self.dock.content, dockOptions), dockOptions),
        Layout.manage(self.overlayOwner, ColourPicker.new(self.overlay.content, overlayOptions), overlayOptions)
    )
    rawset(proxy, "Open", function()
        local active = self.poppedOut and proxy.overlay or proxy.dock
        return active:Open()
    end)
    return proxy
end

function Panel:AddTextField(options)
    options = options or {}
    local proxy
    local syncing = false
    local width, height = TextField.getSize(options)
    local function placed(owner, other)
        local copied = copyOptions(options)
        copied.onChange = function(_, reason, content)
            if syncing then return end
            syncing = true
            if other() then other():SetText(content, false) end
            syncing = false
            if options.onChange then options.onChange(proxy, reason, content) end
            if options.onSubmit and reason == ui.InputFieldActionResult.SUBMIT then
                options.onSubmit(proxy, content)
            end
        end
        copied.onSubmit = nil
        return Layout.place(owner, copied, { width = width, height = height, fillWidth = true })
    end
    local dock, overlay
    local dockOptions = placed(self.dockOwner, function() return overlay end)
    local overlayOptions = placed(self.overlayOwner, function() return dock end)
    dock = Layout.manage(self.dockOwner, TextField.new(self.dock.content, dockOptions), dockOptions)
    overlay = Layout.manage(self.overlayOwner, TextField.new(self.overlay.content, overlayOptions), overlayOptions)
    proxy = pairObjects(self, dock, overlay)
    rawset(proxy, "SetText", function(_, value, notify)
        local content = tostring(value or "")
        syncing = true
        dock:SetText(content, false)
        overlay:SetText(content, false)
        syncing = false
        if notify == true and options.onChange then
            options.onChange(proxy, ui.InputFieldActionResult.CONTENT_CHANGE, content)
        end
    end)
    return proxy
end

function Panel:AddComboBox(options)
    options = options or {}
    local proxy
    local syncing = false
    local width, height = ComboBox.getSize(options)
    local function placed(owner, other)
        local copied = copyOptions(options)
        copied.onChange = function(_, entryID, label, eventType)
            if syncing then return end
            syncing = true
            if other() then other():Select(entryID, false) end
            syncing = false
            if options.onChange then options.onChange(proxy, entryID, label, eventType) end
        end
        return Layout.place(owner, copied, { width = width, height = height, fillWidth = true })
    end
    local dock, overlay
    local dockOptions = placed(self.dockOwner, function() return overlay end)
    local overlayOptions = placed(self.overlayOwner, function() return dock end)
    dock = Layout.manage(self.dockOwner, ComboBox.new(self.dock.content, dockOptions), dockOptions)
    overlay = Layout.manage(self.overlayOwner, ComboBox.new(self.overlay.content, overlayOptions), overlayOptions)
    proxy = pairObjects(self, dock, overlay)
    rawset(proxy, "Select", function(_, entryID, notify)
        syncing = true
        local dockResult = dock:Select(entryID, false)
        local overlayResult = overlay:Select(entryID, false)
        syncing = false
        if notify == true and options.onChange then
            local active = self.poppedOut and overlay or dock
            options.onChange(proxy, entryID, active:GetSelectedLabel(), ui.SelectionChangeEvent.SELECTED)
        end
        return self.poppedOut and overlayResult or dockResult
    end)
    return proxy
end

function Panel:AddList(options)
    options = options or {}
    local proxy
    local syncing = false
    local width, height = List.getSize(options)
    local function placed(owner, other)
        local copied = copyOptions(options)
        copied.onChange = function(_, entryID, selected, eventType)
            if syncing then return end
            syncing = true
            if other() then other():SetSelected(entryID, selected, false) end
            syncing = false
            if options.onChange then options.onChange(proxy, entryID, selected, eventType) end
        end
        return Layout.place(owner, copied, { width = width, height = height, fillWidth = true })
    end
    local dock, overlay
    local dockOptions = placed(self.dockOwner, function() return overlay end)
    local overlayOptions = placed(self.overlayOwner, function() return dock end)
    dock = Layout.manage(self.dockOwner, List.new(self.dock.content, dockOptions), dockOptions)
    overlay = Layout.manage(self.overlayOwner, List.new(self.overlay.content, overlayOptions), overlayOptions)
    proxy = pairObjects(self, dock, overlay)
    rawset(proxy, "SetSelected", function(_, entryID, selected, notify)
        syncing = true
        local dockResult = dock:SetSelected(entryID, selected, false)
        local overlayResult = overlay:SetSelected(entryID, selected, false)
        syncing = false
        if notify == true and options.onChange then
            options.onChange(
                proxy,
                entryID,
                selected == true,
                selected and ui.SelectionChangeEvent.SELECTED or ui.SelectionChangeEvent.DESELECTED
            )
        end
        return self.poppedOut and overlayResult or dockResult
    end)
    return proxy
end

function Panel:AddSlider(options)
    local proxy
    local syncing = false
    local function placedOptions(owner)
        local copied = copyOptions(options)
        copied.onChange = function(_, value)
            if syncing then return end
            syncing = true
            proxy.dock:SetValue(value, false)
            proxy.overlay:SetValue(value, false)
            syncing = false
            if options and options.onChange then options.onChange(proxy, value) end
        end
        local width, height = Slider.getSize(copied)
        return Layout.place(owner, copied, { width = width, height = height, fillWidth = true })
    end
    local dockOptions = placedOptions(self.dockOwner)
    local overlayOptions = placedOptions(self.overlayOwner)
    proxy = pairObjects(
        self,
        Layout.manage(self.dockOwner, Slider.new(self.dock.content, dockOptions), dockOptions),
        Layout.manage(self.overlayOwner, Slider.new(self.overlay.content, overlayOptions), overlayOptions)
    )
    return proxy
end

local function destroyPanelControllers(self, drain)
    for _, key in ipairs({ "dockResize", "overlayResize", "dockBounds", "overlayBounds" }) do
        local controller = self[key]
        self[key] = nil
        if controller then drain(controller.Destroy, controller) end
    end
end

function Panel:Destroy()
    if self.root == nil or self._destroying then return end
    self._destroying = true
    Tooltip.releaseOwner(self)
    self:_StopDrag()
    if self.dockResize then self.dockResize:Cancel() end
    if self.overlayResize then self.overlayResize:Cancel() end
    if self.dockOwner then self.dockOwner._destroyingManagedFlow = true end
    if self.overlayOwner then self.overlayOwner._destroyingManagedFlow = true end
    local problem
    local function drain(callback, ...)
        local ok, failure = Components.tryCleanup(callback, ...)
        if not ok and problem == nil then problem = failure end
    end
    drain(Tooltip.destroyOwned, self.dock.root)
    if self.overlay then drain(Tooltip.destroyOwned, self.overlay.root) end

    WorldMap.unwatch(self)
    NativeInterfaceSettings.unwatchTransparency(self)
    NativeInterfaceSettings.unwatchMovementLock(self)
    destroyPanelControllers(self, drain)
    unregisterAltDrag(self)
    if self.dock.content then drain(Tooltip.unregisterContext, self.dock.content) end
    if self.overlay and self.overlay.content then drain(Tooltip.unregisterContext, self.overlay.content) end
    if self.dockOwner then drain(Layout.destroyManaged, self.dockOwner) end
    if self.overlayOwner then drain(Layout.destroyManaged, self.overlayOwner) end
    Tooltip.unbind(self, "dockTooltip")
    RowBackgrounds.clear(self.dockRowBackgrounds, self.dock.interfaceID)
    self.dockRowBackgrounds = {}
    if self.overlay then
        RowBackgrounds.clear(self.overlayRowBackgrounds, self.overlay.interfaceID)
        self.overlayRowBackgrounds = {}
    end
    Tooltip.unbind(self, "overlayTooltip")
    if self.dock.scroll then
        self.dock.scroll:Destroy()
        self.dock.scroll = nil
    end
    if self.overlay and self.overlay.scroll then
        self.overlay.scroll:Destroy()
        self.overlay.scroll = nil
    end
    if self.dockDragLayer then
        Components.destroy(self.dockDragLayer, self.dock.interfaceID)
        self.dockDragLayer = nil
    end
    if self.overlayDragLayer then
        Components.destroy(self.overlayDragLayer, self.overlay.interfaceID)
        self.overlayDragLayer = nil
    end
    if self.dock.root then
        Components.destroy(self.dock.root, self.dock.interfaceID)
        self.dock.root = nil
    end
    if self.overlay and self.overlay.root then
        Components.destroy(self.overlay.root, self.overlay.interfaceID)
        self.overlay.root = nil
    end
    self.root = nil
    self.content = nil
    self.overlayContent = nil
    self.flowOwner = nil
    if problem ~= nil then error(problem, 0) end
end

return Panel
