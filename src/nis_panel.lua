local Components = require("src/core/components")
local Lifetime = require("src/core/component_lifetime")
local PanelSurface = require("src/core/panel_surface")
local Sprites = require("src/core/sprites")
local ContentMethods = require("src/core/content_methods")
local Scroll = require("src/core/scroll")
local Layout = require("src/core/layout")
local RowBackgrounds = require("src/core/row_backgrounds")
local Tooltip = require("src/tooltip")
local Wheel = require("src/core/wheel")
local Cursor = require("src/core/cursor")
local InterfaceMouse = require("src/core/mouse")
local DragBounds = require("src/core/drag_bounds")
local Resize = require("src/core/resize")
local NativeInterfaceSettings = require("src/core/native_interface_settings")
local Snap = require("src/core/snap")
local NisDrag = require("src/nis/drag")
local NisResize = require("src/nis/resize")
local NisGroup = require("src/nis/group")
local NisTabs = require("src/nis/tabs")
local NisPersistence = require("src/nis/persistence")
local NisNative = require("src/nis/native")
local ClassicLock = require("src/nis/classic_lock")
local clamp = require("src/core/math").clamp
local WorldMap = require("src/core/world_map")

local NisPanel = {}
NisPanel.__index = NisPanel

local BORDER = 4
local BOTTOM_CORNER_SIZE = 22
local HEADER_HEIGHT = 12
local HEADER_CORNER_WIDTH = 32
local CLOSE_SIZE = 12
local MIN_WIDTH = HEADER_CORNER_WIDTH * 2
local MIN_HEIGHT = HEADER_HEIGHT + BORDER * 2 + 1
local nextResizeID = 0
local nextSubscriptionID = 0
local DEFAULT_CATEGORY_OPTIONS = { categoryID = "auto" }
local FRAME_PARTS = { "top", "bottom", "left", "right", "topLeft", "topRight", "bottomLeft", "bottomRight" }
local HEADER_PARTS = { "headerLeft", "headerRight", "headerTop", "headerFill" }

local function sprite(parent, spriteID)
    local part = Components.new(ui.Sprite, parent)
    part.spriteID = spriteID
    part.clickthrough = true
    return part
end

local function dimension(value, fallback, minimum, maximum)
    return clamp(math.floor(tonumber(value) or fallback), minimum, maximum)
end

local function loaded(self)
    return self.root ~= nil and Lifetime.available(Lifetime.scope(self.root)) ~= nil
end

local function validToggleButton(button)
    return button == nil or button._prettyuiRibbonButton == true and button.root ~= nil
end

function NisPanel:_SyncToggleButton()
    if self._toggleButton then self._toggleButton:SetActive(self:IsActive()) end
end

function NisPanel:_DetachToggleButton(button)
    if self._toggleButton == button then self._toggleButton = nil end
end

function NisPanel:SetToggleButton(button)
    assert(not self._destroyed and not self._destroying, "PrettyUI: cannot associate a destroyed NisPanel")
    assert(validToggleButton(button), "PrettyUI: NisPanel toggleButton must be a live RibbonButton")
    if self._toggleButton == button then
        self:_SyncToggleButton()
        return
    end
    local previous = self._toggleButton
    if previous and previous._nisPanels then previous._nisPanels[self] = nil end
    self._toggleButton = button
    if button then
        button._nisPanels = button._nisPanels or setmetatable({}, { __mode = "k" })
        button._nisPanels[self] = true
        self:_SyncToggleButton()
    end
end

local function placeInitial(self)
    if
        not (self._nisAutoX or self._nisAutoY)
        or self._nisHidden
        or self._nisTopLevelHidden
        or WorldMap.isSuspended()
    then
        return
    end
    local autoX, autoY = self._nisAutoX, self._nisAutoY
    self._nisAutoX, self._nisAutoY = nil, nil
    if self._nisGroup or self._nisNative or self._nisNativePending then return end
    local root = self.root
    local x = math.min(80, math.max(0, self.parent.width - root.width))
    local y = math.min(80, math.max(0, self.parent.height - root.height))
    local pos = root.position
    root:SetPos(
        autoX and x or pos.x,
        autoY and y or pos.y,
        autoX and 0 or pos.xParentPc,
        autoY and 0 or pos.yParentPc,
        autoX and 0 or pos.xSelfPc,
        autoY and 0 or pos.ySelfPc
    )
    if self.dragBounds then self.dragBounds:RememberPosition() end
    if self._lastBounds then
        self._lastBounds[1], self._lastBounds[2] = root.x, root.y
    end
    self:_SyncOverlays(root.hidden == true)
    NisPersistence.bounds(self)
end

