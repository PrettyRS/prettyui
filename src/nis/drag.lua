local Snap = require("src/core/snap")
local NisLayout = require("src/nis/layout")
local DragFeedback = require("src/core/drag_feedback")
local InterfaceMouse = require("src/core/mouse")
local Cursor = require("src/core/cursor")
local NisGroup = require("src/nis/group")
local Persistence = require("src/nis/persistence")
local Native = require("src/nis/native")
local FrameDrag = require("src/nis/native_frame_drag")
local Tooltip = require("src/tooltip")
local NativeInterfaceSettings = require("src/core/native_interface_settings")
local Components = require("src/core/components")
local Lifetime = require("src/core/component_lifetime")
local WorldMap = require("src/core/world_map")
local Trace = require("src/nis/dock_trace")

local NisDrag = {}
local activePanel
local EVENT_ID = "prettyui_nis_panel_drag"

local function nativeAvailable(component)
    return component ~= nil and Lifetime.available(Lifetime.scope(component)) ~= nil
end

local function locked(panel)
    if WorldMap.isSuspended() or panel.locked then return true end
    local native = panel._nisNative or panel._nisNativeTransaction or panel._nisTabPress and panel._nisTabPress.native
    return native and NativeInterfaceSettings.isNativeEditingLocked()
end

local function scaleSetting()
    local option = game and game.options and game.options.InterfaceScale
    return option and option.setting or 100
end

local function pointer(panel, component, x, y)
    local raw = InterfaceMouse.FromRawPosition(Mouse.GetPosition())
    if raw then
        local origin = panel.parent.xyGlobal
        return raw.x - origin.x, raw.y - origin.y
    end
    if component and type(x) == "number" and type(y) == "number" then
        local position = InterfaceMouse.GetPosition(component, x, y)
        if position then return position.x, position.y end
    end
end

local function tabPointer(panel, component, x, y)
    local px, py = pointer(panel, component == panel.dragLayer and component or nil, x, y)
    if px then return px, py end
    if component and type(x) == "number" and type(y) == "number" then
        local origin, parent = component.xyGlobal, panel.parent.xyGlobal
        return origin.x + x - parent.x, origin.y + y - parent.y
    end
end

local function rectLess(a, b)
    if a.x ~= b.x then return a.x < b.x end
    if a.y ~= b.y then return a.y < b.y end
    if a.width ~= b.width then return a.width < b.width end
    return a.height < b.height
end

local function sameRect(a, b)
    return a and b and a.x == b.x and a.y == b.y and a.width == b.width and a.height == b.height
end

-- Normalize before comparing: registry order, duplicate obstacles and fractional
-- changes within the same occupied units must not invalidate the free-space cache.
local function normalizeRects(rects, width, height)
    local count = 0
    for index = 1, #rects do
        local rect = rects[index]
        local left, top = math.max(0, math.floor(rect.x)), math.max(0, math.floor(rect.y))
        local right = math.min(width, math.ceil(rect.x + rect.width))
        local bottom = math.min(height, math.ceil(rect.y + rect.height))
        if rect.width > 0 and rect.height > 0 and right > left and bottom > top then
            count = count + 1
            rects[index], rects[count] = rects[count], rect
            rect.x, rect.y, rect.width, rect.height = left, top, right - left, bottom - top
        end
    end
    for index = #rects, count + 1, -1 do
        rects[index] = nil
    end
    table.sort(rects, rectLess)
    count = 0
    for index = 1, #rects do
        local rect = rects[index]
        if count == 0 or not sameRect(rects[count], rect) then
            count = count + 1
            rects[index], rects[count] = rects[count], rect
        end
    end
    for index = #rects, count + 1, -1 do
        rects[index] = nil
    end
    return count
end

