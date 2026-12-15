local Interfaces = require("tests/interface_fixture")

local function expect(actual, expected, message)
    if actual ~= expected then
        error(message .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
    end
end

local function removeChild(parent, child)
    if not parent then return end
    for index, candidate in ipairs(parent.children) do
        if candidate == child then
            table.remove(parent.children, index)
            return
        end
    end
end

local function component(parent, kind, categoryID, dynamicID)
    local result = {
        parent = parent,
        kind = kind,
        children = {},
        subscriptions = {},
        x = 0,
        y = 0,
        width = 0,
        height = 0,
        hidden = false,
        opConfig = { ClearOpCursors = function() end, SetOpCursor = function() end },
        cursorConfig = {},
    }
    function result:SetPos(x, y, xAnchor, yAnchor)
        assert(not self.destroyed, "positioning a destroyed component")
        self.x = x + ((parent and parent.width or 0) * (xAnchor or 0))
        self.y = y + ((parent and parent.height or 0) * (yAnchor or 0))
    end
    function result:EmitResize()
        for _, callback in pairs(self.subscriptions[ui.Hook.ONRESIZE] or {}) do
            callback(self)
        end
    end
    function result:SetSize(width, height, widthAnchor, heightAnchor)
        self.width = width + ((parent and parent.width or 0) * (widthAnchor or 0))
        self.height = height + ((parent and parent.height or 0) * (heightAnchor or 0))
        self:EmitResize()
    end
    function result:SetWidth(width, anchor)
        self.width = width + ((parent and parent.width or 0) * (anchor or 0))
        self:EmitResize()
    end
    function result:SetHeight(height, anchor)
        self.height = height + ((parent and parent.height or 0) * (anchor or 0))
        self:EmitResize()
    end
    function result:SetScrollSize(width, height)
        self.scrollWidth, self.scrollHeight = width, height
    end
    function result:SetScrollPos(x, y)
        self.scrollX, self.scrollY = x, y
    end
    function result:Subscribe(hook, name, callback)
        self.subscriptions[hook] = self.subscriptions[hook] or {}
        self.subscriptions[hook][name] = callback
    end
    function result:Unsubscribe(hook, name)
        if self.subscriptions[hook] then self.subscriptions[hook][name] = nil end
    end
    function result:MoveToFront()
        assert(not self.destroyed, "raising a destroyed component")
        if not parent then return end
        removeChild(parent, self)
        table.insert(parent.children, self)
    end
    function result:MoveToBack()
        if not parent then return end
        removeChild(parent, self)
        table.insert(parent.children, 1, self)
    end
    function result:Destroy()
        while #self.children > 0 do
            self.children[#self.children]:Destroy()
        end
        removeChild(parent, self)
        self.destroyed = true
    end
    if parent then table.insert(parent.children, result) end
    return Interfaces.component(result, parent, categoryID, dynamicID)
end

local function factory(kind)
    return {
        new = function(parent, categoryID, dynamicID)
            return component(parent, kind, categoryID, dynamicID)
        end,
    }
end

ui = {
    Layer = factory("layer"),
    Sprite = factory("sprite"),
    Rectangle = factory("rectangle"),
    Text = factory("text"),
    Hook = {
        ONCLICK = 1,
        ONHOLD = 2,
        ONDRAG = 3,
        ONRELEASE = 4,
        ONDRAGCOMPLETE = 5,
        ONSCROLLWHEEL = 6,
        ONMOUSEOVER = 7,
        ONMOUSELEAVE = 8,
        ONMOUSEREPEAT = 9,
        ONRESIZE = 10,
    },
    AlignMode = { TOPLEFT = 1, CENTRE = 2 },
}

-- Retain each native sprite's identity rather than making every lookup equal.
id = {
    Sprite = setmetatable({}, { __index = function(_, name) return name end }),
    Font = { MUSEO_SANS_15PT_REGULAR = 1, CINZEL_13PT_BOLD = 2 },
}
local font = {
    baseline = 18,
    GetStringLineCount = function() return 1 end,
    GetStringWidth = function(_, text) return #text * 7 end,
}
config = {
    Cursor = { CURSOR_GOTO = 1, CURSOR_USE = 2, CURSOR_OPEN = 3 },
    Font = { MUSEO_SANS_15PT_REGULAR = font, CINZEL_13PT_BOLD = font },
}
Mouse = { GetPosition = function() return nil end }
local altDown = false
Keyboard = {
    IsAvailable = function() return true end,
    IsBlocked = function() return false end,
    IsAltDown = function() return altDown end,
}
local logicCallbacks = {}
Event = {
    Logic = {
        Subscribe = function(name, callback) logicCallbacks[name] = callback end,
        Unsubscribe = function(name) logicCallbacks[name] = nil end,
    },
}

local function setAlt(value)
    altDown = value
    for _, callback in pairs(logicCallbacks) do
        callback()
    end
end

local pressOrigins = setmetatable({}, { __mode = "k" })
local function fire(target, hook, ...)
    if hook == ui.Hook.ONCLICK then pressOrigins[target] = { x = target.x, y = target.y } end
    local callback = assert(
        target.subscriptions[hook] and target.subscriptions[hook].prettyui_control,
        "missing drag hook " .. tostring(hook)
    )
    return callback(target, ...)
end

local function moveFromPress(target, hook, x, y)
    local origin = assert(pressOrigins[target], "movement requires a prior press")
    return fire(target, hook, origin.x + x - target.x, origin.y + y - target.y)
end

local function rect(root)
    return { x = root.x, y = root.y, width = root.width, height = root.height }
end

local function expectRect(root, expected, message)
    for _, key in ipairs({ "x", "y", "width", "height" }) do
        expect(root[key], expected[key], message .. " " .. key)
    end
end

local function expectClickthrough(root)
    expect(root.clickthrough, true, "feedback must not intercept pointer input")
    for _, child in ipairs(root.children) do
        expectClickthrough(child)
    end
end

local function expectNativeFrame(root, family, message)
    local seenFamily
    local function visit(node)
        if node.kind == "sprite" then
            local actual = node.spriteID:match("^(RS3_FEEDBACK_%u+_FRAME)_%d+$")
            expect(actual, family, message)
            seenFamily = actual
        end
        for _, child in ipairs(node.children) do
            visit(child)
        end
    end
    visit(root)
    expect(seenFamily, family, message .. " has visible native frame artwork")
end

local function siblingIndex(root)
    for index, child in ipairs(root.parent.children) do
        if child == root then return index end
    end
    error("feedback is missing from its parent")
end

local function startDrag(owner, root, target)
    local initial = rect(root)
    fire(target, ui.Hook.ONCLICK, 12, 9)
    expect(owner.dragFeedback, nil, "press alone does not display drag borders")
    moveFromPress(target, ui.Hook.ONHOLD, 12, 9)
    local feedback = assert(owner.dragFeedback, "holding displays drag borders")
    local origin, active = feedback.origin, feedback.active
    expect(origin.parent, root.parent, "origin uses the moving surface's parent")
    expect(active.parent, root.parent, "active border uses the moving surface's parent")
    expectRect(origin, initial, "origin outlines the pre-drag rectangle")
    expectRect(active, initial, "active border initially outlines the surface")
    expect(origin.hidden, false, "origin border is visible")
    expect(active.hidden, false, "active border is visible")
    expectClickthrough(origin)
    expectClickthrough(active)
    expectNativeFrame(origin, "RS3_FEEDBACK_POSITION_FRAME", "origin uses native white artwork")
    expectNativeFrame(active, "RS3_FEEDBACK_FINAL_FRAME", "active uses native gold artwork")

    -- Keep the physical pointer path continuous as native hook coordinates rebase.
    moveFromPress(target, ui.Hook.ONHOLD, 49, 32)
    expectRect(root, {
        x = initial.x + 37,
        y = initial.y + 23,
        width = initial.width,
        height = initial.height,
    }, "drag moves the surface")
    expectRect(origin, initial, "origin remains at the pre-drag rectangle")
    expectRect(active, rect(root), "active border follows the moved surface")
    expect(siblingIndex(active) > siblingIndex(root), true, "active border draws above the surface")

    moveFromPress(target, ui.Hook.ONHOLD, 12, 9)
    expectRect(root, {
        x = initial.x,
        y = initial.y,
        width = initial.width,
        height = initial.height,
    }, "drag can reverse direction")
    expectRect(origin, initial, "origin remains stationary after reversing")
    expectRect(active, rect(root), "active border follows reversed movement")
    return { origin = origin, active = active }
end

local function expectRemoved(owner, feedback, message)
    expect(owner.dragFeedback, nil, message .. " releases feedback")
    expect(feedback.origin.destroyed, true, message .. " removes the white origin")
    expect(feedback.active.destroyed, true, message .. " removes the gold active border")
end

local function simpleClick(owner, root, target)
    local initial = rect(root)
    local children = #root.parent.children
    fire(target, ui.Hook.ONCLICK, 12, 9)
    expect(owner.dragFeedback, nil, "click does not create feedback")
    fire(target, ui.Hook.ONRELEASE, 12, 9)
    expect(owner.dragFeedback, nil, "click release leaves no feedback")
    expect(#root.parent.children, children, "click leaves no extra native layers")
    expectRect(root, initial, "click does not move the surface")
end

local Window = require("src/window")
local Panel = require("src/panel")
local parent = component(nil, "parent")
parent:SetSize(1000, 700)
local overlayParent = component(nil, "overlayParent")
overlayParent:SetSize(1200, 800)

do
    local DragFeedback = require("src/core/drag_feedback")
    local source = component(parent, "source")
    source:SetPos(100, 100)
    source:SetSize(300, 200)
    local feedback = DragFeedback.new(parent, source)
    local original = rect(source)
    feedback:SetTargetRect(400, 444, 120, 200)
    expectRect(
        feedback.active,
        { x = 400, y = 444, width = 120, height = 200 },
        "explicit destination independently resizes orange"
    )
    expectRect(feedback.origin, original, "explicit destination keeps white fixed")
    expectRect(source, original, "explicit destination does not mutate source")
    source:SetPos(50, 94)
    feedback:Update()
    expectRect(feedback.active, rect(source), "ordinary Update resumes root following")
    expectRect(feedback.origin, original, "ordinary Update also preserves white")
    feedback:Destroy()
    source:Destroy()
end

local window = Window.new(parent, {
    title = "Drag feedback",
    x = 74,
    y = 53,
    width = 340,
    height = 230,
})
simpleClick(window, window.root, window.titleDrag)
for _, hook in ipairs({ ui.Hook.ONRELEASE, ui.Hook.ONDRAGCOMPLETE }) do
    local feedback = startDrag(window, window.root, window.titleDrag)
    fire(window.titleDrag, hook)
    expectRemoved(window, feedback, "window release/completion")
    local stopped = rect(window.root)
    moveFromPress(window.titleDrag, ui.Hook.ONHOLD, 100, 100)
    expectRect(window.root, stopped, "released window ignores further hold events")
    expect(window.dragFeedback, nil, "released window cannot restart without a press")
end
local feedback = startDrag(window, window.root, window.titleDrag)
window:Close()
expectRemoved(window, feedback, "window Close")
expect(window.root.hidden, true, "Close hides the moved window")
window:Show()
feedback = startDrag(window, window.root, window.titleDrag)
window:Destroy()
expectRemoved(window, feedback, "window Destroy")

local closingWindow = Window.new(parent, { title = "Destroy on close", destroyOnClose = true })
feedback = startDrag(closingWindow, closingWindow.root, closingWindow.titleDrag)
closingWindow:Close()
expectRemoved(closingWindow, feedback, "destroy-on-close window")
expect(closingWindow.root, nil, "destroy-on-close releases the moving surface")

-- Hide ends a move in progress and takes the title bar and resize handles with the window;
-- Show brings it back movable.
local hidingWindow = Window.new(parent, { title = "Hide", x = 60, y = 40, resizable = true })
feedback = startDrag(hidingWindow, hidingWindow.root, hidingWindow.titleDrag)
hidingWindow:Hide()
expectRemoved(hidingWindow, feedback, "window Hide")
expect(hidingWindow.root.hidden, true, "Hide hides the window")
expect(hidingWindow.titleDrag.hidden, true, "Hide hides the title bar")
expect(hidingWindow.resize.handles.n.hidden, true, "Hide hides the resize handles")
local hiddenAt = rect(hidingWindow.root)
moveFromPress(hidingWindow.titleDrag, ui.Hook.ONHOLD, 80, 60)
expectRect(hidingWindow.root, hiddenAt, "a hidden window ignores holds")
hidingWindow:Show()
expect(hidingWindow.titleDrag.hidden, false, "Show restores the title bar")
expect(hidingWindow.resize.handles.n.hidden, false, "Show restores the resize handles")
feedback = startDrag(hidingWindow, hidingWindow.root, hidingWindow.titleDrag)
fire(hidingWindow.titleDrag, ui.Hook.ONRELEASE)
expectRemoved(hidingWindow, feedback, "a shown window drags again")
hidingWindow:Destroy()

-- Close is the player closing the window and calls onClose; Hide is the plugin hiding it
-- and does not. Close then hides the window, or destroys it with destroyOnClose.
local windowCloses = 0
local closableWindow = Window.new(parent, {
    title = "Closable",
    onClose = function() windowCloses = windowCloses + 1 end,
})
closableWindow:Hide()
expect(windowCloses, 0, "window Hide does not call onClose")
closableWindow:Show()
fire(closableWindow.closeButton, ui.Hook.ONCLICK)
expect(windowCloses, 1, "the close button calls onClose")
expect(closableWindow.root.hidden, true, "the close button hides the window")
closableWindow:Show()
closableWindow:Close()
expect(windowCloses, 2, "window Close calls onClose")
closableWindow:Destroy()

do
    local host = Window.new(parent, { title = "Settings", destroyOnClose = true })
    local managed = host:AddPanel()
    local docked = Panel.new(host.content, { popout = true, overlayParent = overlayParent })
    local nested = Panel.new(managed.content)
    local dockLayer, nestedLayer = docked.dockDragLayer, nested.dockDragLayer
    local popoutRoot = docked.overlay.root
    setAlt(true)
    expect(dockLayer.hidden, false, "Alt enables a standalone panel inside a window")
    setAlt(false)

    fire(host.closeButton, ui.Hook.ONCLICK)
    setAlt(true)
    expect(docked.root, nil, "closing the host tears down the standalone panel")
    expect(nested.root, nil, "closing the host tears down nested standalone panels")
    expect(dockLayer.destroyed, true, "closing the host removes the standalone drag layer")
    expect(nestedLayer.destroyed, true, "closing the host removes nested standalone drag layers")
    expect(popoutRoot.destroyed, true, "closing the host removes externally parented popouts")
    setAlt(false)
end

local panel = Panel.new(parent, { x = 45, y = 68, width = 270, height = 150 })
setAlt(true)
simpleClick(panel, panel.dock.root, panel.dockDragLayer)
for _, hook in ipairs({ ui.Hook.ONRELEASE, ui.Hook.ONDRAGCOMPLETE }) do
    feedback = startDrag(panel, panel.dock.root, panel.dockDragLayer)
    fire(panel.dockDragLayer, hook)
    expectRemoved(panel, feedback, "standalone panel release/completion")
end
feedback = startDrag(panel, panel.dock.root, panel.dockDragLayer)
setAlt(false)
expectRemoved(panel, feedback, "Alt loss without further pointer events")
expect(panel.dockDragLayer.hidden, true, "Alt loss hides the drag input layer")
setAlt(true)
feedback = startDrag(panel, panel.dock.root, panel.dockDragLayer)
altDown = false
moveFromPress(panel.dockDragLayer, ui.Hook.ONHOLD, 80, 40)
expectRemoved(panel, feedback, "Alt loss during a hold")
setAlt(false)
setAlt(true)
feedback = startDrag(panel, panel.dock.root, panel.dockDragLayer)
panel:Destroy()
expectRemoved(panel, feedback, "standalone panel Destroy")

-- Panel:Hide ends a move in progress and takes the drag layer and resize handles with the
-- panel; Show brings it back movable.
local hidingPanel = Panel.new(parent, { x = 60, y = 80, width = 260, height = 140, resizable = true })
setAlt(true)
feedback = startDrag(hidingPanel, hidingPanel.dock.root, hidingPanel.dockDragLayer)
hidingPanel:Hide()
expectRemoved(hidingPanel, feedback, "panel Hide")
expect(hidingPanel.dock.root.hidden, true, "Hide hides the panel")
expect(hidingPanel.dockDragLayer.hidden, true, "Hide drops the drag layer")
expect(hidingPanel.dockResize.handles.n.hidden, true, "Hide hides the resize handles")
setAlt(true)
expect(hidingPanel.dockDragLayer.hidden, true, "Alt does not bring back a hidden panel's drag layer")
hidingPanel:Show()
expect(hidingPanel.dock.root.hidden, false, "Show shows the panel")
expect(hidingPanel.dockDragLayer.hidden, false, "Show restores Alt dragging")
expect(hidingPanel.dockResize.handles.n.hidden, false, "Show restores the resize handles")
feedback = startDrag(hidingPanel, hidingPanel.dock.root, hidingPanel.dockDragLayer)
fire(hidingPanel.dockDragLayer, ui.Hook.ONRELEASE)
expectRemoved(hidingPanel, feedback, "a shown panel drags again")
hidingPanel:Destroy()

-- The drag layer and resize handles are siblings of the root, so they only take input while
-- they sit above it.
local function isAbove(upper, lower)
    local upperIndex, lowerIndex
    for index, child in ipairs(upper.parent.children) do
        if child == upper then upperIndex = index end
        if child == lower then lowerIndex = index end
    end
    return upperIndex > lowerIndex
end

-- Show while Alt is held leaves the panel draggable without pressing Alt again.
local raisedPanel = Panel.new(parent, { x = 60, y = 80, width = 260, height = 140, resizable = true })
raisedPanel:Hide()
setAlt(true)
local raiseRoot = raisedPanel.dock.root.MoveToFront
local rootRaisedHidden = false
raisedPanel.dock.root.MoveToFront = function(root)
    if root.hidden then rootRaisedHidden = true end
    raiseRoot(root)
end
raisedPanel:Show()
expect(rootRaisedHidden, false, "Show does not raise the root while it is hidden")
expect(raisedPanel.dock.root.hidden, false, "Show leaves the root visible")
expect(isAbove(raisedPanel.dockDragLayer, raisedPanel.dock.root), true, "Show raises the drag layer")
expect(isAbove(raisedPanel.dockResize.handles.n, raisedPanel.dock.root), true, "Show raises the resize handles")
raisedPanel:Show()
expect(
    isAbove(raisedPanel.dockDragLayer, raisedPanel.dock.root),
    true,
    "Show on a visible panel with Alt held keeps the drag layer on top"
)
raisedPanel:Destroy()

-- A scrollbar drag keeps the mouse while the pointer crosses a resize edge, so its capture stays above the edges.
local scrolledWindow = Window.new(parent, {
    title = "Scrolled",
    x = 60,
    y = 60,
    width = 300,
    height = 200,
    resizable = true,
    scrollable = true,
})
for index = 1, 12 do
    scrolledWindow:AddText({ text = "Row " .. index, height = 30 })
end
local thumbCapture = scrolledWindow._scroll.thumbDrag
expect(thumbCapture.parent, scrolledWindow.resize.handles.e.parent, "the thumb capture is beside the resize edges")
fire(thumbCapture, ui.Hook.ONCLICK, 1, 1)
moveFromPress(thumbCapture, ui.Hook.ONHOLD, 1, 1)
moveFromPress(thumbCapture, ui.Hook.ONHOLD, 1, 41)
expect(scrolledWindow.scrollY > 0, true, "the thumb drag scrolls")
for key, handle in pairs(scrolledWindow.resize.handles) do
    expect(isAbove(thumbCapture, handle), true, "scrolling keeps the thumb capture above the " .. key .. " edge")
end
fire(thumbCapture, ui.Hook.ONRELEASE)
scrolledWindow:Destroy()

local raisedPopout =
    Panel.new(parent, { x = 60, y = 80, width = 260, height = 140, resizable = true, popout = true, poppedOut = true })
raisedPopout:Show()
expect(
    isAbove(raisedPopout.overlayDragLayer, raisedPopout.overlay.root),
    true,
    "Show on a visible popout with Alt held keeps the drag layer on top"
)
raisedPopout:SetPoppedOut(false)
expect(isAbove(raisedPopout.dock.root, raisedPopout.overlay.root), true, "docking raises a standalone panel")
expect(
    isAbove(raisedPopout.dockDragLayer, raisedPopout.dock.root),
    true,
    "docking with Alt held keeps the drag layer on top"
)
raisedPopout:Destroy()

-- A hidden panel gives up its height in a content flow, as a popped-out one does, and takes
-- it back on Show. A standalone panel has no flow, so it keeps its height.
local flowWindow = Window.new(parent, { title = "Flow", x = 0, y = 0, width = 400, height = 400 })
local flowPanel = flowWindow:AddPanel({ height = 90 })
local panelBelow = flowWindow:AddPanel({ height = 50 })
local shownY = panelBelow.dock.root.y
flowPanel:Hide()
expect(flowPanel.dock.root.height, 0, "a hidden flow panel gives up its height")
expect(panelBelow.dock.root.y, shownY - 90, "content below a hidden panel moves up")
flowPanel:SetSize(flowPanel.width, 120)
expect(flowPanel.dock.root.height, 0, "resizing a hidden flow panel keeps it collapsed")
flowPanel:Show()
expect(flowPanel.dock.root.height, 120, "Show restores the flow panel's latest height")
expect(panelBelow.dock.root.y, shownY + 30, "content below a shown panel moves back down")
flowWindow:Destroy()

local standalonePanel = Panel.new(parent, { x = 60, y = 80, width = 260, height = 140 })
standalonePanel:Hide()
expect(standalonePanel.dock.root.height, 140, "a hidden standalone panel keeps its height")
standalonePanel:SetSize(260, 160)
standalonePanel:Show()
expect(standalonePanel.dock.root.height, 160, "a standalone panel resized while hidden shows at its new height")
standalonePanel:Destroy()

-- A popped-out panel hides its popout, stays hidden when popped in or out, and Show reveals
-- whichever surface it is on.
local hidingPopout = Panel.new(parent, {
    x = 40,
    y = 60,
    width = 240,
    height = 130,
    popout = true,
    poppedOut = true,
    overlayParent = overlayParent,
    popoutX = 150,
    popoutY = 100,
    popoutWidth = 280,
    popoutHeight = 160,
})
hidingPopout:Hide()
expect(hidingPopout.overlay.root.hidden, true, "Hide hides the popout")
expect(hidingPopout.dock.root.hidden, true, "Hide keeps the dock hidden")
hidingPopout:SetPoppedOut(false)
expect(hidingPopout.dock.root.hidden, true, "docking a hidden panel keeps it hidden")
expect(hidingPopout.overlay.root.hidden, true, "docking a hidden panel keeps the popout hidden")
hidingPopout:Show()
expect(hidingPopout.dock.root.hidden, false, "Show reveals the docked panel")
expect(hidingPopout.overlay.root.hidden, true, "Show leaves the unused popout hidden")
hidingPopout:Hide()
hidingPopout:SetPoppedOut(true)
expect(hidingPopout.overlay.root.hidden, true, "popping out a hidden panel keeps it hidden")
hidingPopout:Show()
expect(hidingPopout.overlay.root.hidden, false, "Show reveals the popout")
expect(hidingPopout.dock.root.hidden, true, "Show leaves the unused dock hidden")
hidingPopout:Destroy()

-- Panel Close calls onClose and hides the panel, or destroys it with destroyOnClose; Hide
-- does not call onClose.
local panelCloses = 0
local closablePanel = Panel.new(parent, {
    x = 50,
    y = 70,
    width = 260,
    height = 140,
    onClose = function() panelCloses = panelCloses + 1 end,
})
closablePanel:Hide()
expect(panelCloses, 0, "panel Hide does not call onClose")
closablePanel:Show()
closablePanel:Close()
expect(panelCloses, 1, "panel Close calls onClose")
expect(closablePanel.dock.root.hidden, true, "panel Close hides the panel")
closablePanel:Destroy()
local destroyingPanel = Panel.new(parent, {
    x = 50,
    y = 70,
    width = 260,
    height = 140,
    destroyOnClose = true,
})
setAlt(true)
feedback = startDrag(destroyingPanel, destroyingPanel.dock.root, destroyingPanel.dockDragLayer)
destroyingPanel:Close()
expectRemoved(destroyingPanel, feedback, "destroy-on-close panel")

local popout = Panel.new(parent, {
    x = 31,
    y = 48,
    width = 260,
    height = 145,
    popout = true,
    overlayParent = overlayParent,
    popoutX = 130,
    popoutY = 95,
    popoutWidth = 310,
    popoutHeight = 180,
    popoutClickthrough = true,
})
feedback = startDrag(popout, popout.dock.root, popout.dockDragLayer)
popout:SetPoppedOut(true)
expectRemoved(popout, feedback, "switching from dock to popout")
simpleClick(popout, popout.overlay.root, popout.overlayDragLayer)
for _, hook in ipairs({ ui.Hook.ONRELEASE, ui.Hook.ONDRAGCOMPLETE }) do
    feedback = startDrag(popout, popout.overlay.root, popout.overlayDragLayer)
    fire(popout.overlayDragLayer, hook)
    expectRemoved(popout, feedback, "popout release/completion")
end
feedback = startDrag(popout, popout.overlay.root, popout.overlayDragLayer)
setAlt(false)
expectRemoved(popout, feedback, "popout Alt loss")
setAlt(true)
feedback = startDrag(popout, popout.overlay.root, popout.overlayDragLayer)
popout:SetPoppedOut(false)
expectRemoved(popout, feedback, "switching from popout to dock")
popout:SetPoppedOut(true)
feedback = startDrag(popout, popout.overlay.root, popout.overlayDragLayer)
popout:Destroy()
expectRemoved(popout, feedback, "popout Destroy")
expect(next(logicCallbacks), nil, "destroyed panels leave no Alt polling subscription")

-- A window's box may hang past its parent's edges by its transparent strip, so its border sits flush.
local NO_EDGES = { left = 0, top = 0, right = 0, bottom = 0 }
local TITLED_EDGES = { left = 2, top = 0, right = 2, bottom = 2 }
local function exerciseBounds(owner, root, target, bounds, edges)
    edges = edges or NO_EDGES
    local initial = rect(root)
    local parentWidth, parentHeight = bounds.width, bounds.height
    fire(target, ui.Hook.ONCLICK, 12, 9)
    moveFromPress(target, ui.Hook.ONHOLD, 12, 9)
    local currentFeedback = owner.dragFeedback
    local function move(x, y, expectedX, expectedY)
        moveFromPress(target, ui.Hook.ONHOLD, x, y)
        expect(root.x, expectedX, "horizontal movement stays inside the containing area")
        expect(root.y, expectedY, "vertical movement stays inside the containing area")
        expectRect(currentFeedback.active, rect(root), "gold frame follows the clamped surface")
        expectRect(currentFeedback.origin, initial, "clamping preserves the original reference")
    end
    local maxX, maxY = parentWidth - root.width + edges.right, parentHeight - root.height + edges.bottom
    move(-10000, -10000, -edges.left, -edges.top)
    move(10000, -10000, maxX, -edges.top)
    move(-10000, 10000, -edges.left, maxY)
    move(10000, 10000, maxX, maxY)
    move(12, 9, initial.x, initial.y)

    -- Bounds are re-read during the drag, with oversized axes pinned to the leading edge.
    bounds:SetSize(root.width - 20, root.height + 40)
    move(10000, 10000, -edges.left, 40 + edges.bottom)
    bounds:SetSize(root.width + 50, root.height - 20)
    move(10000, 10000, 50 + edges.right, -edges.top)
    bounds:SetSize(root.width, root.height)
    move(-10000, 10000, -edges.left, edges.bottom)
    bounds:SetSize(parentWidth, parentHeight)
    fire(target, ui.Hook.ONRELEASE)
    owner:Destroy()
end

local boundedWindow = Window.new(parent, {
    title = "Bounded window",
    x = -170,
    y = -115,
    xAnchor = 0.5,
    yAnchor = 0.5,
    width = 340,
    height = 230,
})
exerciseBounds(boundedWindow, boundedWindow.root, boundedWindow.titleDrag, parent, TITLED_EDGES)

local boundedPanel = Panel.new(parent, { x = 40, y = 60, width = 270, height = 150 })
setAlt(true)
exerciseBounds(boundedPanel, boundedPanel.root, boundedPanel.dockDragLayer, parent)

local boundedPopout = Panel.new(parent, {
    popout = true,
    poppedOut = true,
    overlayParent = overlayParent,
    popoutX = 100,
    popoutY = 80,
    popoutWidth = 310,
    popoutHeight = 180,
}, true)
exerciseBounds(boundedPopout, boundedPopout.overlay.root, boundedPopout.overlayDragLayer, overlayParent)

-- Relative placement is measured across the available travel, not screen pixels. A titled
-- window's travel includes the strip its box may hang past each edge but the top.
local WINDOW_EDGE = 2
local area = component(nil, "resizing-parent")
area:SetSize(1000, 700)
local centered = Window.new(area, {
    title = "Centered",
    x = -150,
    y = -100 + WINDOW_EDGE / 2,
    xAnchor = 0.5,
    yAnchor = 0.5,
    width = 300,
    height = 200,
})
local edged = Window.new(area, {
    title = "Edge",
    x = 700 + WINDOW_EDGE,
    y = 500 + WINDOW_EDGE,
    width = 300,
    height = 200,
})
edged:Close()
local corner = Panel.new(area, { x = 0, y = 0, width = 250, height = 150 })
local fractional = Panel.new(parent, {
    popout = true,
    overlayParent = area,
    popoutX = 170,
    popoutY = 390,
    popoutWidth = 320,
    popoutHeight = 180,
}, true)
local dockPosition = rect(fractional.dock.root)
setAlt(false)
local otherResizeCalls = 0
area:Subscribe(ui.Hook.ONRESIZE, "consumer", function() otherResizeCalls = otherResizeCalls + 1 end)
local function expectRelativePlacement()
    expect(
        centered.root.x,
        math.floor((area.width - 300 + WINDOW_EDGE * 2) / 2 + 0.5) - WINDOW_EDGE,
        "window stays horizontally centered"
    )
    expect(centered.root.y, math.floor((area.height - 200 + WINDOW_EDGE) / 2 + 0.5), "window stays vertically centered")
    expect(centered.titleDrag.x, centered.root.x, "title handle follows relative placement")
    expect(centered.titleDrag.y, centered.root.y, "title handle stays aligned vertically")
    expect(edged.root.x, area.width - 300 + WINDOW_EDGE, "right edge remains attached")
    expect(edged.root.y, area.height - 200 + WINDOW_EDGE, "bottom edge remains attached")
    expect(corner.root.x, 0, "left edge remains attached")
    expect(corner.root.y, 0, "top edge remains attached")
    expect(
        fractional.overlay.root.x,
        math.floor((area.width - 320) / 4 + 0.5),
        "popout retains quarter-width placement"
    )
    expect(
        fractional.overlay.root.y,
        math.floor((area.height - 180) * 0.75 + 0.5),
        "popout retains three-quarter-height placement"
    )
    expectRect(fractional.dock.root, dockPosition, "flow-managed dock is not repositioned")
end
area:SetSize(1400, 900)
expectRelativePlacement()
area:SetSize(500, 350)
expectRelativePlacement()
expect(edged.root.hidden, true, "relative resize does not reveal closed windows")
expect(fractional.overlay.root.hidden, true, "relative resize does not reveal docked popouts")
expect(corner.dockDragLayer.hidden, true, "resize does not enable Alt input")
expect(centered.dragFeedback, nil, "idle resize does not start drag feedback")

-- Rounding, exact-fit and temporarily undersized viewports must not lose intent.
for _ = 1, 10 do
    area:SetSize(503, 353)
    expectRelativePlacement()
    area:SetSize(1000, 700)
    expectRelativePlacement()
end
-- An exact fit leaves a window only its edge strips to travel; an undersized area pins its box
-- to hang past the leading edges.
for _, size in ipairs({
    { 300, 200, 0, 1, WINDOW_EDGE },
    { 100, 80, -WINDOW_EDGE, 0, -WINDOW_EDGE },
    { 0, 0, -WINDOW_EDGE, 0, -WINDOW_EDGE },
}) do
    area:SetSize(size[1], size[2])
    expect(centered.root.x, size[3], "centered window clamps when no horizontal travel remains")
    expect(centered.root.y, size[4], "centered window clamps when no vertical travel remains")
    expect(edged.root.x, size[5], "edge window clamps in undersized viewport")
    expect(edged.root.width, 300, "containment does not resize the surface")
end
area:SetSize(1000, 700)
expectRelativePlacement()
edged:Show()
fractional:SetPoppedOut(true)
expect(edged.titleDrag.x, 700 + WINDOW_EDGE, "reopened window's handle follows its retained edge")
expect(fractional.overlayDragLayer.x, 170, "popout handle follows retained fractional position")

centered:Destroy()
local callsBeforeDestroy = otherResizeCalls
area:SetSize(500, 350)
expect(edged.root.x, 200 + WINDOW_EDGE, "surviving window retains edge after sibling destruction")
expect(otherResizeCalls, callsBeforeDestroy + 1, "sibling destruction preserves consumer listeners")
edged:Destroy()
corner:Destroy()
fractional:Destroy()
area:SetSize(1000, 700)

-- An untitled window's top keeps the strip too: its top border is the bottom tile flipped. Only
-- resizable untitled windows keep their placement, as they can't be dragged.
local untitled =
    Window.new(area, { x = -150, y = -100, xAnchor = 0.5, yAnchor = 0.5, width = 300, height = 200, resizable = true })
area:SetSize(1400, 900)
expect(
    untitled.root.y,
    math.floor((900 - 200 + WINDOW_EDGE * 2) / 2 + 0.5) - WINDOW_EDGE,
    "an untitled window's vertical travel includes its top strip"
)
area:SetSize(100, 80)
expect(untitled.root.x, -WINDOW_EDGE, "an undersized area pins an untitled window's box past the left edge")
expect(untitled.root.y, -WINDOW_EDGE, "an undersized area pins an untitled window's box past the top edge")
untitled:Destroy()
area:SetSize(1000, 700)

-- Clamp keeps a root within its edge offsets; windows never call it, so check it directly.
do
    local DragBounds = require("src/core/drag_bounds")
    local root = component(area, "clamped")
    root:SetSize(300, 200)
    local edges = { left = 2, top = 0, right = 3, bottom = 4 }
    local moved = {}
    local bounds = DragBounds.new(area, root, function(dx, dy) moved[#moved + 1] = { dx, dy } end, edges)
    root:SetPos(-50, -50)
    bounds:Clamp()
    expect(root.x, -edges.left, "Clamp lets the root hang past the left edge by its offset")
    expect(root.y, -edges.top, "Clamp stops the root at the top edge without an offset there")
    root:SetPos(5000, 5000)
    bounds:Clamp()
    expect(root.x, 1000 - 300 + edges.right, "Clamp lets the root hang past the right edge by its offset")
    expect(root.y, 700 - 200 + edges.bottom, "Clamp lets the root hang past the bottom edge by its offset")
    bounds:Destroy()
    root:Destroy()
end

local function exerciseRelativeDrag(owner, root, target)
    setAlt(true)
    fire(target, ui.Hook.ONCLICK, 12, 9)
    moveFromPress(target, ui.Hook.ONHOLD, 12, 9)
    -- Move from center to a quarter of the available travel on both axes.
    moveFromPress(target, ui.Hook.ONHOLD, -163, -116)
    expect(root.x, 175, "drag establishes a new horizontal relative position")
    expect(root.y, 125, "drag establishes a new vertical relative position")
    local origin = rect(owner.dragFeedback.origin)
    area:SetSize(700, 500)
    expect(root.x, 100, "resize retains dragged quarter-width placement")
    expect(root.y, 75, "resize retains dragged quarter-height placement")
    expectRect(owner.dragFeedback.active, rect(root), "gold frame follows relative resize")
    expectRect(owner.dragFeedback.origin, origin, "white frame retains the drag origin")
    expect(target.x, 0, "relative resize preserves expanded capture")
    moveFromPress(target, ui.Hook.ONHOLD, -163, -116)
    expect(root.x, 100, "stationary pointer does not undo horizontal resize adjustment")
    expect(root.y, 75, "stationary pointer does not undo vertical resize adjustment")
    fire(target, ui.Hook.ONRELEASE)
    expect(target.x, 100, "release restores the corrected hit area")
    area:SetSize(1000, 700)
    expect(root.x, 175, "idle resize retains the most recent drag position")
    expect(root.y, 125, "idle resize retains the most recent vertical drag position")
    owner:Destroy()
end
local relativeWindow = Window.new(area, { title = "Drag", x = 350, y = 250, width = 300, height = 200 })
exerciseRelativeDrag(relativeWindow, relativeWindow.root, relativeWindow.titleDrag)
local relativePanel = Panel.new(area, { x = 350, y = 250, width = 300, height = 200 })
exerciseRelativeDrag(relativePanel, relativePanel.root, relativePanel.dockDragLayer)
local relativePopout = Panel.new(parent, {
    popout = true,
    poppedOut = true,
    overlayParent = area,
    popoutX = 350,
    popoutY = 250,
    popoutWidth = 300,
    popoutHeight = 200,
}, true)
exerciseRelativeDrag(relativePopout, relativePopout.overlay.root, relativePopout.overlayDragLayer)
local callsBeforeTeardown = otherResizeCalls
area:SetSize(400, 250)
expect(otherResizeCalls, callsBeforeTeardown + 1, "teardown leaves consumer resize listeners intact")

-- A popout can start outside the viewport before any drag or resize occurs.
local galleryArea = component(nil, "gallery-area")
galleryArea:SetSize(1000, 700)
local galleryWindow = Window.new(galleryArea, {
    title = "Gallery",
    x = -270,
    y = -200,
    xAnchor = 0.5,
    yAnchor = 0.5,
    width = 540,
    height = 400,
})
local galleryTabs = galleryWindow:AddTabs({ "UI" }, { height = 330 })
local galleryPanel = galleryTabs:GetPage(1):AddPanel({
    popout = true,
    width = 458,
    height = 154,
    popoutX = -764,
    popoutY = -90,
    popoutXAnchor = 0.5,
    popoutYAnchor = 0.5,
})
local dockX, dockY = galleryPanel.dock.root.x, galleryPanel.dock.root.y
galleryPanel:SetPoppedOut(true)
expect(galleryPanel.overlay.root.x, 0, "anchored gallery popout is contained on first reveal")
expect(galleryPanel.overlay.root.y, 260, "initial containment preserves the in-bounds axis")
expect(galleryPanel.overlayDragLayer.x, 0, "initial popout drag target follows the corrected frame")
expect(galleryPanel.dock.root.x, dockX, "popout containment does not move its flow-managed dock")
expect(galleryPanel.dock.root.y, dockY, "popout containment does not move its dock vertically")
galleryPanel:SetPoppedOut(false)
galleryPanel.overlay.root:SetPos(-30, 900)
galleryPanel:SetPoppedOut(true)
expect(galleryPanel.overlay.root.x, 0, "reopening clamps a repositioned hidden popout")
expect(galleryPanel.overlay.root.y, 546, "reopening clamps to the bottom edge")
galleryPanel:SetSize(600, 300)
expect(galleryPanel.overlay.root.y, 400, "growing a popout cannot extend its bottom outside the viewport")
expect(galleryPanel.overlayDragLayer.y, 400, "growing popout keeps the drag target aligned")
galleryWindow:Destroy()

local initiallyOutside = Panel.new(galleryArea, { x = 950, y = 680, width = 200, height = 100 })
expect(initiallyOutside.root.x, 800, "standalone panel starts within the right edge")
expect(initiallyOutside.root.y, 600, "standalone panel starts within the bottom edge")
initiallyOutside:SetSize(450, 300)
expect(initiallyOutside.root.x, 550, "growing standalone panel remains within the right edge")
expect(initiallyOutside.root.y, 400, "growing standalone panel remains within the bottom edge")
expect(initiallyOutside.dockDragLayer.x, 550, "standalone size correction keeps the drag target aligned")
initiallyOutside:Destroy()

-- Native geometry can settle after ONRESIZE, or without another notification.
-- Drive the gallery's real Window -> Tabs -> AddPanel path, then only logic ticks.
local liveArea = component(nil, "live-resize-area")
liveArea:SetSize(1000, 700)
local liveWindow = Window.new(liveArea, { title = "Live gallery", width = 540, height = 400 })
local liveTabs = liveWindow:AddTabs({ "UI" }, { height = 330 })
local livePanel = liveTabs:GetPage(1):AddPanel({
    popout = true,
    poppedOut = true,
    width = 300,
    height = 200,
    popoutX = -150,
    popoutY = -100,
    popoutXAnchor = 0.5,
    popoutYAnchor = 0.5,
})
expect(livePanel.overlayParent, liveArea, "nested gallery popout uses the game-area viewport")
setAlt(false)
local function tickPanels()
    for _, callback in pairs(logicCallbacks) do
        callback()
    end
end
liveArea:EmitResize()
liveArea.width, liveArea.height = 600, 400
tickPanels()
expect(livePanel.overlay.root.x, 150, "logic update contains popout after a late viewport width change")
expect(livePanel.overlay.root.y, 100, "logic update contains popout after a late viewport height change")
expect(livePanel.overlayDragLayer.x, 150, "late resize keeps the popout hit area aligned")
expect(livePanel.overlayDragLayer.hidden, true, "late resize does not require Alt")
expect(livePanel.dragFeedback, nil, "late resize does not require a drag")

-- A later child-layout pass must not undo a previously observed viewport resize.
livePanel.overlay.root:SetPos(650, 450)
tickPanels()
expect(livePanel.overlay.root.x, 150, "later child layout cannot leave the popout outside the viewport")
expect(livePanel.overlay.root.y, 100, "later child layout retains the vertical relative position")
livePanel:SetPoppedOut(false)
liveArea.width, liveArea.height = 1000, 700
tickPanels()
livePanel:SetPoppedOut(true)
expect(livePanel.overlay.root.x, 350, "hidden popout retains relative placement through unnotified growth")
expect(livePanel.overlay.root.y, 250, "hidden popout retains vertical placement through unnotified growth")

setAlt(true)
fire(livePanel.overlayDragLayer, ui.Hook.ONCLICK, 12, 9)
moveFromPress(livePanel.overlayDragLayer, ui.Hook.ONHOLD, 12, 9)
local liveOrigin = rect(livePanel.dragFeedback.origin)
liveArea.width, liveArea.height = 500, 350
tickPanels()
expect(livePanel.overlay.root.x, 100, "active drag responds to viewport shrink without a pointer event")
expect(livePanel.overlay.root.y, 75, "active drag responds to late vertical shrink")
expectRect(livePanel.dragFeedback.active, rect(livePanel.overlay.root), "late resize updates the gold frame")
expectRect(livePanel.dragFeedback.origin, liveOrigin, "late resize preserves the white reference")
moveFromPress(livePanel.overlayDragLayer, ui.Hook.ONHOLD, 12, 9)
expect(livePanel.overlay.root.x, 100, "stationary hold does not undo a polled resize")
expect(livePanel.overlay.root.y, 75, "stationary hold preserves the corrected vertical position")
fire(livePanel.overlayDragLayer, ui.Hook.ONRELEASE)
liveWindow:Destroy()
liveArea.width, liveArea.height = 400, 250
tickPanels()

-- Position callbacks commit a moved drag once, after capture/feedback cleanup.
local function exercisePositionCallback(create, poppedOut)
    local events = {}
    local owner, root, target
    local destroyOnChange = false
    local function onPositionChange(changedOwner, x, y, overlay)
        expect(changedOwner, owner, "position callback receives the PrettyUI owner")
        expect(root.x, x, "callback observes the final horizontal position")
        expect(root.y, y, "callback observes the final vertical position")
        expect(owner.dragFeedback, nil, "drag feedback is removed before notifying")
        expect(target.x, x, "drag hit area is restored before notifying")
        expect(target.y, y, "vertical hit area is restored before notifying")
        expect(overlay, poppedOut, "callback identifies the moved panel surface")
        table.insert(events, { x = x, y = y })
        if destroyOnChange then owner:Destroy() end
    end
    local callbackArea = component(nil, "callback-area")
    callbackArea:SetSize(1000, 700)
    local cleanup
    owner, root, target, cleanup = create(callbackArea, onPositionChange)
    local function begin()
        setAlt(true)
        fire(target, ui.Hook.ONCLICK, 12, 9)
        moveFromPress(target, ui.Hook.ONHOLD, 12, 9)
    end
    expect(#events, 0, "construction does not emit position changes")
    simpleClick(owner, root, target)
    begin()
    fire(target, ui.Hook.ONRELEASE)
    fire(target, ui.Hook.ONDRAGCOMPLETE)
    expect(#events, 0, "clicks and stationary drags do not notify")

    begin()
    moveFromPress(target, ui.Hook.ONHOLD, 49, 32)
    moveFromPress(target, ui.Hook.ONHOLD, 89, 62)
    moveFromPress(target, ui.Hook.ONHOLD, 89, 62)
    expect(#events, 0, "movement does not notify while dragging")
    fire(target, ui.Hook.ONRELEASE)
    expect(#events, 1, "release commits one position change")
    expect(events[1].x, 427, "callback reports final resolved x, not anchor offset")
    expect(events[1].y, 303, "callback reports final resolved y, not anchor offset")
    fire(target, ui.Hook.ONDRAGCOMPLETE)
    expect(#events, 1, "drag completion after release does not notify twice")

    begin()
    local moveHook = poppedOut == nil and ui.Hook.ONHOLD or ui.Hook.ONDRAG
    moveFromPress(target, moveHook, -10000, -10000)
    moveFromPress(target, moveHook, -9999, -9999)
    expect(#events, 1, "clamped movement does not notify while dragging")
    fire(target, ui.Hook.ONDRAGCOMPLETE)
    expect(#events, 2, "drag completion alone commits the position")
    -- poppedOut is nil for a titled window, whose box may hang past each edge but the top.
    expect(events[2].x, poppedOut == nil and -WINDOW_EDGE or 0, "callback reports clamped x")
    expect(events[2].y, 0, "callback reports clamped y")
    fire(target, ui.Hook.ONRELEASE)
    expect(#events, 2, "release after drag completion does not notify twice")
    begin()
    moveFromPress(target, moveHook, -10000, -10000)
    fire(target, ui.Hook.ONRELEASE)
    expect(#events, 2, "a fully clamped drag does not notify")
    callbackArea:SetSize(1200, 800)
    owner:SetSize(320, 220)
    expect(#events, 2, "automatic layout and size changes do not notify")

    begin()
    callbackArea:SetSize(1400, 900)
    fire(target, ui.Hook.ONRELEASE)
    expect(#events, 2, "parent resizing during an unmoved drag does not notify")
    begin()
    moveFromPress(target, ui.Hook.ONHOLD, 49, 32)
    callbackArea:SetSize(1600, 1000)
    expect(#events, 2, "parent resizing during a moved drag does not notify early")
    local finalX, finalY = root.x, root.y
    fire(target, ui.Hook.ONRELEASE)
    expect(#events, 3, "a moved drag commits after parent resize")
    expect(events[3].x, finalX, "completion reports resize-adjusted x")
    expect(events[3].y, finalY, "completion reports resize-adjusted y")

    if poppedOut ~= nil then
        begin()
        moveFromPress(target, moveHook, 49, 32)
        setAlt(false)
        expect(#events, 4, "Alt release commits a panel drag without a pointer event")
        fire(target, ui.Hook.ONRELEASE)
        fire(target, ui.Hook.ONDRAGCOMPLETE)
        setAlt(false)
        expect(#events, 4, "pointer completion and polling do not duplicate Alt release")
        begin()
        moveFromPress(target, moveHook, 49, 32)
        altDown = false
        moveFromPress(target, moveHook, 89, 62)
        expect(#events, 5, "pointer-observed Alt release commits the drag")
        setAlt(false)
        expect(#events, 5, "polling after pointer-observed Alt release does not duplicate")
    end

    local beforeCancel = #events
    begin()
    moveFromPress(target, ui.Hook.ONHOLD, 49, 32)
    if poppedOut == nil then
        owner:Close()
        owner:Show()
    elseif poppedOut then
        owner:SetPoppedOut(false)
        owner:SetPoppedOut(true)
    else
        owner:_StopDrag()
    end
    fire(target, ui.Hook.ONRELEASE)
    expect(#events, beforeCancel, "programmatic cancellation does not notify")

    destroyOnChange = true
    begin()
    moveFromPress(target, ui.Hook.ONHOLD, 49, 32)
    expect(#events, beforeCancel, "destructive callback waits for completion")
    if poppedOut == nil then
        fire(target, ui.Hook.ONRELEASE)
    else
        setAlt(false)
    end
    expect(#events, beforeCancel + 1, "a completion callback may destroy the component")
    expect(root.destroyed, true, "callback destruction releases the moved surface")
    expect(owner.dragFeedback, nil, "callback destruction leaves no drag feedback")
    if cleanup then cleanup() end

    setAlt(true)
    local cancelled, _, cancelTarget, cancelCleanup = create(
        callbackArea,
        function()
            error("destroying an active drag must not notify")
        end
    )
    fire(cancelTarget, ui.Hook.ONCLICK, 12, 9)
    moveFromPress(cancelTarget, ui.Hook.ONHOLD, 12, 9)
    moveFromPress(cancelTarget, ui.Hook.ONHOLD, 49, 32)
    cancelled:Destroy()
    if cancelCleanup then cancelCleanup() end
end

setAlt(true)
exercisePositionCallback(function(callbackArea, onPositionChange)
    local owner = Window.new(callbackArea, {
        title = "Position callback",
        x = -150,
        y = -100,
        xAnchor = 0.5,
        yAnchor = 0.5,
        width = 300,
        height = 200,
        onPositionChange = onPositionChange,
    })
    return owner, owner.root, owner.titleDrag
end, nil)
exercisePositionCallback(function(callbackArea, onPositionChange)
    local owner = Panel.new(callbackArea, {
        x = -150,
        y = -100,
        xAnchor = 0.5,
        yAnchor = 0.5,
        width = 300,
        height = 200,
        onPositionChange = onPositionChange,
    })
    return owner, owner.root, owner.dockDragLayer
end, false)
exercisePositionCallback(function(callbackArea, onPositionChange)
    local host = Window.new(callbackArea, { title = "Panel host" })
    local owner = host:AddPanel({
        popout = true,
        poppedOut = true,
        popoutClickthrough = true,
        popoutX = -150,
        popoutY = -100,
        popoutXAnchor = 0.5,
        popoutYAnchor = 0.5,
        width = 300,
        height = 200,
        onPositionChange = onPositionChange,
    })
    return owner, owner.overlay.root, owner.overlayDragLayer, function() host:Destroy() end
end, true)

local unloadArea = component(nil, "unload-area")
unloadArea:SetSize(1000, 700)
local function unexpectedUnloadCallback()
    error("unloading an active drag must not notify")
end
local unloadWindow = Window.new(unloadArea, {
    title = "Unload",
    onPositionChange = unexpectedUnloadCallback,
})
local unloadPanel = Panel.new(unloadArea, {
    popout = true,
    poppedOut = true,
    onPositionChange = unexpectedUnloadCallback,
})
startDrag(unloadWindow, unloadWindow.root, unloadWindow.titleDrag)
startDrag(unloadPanel, unloadPanel.overlay.root, unloadPanel.overlayDragLayer)
local Components = require("src/core/components")
local DragFeedback = require("src/core/drag_feedback")
local feedbackHost = component(area, "shared-feedback-host")
feedbackHost:SetSize(360, 200)
local autoOwner = Components.new(ui.Layer, feedbackHost, { categoryID = "auto" })
autoOwner:SetSize(90, 65)
local autoFrames = DragFeedback.new(feedbackHost, autoOwner)
expect(autoFrames.origin.parent, feedbackHost, "auto feedback stays beside its logical root")
expect(autoFrames.active.categoryID > 0, true, "auto owner creates a managed final frame")
autoFrames:Destroy()

local autoPhysicalHost = Components.new(ui.Layer, area, { categoryID = "auto" })
autoPhysicalHost:SetSize(360, 200)
local legacyOwner = Components.new(ui.Layer, autoPhysicalHost, {
    _categoryPolicy = "legacy",
})
legacyOwner:SetSize(90, 65)
local legacyFrames = DragFeedback.new(autoPhysicalHost, legacyOwner)
expect(
    legacyFrames.active.categoryID,
    autoPhysicalHost.categoryID,
    "legacy owner overrides an auto physical overlay for the final frame"
)
expect(
    Components.new(ui.Layer, autoPhysicalHost).categoryID > 0,
    true,
    "detached feedback does not relabel the shared auto physical host"
)
legacyFrames:Destroy()
autoOwner:Destroy()
legacyOwner:Destroy()
autoPhysicalHost:Destroy()

Interfaces.unload()
unloadWindow:Destroy()
unloadPanel:Destroy()

print("drag_feedback_test: ok")
