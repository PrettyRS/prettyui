local Persistence = {}
local sameComponent = require("src/core/components").sameComponent
local WorldMap = require("src/core/world_map")
local NativeInterfaceSettings = require("src/core/native_interface_settings")
local database = PersistentDB
local KEY = "prettyui.nis-layout.v1"
local state
local live = {}
local restoring = false

local function loadState()
    if state then return end
    assert(database, "NisPanel persistence requires PersistentDB")
    state = database:GetStructuredData(KEY) or { panels = {}, groups = {}, nextGroup = 0 }
end

local function flush()
    assert(database:SetStructuredData(KEY, state) ~= false, "Could not save NisPanel layout")
end

local function set(record, key, value)
    if record[key] == value then return false end
    record[key] = value
    return true
end

local function position(record, classic)
    local positions = record.positions
    local saved = positions and positions[classic and "classic" or "modern"]
    return saved and saved.x or record.x, saved and saved.y or record.y
end

local function geometry(record, root, classic)
    local changed = set(record, "pendingX", nil)
    changed = set(record, "pendingY", nil) or changed
    local x, y = root.x, root.y
    changed = set(record, "x", x) or changed
    changed = set(record, "y", y) or changed
    local key = classic == nil and NativeInterfaceSettings.isClassicUI() or classic
    local positions = record.positions
    if not positions then
        positions = {}
        record.positions = positions
        changed = true
    end
    local name = key and "classic" or "modern"
    local saved = positions[name]
    if not saved then
        saved = {}
        positions[name] = saved
        changed = true
    end
    changed = set(saved, "x", x) or changed
    changed = set(saved, "y", y) or changed
    changed = set(record, "width", root.width) or changed
    return set(record, "height", root.height) or changed
end

local function loaded(panel)
    return panel and not panel._destroyed and panel.root and ui.Interfaces:GetInterface(panel.interfaceID) ~= nil
end

local function busy(panel)
    return panel._nisNative
        or panel._nisNativeDetaching
        or panel._nisNativeTransaction
        or panel.dragState
        or panel._nisTabPress
        or panel._nisTabTransaction
        or panel.resize and panel.resize.dragState
end

function Persistence.prepare(options)
    if options.id == nil then
        assert(options.dockTo == nil, "NisPanel dockTo requires an id")
        return options
    end
    assert(type(options.id) == "string" and options.id ~= "", "NisPanel id must be a nonempty string")
    assert(
        options.dockTo == nil
            or type(options.dockTo) == "string" and options.dockTo ~= "" and options.dockTo ~= options.id,
        "NisPanel dockTo must identify another panel"
    )
    loadState()
    assert(live[options.id] == nil, "NisPanel id is already in use: " .. options.id)
    local record = state.panels[options.id]
    if not record then return options end
    local restored = {}
    for key, value in pairs(options) do
        restored[key] = value
    end
    local x, y = position(record, NativeInterfaceSettings.isClassicUI())
    if x ~= nil and not record.pendingX then
        restored.x, restored.xAnchor = x, nil
    end
    if y ~= nil and not record.pendingY then
        restored.y, restored.yAnchor = y, nil
    end
    restored.width, restored.height = record.width or options.width, record.height or options.height
    restored.active = record.active ~= false
    return restored
end

