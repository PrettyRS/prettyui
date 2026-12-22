local fixture = require("tests/reload_leak_fixture").new()
local Components = require("src/core/components")
local nativeLookup = ui.Interfaces.GetComponent

-- Growing a normal control tree must not repeatedly probe its occupied prefix.
do
    local parent = ui.Layer.new(fixture.root())
    local lookups, interfaceLookups = 0, 0
    local nativeInterface = ui.Interfaces.GetInterface
    ui.Interfaces.GetComponent = function(...)
        lookups = lookups + 1
        return nativeLookup(...)
    end
    ui.Interfaces.GetInterface = function(...)
        interfaceLookups = interfaceLookups + 1
        return nativeInterface(...)
    end
    local count = 64
    for index = 1, count do
        local child = Components.new(ui.Text, parent)
        assert(child.categoryID == 0 and child.dynamicID == index, "native inherited IDs must be preserved")
    end
    ui.Interfaces.GetComponent = nativeLookup
    ui.Interfaces.GetInterface = nativeInterface
    assert(lookups == count + 1, "validate the shared parent once and probe each candidate freshly")
    assert(interfaceLookups == count, "check interface liveness once per construction")
    Components.destroy(parent)
end

-- Replacing the lookup must invalidate parent validation even on a reused handle.
do
    local parent = ui.Layer.new(fixture.root(), 7, 230)
    Components.new(ui.Text, parent)
    local sibling = ui.Text.new(parent, 7, 232)
    ui.Interfaces.GetComponent = function() return nil end
    local child = Components.new(ui.Text, parent)
    ui.Interfaces.GetComponent = nativeLookup
    assert(child.dynamicID == 233, "an unresolved lookup must fall back to live iteration")
    assert(not sibling.destroyed, "fallback validation must preserve occupied IDs")
    Components.destroy(parent)
end

local function checkHoleReuse(fallback, occupiedTail)
    local parent = ui.Layer.new(fixture.root(), 7, 230)
    local first = Components.new(ui.Text, parent)
    local sibling = Components.new(ui.Text, parent)
    sibling.content = "Keep this control"
    ui.Text.new(parent, 7, 233)
    if occupiedTail then ui.Text.new(parent, 7, 234) end
    first:Destroy() -- Raw deletion must not require refreshing a cached occupancy view.
    if fallback then ui.Interfaces.GetComponent = function() return nil end end
    local replacement = Components.new(ui.Text, parent)
    ui.Interfaces.GetComponent = nativeLookup
    assert(replacement.categoryID == 7 and replacement.dynamicID == 231, "native allocation must reuse the hole")
    assert(sibling.content == "Keep this control", "allocation must preserve its live sibling")
    Components.destroy(parent)
end

for _, fallback in ipairs({ false, true }) do
    for _, occupiedTail in ipairs({ false, true }) do
        checkHoleReuse(fallback, occupiedTail)
    end
end

local constructions = 0
local watchedText = {
    new = function(...)
        constructions = constructions + 1
        return ui.Text.new(...)
    end,
}

-- A free tail cannot bypass a reservation on the native allocator's first hole.
do
    local parent = ui.Layer.new(fixture.root(), 7, 230)
    local reservation = Components.reserve(parent, 7, 231, 1)
    assert(reservation, "the first inherited ID must be reserved")
    local before = constructions
    local ok, failure = pcall(Components.new, watchedText, parent)
    assert(not ok and failure:find("control group", 1, true), "inherited construction must reject a reserved hole")
    assert(constructions == before, "reservation rejection must precede native construction")
    Components.release(reservation)
    local child = Components.new(watchedText, parent)
    assert(child.dynamicID == 231, "released reservations must remain available to native allocation")
    Components.destroy(parent)
end

-- The final available ID is usable, but a full inherited suffix must fail safely.
do
    local parent = ui.Layer.new(fixture.root(), 7, 230)
    for dynamicID = 231, 233 do
        ui.Text.new(parent, 7, dynamicID)
    end
    local child = Components.new(watchedText, parent)
    assert(child.categoryID == 7 and child.dynamicID == 234, "the final valid inherited ID must be usable")
    local before = constructions
    local ok = pcall(Components.new, watchedText, parent)
    assert(not ok and constructions == before, "full inherited categories must reject before native construction")
    Components.destroy(parent)
end

assert(fixture.activeCallbacks() == 0 and fixture.eventCount() == 0)
print("inherited_allocation_test: linear lookup budget, hole reuse, reservations and capacity passed")