local function collectSpaces(panel, drag, reindex)
    local width, height = math.floor(panel.parent.width), math.floor(panel.parent.height)
    -- The full-viewport plugin host is not a placement obstacle.
    local ok = pcall(
        Snap.collect,
        panel,
        drag.rects,
        true,
        id.Component.TOPLEVEL_V2__PLUGIN_BUILD_LAYER_BOTTOM,
        not reindex and drag.nativeCache or nil
    )
    if not ok then
        drag.spaces = nil
        drag.snapshotValid = false
        return
    end
    local rects = drag.rects
    local count = normalizeRects(rects, width, height)
    local snapshot = drag.snapshot
    local minWidth, minHeight = NisGroup.limits(panel)
    local changed = not drag.snapshotValid
        or #snapshot ~= count
        or drag.parentWidth ~= width
        or drag.parentHeight ~= height
        or drag.minWidth ~= minWidth
        or drag.minHeight ~= minHeight
    if not changed then
        for index, rect in ipairs(rects) do
            if not sameRect(snapshot[index], rect) then
                changed = true
                break
            end
        end
    end
    if changed then
        for index, rect in ipairs(rects) do
            local saved = snapshot[index] or {}
            snapshot[index] = saved
            saved.x, saved.y, saved.width, saved.height = rect.x, rect.y, rect.width, rect.height
        end
        for index = #snapshot, count + 1, -1 do
            snapshot[index] = nil
        end
        drag.parentWidth, drag.parentHeight = width, height
        drag.minWidth, drag.minHeight = minWidth, minHeight
        drag.spaces = NisLayout.spaces(rects, width, height, minWidth, minHeight)
        drag.snapshotValid = true
    end
end

local function contains(rect, x, y)
    return x >= rect.x and x < rect.x + rect.width and y >= rect.y and y < rect.y + rect.height
end

local function nisCandidate(panel, drag)
    local candidate = NisGroup.candidate(panel, drag.pointerX, drag.pointerY)
    local transaction = panel._nisTabTransaction
    if candidate and transaction then
        for _, member in ipairs(transaction.members) do
            if member == candidate and not contains(transaction.tabBounds, drag.pointerX, drag.pointerY) then
                return nil
            end
        end
    end
    return candidate
end

local function nativeCandidate(panel, drag, candidate)
    local nativeTarget = not candidate and Native.candidate(panel, drag.pointerX, drag.pointerY)
    local transaction = panel._nisNativeTransaction
    if nativeTarget and transaction and transaction.tabBounds then
        for _, frame in ipairs(transaction.frames) do
            if
                nativeTarget.spec.frame == frame
                and not contains(transaction.tabBounds, drag.pointerX, drag.pointerY)
            then
                return nil
            end
        end
    end
    return nativeTarget
end

local function placementTarget(panel, drag, candidate, nativeTarget)
    if nativeTarget then return Native.rect(panel, nativeTarget) end
    if candidate then
        local root = candidate.root
        local target = drag.targetRect
        target.x, target.y, target.width, target.height = root.x, root.y, root.width, root.height
        return target
    end
    local minWidth, minHeight, maxWidth, maxHeight = NisGroup.limits(panel)
    local width = math.max(minWidth, math.min(maxWidth or math.huge, drag.width))
    local height = math.max(minHeight, math.min(maxHeight or math.huge, drag.height))
    return drag.spaces
        and NisLayout.fit(
            drag.spaces,
            drag.pointerX,
            drag.pointerY,
            width,
            height,
            drag.gripFractionX,
            drag.gripY,
            maxWidth,
            maxHeight,
            drag.targetRect
        )
end

local function traceRelease(panel, drag, phase, outcome)
    if not Trace.active() then return end
    if not (drag.traceEver or Trace.enabled(panel, drag.nisTarget)) then return end
    drag.traceEver = true
    local group = panel._nisGroup
    local target = drag.nisTarget
    Trace.log(
        phase,
        "action",
        drag.traceCommit and "release" or "cancel",
        "source",
        Trace.panel(panel),
        "pointerX",
        drag.pointerX,
        "pointerY",
        drag.pointerY,
        "target",
        Trace.target(drag),
        "candidate",
        Trace.panel(target),
        "nativeFrame",
        drag.nativeTarget and drag.nativeTarget.spec.frame,
        "active",
        Trace.panel(group and group.active),
        "targetActive",
        Trace.panel(target and target._nisGroup and target._nisGroup.active),
        "tab",
        Trace.panel(drag.tab and drag.tab.member),
        "outcome",
        outcome,
        "sourceStrip",
        Trace.strip(panel),
        "targetStrip",
        Trace.strip(target),
        "activeStrip",
        Trace.strip(group and group.active)
    )
end

