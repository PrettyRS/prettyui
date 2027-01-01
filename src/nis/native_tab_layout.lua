-- Own only horizontal displacement of direct native tab children. Store identities
-- and layouts, never retained child handles: native scripts can rebuild a row
-- with exactly the same component IDs.
local NativeTabLayout = {}
local positions = { "x", "y", "xParentPc", "yParentPc", "xSelfPc", "ySelfPc" }
local tracked = {}
local handles = setmetatable({}, { __mode = "k" })

local function identity(component)
    if not component then return nil end
    local ok, a, b, c, d = pcall(
        function()
            return component.interfaceID, component.staticID, component.categoryID, component.dynamicID
        end
    )
    if not ok or type(a) ~= "number" or type(b) ~= "number" or type(c) ~= "number" or type(d) ~= "number" then
        return nil
    end
    return a .. ":" .. b .. ":" .. c .. ":" .. d, a, b
end

local function position(component)
    local ok, result = pcall(function()
        local current = component.position
        local values = {}
        for index, field in ipairs(positions) do
            local value = current[field]
            if type(value) ~= "number" then return nil end
            values[index] = value
        end
        return values
    end)
    if ok then return result end
    return nil
end

local function positionMatches(component, original, offset)
    local current = component.position
    if current.x ~= original[1] + offset then return false end
    for index = 2, 6 do
        if current[positions[index]] ~= original[index] then return false end
    end
    return true
end

local function matches(component, original, offset)
    local ok, result = pcall(positionMatches, component, original, offset)
    return ok and result
end

function NativeTabLayout.unchanged(record, child)
    local entry = record._entry
    local owner = tracked[record._tabsKey]
    return owner ~= nil
        and owner.records[record.key] == entry
        and entry ~= nil
        and child.x == record.x + record.offset
        and child.width == record.width
        and child.height == record.height
        and positionMatches(child, entry.original, entry.offset)
end

local function copy(values)
    return { values[1], values[2], values[3], values[4], values[5], values[6] }
end
local function samePosition(first, second)
    for index = 1, 6 do
        if first[index] ~= second[index] then return false end
    end
    return true
end

function NativeTabLayout.capture(tabs, children)
    local tabKey = identity(tabs)
    if not tabKey or type(children) ~= "table" then return nil end
    local previous = tracked[tabKey]
    local records, seen = {}, {}
    for _, child in ipairs(children) do
        local key = identity(child)
        if not key or seen[key] then return nil end
        seen[key] = true
        local ok, parent, x, width, height = pcall(
            function()
                return child.parent, child.x, child.width, child.height
            end
        )
        if
            not ok
            or identity(parent) ~= tabKey
            or type(x) ~= "number"
            or type(width) ~= "number"
            or type(height) ~= "number"
        then
            return nil
        end
        local saved = previous and previous.records[key]
        local offset, conflicted, current = 0, false
        if saved and matches(child, saved.original, saved.offset) then
            -- The tracked baseline is immutable; the native position already
            -- agrees with it, so there is no layout array to capture again.
            current, offset = saved.original, saved.offset
        else
            current = position(child)
            if not current then return nil end
            if saved and saved.offset ~= 0 then
                -- Native code took over this layout. Accept its new baseline,
                -- but do not repeatedly displace a row it keeps resetting.
                conflicted = true
            end
        end
        records[#records + 1] = {
            component = child,
            key = key,
            original = current,
            x = x - offset,
            width = width,
            height = height,
            offset = offset,
            _tabsKey = tabKey,
            _conflicted = conflicted,
        }
    end
    return records
end

-- allowReset is for a confirmed native rebuild/lock reset, not routine refresh.
function NativeTabLayout.track(tabs, records, allowReset)
    local key, interfaceID, staticID = identity(tabs)
    assert(key and type(records) == "table", "invalid native tab layout")
    local previous = tracked[key]
    local saved = {
        key = key,
        interfaceID = interfaceID,
        staticID = staticID,
        parentKey = identity(tabs.parent),
        records = {},
    }
    for _, record in ipairs(records) do
        assert(
            record._tabsKey == key
                and record.key
                and not saved.records[record.key]
                and record.original
                and type(record.offset) == "number",
            "invalid native tab record"
        )
        local old = previous and previous.records[record.key]
        local blocked = not allowReset and (record._conflicted or old and old.blocked) or false
        local entry = {
            original = old
                    and (old.original == record.original or samePosition(old.original, record.original))
                    and old.original
                or copy(record.original),
            offset = record.offset + (record.correction or 0),
            blocked = blocked,
        }
        saved.records[record.key] = entry
        record._entry = entry
    end
    tracked[key] = saved
    handles[tabs] = saved