local function appendUnique(combined, seen, panelID)
    if seen[panelID] then return end
    combined[#combined + 1], seen[panelID] = panelID, true
end

-- Keep absent plugins in the logical group. Runtime groups contain only loaded panels.
local function join(ids, active)
    local combined, seen, oldGroups = {}, {}, {}
    local key
    for _, panelID in ipairs(ids) do
        local groupID = state.panels[panelID].group
        local group = groupID and state.groups[groupID]
        if group and not oldGroups[groupID] then
            key = key or groupID
            oldGroups[groupID] = true
            for _, memberID in ipairs(group.members) do
                appendUnique(combined, seen, memberID)
            end
        end
        appendUnique(combined, seen, panelID)
    end
    -- Reorder loaded members without moving the slots of missing members.
    local included, ordered, index = {}, {}, 1
    for _, panelID in ipairs(ids) do
        included[panelID] = true
    end
    for _, panelID in ipairs(combined) do
        if included[panelID] then
            ordered[#ordered + 1] = ids[index]
            index = index + 1
        else
            ordered[#ordered + 1] = panelID
        end
    end
    if #ordered < 2 then return false end
    if key then
        local old = state.groups[key]
        local same = old.active == active and #old.members == #ordered
        for i, panelID in ipairs(ordered) do
            same = same and old.members[i] == panelID
        end
        local count = 0
        for _ in pairs(oldGroups) do
            count = count + 1
        end
        if same and count == 1 then return false end
    else
        state.nextGroup = state.nextGroup + 1
        key = tostring(state.nextGroup)
    end
    for groupID in pairs(oldGroups) do
        state.groups[groupID] = nil
    end
    state.groups[key] = { members = ordered, active = active }
    for _, panelID in ipairs(ordered) do
        state.panels[panelID].group = key
        state.panels[panelID].dockTo = nil
        if not NativeInterfaceSettings.isClassicUI() then
            state.panels[panelID].native = nil
            if live[panelID] then live[panelID]._nisNativePending = nil end
        end
    end
    return true
end

local function restoreMember(panel, members)
    panel:_CancelDrag()
    if panel.resize then panel.resize:Cancel() end
    members[#members + 1] = panel
end

local function restore(groups, affected)
    restoring = true
    for groupID in pairs(affected) do
        local saved = state.groups[groupID]
        local members, parent, active = {}, nil, nil
        for _, panelID in ipairs(saved.members) do
            local panel = live[panelID]
            local eligible = loaded(panel) and not panel._nisHidden
            if eligible and parent == nil then parent = panel.parent end
            eligible = eligible and sameComponent(panel.parent, parent)
            if eligible then restoreMember(panel, members) end
            if eligible and panelID == saved.active then active = panel end
        end
        if #members > 0 then
            local record = state.panels[saved.active] or state.panels[members[1]._nisPersistenceID]
            local x, y = position(record, NativeInterfaceSettings.isClassicUI())
            if #members > 1 then
                groups.restore({
                    members = members,
                    active = active or members[1],
                    x = x,
                    y = y,
                    width = record.width,
                    height = record.height,
                }, false)
            else
                local panel = members[1]
                local width = math.max(panel.minWidth, math.min(panel.maxWidth or math.huge, record.width))
                local height = math.max(panel.minHeight, math.min(panel.maxHeight or math.huge, record.height))
                panel:_ApplyRectSingle(
                    math.max(0, math.min(x, panel.parent.width - width)),
                    math.max(0, math.min(y, panel.parent.height - height)),
                    width,
                    height
                )
            end
            for _, panel in ipairs(members) do
                local root = panel.root
                panel._lastBounds = { root.x, root.y, root.width, root.height }
            end
        end
    end
    restoring = false
end

local function resolveDefaultDock(panelID, record, affected)
    local target = record.dockTo and state.panels[record.dockTo]
    if not target then return false end
    local targetID = record.dockTo
    record.dockTo = nil
    join({ targetID, panelID }, panelID)
    local group = state.groups[record.group]
    if group then
        affected[record.group] = true
        for _, memberID in ipairs(group.members) do
            geometry(state.panels[memberID], target)
        end
    end
    return true
end

local function clearGroupForNative(panelID)
    local record = state.panels[panelID]
    local groupID = record and record.group
    if not groupID then return false end
    local group = state.groups[groupID]
    record.group = nil
    if not group then return true end
    for index, memberID in ipairs(group.members) do
        if memberID == panelID then
            table.remove(group.members, index)
            break
        end
    end
    if group.active == panelID then group.active = group.members[1] end
    if #group.members < 2 then
        for _, memberID in ipairs(group.members) do
            state.panels[memberID].group = nil
        end
        state.groups[groupID] = nil
    end
    return true
end

function Persistence.register(panel, options, groups)
    if options.id == nil then return end
    panel._nisPersistenceID = options.id
    live[options.id] = panel
    local changed = false
    local affected = {}
    local existing = state.panels[options.id]
    if existing and existing.native and not NativeInterfaceSettings.isClassicUI() then
        changed = clearGroupForNative(options.id)
    end
    if existing and existing.group then affected[existing.group] = true end
    panel._nisNativePending = existing and existing.native
    if not state.panels[options.id] then
        local record = { dockTo = options.dockTo, active = not panel._nisHidden }
        geometry(record, panel.root, panel._classicMode)
        -- A disabled shell has not yet chosen its default floating position.
        record.pendingX = panel._nisAutoX or nil
        record.pendingY = panel._nisAutoY or nil
        state.panels[options.id] = record
        changed = true
    end
    for panelID, record in pairs(state.panels) do
        if resolveDefaultDock(panelID, record, affected) then changed = true end
    end
    for groupID in pairs(affected) do
        if state.groups[groupID] == nil then affected[groupID] = nil end
    end
    restore(groups, affected)
    if changed then flush() end
end

-- Activation changes runtime membership, not the remembered logical layout.
function Persistence.setActive(panel, active, groups)
    local panelID = panel._nisPersistenceID
    if not panelID then return false end
    local record = state.panels[panelID]
    if set(record, "active", active) then flush() end
    if not active then return false end
    panel._nisNativePending = record.native
    if record.group then
        restore(groups, { [record.group] = true })
        return true
    end
    return false
end

local function saveMemberPosition(member, root, classic)
    local panelID = member._nisPersistenceID
    return panelID and geometry(state.panels[panelID], root, classic) or false
end

local function saveModePosition(panel, group, panelID)
    if not group then return geometry(state.panels[panelID], panel.root, panel._classicMode) end
    local changed = false
    for _, member in ipairs(group.members) do
        changed = saveMemberPosition(member, panel.root, panel._classicMode) or changed
    end
    return changed
end

function Persistence.switchMode(panel, classic)
    local panelID = panel._nisPersistenceID
    if not panelID or panel._classicMode == classic then return end
    local group = panel._nisGroup
    if group and group._nisPositionMode == classic then return end
    if group then group._nisPositionMode = classic end
    local changed = false
    if loaded(panel) and not panel._nisHidden and not busy(panel) then
        changed = saveModePosition(panel, group, panelID)
    end
    if changed then flush() end
    return position(state.panels[panelID], classic)
end

function Persistence.bounds(panel)
    local panelID = panel._nisPersistenceID
    if
        WorldMap.isSuspended()
        or not panelID
        or restoring
        or not loaded(panel)
        or panel._nisHidden
        or panel._nisAutoX
        or panel._nisAutoY
        or busy(panel)
    then
        return
    end
    local record = state.panels[panelID]
    -- A lone page's safety clamp must not replace its dormant group's host bounds.
    local clamped = panel._nisStandaloneClamp
    if clamped then
        local root = panel.root
        if
            record.group
            and not panel._nisGroup
            and root.x == clamped[1]
            and root.y == clamped[2]
            and root.width == clamped[3]
            and root.height == clamped[4]
        then
            return
        end
        panel._nisStandaloneClamp = nil
    end
    local group = record.group and state.groups[record.group]
    local changed = false
    if group then
        for _, memberID in ipairs(group.members) do
            changed = geometry(state.panels[memberID], panel.root, panel._classicMode) or changed
        end
    else
        changed = geometry(record, panel.root, panel._classicMode)
    end
    if changed then
        record.dockTo = nil
        if not panel._classicMode then
            record.native, panel._nisNativePending = nil, nil
        end
        flush()
    end
end

function Persistence.capture(panel)
    if WorldMap.isSuspended() or restoring or not state or not loaded(panel) then return end
    local group = panel._nisGroup
    if not group then return Persistence.bounds(panel) end
    local ids = {}
    for _, member in ipairs(group.members) do
        if busy(member) then return end
        if member._nisPersistenceID then ids[#ids + 1] = member._nisPersistenceID end
    end
    if #ids == 0 then return end
    local changed = join(ids, group.active._nisPersistenceID or ids[1])
    local record = state.panels[ids[1]]
    local saved = record.group and state.groups[record.group]
    for _, panelID in ipairs(saved and saved.members or ids) do
        changed = geometry(state.panels[panelID], group.active.root, panel._classicMode) or changed
    end
    if changed then flush() end
end

-- Persist names and standalone bounds only, never native component handles.
function Persistence.native(panel, snapshot)
    local panelID = panel._nisPersistenceID
    if WorldMap.isSuspended() or not panelID or restoring then return end
    local record = state.panels[panelID]
    local old = record.native
    local changed = geometry(record, snapshot.free, panel._classicMode)
    local same = old
        and old.frame == snapshot.frame
        and old.index == snapshot.index
        and old.beforeNative == snapshot.beforeNative
        and old.selected == snapshot.selected
        and #old.frames == #snapshot.frames
    if same then
        for index, frame in ipairs(snapshot.frames) do
            if old.frames[index] ~= frame then
                same = false
                break
            end
        end
    end
    if changed or not same then
        record.native = snapshot
        flush()
    end
end

local function remainingActive(group)
    local selected
    for _, memberID in ipairs(group.members) do
        local member = live[memberID]
        if loaded(member) and not member._nisHidden then
            selected = selected or memberID
            if not member.root.hidden then return memberID end
        end
    end
    return selected or group.members[1]
end

function Persistence.detach(panel)
    local panelID = panel._nisPersistenceID
    if not panelID or restoring then return end
    local record = state.panels[panelID]
    local group = record.group and state.groups[record.group]
    local changed = record.group ~= nil or record.dockTo ~= nil or record.native ~= nil
    if group then
        for index, memberID in ipairs(group.members) do
            if memberID == panelID then
                table.remove(group.members, index)
                break
            end
        end
        if group.active == panelID then
            group.active = remainingActive(group)
        end
    end
    if group and #group.members < 2 then
        for _, memberID in ipairs(group.members) do
            local survivorRecord = state.panels[memberID]
            survivorRecord.group = nil
            local survivor = live[memberID]
            if loaded(survivor) and not survivor._nisHidden and not busy(survivor) then
                changed = geometry(survivorRecord, survivor.root) or changed
            end
            if survivor then survivor._nisStandaloneClamp = nil end
        end
        state.groups[record.group] = nil
    end
    record.group, record.dockTo = nil, nil
    if not panel._classicMode then
        record.native, panel._nisNativePending = nil, nil
    end
    panel._nisStandaloneClamp = nil
    if loaded(panel) then changed = geometry(record, panel.root, panel._classicMode) or changed end
    if changed then flush() end
end

function Persistence.unregister(panel)
    local panelID = panel._nisPersistenceID
    if not panelID then return end
    if not state.panels[panelID].native then Persistence.bounds(panel) end
    live[panelID] = nil
    panel._nisPersistenceID = nil
end

return Persistence
