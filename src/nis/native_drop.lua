-- Observe client-owned window moves without adding drag hooks to native
-- controls. Only a drop on a PrettyUI header or tab strip changes membership.
local MousePosition = require("src/core/mouse")
local Settings = require("src/core/native_interface_settings")
local WorldMap = require("src/core/world_map")
local Group = require("src/nis/group")
local Feedback = require("src/core/drag_feedback")

local NativeDrop = {}
local EVENT = "prettyui_nis_native_drop"
local HEADER_HEIGHT = 16
local RELEASE_TICKS = 4

local function editing()
    return not WorldMap.isSuspended() and not Settings.isClassicUI() and not Settings.isNativeEditingLocked()
end

local function destination(frame, panel)
    local area, root = panel.parent, panel.root
    return math.max(0, math.min(root.x, area.width - frame.width)),
        math.max(0, math.min(root.y, area.height - frame.height))
end

local function relocate(frame, panel)
    local x, y = destination(frame, panel)
    local pos = frame.position
    local old = { pos.x, pos.y, pos.xParentPc, pos.yParentPc, pos.xSelfPc, pos.ySelfPc }
    local function restore() frame:SetPos(table.unpack(old)) end
    local dx, dy = x - frame.x, y - frame.y
    if dx ~= 0 or dy ~= 0 then
        local ok = pcall(function() frame:SetPos(old[1] + dx, old[2] + dy, table.unpack(old, 3)) end)
        if not ok or frame.x ~= x or frame.y ~= y then
            restore()
            return nil
        end
    end
    return restore
end