end

-- A viewport resize can repaint a native child after capture. Return nil
-- without writing through that stale position. False still means the client
-- has taken ownership of an otherwise current layout.
function NativeTabLayout.tryMove(record, offset)
    assert(type(offset) == "number" and offset % 1 == 0, "native tab offset must be an integer")
    local owner = tracked[record._tabsKey]
    local entry = owner and owner.records[record.key]
    assert(entry and entry == record._entry, "native tab record is no longer tracked")
    if identity(record.component) ~= record.key or not matches(record.component, entry.original, entry.offset) then
        return nil
    end
    if entry.blocked then return false end
    -- The mixed slot may be based on the last coherent row. Track the physical
    -- displacement from the client's current anchors so restoration stays exact.
    local physical = offset + (record.correction or 0)
    if physical == entry.offset then return true end
    -- SetPos can apply a layout and then throw. Record ownership first so the
    -- next capture or restore can recognize the actual post-error position.
    entry.offset, record.offset = physical, offset
    local original = entry.original
    record.component:SetPos(original[1] + physical, original[2], original[3], original[4], original[5], original[6])
    return true
end

function NativeTabLayout.move(record, offset)
    local moved = NativeTabLayout.tryMove(record, offset)
    assert(moved ~= nil, "native tab position changed since capture")
    return moved
end

-- Adopt projected settled baselines when an incoming native preview commits:
-- transient mid-drag peer coordinates (e.g. a peer painted at 66 instead of 88)
-- must not remain as restoration baselines or break settled row capture.
function NativeTabLayout.rebase(tabs, records)
    local key = identity(tabs)
    local saved = key and tracked[key]
    if not saved or type(records) ~= "table" then return end
    for _, record in ipairs(records) do
        local correction = record.correction
        local entry = correction and correction ~= 0 and saved.records[record.key]
        if entry and matches(record.component, entry.original, entry.offset) then
            entry.original = copy(entry.original)
            entry.original[1] = entry.original[1] + correction
            entry.offset = entry.offset - correction
            record.correction = 0
        end
    end
end

-- A confirmed client-owned same-ID row rebuild has no safe old handle to
-- restore: the same key may now identify the dragged source. Drop only our
-- displacement bookkeeping and capture fresh baselines on the new row.
function NativeTabLayout.forget(tabs)
    local key = identity(tabs)
    if key then tracked[key] = nil end
end

function NativeTabLayout.restore(tabs)
    local remembered = handles[tabs]
    local key = remembered and remembered.key or identity(tabs)
    local saved = key and tracked[key]
    if not saved or remembered and remembered ~= saved then return end
    -- An undisplaced row has no native state to restore. In particular, do
    -- not enumerate a newly rebuilt strip merely to clear zero-offset records.
    local displaced = false
    for _, entry in pairs(saved.records) do
        if entry.offset ~= 0 then
            displaced = true
            break
        end
    end
    if not displaced then
        tracked[key] = nil
        return
    end
    local interfaceID, staticID = saved.interfaceID, saved.staticID
    local ok, loaded = pcall(function() return ui.Interfaces:GetInterface(interfaceID) end)
    if not ok then error(loaded) end
    if not loaded then
        tracked[key] = nil
        return
    end
    local fresh = ui.Interfaces:GetComponent((interfaceID << 16) | staticID)
    if not fresh or identity(fresh) ~= key then
        tracked[key] = nil
        return
    end
    local parentOK, parent = pcall(function() return fresh.parent end)
    if not parentOK or not parent or saved.parentKey and identity(parent) ~= saved.parentKey then
        tracked[key] = nil
        return
    end

    local children, seen = {}, {}
    fresh:IterateDynamicComponents(function(child)
        local childKey = identity(child)
        local entry = childKey and saved.records[childKey]
        if entry and entry.offset ~= 0 and identity(child.parent) == key then
            -- An ambiguous duplicate identity cannot safely identify either child.
            if seen[childKey] then
                children[childKey] = nil
            else
                children[childKey], seen[childKey] = child, true
            end
        end
        return false
    end)
    local failed
    for childKey, entry in pairs(saved.records) do
        local child = children[childKey]
        if child and entry.offset ~= 0 and matches(child, entry.original, entry.offset) then
            local original = entry.original
            local success, err = pcall(
                function()
                    child:SetPos(original[1], original[2], original[3], original[4], original[5], original[6])
                end
            )
            if not success then failed = failed or err end
        end
    end
    if failed then error(failed) end
    tracked[key] = nil
end

return NativeTabLayout