local function traceTabRelease(traced, panel, press, phase, commit, x, y, outcome)
    if not traced or not Trace.active() then return end
    if not outcome then outcome = commit == false and "restore" or "reorder" end
    local member = press.member or panel
    local group = member._nisGroup
    Trace.log(
        phase,
        "action",
        commit == false and "cancel" or "release",
        "source",
        Trace.panel(member),
        "owner",
        Trace.panel(press.owner or panel),
        "pointerX",
        press.pressX,
        "pointerY",
        press.pressY,
        "hookX",
        x,
        "hookY",
        y,
        "target",
        press.native and "native-strip" or "group-strip",
        "active",
        Trace.panel(group and group.active),
        "tab",
        Trace.panel(press.tab and press.tab.member),
        "outcome",
        outcome,
        "sourceStrip",
        Trace.strip(member),
        "ownerStrip",
        Trace.strip(press.owner or panel),
        "activeStrip",
        Trace.strip(group and group.active)
    )
end

local function preview(panel, drag)
    local candidate = nisCandidate(panel, drag)
    NisGroup.preview(panel, candidate)
    drag.nisTarget = candidate
    local nativeTarget = nativeCandidate(panel, drag, candidate)
    drag.nativeTarget = nativeTarget
    local target = placementTarget(panel, drag, candidate, nativeTarget)
    drag.target = target
    local feedback = panel.dragFeedback
    local hidden = target == nil
    if feedback.active.hidden ~= hidden then Components.setHidden(feedback.active, hidden) end
    local x = math.floor(drag.pointerX - drag.gripFractionX * drag.width + 0.5)
    local y = math.floor(drag.pointerY - drag.gripY + 0.5)
    if candidate or nativeTarget then
        -- The tab preview marks the docking destination; the outline follows the dragged panel.
        feedback:SetTargetRect(x, y, drag.width, drag.height)
    elseif target then
        feedback:SetTargetRect(target.x, target.y, target.width, target.height)
    end
    if panel.root.x ~= x or panel.root.y ~= y then
        panel.root:SetPos(x, y)
        panel:_SyncOverlays(panel.root.hidden == true)
        drag.capture:MoveToFront()
    end
    if drag.raisedTarget ~= candidate then
        drag.raisedTarget = candidate
        if candidate then
            candidate.root:MoveToFront()
        else
            panel.root:MoveToFront()
        end
        if candidate then
            candidate._nisTabs:Sync(false)
        else
            panel._nisTabs:Sync(false)
        end
        feedback.origin:MoveToFront()
        feedback.active:MoveToFront()
        drag.capture:MoveToFront()
    end
    local nativeChrome, insertion = Native.preview(panel, nativeTarget, drag.pointerX)
    drag.nativeInsertion = insertion
    -- Only a displayed incoming tab replaces the dragged body. Free placement,
    -- including an invalid drop position, keeps the original-size body visible.
    local previewHidden = nativeChrome ~= nil or candidate ~= nil and candidate._nisTabs.root.hidden ~= true
    local visibilityChanged = drag.previewHidden ~= previewHidden
    if visibilityChanged then
        drag.previewHidden = previewHidden
        Components.setHidden(panel.root, previewHidden or drag.sourceHidden)
        panel:_SyncOverlays(panel.root.hidden == true)
    end
    if nativeChrome or visibilityChanged then
        feedback.origin:MoveToFront()
        feedback.active:MoveToFront()
        drag.capture:MoveToFront()
    end
end

local function unsubscribe(panel)
    if activePanel ~= panel then return end
    activePanel = nil
    Event.Logic.Unsubscribe(EVENT_ID)
    Event.KeyDown.Unsubscribe(EVENT_ID)
    Event.WindowFocusChanged.Unsubscribe(EVENT_ID)
end

local function subscribe(panel, onLogic)
    activePanel = panel
    local ok, problem = pcall(function()
        Event.Logic.Subscribe(EVENT_ID, onLogic)
        Event.KeyDown.Subscribe(EVENT_ID, function(event)
            if event.gameKey == GameKey.ESCAPE then panel:_CancelDrag() end
        end)
        Event.WindowFocusChanged.Subscribe(EVENT_ID, function(event)
            if event.hasFocus == false then panel:_CancelDrag() end
        end)
    end)
    if ok then return end
    pcall(panel._CancelDrag, panel)
    pcall(function() Event.Logic.Unsubscribe(EVENT_ID) end)
    pcall(function() Event.KeyDown.Unsubscribe(EVENT_ID) end)
    pcall(function() Event.WindowFocusChanged.Unsubscribe(EVENT_ID) end)
    if activePanel == panel then activePanel = nil end
    error(problem, 0)
