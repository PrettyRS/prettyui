-- Private native scopes. Client-retained dispatches capture entries, never scopes.
local Lifetime = {}
local scopes = {}
local identities = {}
local handles = setmetatable({}, { __mode = "k" })
local keys = setmetatable({}, { __mode = "k" })
local dispatchScopes = setmetatable({}, { __mode = "kv" })
local cleanup
local EMPTY = {}

-- Most native parts have no children, hooks, or widget owners.
local function writable(scope, field)
    local entries = scope[field]
    if entries == EMPTY then
        entries = {}
        scope[field] = entries
    end
    return entries
end

local function identity(component)
    local interfaceID, staticID = component.interfaceID, component.staticID
    local categoryID, dynamicID = component.categoryID, component.dynamicID
    return interfaceID, staticID, categoryID, dynamicID
end

local function identityKey(interfaceID, staticID, categoryID, dynamicID)
    return interfaceID .. ":" .. staticID .. ":" .. categoryID .. ":" .. dynamicID
end

local function childIndex(index, idValue, create)
    local child = index and index[idValue]
    if not child and create then
        child = {}
        index[idValue] = child
    end
    return child
end

-- Resolve fresh native aliases without constructing a string or walking parents.
local function identityIndex(interfaceID, staticID, categoryID, create)
    local interface = childIndex(identities, interfaceID, create)
    local static = childIndex(interface, staticID, create)
    return childIndex(static, categoryID, create)
end

local function storeScope(scope)
    scopes[scope.key] = scope
    identityIndex(scope.interfaceID, scope.staticID, scope.categoryID, true)[scope.dynamicID] = scope
end

local function removeScope(scope)
    if scopes[scope.key] ~= scope then return end
    scopes[scope.key] = nil
    local interface = identities[scope.interfaceID]
    local static = interface[scope.staticID]
    local category = static[scope.categoryID]
    category[scope.dynamicID] = nil
    if next(category) == nil then static[scope.categoryID] = nil end
    if next(static) == nil then interface[scope.staticID] = nil end
    if next(interface) == nil then identities[scope.interfaceID] = nil end
end

function Lifetime.cachedKey(component)
    local scope = component and handles[component]
    return scope and scope.key or keys[component]
end

function Lifetime.key(component)
    if component == nil then return nil end
    local cached = Lifetime.cachedKey(component)
    if cached then return cached end
    local interfaceID, staticID, categoryID, dynamicID = identity(component)
    local index = identityIndex(interfaceID, staticID, categoryID)
    local scope = index and index[dynamicID]
    local key = scope and scope.key or identityKey(interfaceID, staticID, categoryID, dynamicID)
    keys[component] = key
    handles[component] = scope
    return key
end

local function prune(scope)
    if not scope or scope.owned or scope.releasing or (scope.references or 0) > 0 then return end
    if scope.context or next(scope.children) or next(scope.hooks) or next(scope.owners) then return end
    removeScope(scope)
    local parent = scope.parent
    scope.component = nil
    if parent then
        parent.children[scope] = nil
        prune(parent)
    end
end

local function newScope(component, key, interfaceID, staticID, categoryID, dynamicID, parent)
    local scope = {
        key = key,
        interfaceID = interfaceID,
        staticID = staticID,
        categoryID = categoryID,
        dynamicID = dynamicID,
        component = component,
        children = EMPTY,
        hooks = EMPTY,
        owners = EMPTY,
    }
    storeScope(scope)
    parent = parent or component.parent
    if parent then
        scope.parent = Lifetime.scope(parent)
        writable(scope.parent, "children")[scope] = true
    end
    handles[component] = scope
    return scope
end

function Lifetime.scope(component)
    if component == nil then return nil end
    local cached = handles[component]
    if cached then return cached end
    local interfaceID, staticID, categoryID, dynamicID = identity(component)
    local index = identityIndex(interfaceID, staticID, categoryID)
    local scope = index and index[dynamicID]
    if not scope then
        local key = keys[component] or identityKey(interfaceID, staticID, categoryID, dynamicID)
        scope = newScope(component, key, interfaceID, staticID, categoryID, dynamicID)
    end
    handles[component] = scope
    return scope
end

function Lifetime.available(scope)
    if not scope or scope.released or scope.stale then return nil end
    local current = scopes[scope.key]
    if current and current ~= scope then return nil end
    local interfaces = ui and ui.Interfaces
    if not interfaces then return nil end
    if scope.dynamicID < 0 then return interfaces:GetComponent(scope.interfaceID, scope.staticID) end
    return interfaces:GetComponent(scope.interfaceID, scope.staticID, scope.categoryID, scope.dynamicID)
end

local function activate(scope, component)
    if scope.released or scope.releasing or scope.stale then return false end
    local current = scopes[scope.key]
    if current and current ~= scope then return false end
    scope.component = component
    if current ~= scope then storeScope(scope) end
    local parent = scope.parent
    if parent then
        if not activate(parent, parent.component or component.parent) then return false end
        writable(parent, "children")[scope] = true
    end
    return true
end

function Lifetime.retain(component)
    local scope = Lifetime.scope(component)
    if not activate(scope, component) then return nil end
    scope.references = (scope.references or 0) + 1
    return scope
end

function Lifetime.drop(scope)
    scope.references = scope.references - 1
    prune(scope)
end

local function dispatch(entry)
    return function(...)
        local callback = entry.callback
        if callback then
            local component = ...
            local kind = type(component)
            if kind == "userdata" or kind == "table" then handles[component] = dispatchScopes[entry] end
            return callback(...)
        end
        return true
    end
end

