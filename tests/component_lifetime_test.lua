local fixture = require("tests/reload_leak_fixture").new()
local Lifetime = require("src/core/component_lifetime")
local Components = require("src/core/components")

-- Pruning an unowned scope removes its index; retaining an old handle restores it.
do
    local component = ui.Layer.new(fixture.root())
    local scope = Lifetime.retain(component)
    local key = Lifetime.key(component)
    Lifetime.drop(scope)
    assert(Lifetime.retain(component) == scope)
    local alias = fixture.alias(component)
    assert(Lifetime.scope(alias) == scope, "reactivation must restore alias lookup")
    assert(Lifetime.key(alias) == key)
    Lifetime.drop(scope)
    Components.destroy(component)
end

-- Each identity dimension must distinguish live scopes, including static roots.
do
    local root = fixture.root()
    local first = Components.new(ui.Layer, root)
    local otherCategory = ui.Layer.new(first, 1, first.dynamicID)
    local otherDynamic = ui.Layer.new(first, 1, first.dynamicID + 1)
    local firstScope = Lifetime.scope(first)
    local categoryScope = Lifetime.scope(otherCategory)
    local dynamicScope = Lifetime.scope(otherDynamic)
    assert(firstScope ~= categoryScope and categoryScope ~= dynamicScope)
    assert(Lifetime.scope(fixture.alias(otherCategory)) == categoryScope)
    assert(Lifetime.scope(fixture.alias(otherDynamic)) == dynamicScope)
    assert(Lifetime.scope(fixture.alias(root)) == firstScope.parent)
    Components.destroy(first)
end

-- The numeric identity index must not retain released generations or ancestors.
do
    local weak = setmetatable({}, { __mode = "v" })
    local function exercise()
        local root = fixture.root()
        local component = Components.new(ui.Layer, root)
        local oldAlias = fixture.alias(component)
        local oldScope = Lifetime.scope(oldAlias)
        local parentScope = oldScope.parent
        weak[1], weak[2] = oldScope, parentScope
        local replacement = fixture.replace(component)
        local newScope = Lifetime.register(replacement)
        weak[3] = newScope
        assert(oldScope ~= newScope and oldScope.released)
        assert(Lifetime.scope(fixture.alias(replacement)) == newScope)
        Components.destroy(oldAlias)
        assert(Lifetime.available(newScope), "late destruction cannot remove the replacement index")
        Components.destroy(replacement)
    end
    exercise()
    collectgarbage("collect")
    collectgarbage("collect")
    assert(next(weak) == nil, "released scope indexes must be collectible")
end

assert(fixture.activeCallbacks() == 0 and fixture.eventCount() == 0)
print("component_lifetime_test: alias indexing, reactivation and generation cleanup passed")