end

local function settleDrop(panel, drag, loaded, target, nisTarget)
    if not loaded then
        panel._nisTabTransaction = nil
        panel._nisNativeTransaction = nil
        return "unloaded"
    end
    local outcome
    if
        target
        and drag.nativeTarget
        and Native.dock(panel, drag.nativeTarget, panel._nisNativeTransaction and panel._nisNativeTransaction.free or {
            x = drag.x,
            y = drag.y,
            width = drag.width,
            height = drag.height,
        }, drag.nativeInsertion)
    then
        panel._nisTabTransaction = nil
        panel._nisNativeTransaction = nil
        outcome = "native-dock"
    elseif nisTarget and NisGroup.dock(panel, nisTarget, false) then
        if drag.tab then NisGroup.reorder(panel, drag.pointerX) end
        panel._nisTabTransaction = nil
        panel._nisNativeTransaction = nil
        outcome = "group-dock"
    elseif target and not nisTarget and not drag.nativeTarget then
        NisGroup.apply(panel, target.x, target.y, target.width, target.height)
        if panel._nisTabTransaction then
            Persistence.detach(panel)
            panel._nisTabTransaction = nil
        end
        if panel._nisNativeTransaction then
            Persistence.detach(panel)
            panel._nisNativeTransaction = nil
        end
        outcome = "free-placement"
    else
        NisGroup.apply(panel, drag.x, drag.y, drag.width, drag.height)
        if panel._nisTabTransaction then
            NisGroup.restore(panel._nisTabTransaction)
            panel._nisTabTransaction = nil
        end
        if panel._nisNativeTransaction then
            Native.restore(panel, panel._nisNativeTransaction)
            panel._nisNativeTransaction = nil
        end
        outcome = "restore"
    end
    return outcome
end

local function beginTabCapture(panel, press, px, py)
    if math.max(math.abs(px - press.pressX), math.abs(py - press.pressY)) < 4 then return false end
    if press.savedDock and Native.contains(panel, px, py) then return false end
    press.dragging = true
    if press.tab then
        press.tab.retained = true
        if press.tab.tooltipAttachment then press.tab.tooltipAttachment:Hide() end
    end
    panel.dragFeedback = DragFeedback.new(panel.parent, panel.root, press.source)
    InterfaceMouse.BeginCapture(press.component)
    press.component:SetPos(0, 0)
    press.component:SetSize(0, 0, 1, 1)
    return true
end