function NativeDrop.new(Host, dock, warn)
    local Drops = {}
    local watched = setmetatable({}, { __mode = "k" })
    local listening, gesture, lastFailure, lastHeader, candidates

    -- The client paints the starting and final rectangles in LAYOUT_AIDS,
    -- outside GAME_AREA. These can outlive the click on the header itself.
    local function layoutGuide(packed)
        local guide = Host.component(packed)
        if guide and guide.visibleGlobal and guide.width > 0 and guide.height > 0 then return guide end
    end

    local function guides(area)
        local origin = layoutGuide(id.Component.TOPLEVEL_V2__LAYOUT_GUIDE_2)
        if not origin then return nil, layoutGuide(id.Component.TOPLEVEL_V2__LAYOUT_GUIDE) ~= nil end
        local at, base = origin.xyGlobal, area.xyGlobal
        return { x = at.x - base.x, y = at.y - base.y, width = origin.width, height = origin.height }, true
    end

    local function matches(rect, guide)
        return guide
            and rect
            and math.abs(rect.x - guide.x) <= 1
            and math.abs(rect.y - guide.y) <= 1
            and math.abs(rect.width - guide.width) <= 2
            and math.abs(rect.height - guide.height) <= 2
    end

    -- Only a transient layout or page rebuild warrants retrying the release.
    -- The second return value signals that the client needs another tick.
    local function source(frame, area, previewing)
        local packed = (frame.interfaceID << 16) | frame.staticID
        local spec = Host.specByID[packed]
        if not spec or not Host.same(frame.parent, area) or not frame.visibleGlobal then return nil end
        local host = Host.capture(spec, area, previewing)
        if not host then return nil, true end
        if Host.frameGroup(host) or host.previewIncoming then return nil end
        -- During a native move the client can temporarily hide the page or
        -- rebuild its wrapper. Check the full page before changing membership.
        if previewing or host.grouped or Host.nativeRootsFor(host) then return host end
        return nil, true
    end

    function Drops.target(frame, area, x, y)
        local target = Group.nativeTarget(area, x, y)
        if target and source(frame, area) then return target, destination(frame, target) end
    end

    function Drops.commit(frame, panel, x, y)
        if not editing() or Group.nativeTarget(panel.parent, x, y) ~= panel then return false end
        local host, retry = source(frame, panel.parent, false)
        if not host then return false, retry end
        local restore = relocate(frame, panel)
        if not restore then return false end
        local ok, attached = pcall(dock, panel, frame, nil, { index = 1, beforeNative = 0, selectNative = true })
        if not ok or not attached then restore() end
        if not ok then error(attached, 0) end
        return attached
    end

    local function clearPreview()
        if gesture and gesture.feedback then
            gesture.feedback:Destroy()
            gesture.feedback, gesture.target = nil, nil
        end
    end

    local function cancel()
        if candidates then candidates.cancelled = true end
        if gesture then gesture.cancelled = true end
        clearPreview()
    end

    local function preview(frame, target)
        if target ~= gesture.target then
            clearPreview()
            if not target then return end
            gesture.feedback = Feedback.newFinal(target.parent, target.root)
            gesture.target = target
        end
        if target then
            local x, y = destination(frame, target)
            gesture.feedback:SetTargetRect(x, y, frame.width, frame.height)
            gesture.feedback.active:MoveToFront()
        end
    end

    -- The drag handle may be the frame, its border, or a child of the header.
    -- Restrict traversal to the frame under the initial press and never walk
    -- native content or the client's tab buttons.
    local function held(frame, spec)
        local pressed = false
        local function check(part, shown)
            if shown == false then return false end
            local drag = part.dragConfig.draggedComponent
            if part.isClicked or Host.same(drag, frame) or Host.same(drag, part) then
                pressed = true
                return true
            end
            return false
        end
        if check(frame) or Host.same(frame.parent.dragConfig.draggedComponent, frame) then return true end
        frame:IterateDynamicComponents(check)
        if not pressed then
            frame:IterateStaticComponents(function(part, shown)
                local packed = (part.interfaceID << 16) | part.staticID
                if
                    shown == false
                    or part.y >= HEADER_HEIGHT
                    or packed == spec.CONTENT
                    or packed == spec.TABS
                    or packed == spec.SCROLL
                then
                    return false
                end
                if not check(part) then part:IterateDynamicComponents(check) end
                return pressed
            end)
        end
        return pressed
    end

    local function sample(spec, frame, area, x, y)
        return {
            spec = spec,
            pressX = x,
            pressY = y,
            x = frame.x,
            y = frame.y,
            width = frame.width,
            height = frame.height,
            areaWidth = area.width,
            areaHeight = area.height,
        }
    end

    local function onHeader(frame, x, y)
        return x >= frame.x and x < frame.x + frame.width and y >= frame.y and y < frame.y + HEADER_HEIGHT
    end

    local function start(press, aligned)
        clearPreview()
        gesture, lastHeader = press, nil
        gesture.unaligned = not aligned
    end

    local function beginPress(area, x, y)
        local previous = lastHeader
        lastHeader = nil
        local dragged = area.dragConfig.draggedComponent
        area:IterateStaticComponents(function(frame, shown)
            if shown == false or not frame.visibleGlobal then return false end
            local spec = Host.specByID[(frame.interfaceID << 16) | frame.staticID]
            if not spec then return false end
            local header = onHeader(frame, x, y)
            if
                not header
                and not Host.same(dragged, frame)
                and not Host.same(frame.dragConfig.draggedComponent, frame)
            then
                return false
            end
            if Host.frameGroup({ key = Host.identity(frame) }) then return false end
            if not held(frame, spec) then
                if header then lastHeader = sample(spec, frame, area, x, y) end
                return false
            end
            local prior = previous and previous.spec == spec and previous
            start(prior or sample(spec, frame, area, x, y), prior or header)
            return true
        end)
    end

    -- The starting rectangle plus a known press identifies a window even
    -- when the client has already translated it or cleared the click flag.
    local function guideRank(frame, spec, prior, origin, header)
        if not origin then return prior and 1 end
        if math.abs(frame.width - origin.width) > 2 or math.abs(frame.height - origin.height) > 2 then return end
        -- A click and a guide need not be visible on the same Logic tick.
        -- If the first sample is inconclusive, keep only coordinates and
        -- require the frame under the pointer to actually translate.
        local first = candidates[spec]
        if not first then
            candidates[spec] = { x = frame.x, y = frame.y }
        elseif header and math.max(math.abs(frame.x - first.x), math.abs(frame.y - first.y)) >= 4 then
            return 6
        end
        if matches(prior, origin) then return 5 end
        if frame.isClicked and header then return 4 end
        if frame.isClicked or header and frame.dragConfig.draggedComponent then return 3 end
        if matches(frame, origin) then return 2 end
        if frame.dragConfig.draggedComponent or prior and header and (frame.x ~= prior.x or frame.y ~= prior.y) then
            return 1
        end
    end

    -- Resolve the source directly, just as when docking in the opposite
    -- direction. GAME_AREA traversal can miss the client-owned drag. Recheck
    -- a provisional press once when guides appear, then follow that frame.
    local function guideSource(area, x, y, origin, previous)
        local best, rank, tied
        for packed, spec in pairs(Host.specByID) do
            local frame = Host.component(packed)
            if frame and frame.visibleGlobal and Host.same(frame.parent, area) then
                local prior = previous and previous.spec == spec and previous
                local value = guideRank(frame, spec, prior, origin, onHeader(frame, x, y))
                if value and (not rank or value > rank) then
                    best, rank, tied = spec, value, false
                elseif value and value == rank then
                    tied = true
                end
            end
        end
        if not tied then return best end
    end

    local function beginGuided(area, x, y, origin)
        if candidates and candidates.cancelled then return false end
        candidates = candidates or {}
        local previous = gesture or lastHeader
        local best = guideSource(area, x, y, origin, previous)
        if not best then return false end
        candidates = nil
        local frame = Host.component(best.frame)
        if Host.frameGroup({ key = Host.identity(frame) }) then return false end
        local prior = previous and previous.spec == best and previous
        local press = prior or sample(best, frame, area, x, y)
        if origin and not prior then
            press.x, press.y = origin.x, origin.y
            press.fromOrigin = true
        end
        start(press, prior and not prior.unaligned or onHeader(frame, x, y))
        return true
    end

    local function finish(frame, target, moved, x, y)
        clearPreview()
        if target and not gesture.cancelled then
            local retry = not moved
            if moved then
                local _, pending = Drops.commit(frame, target, x, y)
                retry = pending
            end
            -- Do not retry an actual dock or follow the mouse after release.
            if retry then
                local release = gesture.release or { panel = target, x = x, y = y, ticks = RELEASE_TICKS }
                if release.ticks > 0 then
                    release.ticks = release.ticks - 1
                    gesture.release = release
                    return
                end
            end
        end
        gesture = nil
    end

    local function hit(area, frame, x, y, guided, moved)
        local target = Group.nativeTarget(area, x, y)
        -- Native moves supply no PrettyUI press hook to calibrate raw mouse
        -- pixels. A translated frame and a native guide give us an independent
        -- header position in interface units when that conversion is off.
        if
            guided
            and moved
            and gesture.unaligned
            and not target
            and (y < frame.y or y >= frame.y + HEADER_HEIGHT or x < frame.x or x >= frame.x + frame.width)
        then
            local left, top = frame.x + frame.width / 2, frame.y + HEADER_HEIGHT / 2
            target = Group.nativeTarget(area, left, top)
            if target then
                gesture.projected = { x = x, y = y, left = left, top = top }
                return target, left, top
            end
        end
        local projected = gesture.projected
        gesture.projected = nil
        if
            not guided
            and projected
            and not target
            and math.abs(projected.x - x) < 4
            and math.abs(projected.y - y) < 4
        then
            x, y = projected.left, projected.top
            target = Group.nativeTarget(area, x, y)
        end
        return target, x, y
    end

    local function step(area, x, y, guided)
        local frame = Host.component(gesture.spec.frame)
        if not frame or not frame.visibleGlobal or not Host.same(frame.parent, area) then
            cancel()
            gesture = nil
            return
        end
        if
            frame.width ~= gesture.width
            or frame.height ~= gesture.height
            or area.width ~= gesture.areaWidth
            or area.height ~= gesture.areaHeight
        then
            cancel()
        end
        local moved = math.max(math.abs(frame.x - gesture.x), math.abs(frame.y - gesture.y)) >= 4
        local release = gesture.release
        if release then
            return finish(frame, release.panel, moved and not gesture.cancelled, release.x, release.y)
        end
        local pulled = gesture.fromOrigin or math.max(math.abs(x - gesture.pressX), math.abs(y - gesture.pressY)) >= 4
        local target
        if not gesture.cancelled and pulled then
            target, x, y = hit(area, frame, x, y, guided, moved)
        end
        if guided then gesture.guided = true end
        if guided or not gesture.guided and held(frame, gesture.spec) then
            if target and not source(frame, area, true) then target = nil end
            return preview(frame, target)
        end
        finish(frame, target, moved, x, y)
    end

    local function hasTarget()
        for panel in pairs(watched) do
            if
                not panel._nisHidden
                and not panel._nisNative
                and not panel._nisTopLevelHidden
                and not panel.locked
                and not panel.dragState
                and not panel._nisTabPress
            then
                return true
            end
        end
        return false
    end

    local function tick()
        if not gesture and not hasTarget() then
            lastHeader, candidates = nil, nil
            return
        end
        local pointer = editing() and MousePosition.FromRawPosition(Mouse.GetPosition())
        local area = pointer and Host.component(id.Component.TOPLEVEL_V2__GAME_AREA)
        if not area or not area.visibleGlobal then
            cancel()
            gesture, lastHeader = nil, nil
            return
        end
        local origin = area.xyGlobal
        local x, y = pointer.x - origin.x, pointer.y - origin.y
        local originGuide, guided = guides(area)
        if not guided then candidates = nil end
        Host.indexSpecs()
        if guided and not (gesture and (gesture.guided or gesture.release or gesture.cancelled)) then
            if not beginGuided(area, x, y, originGuide) then
                clearPreview()
                gesture = nil
                return
            end
        elseif not gesture then
            beginPress(area, x, y)
        end
        if gesture then step(area, x, y, guided) end
    end

    function Drops.watch(panel)
        if not Host.same(panel.parent, Host.component(id.Component.TOPLEVEL_V2__GAME_AREA)) then return end
        watched[panel] = true
        if listening then return end
        Event.Logic.Subscribe(EVENT, function()
            local ok, problem = pcall(tick)
            if ok then return end
            cancel()
            gesture = nil
            -- A bad native getter can fail on every tick while hovered.
            if problem ~= lastFailure then warn(problem) end
            lastFailure = problem
        end)
        Event.KeyDown.Subscribe(EVENT, function(event)
            if event.gameKey == GameKey.ESCAPE then cancel() end
        end)
        Event.WindowFocusChanged.Subscribe(EVENT, function(event)
            if event.hasFocus == false then cancel() end
        end)
        listening = true
    end

    function Drops.shutdown()
        if not listening then return end
        Event.Logic.Unsubscribe(EVENT)
        Event.KeyDown.Unsubscribe(EVENT)
        Event.WindowFocusChanged.Unsubscribe(EVENT)
        cancel()
        gesture, listening, lastFailure, lastHeader, candidates = nil, nil, nil, nil, nil
    end

    function Drops.unwatch(panel)
        watched[panel] = nil
        if gesture and gesture.target == panel then cancel() end
        if not next(watched) then Drops.shutdown() end
    end

    return Drops
end

return NativeDrop