function Lifetime.subscribe(component, hook, key, callback)
    assert(type(key) == "string", "native hooks require a string key")
    local scope = Lifetime.scope(component)
    if not activate(scope, component) then return end
    local subscriptions = scope.hooks[hook]
    if not subscriptions then
        subscriptions = {}
        writable(scope, "hooks")[hook] = subscriptions
    end
    local previous = subscriptions[key]
    if previous then previous.callback = nil end
    local entry = { callback = callback }
    dispatchScopes[entry] = scope
    subscriptions[key] = entry
    component:Subscribe(hook, key, dispatch(entry))
end

function Lifetime.unsubscribe(component, hook, key)
    assert(type(key) == "string", "native hooks require a string key")
    if component == nil then return end
    local scope = Lifetime.scope(component)
    local subscriptions = scope.hooks[hook]
    local entry = subscriptions and subscriptions[key]
    if not entry then return end
    entry.callback = nil
    subscriptions[key] = nil
    if next(subscriptions) == nil then scope.hooks[hook] = nil end
    local current = Lifetime.available(scope)
    -- Release our bookkeeping even when the client has already retired the hook.
    prune(scope)
    if current then current:Unsubscribe(hook, key) end
end

function Lifetime.addOwner(component, record)
    local scope = Lifetime.scope(component)
    if not activate(scope, component) then return scope end
    writable(scope, "owners")[record] = true
    record.scope = scope
    return scope
end

function Lifetime.removeOwner(record)
    local scope = record.scope
    if not scope then return end
    scope.owners[record] = nil
    record.scope = nil
    prune(scope)
end

function Lifetime.contains(scope, ancestor)
    while scope do
        if scope == ancestor then return true end
        scope = scope.parent
    end
    return false
end

local function gather(scope, result)
    result[#result + 1] = scope
    for child in pairs(scope.children) do
        gather(child, result)
    end
end

function Lifetime.owners(component)
    local scope = Lifetime.scope(component)
    local subtree, result = {}, {}
    gather(scope, subtree)
    for _, child in ipairs(subtree) do
        for record in pairs(child.owners) do
            result[#result + 1] = record
        end
    end
    return result
end

function Lifetime.setContext(component, context)
    local scope = Lifetime.scope(component)
    if not activate(scope, component) then return end
    scope.context = context
    context.scope = scope
end

function Lifetime.clearContext(scope, context)
    if scope and scope.context == context then
        scope.context = nil
        prune(scope)
    end
end

function Lifetime.contexts(component)
    local subtree, result = {}, {}
    gather(Lifetime.scope(component), subtree)
    for _, scope in ipairs(subtree) do
        if scope.context then result[#result + 1] = scope.context end
    end
    return result
end

function Lifetime.setCleanup(callback)
    cleanup = callback
end

-- Native cleanup resolves plugin ownership from its immediate Lua caller.
-- Keep both this _ENV upvalue and a non-tail Lua frame under pcall.
local function cleanupCall(callback, ...)
    local _ = _ENV
    callback(...)
end

-- Cleanup return values are intentionally ignored; only failure is propagated.
function Lifetime.tryCleanup(callback, ...)
    return pcall(cleanupCall, callback, ...)
end

local function attempt(first, callback, ...)
    local ok, failure = Lifetime.tryCleanup(callback, ...)
    if not ok and first == nil then return failure end
    return first
end

local function clearHooks(scope, native, first)
    local hooks = scope.hooks
    scope.hooks = EMPTY
    for hook, subscriptions in pairs(hooks) do
        for key, entry in pairs(subscriptions) do
            entry.callback = nil
            if native then first = attempt(first, native.Unsubscribe, native, hook, key) end
        end
    end
    return first
end

local function invalidate(scope)
    local subtree = {}
    gather(scope, subtree)
    -- Reused IDs belong to a different native tree. Destructors still need the
    -- old ownership records, but must never resolve or reactivate these scopes.
    for _, child in ipairs(subtree) do
        child.stale = true
        clearHooks(child, nil)
    end
end

local function forget(scope)
    scope.released, scope.releasing = true, nil
    scope.component, scope.context, scope.owners, scope.children = nil, nil, EMPTY, EMPTY
    removeScope(scope)
    local parent = scope.parent
    scope.parent = nil
    if parent then
        parent.children[scope] = nil
        prune(parent)
    end
end

local function release(scope, destroyNative, untrack)
    if scope.released or scope.releasing then return end
    scope.releasing = true
    local first = nil
    if not destroyNative then invalidate(scope) end
    if cleanup then first = attempt(first, cleanup, scope.component) end
    -- Consumer destructors can remove scopes; snapshot only after they drain.
    local subtree = {}
    gather(scope, subtree)
    for index = #subtree, 1, -1 do
        local child = subtree[index]
        local native = destroyNative and Lifetime.available(child) or nil
        first = clearHooks(child, native, first)
        if untrack and child.component then first = attempt(first, untrack, child.component) end
    end
    local native = destroyNative and Lifetime.available(scope) or nil
    for index = #subtree, 1, -1 do
        forget(subtree[index])
    end
    if native then first = attempt(first, native.Destroy, native) end
    if first ~= nil then error(first, 0) end
end

function Lifetime.register(component, untrack, parent)
    local interfaceID, staticID, categoryID, dynamicID = identity(component)
    local index = identityIndex(interfaceID, staticID, categoryID)
    local current = index and index[dynamicID]
    local key = current and current.key or identityKey(interfaceID, staticID, categoryID, dynamicID)
    local previous = scopes[key]
    if previous then release(previous, false, untrack) end
    local scope = newScope(component, key, interfaceID, staticID, categoryID, dynamicID, parent)
    scope.owned = true
    return scope
end

function Lifetime.destroy(component, _, untrack)
    if component == nil then return end
    local scope = Lifetime.scope(component)
    if scope.component == nil and not scope.released then scope.component = component end
    release(scope, true, untrack)
end

return Lifetime