function NisDrag.install(NisPanel)
    function NisPanel:_CheckDragEnvironment()
        local drag = self.dragState or self._nisTabPress
        if not drag then return false end
        if WorldMap.isSuspended() then return true end
        if not nativeAvailable(self.root) then
            self:Destroy()
            return true
        end
        if locked(self) then
            self:_CancelDrag()
            return true
        end
        local origin = self.parent.xyGlobal
        if
            self.parent.width ~= drag.viewportWidth
            or self.parent.height ~= drag.viewportHeight
            or origin.x ~= drag.parentX
            or origin.y ~= drag.parentY
            or scaleSetting() ~= drag.scale
        then
            self:_CancelDrag()
            self.dragBounds:Clamp()
            return true
        end
        return false
    end

    function NisPanel:_BeginDrag(component, x, y, gripX, gripY, retainExpanded)
        if
            locked(self)
            or self.root == nil
            or not nativeAvailable(self.root)
            or self.root.hidden
            or self.root.visibleGlobal == false
        then
            return true
        end
        if not retainExpanded then InterfaceMouse.CalibrateFromHook(component, x, y) end
        local px, py = pointer(self, component, x, y)
        if px == nil then return false end
        local root = self.root
        if
            component == self.dragLayer
            and not retainExpanded
            and (
                px < root.x
                or px >= root.x + self:_HeaderDragWidth()
                or py < root.y
                or py >= root.y + self:_HeaderHeight()
            )
        then
            return false
        end
        if activePanel then activePanel:_CancelDrag() end
        if self.resize then self.resize:Cancel() end
        InterfaceMouse.BeginCapture(component)
        local origin = self.parent.xyGlobal
        self.dragState = {
            x = root.x,
            y = root.y,
            width = root.width,
            height = root.height,
            sourceHidden = root.hidden == true,
            capture = component,
            gripFractionX = (gripX or x) / root.width,
            gripY = gripY or y,
            pressX = px,
            pressY = py,
            pointerX = px,
            pointerY = py,
            viewportWidth = self.parent.width,
            viewportHeight = self.parent.height,
            parentX = origin.x,
            parentY = origin.y,
            scale = scaleSetting(),
            captureExpanded = retainExpanded == true,
            rects = {},
            snapshot = {},
            nativeCache = {},
            targetRect = {},
        }
        root:MoveToFront()
        component:MoveToFront()
        self:_SyncOverlays(false)
        subscribe(self, function()
            if self:_CheckDragEnvironment() then return end
            local drag = self.dragState
            if not drag then return end
            local pxNow, pyNow = pointer(self)
            if pxNow then
                drag.pointerX, drag.pointerY = pxNow, pyNow
            end
            if not drag.moved then
                self:_MoveDrag()
            else
                collectSpaces(self, drag)
                preview(self, drag)
            end
        end)
        return false
    end

    function NisPanel:_MoveDrag(component, x, y)
        if not self.dragState or self:_CheckDragEnvironment() then return false end
        local drag = self.dragState
        local px, py = pointer(self, component, x, y)
        if px then
            drag.pointerX, drag.pointerY = px, py
        end
        if not drag.moved then
            if drag.pointerX == drag.pressX and drag.pointerY == drag.pressY then return false end
            -- Snapshot the source rectangle before moving the panel.
            self.dragFeedback = self.dragFeedback or DragFeedback.new(self.parent, self.root)
            drag.moved = true
            drag.captureExpanded = true
            local capture = drag.capture
            InterfaceMouse.EndCapture(capture)
            capture:SetPos(0, 0)
            capture:SetSize(0, 0, 1, 1)
            InterfaceMouse.BeginCapture(capture)
            drag.previewHidden = false
            if self.content then Tooltip.hideContextTooltips(self.content) end
            self:_SyncOverlays(false)
            self.dragFeedback.origin:MoveToFront()
            self.dragFeedback.active:MoveToFront()
            capture:MoveToFront()
            collectSpaces(self, drag)
        end
        preview(self, drag)
        return false
    end

    function NisPanel:_StopDrag(commit, component, x, y)
        local drag = self.dragState
        if not drag then return false end
        if commit and self:_CheckDragEnvironment() then return false end
        drag.traceCommit = commit
        traceRelease(self, drag, "release-before-validation", "pending")
        local loaded = nativeAvailable(self.root)
        if loaded and commit and drag.moved then
            local px, py = pointer(self, component, x, y)
            if px then
                drag.pointerX, drag.pointerY = px, py
            end
            -- A drop always checks the complete current native topology.
            collectSpaces(self, drag, true)
            preview(self, drag)
        end
        traceRelease(self, drag, "release-after-validation", loaded and "validated" or "unloaded")
        self.dragState = nil
        unsubscribe(self)
        InterfaceMouse.EndCapture(drag.capture)
        if loaded and drag.previewHidden then Components.setHidden(self.root, drag.sourceHidden) end
        -- Retained tab capture survives source teardown until commit/rollback.
        local target = loaded and commit and drag.moved and drag.target
        local nisTarget = target and drag.nisTarget
        NisGroup.clearPreview(self)
        Native.clearPreview(self)
        local outcome = settleDrop(self, drag, loaded, target, nisTarget)
        if drag.tab then drag.tab:Release() end
        if self.dragFeedback then
            self.dragFeedback:Destroy()
            self.dragFeedback = nil
        end
        if nativeAvailable(self.root) then
            if self._nisNative then
                -- The native-tab transaction is settled above. Save its final
                -- membership/selection now; intermediate docking skips it.
                Native.sync(self)
                self:_SyncOverlays(self.root.hidden == true)
            else
                self.root:MoveToFront()
                self:_SyncOverlays(self.root.hidden == true)
            end
        end
        if nativeAvailable(self.root) then
            if self._nisGroup then
                NisGroup.notify(self)
            else
                self:_NotifyBoundsChange()
            end
            self:_SyncDragLayer()
        end
        traceRelease(self, drag, "release-after-settlement", commit and outcome or "cancel")
        if not nativeAvailable(self.root) then self:Destroy() end
        return false
    end

    function NisPanel:_CancelDrag()
        if self._nisTabPress then return self:_StopNisTabDrag(nil, nil, nil, false) end
        return self:_StopDrag(false)
    end

    function NisPanel:_BeginNativeTabDrag(component, x, y, tab)
        if locked(self) or not self._nisNative then return false end
        if activePanel then activePanel:_CancelDrag() end
        InterfaceMouse.CalibrateFromHook(component, x, y)
        local px, py = tabPointer(self, component, x, y)
        if not px then return false end
        local snapshot = Native.snapshot(self)
        local source = snapshot and Native.rect(self, snapshot.frame)
        if not source then return false end
        local origin = self.parent.xyGlobal
        self._nisTabPress = {
            native = true,
            savedDock = tab and tab.native and Native.remember(self),
            component = component,
            tab = tab,
            snapshot = snapshot,
            source = source,
            pressX = px,
            pressY = py,
            gripX = px - component.x + (tab and tab.clipOffset or 0),
            viewportWidth = self.parent.width,
            viewportHeight = self.parent.height,
            parentX = origin.x,
            parentY = origin.y,
            scale = scaleSetting(),
        }
        if tab then tab.dragOwner = self end
        subscribe(self, function()
            if self:_CheckDragEnvironment() then return end
            if tab and not tab.hit then return self:_CancelDrag() end
            if self._nisTabPress and self._nisTabPress.dragging then self:_MoveNativeTabDrag() end
        end)
        return false
    end

    function NisPanel:_MoveNativeTabDrag(component, x, y, final)
        local press = self._nisTabPress
        if not press then
            if self.dragState then return self:_MoveDrag(component, x, y) end
            return false
        end
        if not press.native or self:_CheckDragEnvironment() then return false end
        if not self._nisNative and not press.framePosition then return self:_StopNativeTabDrag(nil, nil, nil, false) end
        local px, py = tabPointer(self, component, x, y)
        if not px then return false end
        if not press.dragging and not beginTabCapture(self, press, px, py) then return false end
        if press.savedDock then
            local ok, moved = pcall(FrameDrag.move, self, press, px, py, final)
            if not ok or not moved then return self:_StopNativeTabDrag(nil, nil, nil, false) end
            return false
        end
        if Native.contains(self, px, py) then
            Native.reorder(self, px, press.gripX)
            local source, feedback = press.source, self.dragFeedback
            feedback:SetTargetRect(
                math.floor(source.x + px - press.pressX + 0.5),
                math.floor(source.y + py - press.pressY + 0.5),
                source.width,
                source.height
            )
            feedback.origin:MoveToFront()
            feedback.active:MoveToFront()
            press.component:MoveToFront()
            return false
        end
        local capture = press.component
        if press.tab then press.tab.retained = true end
        self._nisTabPress = nil
        unsubscribe(self)
        self._nisNativeTransaction = press.snapshot
        Native.finishTabDrag(self)
        Native.detach(self)
        if self._destroyed or not self.root then
            self._nisNativeTransaction = nil
            if self.dragFeedback then
                self.dragFeedback:Destroy()
                self.dragFeedback = nil
            end
            if press.tab then press.tab:Release() end
            return false
        end
        if self._nisNative then
            self._nisNativeTransaction = nil
            if self.dragFeedback then
                self.dragFeedback:Destroy()
                self.dragFeedback = nil
            end
            if press.tab then
                press.tab.retained, press.tab.dragOwner = nil, nil
            end
            return false
        end
        Components.setHidden(capture, false)
        capture.enabled = true
        capture:SetPos(0, 0)
        capture:SetSize(0, 0, 1, 1)
        Cursor.apply(capture, config.Cursor.TOPLEVEL_V2_MOVE, true)
        local source = press.source
        self:_ApplyRect(source.x, source.y, source.width, source.height)
        self:_BeginDrag(capture, press.pressX, press.pressY, press.pressX - source.x, press.pressY - source.y, true)
        if self.dragState then
            self.dragState.tab = press.tab
            self.dragState.pressX, self.dragState.pressY = press.pressX, press.pressY
            self.dragState.pointerX, self.dragState.pointerY = px, py
            self:_MoveDrag()
        else
            Native.restore(self, press.snapshot)
            self._nisNativeTransaction = nil
            if self.dragFeedback then
                self.dragFeedback:Destroy()
                self.dragFeedback = nil
            end
            if press.tab then press.tab:Release() end
        end
        return false
    end

    function NisPanel:_StopNativeTabDrag(component, x, y, commit)
        local press = self._nisTabPress
        if WorldMap.isSuspended() and commit ~= false then return false end
        if not press then return self:_StopDrag(commit ~= false, component, x, y) end
        if not press.native then return false end
        local traced = Trace.enabled(self)
        traceTabRelease(traced, self, press, "tab-release-before", commit, x, y, "pending")
        -- A quick native tab pull may leave the small hit area before the
        -- first hold event. Still check the release against the press point.
        if commit ~= false and component then
            self:_MoveNativeTabDrag(component, x, y, true)
            if self.dragState then
                traceTabRelease(traced, self, press, "tab-release-after", commit, x, y, "handoff")
                return self:_StopDrag(true, component, x, y)
            end
            if self._nisTabPress ~= press then
                traceTabRelease(traced, self, press, "tab-release-after", commit, x, y, "interrupted")
                return false
            end
        end
        self._nisTabPress = nil
        unsubscribe(self)
        InterfaceMouse.EndCapture(press.component)
        if self.dragFeedback then
            self.dragFeedback:Destroy()
            self.dragFeedback = nil
        end
        if press.framePosition and not self._nisNative then
            FrameDrag.finish(self, press, commit ~= false)
            return false
        end
        if self._nisNative then
            if nativeAvailable(self.root) then
                Native.finishTabDrag(self, commit == false and press.snapshot or nil)
            else
                Native.detach(self)
            end
        end
        if press.dragging and press.tab then
            press.tab.retained = nil
            if nativeAvailable(self.root) then
                if nativeAvailable(press.component) then press.component:SetSize(40, 28) end
                Native.sync(self)
            else
                press.tab:Release()
            end
        end
        if press.tab then press.tab.dragOwner = nil end
        traceTabRelease(traced, self, press, "tab-release-after", commit, x, y)
        if not nativeAvailable(self.root) then self:Destroy() end
        return false
    end

    function NisPanel:_SelectNisTab(member)
        if member and member._nisGroup == self._nisGroup then NisGroup.select(member) end
    end

    function NisPanel:_BeginNisTabDrag(member, component, x, y, tab)
        if
            not member
            or not member._nisGroup
            or member._nisGroup ~= self._nisGroup
            or locked(member)
            or self.locked
            or not nativeAvailable(member.root)
        then
            return false
        end
        if activePanel then activePanel:_CancelDrag() end
        InterfaceMouse.CalibrateFromHook(component, x, y)
        local px, py = tabPointer(self, component, x, y)
        if not px then return false end
        local origin = member.parent.xyGlobal
        local press = {
            owner = self,
            member = member,
            component = component,
            snapshot = NisGroup.snapshot(member),
            pressX = px,
            pressY = py,
            gripX = px - component.x,
            viewportWidth = member.parent.width,
            viewportHeight = member.parent.height,
            parentX = origin.x,
            parentY = origin.y,
            scale = scaleSetting(),
            tab = tab,
        }
        press.snapshot.tabBounds = {
            x = member.root.x + 4,
            y = member.root.y + member:_HeaderHeight() + 4,
            width = math.min(member.root.width - 8, #press.snapshot.members * 40),
            height = 28,
        }
        member._nisTabPress = press
        self._nisTabPress = press
        if tab then tab.dragOwner = member end
        subscribe(member, function()
            if member._nisTabPress ~= press then return end
            if member:_CheckDragEnvironment() then return end
            -- Poll only an established drag, never a click awaiting release.
            if press.dragging then member:_MoveNisTabDrag() end
            if press.dragging then member._nisTabs:StepDrag() end
        end)
        return false
    end

    function NisPanel:_MoveNisTabDrag(component, x, y)
        local press = self._nisTabPress
        if not press then
            if self.dragState and self.dragState.capture == component then
                return self:_MoveDrag(component, x, y)
            end
            return false
        end
        local member = press.member
        if member:_CheckDragEnvironment() then return false end
        if not member._nisGroup or locked(member) then
            member:_CancelDrag()
            return false
        end
        local px, py = tabPointer(member, component, x, y)
        if not px then return false end
        local capture = press.component
        if not press.dragging then
            if math.max(math.abs(px - press.pressX), math.abs(py - press.pressY)) < 4 then return false end
            press.dragging = true
            if press.tab then
                press.tab.retained = true
                if press.tab.tooltipAttachment then press.tab.tooltipAttachment:Hide() end
            end
            member.dragFeedback = DragFeedback.new(member.parent, member.root)
            capture:SetPos(0, 0)
            capture:SetSize(0, 0, 1, 1)
            InterfaceMouse.BeginCapture(capture)
        end
        if member._nisTabs:ContainsDrag(px, py) then
            member._nisTabs:SetDrag(member, px, press.gripX)
            NisGroup.reorder(member, px)
            local gripY = math.max(6, math.floor(member:_HeaderHeight() / 2))
            local feedback = member.dragFeedback
            feedback:SetTargetRect(
                math.floor(px - member.root.width / 2 + 0.5),
                math.floor(py - gripY + 0.5),
                member.root.width,
                member.root.height
            )
            feedback.origin:MoveToFront()
            feedback.active:MoveToFront()
            capture:MoveToFront()
            return false
        end
        member._nisTabPress, press.owner._nisTabPress = nil, nil
        unsubscribe(member)
        member._nisTabs:FinishDrag()
        NisGroup.undock(member)
        member._nisTabTransaction = press.snapshot
        Cursor.apply(capture, config.Cursor.TOPLEVEL_V2_MOVE, true)
        local gripY = math.max(6, math.floor(member:_HeaderHeight() / 2))
        member:_BeginDrag(capture, press.pressX, press.pressY, member.root.width / 2, gripY, true)
        if member.dragState then
            member.dragState.tab = press.tab
            member.dragState.pressX, member.dragState.pressY = press.pressX, press.pressY
            member.dragState.pointerX, member.dragState.pointerY = px, py
            member:_MoveDrag()
        else
            NisGroup.restore(member._nisTabTransaction)
            member._nisTabTransaction = nil
            if member.dragFeedback then
                member.dragFeedback:Destroy()
                member.dragFeedback = nil
            end
            if press.tab then press.tab:Release() end
        end
        return false
    end

    function NisPanel:_StopNisTabDrag(component, x, y, commit)
        local press = self._nisTabPress
        if WorldMap.isSuspended() and commit ~= false then return false end
        if self._nisTabPress and self._nisTabPress.native then
            return self:_StopNativeTabDrag(component, x, y, commit)
        end
        if not press then
            if self.dragState and self.dragState.capture == component then
                return self:_StopDrag(commit ~= false, component, x, y)
            end
            return false
        end
        local member = press.member
        local traced = Trace.enabled(member, press.owner)
        traceTabRelease(traced, member, press, "tab-release-before", commit, x, y, "pending")
        if press.dragging and commit ~= false and component then
            member:_MoveNisTabDrag(component, x, y)
            if member.dragState then
                traceTabRelease(traced, member, press, "tab-release-after", commit, x, y, "handoff")
                return member:_StopDrag(true, component, x, y)
            end
            if member._nisTabPress ~= press then
                traceTabRelease(traced, member, press, "tab-release-after", commit, x, y, "interrupted")
                return false
            end
        end
        member._nisTabPress, press.owner._nisTabPress = nil, nil
        unsubscribe(member)
        InterfaceMouse.EndCapture(press.component)
        member._nisTabs:FinishDrag()
        if press.dragging then
            if press.tab then press.tab:Release() end
        elseif press.tab then
            press.tab.dragOwner = nil
        end
        if member.dragFeedback then
            member.dragFeedback:Destroy()
            member.dragFeedback = nil
        end
        if nativeAvailable(member.root) then
            if commit == false and press.snapshot then
                if press.dragging then
                    NisGroup.restore(press.snapshot)
                else
                    NisGroup.select(press.snapshot.active)
                end
            end
            local group = member._nisGroup
            if group then group.active._nisTabs:Refresh(group.members, group.active) end
            if group then NisGroup.notify(member) end
            member:_SyncOverlays(member.root.hidden == true)
        end
        traceTabRelease(traced, member, press, "tab-release-after", commit, x, y)
        if not nativeAvailable(member.root) then member:Destroy() end
        return false
    end
end

return NisDrag