function NisPanel:OnCleanup(callback)
    assert(
        self._contentCleanups and not self._releasingContent,
        "PrettyUI: NisPanel OnCleanup requires mounted content"
    )
    assert(type(callback) == "function", "PrettyUI: NisPanel OnCleanup requires a function")
    local cleanups = self._contentCleanups
    cleanups[#cleanups + 1] = callback
end

function NisPanel:Subscribe(event, callback)
    assert(
        self._contentCleanups and not self._releasingContent,
        "PrettyUI: NisPanel Subscribe requires mounted content"
    )
    assert(type(callback) == "function", "PrettyUI: NisPanel Subscribe requires a function")
    nextSubscriptionID = nextSubscriptionID + 1
    local key = "prettyui_nis_panel_content_" .. nextSubscriptionID
    event.Subscribe(key, callback)
    self:OnCleanup(function()
        local _ = _ENV
        event.Unsubscribe(key)
    end)
end

-- Only the shell and tab inputs survive deactivation. Consumer controls belong
-- to one buildContent invocation; its cleanup runs before their handles expire.
function NisPanel:_ReleaseContent()
    if self._scroll == nil or self._releasingContent then return end
    self._releasingContent = true
    local scroll, content = self._scroll, self.content
    local contentHost = self._contentHost
    local contentInterfaceID = self._contentInterfaceID
    local cleanup = self._contentCleanup
    local cleanups = self._contentCleanups
    self._contentCleanup = nil
    self._contentCleanups = nil
    local problem
    local function release(callback, ...)
        local ok, failure = Components.tryCleanup(callback, ...)
        if not ok and problem == nil then problem = failure end
    end
    if cleanup then release(cleanup) end
    if cleanups then
        for index = #cleanups, 1, -1 do
            release(cleanups[index])
        end
    end
    self._destroyingManagedFlow = true
    if content then release(Tooltip.destroyOwned, content) end
    self.scrollY = scroll.scrollY
    self.scrollable = scroll.scrollable
    self.scrollStep = scroll.scrollStep
    if self.tooltip then release(self.tooltip.Hide, self.tooltip) end
    release(RowBackgrounds.clear, self.rowBackgrounds, contentInterfaceID)
    self.rowBackgrounds = {}
    release(Tooltip.unregisterContext, content)
    self.tooltipContext = nil
    release(Layout.destroyManaged, self)
    release(scroll.Destroy, scroll)
    self._scroll = nil
    self.viewport, self.content = nil, nil
    self._contentHost, self._contentInterfaceID = nil, nil
    self._onScrollWheel = self._contentWheelHandler
    self.scrollbarVisible = false
    self._flowLayout = nil
    self._destroyingManagedFlow = nil
    self._releasingContent = nil
    if contentHost and Lifetime.available(Lifetime.scope(contentHost)) then
        release(Components.refresh, contentHost)
    end
    if problem ~= nil then error(problem, 0) end
end

local function discardBuildingOverlay(self, component)
    local overlay = self.overlays[component]
    if not overlay then return end
    self.overlays[component] = nil
    pcall(Components.destroy, component, overlay.interfaceID)
end

function NisPanel:_SyncContent(visible)
    local host = self.surface.container
    if not visible then
        self:_ReleaseContent()
        return
    end
    if
        not self._contentReady
        or self._destroyed
        or self._buildingContent
        or self._releasingContent
        or not loaded(self)
    then
        return
    end
    placeInitial(self)
    if self._scroll then return end
    self._buildingContent = true
    self._buildingOverlays = {}
    local scrollY = self.scrollY or 0
    local parentContext = Tooltip.getContext(self.parent)
    local tooltipParent = parentContext and parentContext.parent or self.parent
    local ok, problem = pcall(function()
        self._contentHost = host
        Scroll.attach(self, host, {
            width = 0,
            height = 0,
            widthAnchor = 1,
            heightAnchor = 1,
            contentHeight = self._minimumContentHeight,
            scrollable = self.scrollable,
            scrollStep = self.scrollStep,
            _onScrollWheel = self._contentWheelHandler,
            parentContext = parentContext,
            overlayParent = tooltipParent,
            ownerWindow = self,
            isVisible = function() return self.root.hidden ~= true end,
            position = function(scrollRoot)
                local rootX, rootY = self.root.x or 0, self.root.y or 0
                if parentContext then
                    rootX, rootY = parentContext.position(self.root)
                end
                return rootX + (self.surface.container.x or 0) + (scrollRoot.x or 0),
                    rootY + (self.surface.container.y or 0) + (scrollRoot.y or 0)
            end,
        })
        self._contentInterfaceID = self._scroll.interfaceID
        self.tooltipContext = Tooltip.registerContext(self.content, tooltipParent, function(target)
            local rootX, rootY = self._scroll:_AbsolutePosition()
            return rootX + (target.x or 0), rootY + (target.y or 0) - self._scroll.scrollY
        end, parentContext)
        self.tooltipContext.ownerWindow = self
        Layout.configure(self, self._contentLayout)
        self.interfaceID = self._shellInterfaceID
        self._contentCleanups = {}
        if self.buildContent then
            local cleanup = self.buildContent(self)
            assert(
                cleanup == nil or type(cleanup) == "function",
                "PrettyUI: NisPanel buildContent must return a cleanup function or nil"
            )
            self._contentCleanup = cleanup
        end
        self:SetScrollPosition(scrollY)
        self:RefreshRowBackgrounds()
    end)
    self._buildingContent = nil
    if not ok then
        self.interfaceID = self._shellInterfaceID
        pcall(self._ReleaseContent, self)
        for component in pairs(self._buildingOverlays) do
            discardBuildingOverlay(self, component)
        end
        self._buildingOverlays = nil
        self._contentHost, self._contentInterfaceID = nil, nil
        self.scrollY = scrollY
        error(problem, 0)
    end
    self._buildingOverlays = nil
end

function NisPanel:_HeaderHeight()
    if self._nisNative or self.locked then return 0 end
    return HEADER_HEIGHT
end

function NisPanel:_HeaderDragWidth()
    return math.max(0, self.root.width - CLOSE_SIZE)
end

function NisPanel:_SyncDragLayer()
    if not loaded(self) or self.dragLayer == nil then return end
    local capture = self.dragState and self.dragState.capture == self.dragLayer and self.dragState.captureExpanded
    local visible = capture
        or not self._nisNative
            and self.root.hidden ~= true
            and not self.locked
            and (not self._nisGroup or self._nisGroup.active == self)
    Components.setHidden(self.dragLayer, not visible)
    self.dragLayer.enabled = visible
    if visible and not capture then
        self.dragLayer:SetPos(self.root.x, self.root.y)
        self.dragLayer:SetSize(self:_HeaderDragWidth(), self:_HeaderHeight())
    end
    if visible then self.dragLayer:MoveToFront() end
end

function NisPanel:_SyncOverlays(hidden)
    if not loaded(self) then return end
    local shellHidden = hidden
    for component, overlay in pairs(self.overlays) do
        if Lifetime.available(Lifetime.scope(component)) then
            if not hidden and overlay.layout then overlay.layout() end
            Components.setHidden(component, hidden or (overlay.isVisible and not overlay.isVisible() or false))
            if not component.hidden then component:MoveToFront() end
        end
    end
    if self._nisTabs then self._nisTabs:Sync(shellHidden) end
    self:_SyncDragLayer()
    if self.resize then
        self.resize:SetEnabled(
            not self._nisNative
                and not self.locked
                and not shellHidden
                and self.dragState == nil
                and self._nisTabPress == nil
                and (not self._nisGroup or self._nisGroup.active == self)
        )
        self.resize:Refresh()
    end
    ClassicLock.sync()
end

function NisPanel:_RegisterOverlay(component, isVisible, layout)
    self.overlays[component] = {
        interfaceID = component.interfaceID,
        isVisible = isVisible,
        layout = layout,
    }
    if self._buildingOverlays then self._buildingOverlays[component] = true end
end

function NisPanel:_UnregisterOverlay(component)
    self.overlays[component] = nil
end

function NisPanel:_SyncChrome()
    if not loaded(self) then return end
    local headerVisible = not self._nisNative and self.root.hidden ~= true and not self.locked
    local closeVisible = headerVisible
    Components.setHidden(self.headerLeft, not headerVisible)
    Components.setHidden(self.headerRight, not headerVisible)
    Components.setHidden(self.headerTop, not headerVisible or self.root.width == MIN_WIDTH)
    Components.setHidden(self.headerFill, not headerVisible or self.root.width == MIN_WIDTH)
    Components.setHidden(self.closeButton, not closeVisible)
    if headerVisible then
        self.headerLeft:MoveToFront()
        self.headerRight:MoveToFront()
        self.headerTop:MoveToFront()
        self.headerFill:MoveToFront()
    end
    if closeVisible then self.closeButton:MoveToFront() end
    self.closeButton.enabled = closeVisible
    self:_SyncDragLayer()
end

function NisPanel:_SetLocked(value)
    local locked = value ~= false
    local classicMode = NativeInterfaceSettings.isClassicUI()
    if locked == self.locked and classicMode == self._classicMode then return end
    local lockChanged = locked ~= self.locked
    if WorldMap.isSuspended() then
        self.locked = locked
        return
    end
    local modeChanged = classicMode ~= self._classicMode
    if modeChanged and classicMode then NisNative.modeChanged(self, true) end
    local x, y
    if modeChanged then
        x, y = NisPersistence.switchMode(self, classicMode)
    end
    self.locked, self._classicMode = locked, classicMode
    if x and y and loaded(self) and not self._nisNative then
        self:_ApplyRect(x, y, self.root.width, self.root.height)
    end
    if lockChanged and locked then
        self:_CancelDrag()
        NisGroup.clearPanel(self)
    end
    if modeChanged and not classicMode then NisNative.modeChanged(self, false) end
    NisNative.lockChanged(self)
    if not loaded(self) then return end
    self:_LayoutBody()
    self:RefreshRowBackgrounds()
    self:_SyncChrome()
    self:_SyncOverlays(self.root.hidden == true)
    if self._nisTabs and self._nisGroup and self._nisGroup.active == self then
        self._nisTabs:Refresh(self._nisGroup.members, self)
    end
    self:_NotifyBoundsChange(modeChanged)
    if modeChanged then NisGroup.modeChanged(self, classicMode) end
end

local function rememberBodyLayout(self)
    self._bodyWidth, self._bodyHeight = self.root.width, self.root.height
    self._bodyGrouped, self._bodyNative = self._nisGroup ~= nil, self._nisNative ~= nil
    self._bodyLocked, self._bodyClassic = self.locked, self._classicMode
end

function NisPanel:_LayoutBody()
    if not loaded(self) then return end
    if self._nisNative then
        self.root.clickthrough = false
        for _, key in ipairs(FRAME_PARTS) do
            Components.setHidden(self.surface[key], true)
        end
        Components.setHidden(self.surface.background, true)
        Components.setHidden(self.tabBackground, true)
        Components.setHidden(self.bottomLeftHit, true)
        Components.setHidden(self.bottomRightHit, true)
        Components.setHidden(self.bottomHit, true)
        if self._tabGapHit then Components.setHidden(self._tabGapHit, true) end
        local header = self:_HeaderHeight()
        self.surface.container:SetPos(0, header)
        self.surface.container:SetSize(0, -header, 1, 1)
        if self._scroll then self._scroll:SetSize(0, 0, 1, 1) end
        self._nisTabs:Refresh(nil)
        rememberBodyLayout(self)
        return
    end
    for _, key in ipairs(FRAME_PARTS) do
        Components.setHidden(self.surface[key], false)
    end
    Components.setHidden(self.surface.background, false)
    Components.setHidden(self.bottomLeftHit, false)
    Components.setHidden(self.bottomRightHit, false)
    Components.setHidden(self.bottomHit, false)
    -- Tab inputs are siblings: the group's backdrop must not mask their band.
    -- The content container remains input-blocking below the tabs.
    local grouped = self._nisGroup ~= nil
    self.root.clickthrough = grouped
    self.surface.background.clickthrough = grouped
    for _, key in ipairs(FRAME_PARTS) do
        self.surface[key].clickthrough = not grouped
    end
    -- Corner artwork extends into the content; only its four-unit edges block input.
    self.surface.bottomLeft.clickthrough = true
    self.surface.bottomRight.clickthrough = true
    local header = self:_HeaderHeight()
    if grouped and self._tabGapHit == nil then
        self._tabGapHit = Components.new(ui.Layer, self.root)
        self._tabGapHit:SetSize(-BORDER * 2, BORDER, 1.0)
        self._tabGapHit.clickthrough = false
    end
    if self._tabGapHit then
        self._tabGapHit:SetPos(BORDER, header)
        Components.setHidden(self._tabGapHit, not grouped or header == 0)
    end
    local top = header + BORDER
    local contentTop =
        math.min(top + (self._nisGroup and NisTabs.HEIGHT or 0), math.max(top, self.root.height - BORDER))
    local showTopBorder = self.locked or self._nisGroup == nil
    local bodyTop = showTopBorder and top or header
    Components.setHidden(self.surface.top, not showTopBorder)
    Components.setHidden(self.surface.topLeft, not showTopBorder)
    Components.setHidden(self.surface.topRight, not showTopBorder)
    self.surface.top:SetPos(BORDER, header)
    self.surface.topLeft:SetPos(0, header)
    self.surface.topRight:SetPos(-BORDER, header, 1.0)
    local cornerHeight = math.max(0, math.min(BOTTOM_CORNER_SIZE, self.root.height - contentTop - BORDER))
    local sideHeight = math.max(0, self.root.height - bodyTop - cornerHeight - BORDER)
    local contentHeight = math.max(0, self.root.height - contentTop - BORDER)
    self.surface.left:SetPos(0, bodyTop)
    self.surface.left:SetSize(BORDER, sideHeight)
    self.surface.right:SetPos(-BORDER, bodyTop, 1.0)
    self.surface.right:SetSize(BORDER, sideHeight)
    self.surface.bottomLeft:SetPos(0, -cornerHeight, 0, 1.0)
    self.surface.bottomLeft:SetSize(BOTTOM_CORNER_SIZE, cornerHeight)
    self.surface.bottomRight:SetPos(-BOTTOM_CORNER_SIZE, -cornerHeight, 1.0, 1.0)
    self.surface.bottomRight:SetSize(BOTTOM_CORNER_SIZE, cornerHeight)
    self.bottomLeftHit:SetSize(BORDER, cornerHeight)
    self.bottomRightHit:SetSize(BORDER, cornerHeight)
    self.bottomLeftHit:SetPos(0, -cornerHeight, 0, 1.0)
    self.bottomRightHit:SetPos(-BORDER, -cornerHeight, 1.0, 1.0)
    -- Do not stack translucent body and tab fills: their bounds meet at contentTop.
    self.surface.background:SetPos(BORDER, contentTop)
    self.surface.background:SetSize(-BORDER * 2, contentHeight, 1.0)
    Components.setHidden(self.tabBackground, not grouped)
    self.tabBackground:SetPos(BORDER, bodyTop)
    self.tabBackground:SetSize(-BORDER * 2, contentTop - bodyTop, 1.0)
    self.surface.container:SetPos(BORDER, contentTop)
    self.surface.container:SetSize(-BORDER * 2, contentHeight, 1.0)
    if self._scroll then self._scroll:SetSize(0, 0, 1.0, 1.0) end
    self.surface.bottomLeft:MoveToFront()
    self.surface.bottomRight:MoveToFront()
    rememberBodyLayout(self)
end

function NisPanel:_SetBackgroundTransparency(transparency)
    self.transparencyScale = 1 - transparency
    if loaded(self) then
        self.surface.background.alpha = self.transparencyScale
        self.tabBackground.alpha = self.transparencyScale
        for _, key in ipairs(FRAME_PARTS) do
            self.surface[key].alpha = self.transparencyScale
        end
        for _, key in ipairs(HEADER_PARTS) do
            self[key].alpha = self.transparencyScale
        end
        self.closeBacking.alpha = self.transparencyScale
        if self._nisTabs then self._nisTabs:SetAlpha(self.transparencyScale) end
    end
end

-- Keep each member's own native surface; grouped geometry is synchronized in Lua.
function NisPanel:_ApplyRectSingle(x, y, width, height)
    if not loaded(self) then return end
    self.root:SetPos(x, y)
    if self.root.width ~= width or self.root.height ~= height then
        self.root:SetSize(width, height)
    end
    self.width, self.height = self.root.width, self.root.height
    if
        self._bodyWidth ~= self.width
        or self._bodyHeight ~= self.height
        or self._bodyGrouped ~= (self._nisGroup ~= nil)
        or self._bodyNative ~= (self._nisNative ~= nil)
        or self._bodyLocked ~= self.locked
        or self._bodyClassic ~= self._classicMode
    then
        self:_LayoutBody()
        self:RefreshRowBackgrounds()
    end
    self:_SyncChrome()
    self:_SyncOverlays(self.root.hidden == true)
    if self.dragBounds then self.dragBounds:RememberPosition() end
end

function NisPanel:_ApplyRect(x, y, width, height)
    NisGroup.apply(self, x, y, width, height)
end

function NisPanel:_ConstrainResize(x, y, width, height, edge)
    if not loaded(self) then return nil end
    local rects = self._resizeRects or {}
    self._resizeRects = rects
    local ok = pcall(Snap.collect, self, rects, true, id.Component.TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM)
    if not ok then return nil end
    local root = self.root
    return NisResize.constrain(rects, root.x, root.y, root.width, root.height, x, y, width, height, edge)
end

function NisPanel:_NotifyBoundsChange(preserveNative)
    if
        WorldMap.isSuspended()
        or not loaded(self)
        or self._updatingBounds
        or self.dragState
        or (self.resize and self.resize.dragState)
        or self._lastBounds == nil
    then
        return
    end
    local root, previous = self.root, self._lastBounds
    local x, y, width, height = root.x, root.y, root.width, root.height
    if previous[1] == x and previous[2] == y and previous[3] == width and previous[4] == height then return end
    previous[1], previous[2], previous[3], previous[4] = x, y, width, height
    if not preserveNative or self._nisNativePending == nil then NisPersistence.bounds(self) end
    if self.onBoundsChange then self.onBoundsChange(self, x, y, width, height) end
end

function NisPanel:SetSize(width, height)
    self:_CancelDrag()
    if self.resize then self.resize:Cancel() end
    if self._nisNative then return end -- The native frame owns docked dimensions.
    local minWidth, minHeight, maxWidth, maxHeight = NisGroup.limits(self)
    local targetWidth = dimension(width, self.width, minWidth, maxWidth)
    local targetHeight = dimension(height, self.height, minHeight, maxHeight)
    self._updatingBounds = true
    if loaded(self) then
        NisGroup.apply(self, self.root.x, self.root.y, targetWidth, targetHeight)
        if self.dragBounds then self.dragBounds:Clamp() end
    end
    self._updatingBounds = nil
    if self._nisGroup then
        NisGroup.notify(self)
    else
        self:_NotifyBoundsChange()
    end
end

function NisPanel:_FitContent()
    self:SetSize(
        self.width,
        self.contentHeight + self:_HeaderHeight() + BORDER * 2 + (self._nisGroup and NisTabs.HEIGHT or 0)
    )
    self:RefreshRowBackgrounds()
end

function NisPanel:RefreshLayout()
    Layout.refresh(self)
end

function NisPanel:RefreshRowBackgrounds()
    local contentInterfaceID = self._contentInterfaceID or self.interfaceID
    if self.content == nil or not Lifetime.available(Lifetime.scope(self.content)) then
        RowBackgrounds.clear(self.rowBackgrounds, contentInterfaceID)
        self.rowBackgrounds = {}
        return
    end
    local host = self._contentHost or self.surface.container
    self.rowBackgrounds = RowBackgrounds.apply(
        self.content,
        host.height,
        self,
        self.rowBackgroundColours,
        self.rowBackgroundEdgeToEdge,
        self.rowBackgrounds
    )
end

function NisPanel:SetTooltip(value)
    return Tooltip.set(self, value)
end

function NisPanel:IsActive()
    return not self._destroyed and not self._nisHidden
end

local function setActive(self, active)
    if active == self:IsActive() then return end
    self:_CancelDrag()
    if self.resize then self.resize:Cancel() end
    if active then
        self._nisHidden = false
        self:_SyncToggleButton()
        local restored = NisPersistence.setActive(self, true, NisGroup)
        if not restored and self._nisInactiveGroup then
            restored = NisGroup.resume(self, self._nisInactiveGroup)
        end
        self._nisNativePending = self._nisNativePending or self._nisInactiveNative
        if self._nisNativePending then
            NisNative.register(self, true)
        end
        self._nisInactiveGroup, self._nisInactiveNative = nil, nil
        self:Show()
        if not restored then NisGroup.dockOverlapping(self) end
        NisPersistence.capture(self)
        return
    end
    NisPersistence.capture(self)
    self._nisInactiveGroup = NisGroup.snapshot(self)
    self._nisInactiveNative = NisNative.remember(self) or self._nisNativePending
    self._nisHidden = true
    self:_SyncToggleButton()
    NisPersistence.setActive(self, false, NisGroup)
    local ok, problem = pcall(self._ReleaseContent, self)
    NisNative.detach(self)
    NisGroup.clearPanel(self)
    NisGroup.undock(self)
    if loaded(self) then
        Components.setHidden(self.root, true)
        self:_SyncChrome()
        self:_SyncOverlays(true)
        self:_NotifyBoundsChange()
    end
    if not ok then error(problem, 0) end
end

function NisPanel:SetActive(active)
    if not loaded(self) or self._destroyed then return end
    return setActive(self, active == true)
end

function NisPanel:Show()
    if not loaded(self) then return end
    if self._nisHidden then return self:SetActive(true) end
    if self:_SyncTopLevelVisibility() then return end
    self._nisHidden = false
    if self._nisNative then
        NisNative.select(self)
        return
    end
    if self._nisGroup then
        NisGroup.select(self)
        if loaded(self) and not self.root.hidden then
            self.root:MoveToFront()
            self:_SyncOverlays(false)
        end
        return
    end
    Components.setHidden(self.root, false)
    self:_SyncContent(true)
    self.root:MoveToFront()
    self:_SyncChrome()
    if not self.dragLayer.hidden then self.dragLayer:MoveToFront() end
    self:_SyncOverlays(false)
end

function NisPanel:Hide()
    self:SetActive(false)
end

function NisPanel:Close()
    self:_CancelDrag()
    if self.resize then self.resize:Cancel() end
    self:SetActive(false)
    if self.onClose then self.onClose(self) end
    if self._destroyed then return end
    if self.destroyOnClose then
        self:Destroy()
    else
        self:Hide()
    end
end

function NisPanel:Destroy()
    if self._destroyed or self._destroying then return end
    self._destroying = true
    self._contentReady = false
    Tooltip.releaseOwner(self)
    self:_CancelDrag()
    if self.resize then self.resize:Cancel() end
    local toggleButton = self._toggleButton
    self._toggleButton = nil
    if toggleButton then
        if toggleButton._nisPanels then toggleButton._nisPanels[self] = nil end
        toggleButton:SetActive(false)
    end
    local ok, problem = pcall(self._ReleaseContent, self)
    self._destroyingManagedFlow = true
    if self.root then
        local drained, failure = pcall(Tooltip.destroyOwned, self.root)
        if not drained and ok then
            ok, problem = false, failure
        end
    end
    WorldMap.unwatch(self)
    NisNative.detach(self)
    NisPersistence.unregister(self)
    self._destroyed = true
    NisGroup.unregister(self)
    Snap.unregister(self)
    NativeInterfaceSettings.unwatchMovementLock(self)
    NativeInterfaceSettings.unwatchTransparency(self)
    ClassicLock.unregister(self)
    if self.resize then
        self.resize:Destroy()
        self.resize = nil
    end
    self._resizeRects = nil
    if self.dragBounds then
        self.dragBounds:Destroy()
        self.dragBounds = nil
    end
    if self._topLevelVisibilityID then Event.Logic.Unsubscribe(self._topLevelVisibilityID) end
    self._topLevelVisibilityID = nil
    if self._resizeHookID then Components.unsubscribe(self.parent, ui.Hook.ONRESIZE, self._resizeHookID) end
    self._resizeHookID = nil
    self:_SyncOverlays(true)
    Tooltip.unbind(self)
    if self._nisTabs then
        self._nisTabs:Destroy()
        self._nisTabs = nil
    end
    if self.dragLayer then
        InterfaceMouse.EndCapture(self.dragLayer)
        Components.destroy(self.dragLayer, self.interfaceID)
        self.dragLayer = nil
    end
    if self.root then
        Components.destroy(self.root, self.interfaceID)
        self.root = nil
    end
    self.surface = nil
    self.overlays = {}
    self._nisInactiveGroup, self._nisInactiveNative = nil, nil
    if not ok then error(problem, 0) end
end

ContentMethods.installSingle(NisPanel)
-- Inactive pages retain scroll preferences without allocating a viewport.
function NisPanel:SetScrollable(value)
    self.scrollable = value ~= false
    if not self.scrollable then self.scrollY = 0 end
    if self._scroll then self._scroll:SetScrollable(value) end
end

function NisPanel:SetScrollPosition(y)
    if self._scroll then return self._scroll:SetScrollPosition(y) end
    self.scrollY = self.scrollable and math.max(0, math.floor(y or 0)) or 0
end

function NisPanel:ScrollBy(delta)
    self:SetScrollPosition(self.scrollY + delta)
end

function NisPanel:ScrollToChild(child, topOffset)
    assert(self._scroll, "PrettyUI: select the NisPanel tab before scrolling to a child")
    return self._scroll:ScrollToChild(child, topOffset)
end

function NisPanel:SetContentHeight(height)
    if self._scroll then return self._scroll:SetContentHeight(height) end
    self._minimumContentHeight = math.max(0, math.floor(height or 0))
    self.contentHeight = self._minimumContentHeight
end
NisDrag.install(NisPanel)

function NisPanel:DockTo(target)
    self:_CancelDrag()
    if type(target) == "table" and target.root then
        if target._nisNative then return NisNative.dock(self, target._nisNative) end
        return NisGroup.dock(self, target)
    end
    return NisNative.dock(self, target)
end

function NisPanel:Undock()
    self:_CancelDrag()
    if not self._classicMode then NisNative.detach(self) end
    self._nisInactiveGroup, self._nisInactiveNative = nil, nil
    NisGroup.undock(self)
    NisPersistence.detach(self)
end

function NisPanel:SelectTab()
    if self._nisNative then return NisNative.select(self) end
    NisGroup.select(self)
end

function NisPanel:_CreateDragBounds()
    if self.dragBounds or not loaded(self) then return end
    self.dragBounds = DragBounds.new(self.parent, self.root, function()
        if not loaded(self) then return end
        if WorldMap.isSuspended() or self._nisTopLevelHidden or NisGroup.boundsChanged(self) then return end
        self:_SyncDragLayer()
        if self._scroll then self._scroll:_LayoutThumbDrag() end
        self:_SyncOverlays(self.root.hidden == true)
        -- Native hosts can return after the parent finishes its mode-change
        -- reflow. Automatic fallback placement must not discard that target.
        self:_NotifyBoundsChange(true)
    end, nil, function()
        return self._nisTopLevelHidden or self.parent.visibleGlobal == false
    end)
    self.dragBounds:Clamp()
    self:_SyncDragLayer()
end

function NisPanel:_IsTopLevelVisible()
    if self.parent.visibleGlobal == false then return false end
    -- Transmogs hide native windows without hiding GAME_AREA or GAMEPLAY_HUDS.
    local unmorphID = id.Component.TRH61_UNMORPH__BUTTON_LAYER
    if type(unmorphID) == "number" and unmorphID >= 0 then
        local unmorph = ui.Interfaces:GetComponent(unmorphID)
        if unmorph and unmorph.visibleGlobal == true then return false end
    end
    local hudID = id.Component.TOPLEVEL_V2__GAMEPLAY_HUDS
    if type(hudID) ~= "number" then return true end
    local hud = ui.Interfaces:GetComponent(hudID)
    return hud == nil or hud.interfaceID ~= self.parent.interfaceID or hud.visibleGlobal ~= false
end

function NisPanel:_SyncTopLevelVisibility()
    if self._destroyed or not loaded(self) or WorldMap.isSuspended() then return false end
    local hidden = not self:_IsTopLevelVisible()
    if hidden == (self._nisTopLevelHidden == true) then return hidden end
    self._nisTopLevelHidden = hidden or nil
    if hidden then
        self:_CancelDrag()
        if self.resize then self.resize:Cancel() end
        self._nisTopLevelBounds = {
            x = self.root.x,
            y = self.root.y,
            width = self.root.width,
            height = self.root.height,
        }
        self._nisTopLevelEnabled = self.root.enabled
        if self.content then Tooltip.hideContextTooltips(self.content) end
        Components.setHidden(self.root, true)
        self.root.enabled = false
        self:_SyncChrome()
        self:_SyncOverlays(true)
        return true
    end
    local bounds, enabled = self._nisTopLevelBounds, self._nisTopLevelEnabled
    self._nisTopLevelBounds, self._nisTopLevelEnabled = nil, nil
    if not self._nisNative and bounds then
        self.root:SetPos(bounds.x, bounds.y)
        self.root:SetSize(bounds.width, bounds.height)
        self.width, self.height = self.root.width, self.root.height
        if self.dragBounds then self.dragBounds:RememberPosition() end
    end
    if self._nisNative then
        NisNative.sync(self)
        return false
    end
    local visible = not self._nisHidden and (not self._nisGroup or self._nisGroup.active == self)
    Components.setHidden(self.root, not visible)
    self.root.enabled = enabled
    self:_LayoutBody()
    self:_SyncContent(visible)
    if visible then self.root:MoveToFront() end
    self:_SyncChrome()
    self:_SyncOverlays(not visible)
    return false
end

local function buildPanel(parent, options, policy)
    local self = setmetatable({}, NisPanel)
    self.parent = parent
    self._classicMode = NativeInterfaceSettings.isClassicUI()
    self.minWidth = dimension(options.minWidth, MIN_WIDTH, MIN_WIDTH)
    self.minHeight = dimension(options.minHeight, MIN_HEIGHT, MIN_HEIGHT)
    self.maxWidth = options.maxWidth and dimension(options.maxWidth, self.minWidth, self.minWidth)
    self.maxHeight = options.maxHeight and dimension(options.maxHeight, self.minHeight, self.minHeight)
    self.width = dimension(options.width, 300, self.minWidth, self.maxWidth)
    self.height = dimension(options.height, 400, self.minHeight, self.maxHeight)
    self.tabIcon = options.tabIcon or Sprites.NIS_PANEL.defaultIcon
    self.tabText = options.tabText
    self.transparencyScale = 1
    self.locked = true
    self.respectInterfaceLock = true
    self._nisHidden = options.active == false
    self._nisAutoX = options.x == nil and options.xAnchor == nil
    self._nisAutoY = options.y == nil and options.yAnchor == nil
    self.onClose = options.onClose
    self.onBoundsChange = options.onBoundsChange
    self.destroyOnClose = options.destroyOnClose == true
    self.rowBackgroundColours = options.rowBackgroundColours or options.rowBackgroundColors or {}
    self.rowBackgroundEdgeToEdge = options.rowBackgroundEdgeToEdge == true
    self.rowBackgrounds = {}
    self.overlays = {}
    assert(
        options.buildContent == nil or type(options.buildContent) == "function",
        "PrettyUI: NisPanel buildContent must be a function"
    )
    self.buildContent = options.buildContent
    self._contentLayout = options.layout or options.textLayout
    self._minimumContentHeight = options.contentHeight or 0
    self._contentWheelHandler = options._onScrollWheel
    self.scrollable = options.scrollable ~= false
    self.scrollStep = options.scrollStep or 32
    self.scrollY = 0
    self.contentHeight = self._minimumContentHeight
    self.contentWidth = 0
    self.scrollbarVisible = false

    local surface = PanelSurface.new(parent, {
        _categoryPolicy = policy,
        x = options.x or 0,
        y = options.y or 0,
        xAnchor = options.xAnchor,
        yAnchor = options.yAnchor,
        width = self.width,
        height = self.height,
        clickthrough = false,
    })
    self.surface = surface
    self.root = surface.root
    self.interfaceID = surface.interfaceID
    self._shellInterfaceID = self.interfaceID
    Tooltip.own(self, self.root, parent)
    Components.setHidden(self.root, self._nisHidden)
    self.width, self.height = self.root.width, self.root.height
    surface.background.spriteID = Sprites.NIS_PANEL.content
    surface.top.spriteID = Sprites.NIS_PANEL.contentTop
    surface.topLeft.spriteID = Sprites.NIS_PANEL.contentCorner
    surface.topRight.spriteID = Sprites.NIS_PANEL.contentCorner
    surface.left.spriteID = Sprites.NIS_PANEL.frameSide
    surface.right.spriteID = Sprites.NIS_PANEL.frameSide
    surface.bottom.spriteID = Sprites.NIS_PANEL.frameBottomTile
    surface.bottomLeft.spriteID = Sprites.NIS_PANEL.frameBottomCorner
    surface.bottomRight.spriteID = Sprites.NIS_PANEL.frameBottomCorner
    surface.bottom:SetPos(BOTTOM_CORNER_SIZE, -BORDER, 0, 1.0)
    surface.bottom:SetSize(-BOTTOM_CORNER_SIZE * 2, BORDER, 1.0)
    self.tabBackground = sprite(self.root, Sprites.HUD_WINDOW.content)
    self.tabBackground.isTiling = true
    Components.setHidden(self.tabBackground, true)

    self.bottomLeftHit = Components.new(ui.Layer, self.root)
    self.bottomLeftHit.clickthrough = false
    self.bottomRightHit = Components.new(ui.Layer, self.root)
    self.bottomRightHit.clickthrough = false
    self.bottomHit = Components.new(ui.Layer, self.root)
    self.bottomHit:SetPos(0, -BORDER, 0, 1.0)
    self.bottomHit:SetSize(0, BORDER, 1.0)
    self.bottomHit.clickthrough = false

    local art = Sprites.NIS_PANEL
    self.headerLeft = sprite(self.root, art.headerLeft)
    self.headerLeft:SetSize(HEADER_CORNER_WIDTH, HEADER_HEIGHT)
    self.headerRight = sprite(self.root, art.headerRight)
    self.headerRight:SetPos(-HEADER_CORNER_WIDTH, 0, 1.0)
    self.headerRight:SetSize(HEADER_CORNER_WIDTH, HEADER_HEIGHT)
    self.headerTop = sprite(self.root, art.headerTop)
    self.headerTop:SetPos(HEADER_CORNER_WIDTH, 0)
    self.headerTop:SetSize(-MIN_WIDTH, BORDER, 1.0)
    self.headerTop.isTiling = true
    self.headerFill = sprite(self.root, art.headerFill)
    self.headerFill:SetPos(HEADER_CORNER_WIDTH, BORDER)
    self.headerFill:SetSize(-MIN_WIDTH, HEADER_HEIGHT - BORDER, 1.0)
    self.headerFill.isTiling = true

    self.closeButton = Components.new(ui.Layer, self.root)
    self.closeButton:SetPos(-CLOSE_SIZE, 0, 1.0)
    self.closeButton:SetSize(CLOSE_SIZE, CLOSE_SIZE)
    self.closeButton.clickthrough = false
    self.closeBacking = sprite(self.closeButton, art.closeBacking)
    self.closeBacking:SetSize(CLOSE_SIZE, CLOSE_SIZE)
    self.closeSprite = sprite(self.closeButton, art.close)
    self.closeSprite:SetSize(CLOSE_SIZE, CLOSE_SIZE)
    Components.subscribe(
        self.closeButton,
        ui.Hook.ONMOUSEOVER,
        "prettyui_control",
        function()
            self.closeSprite.spriteID = art.closeOver
        end
    )
    Components.subscribe(
        self.closeButton,
        ui.Hook.ONMOUSELEAVE,
        "prettyui_control",
        function()
            self.closeSprite.spriteID = art.close
        end
    )
    Components.subscribe(self.closeButton, ui.Hook.ONCLICK, "prettyui_control", function()
        self:Close()
        return false
    end)
    self.closeButton:MoveToFront()

    Wheel.bind(self.root, options)
    Wheel.bind(surface.background, options)
    Tooltip.bind(self, self.root, parent, options.tooltip)
    self._nisTabs = NisTabs.new(self)
    self._nisTabs:SetAlpha(self.transparencyScale)

    self.dragLayer = Components.new(ui.Layer, parent, {
        _categoryPolicy = Components.policyOf(self.root),
    })
    self.dragLayer.clickthrough = false
    Cursor.apply(self.dragLayer, config.Cursor.TOPLEVEL_V2_MOVE, true)
    Components.subscribe(self.dragLayer, ui.Hook.ONCLICK, "prettyui_control", function(component, x, y)
        if
            not self.locked
            and not self.dragState
            and not self._nisTabPress
            and type(x) == "number"
            and type(y) == "number"
            and x >= 0
            and x < self:_HeaderDragWidth()
            and y >= 0
            and y < self:_HeaderHeight()
        then
            self:_BeginDrag(component, x, y)
        end
        return false
    end)
    local function move(component, x, y)
        if self._nisTabPress then
            self:_MoveNisTabDrag(component, x, y)
        else
            self:_MoveDrag(component, x, y)
        end
        return false
    end
    Components.subscribe(self.dragLayer, ui.Hook.ONHOLD, "prettyui_control", move)
    Components.subscribe(self.dragLayer, ui.Hook.ONDRAG, "prettyui_control", move)
    local function release(component, x, y)
        if self._nisTabPress then
            self:_StopNisTabDrag(component, x, y)
        else
            self:_StopDrag(true, component, x, y)
        end
        return false
    end
    Components.subscribe(self.dragLayer, ui.Hook.ONRELEASE, "prettyui_control", release)
    Components.subscribe(
        self.dragLayer,
        ui.Hook.ONDRAGCOMPLETE,
        "prettyui_control",
        function(component, _, x, y)
            return release(component, x, y)
        end
    )
    self:_SyncChrome()

    -- DragBounds updates the root before its callback, so this hook must be first.
    nextResizeID = nextResizeID + 1
    self._resizeHookID = "prettyui_nis_panel_parent_" .. nextResizeID
    Components.subscribe(parent, ui.Hook.ONRESIZE, self._resizeHookID, function()
        if WorldMap.isSuspended() or self:_SyncTopLevelVisibility() then return true end
        self:_CheckDragEnvironment()
        if self.resize then self.resize:Cancel() end
        return true
    end)
    self:_CreateDragBounds()
    self.resize = Resize.new(parent, self.root, {
        minWidth = self.minWidth,
        minHeight = self.minHeight,
        maxWidth = self.maxWidth,
        maxHeight = self.maxHeight,
        isVisible = function()
            return not self._nisNative
                and not self.locked
                and self.root.hidden ~= true
                and self.dragState == nil
                and self._nisTabPress == nil
                and (not self._nisGroup or self._nisGroup.active == self)
        end,
        onBegin = function()
            self:_CancelDrag()
            self:Show()
        end,
        constrainRect = function(x, y, width, height, edge)
            return self:_ConstrainResize(x, y, width, height, edge)
        end,
        setRect = function(x, y, width, height)
            self:_ApplyRect(x, y, width, height)
        end,
        onFinish = function()
            if self._nisGroup then
                NisGroup.notify(self)
            else
                self:_NotifyBoundsChange()
            end
        end,
    })
    self:_LayoutBody()
    self:_SyncOverlays(false)
    NativeInterfaceSettings.watchTransparency(
        self,
        function(transparency)
            self:_SetBackgroundTransparency(transparency)
        end
    )
    Snap.register(self)
    NisGroup.register(self)
    ClassicLock.register(self)
    NativeInterfaceSettings.watchMovementLock(self, NisPanel._SetLocked)
    self._lastBounds = { self.root.x, self.root.y, self.root.width, self.root.height }
    nextResizeID = nextResizeID + 1
    self._topLevelVisibilityID = "prettyui_nis_panel_visibility_" .. nextResizeID
    Event.Logic.Subscribe(self._topLevelVisibilityID, function()
        self:_SyncTopLevelVisibility()
    end)
    self:_SyncTopLevelVisibility()
    WorldMap.watch(self, function(suspended)
        if suspended then
            -- Keep rollback state until native hosts return. Releases over the
            -- map must not commit placement or discard a detached tab's origin.
            local capture = self.dragState and self.dragState.capture
                or self._nisTabPress and self._nisTabPress.component
            if capture then InterfaceMouse.EndCapture(capture) end
            if self.resize then self.resize:Cancel() end
            ClassicLock.sync()
        elseif loaded(self) then
            self:_SetLocked(self.locked)
            local pendingPlacement = self._nisAutoX or self._nisAutoY
            if self:_SyncTopLevelVisibility() then return end
            self:_CancelDrag()
            if self:_IsTopLevelVisible() then placeInitial(self) end
            if not pendingPlacement and not self._nisNative and self.dragBounds then self.dragBounds:Refresh() end
            self:_LayoutBody()
            if self.root.hidden ~= true then self:_SyncContent(true) end
            self:_SyncChrome()
            self:_SyncOverlays(self.root.hidden == true)
        end
    end)
    placeInitial(self)
    NisPersistence.register(self, options, NisGroup)
    if not self._nisHidden then NisNative.register(self) end
    self._contentReady = true
    local ok, problem = pcall(function() self:_SyncContent(self.root.hidden ~= true) end)
    if not ok then
        pcall(self.Destroy, self)
        error(problem, 0)
    end
    if options.toggleButton then self:SetToggleButton(options.toggleButton) end
    return self
end

function NisPanel.new(parent, options)
    if options == nil and (parent == nil or type(parent) == "table" and parent.interfaceID == nil) then
        options, parent = parent, nil
    end
    parent = parent
        or assert(
            ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__GAME_AREA),
            "PrettyUI: NisPanel requires a loaded GAME_AREA; create it after the game UI is available"
        )
    options = options or {}
    assert(validToggleButton(options.toggleButton), "PrettyUI: NisPanel toggleButton must be a live RibbonButton")
    options = NisPersistence.prepare(options)
    local policy =
        Components.checkContentParent(parent, options.categoryID == nil and DEFAULT_CATEGORY_OPTIONS or options)
    return Components.withBatch(parent, function()
        return buildPanel(parent, options, policy)
    end)
end

return NisPanel
