-- A native nest has one frame per page. Capture can change hands during a drag;
-- the frame delivering the press is not necessarily the page being removed.
local TabLayout = require("src/nis/native_tab_layout")

local Split = {}

local function refreshFrame(Host, group, host)
    local frame = Host.component(host.spec.frame)
    if frame and Host.identity(frame) == host.key and Host.same(frame.parent, group.area) then
        host.frame = frame
        return frame
    end
end

function Split.visibleCopies(Host, group)
    local count, first, separate, standalone, sameSize = 0, nil, false, false, true
    for _, host in ipairs(group.hosts) do
        local frame = refreshFrame(Host, group, host)
        if frame and frame.visibleGlobal then
            count = count + 1
            if first and (frame.x ~= first.x or frame.y ~= first.y) then separate = true end
            if first and (frame.width ~= first.width or frame.height ~= first.height) then sameSize = false end
            local tabs = Host.component(host.spec.TABS)
            if host.grouped and tabs and not tabs.visible then standalone = true end
            first = first or frame
        end
    end
    return count, separate or count > 1 and standalone, sameSize
end

function Split.release(group, stopInputs, suspend)
    local sort = group.nativeSort
    local press = sort and sort.press or group.nativePress
    if not press then return end
    stopInputs(group)
    group.nativeSort, group.nativePress = nil, nil
    group.split, group.paintPending = press, true
    press.before = sort and sort.before
    press.away = {}
    for _, host in ipairs(group.hosts) do
        local frame = host.frame
        if frame.visibleGlobal and (frame.x ~= press.frameX or frame.y ~= press.frameY) then
            press.away[host.key] = true
        end
        if host.grouped then TabLayout.restore(host.tabs) end
    end
    suspend(group)
end

local function rowSize(host)
    return host.grouped and #host.backgrounds or 1
end

local function residualRow(host, press)
    local count = rowSize(host)
    if count ~= #press.backgrounds - 1 then return false end
    for index = 1, count do
        local previous = index < press.index and index or index + 1
        local icon = host.grouped and host.backgrounds[index].icon or host.nativeIcon
        if icon ~= press.backgrounds[previous].icon then return false end
    end
    return true
end

local function partition(previous, staying, moving)
    local icon = moving.grouped and moving.backgrounds[1].icon or moving.nativeIcon
    local split = { backgrounds = previous.backgrounds, away = { [moving.key] = true } }
    for index, bg in ipairs(previous.backgrounds) do
        if bg.icon == icon then
            if split.index then return end
            split.index = index
        end
    end
    if split.index and residualRow(staying, split) then return staying, split end
end

-- A hidden copy of the remaining stack can repaint before the selected
-- page changes. Only keep a row that preserves all but one native slot.
function Split.reducedRow(previous, host)
    if not previous.grouped or not host.grouped or #host.backgrounds < 2 then return end
    if #host.backgrounds ~= #previous.backgrounds - 1 then return end
    local index = 1
    while host.backgrounds[index] and host.backgrounds[index].icon == previous.backgrounds[index].icon do
        index = index + 1
    end
    if residualRow(host, { backgrounds = previous.backgrounds, index = index }) then return index end
end

local function rebuilding(group, found, previous, visible)
    for _, host in ipairs(found) do
        if
            host ~= visible
            and group.frames[host.key]
            and (host.signature == previous.signature or Split.reducedRow(previous, host))
        then
            return true
        end
    end
end

-- Draw may already have moved the selected frame's chrome. With at least
-- three native pages we can instead identify the remaining stack by its
-- ordered tabs, even while the departing window still paints the old strip.
local function multiPageSplit(previous, first, second)
    local apart = first.frame.x ~= second.frame.x or first.frame.y ~= second.frame.y
    if not apart and first.signature == second.signature then return end
    local staying, moving = first, second
    if rowSize(second) == #previous.backgrounds - 1 then
        staying, moving = second, first
    end
    local removed = Split.reducedRow(previous, staying)
    if removed and (rowSize(moving) == 1 or apart and moving.signature == previous.signature) then
        return staying, { backgrounds = previous.backgrounds, index = removed, away = { [moving.key] = true } }
    end
    if first.signature == previous.signature or second.signature == previous.signature then
        return nil, nil, "rebuilding"
    end
end

function Split.afterRelease(group, found, previous)
    if not previous.grouped or #previous.backgrounds < 2 or group.incomingPreview then return end
    local first, second
    for _, host in ipairs(found) do
        if group.frames[host.key] and host.frame.visibleGlobal then
            if second then return nil, nil, "rebuilding" end
            second, first = first, host
        end
    end
    if not first then return end
    local atOrigin = first.frame.x == previous.chrome.x and first.frame.y == previous.chrome.y
    if not second then
        if rowSize(first) == 1 and #previous.backgrounds > 2 and rebuilding(group, found, previous, first) then
            return nil, nil, "rebuilding"
        end
        if rowSize(first) == 1 and #group.hosts > 1 and (not atOrigin or #previous.backgrounds > 2) then
            return nil, nil, "one-frame"
        end
        return
    end
    if #previous.backgrounds > 2 then return multiPageSplit(previous, first, second) end
    -- Two singletons need the old position to disambiguate their roles.
    local secondAtOrigin = second.frame.x == previous.chrome.x and second.frame.y == previous.chrome.y
    if atOrigin == secondAtOrigin then return end
    local staying, moving = first, second
    if secondAtOrigin then
        staying, moving = second, first
    end
    if rowSize(moving) == 1 then return partition(previous, staying, moving) end
end

-- A click can briefly expose two copies at different positions. Once the
-- whole row is back at the press position, a hidden copy may still be a
-- repaint behind. A real drag still needs agreement from every copy.
local function rejoined(group, found, press)
    local current, count, stale = nil, 0, false
    for _, host in ipairs(found) do
        if group.frames[host.key] then
            local visible = host.frame.visibleGlobal
            if visible and (current or host.signature ~= press.signature) then return nil end
            if visible then current = host end
            if host.signature ~= press.signature then stale = true end
            count = count + 1
        end
    end
    if not stale and count == #group.hosts then return current end
    if current and not press.before and current.frame.x == press.frameX and current.frame.y == press.frameY then
        return current
    end
end

-- Only a previously bound, visible frame can inherit the nest. Match the row
-- with the pressed page removed; use the press position to disambiguate twins.
function Split.anchor(group, found)
    local press = group.split
    local candidate, matches = nil, 0
    for _, host in ipairs(found) do
        if group.frames[host.key] and host.frame.visibleGlobal and residualRow(host, press) then
            if host.frame.x == press.frameX and host.frame.y == press.frameY then return host, true end
            candidate, matches = host, matches + 1
        end
    end
    if matches == 1 then return candidate, true end
    return rejoined(group, found, press), false
end

function Split.settle(group, anchor, removed, press)
    local count = #press.backgrounds
    for _, panel in ipairs(group.members) do
        local binding = group.bindings[panel]
        local before = binding.beforeNative
        if press.before then before = press.before[panel] end
        if removed then
            before = math.min(before or count, count)
            if before >= press.index then before = before - 1 end
        end
        binding.beforeNative = before
    end
    -- Hidden copies can rebuild later than the visible survivor. Keep their
    -- identities, but never keep the independently visible departing frame.
    for _, host in ipairs(group.hosts) do
        local pending = removed and anchor.grouped and not (host.frame.visibleGlobal or press.away[host.key])
        group.frames[host.key].sortPending = pending or nil
    end
    group.split = nil
end

return Split
