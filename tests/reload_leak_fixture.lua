-- Native records outlive their short-lived Lua proxies. The client owns hook callbacks,
-- not the proxies, and intentionally keeps callbacks after native destruction.
local Fixture = {}

local records, namespaces, loaded, callbacks, events = {}, {}, {}, {}, {}
local nextStaticID = 0
local methods = {}
local proxyMeta = {}
local handles = setmetatable({}, { __mode = "k" })

local function active(record)
    while record do
        if record.destroyed then return false end
        record = record.parent
    end
    return true
end

local function proxy(record)
    if not record then return nil end
    local handle = setmetatable({}, proxyMeta)
    handles[handle] = record
    return handle
end

local function recordOf(handle)
    return handles[handle]
end

local function nativeCaller()
    local caller = debug.getinfo(3, "f")
    for index = 1, math.huge do
        local name, value = debug.getupvalue(caller.func, index)
        assert(name, "native call has no Lua plugin environment")
        if name == "_ENV" then
            assert(type(value) == "table", "native caller environment must be a table")
            return
        end
    end
end

local function children(record)
    local result = {}
    for _, child in ipairs(record.children) do
        if active(child) then result[#result + 1] = proxy(child) end
    end
    return result
end

local function globalPosition(record)
    local x, y = 0, 0
    while record do
        x, y = x + (record.props.x or 0), y + (record.props.y or 0)
        record = record.parent
    end
    return { x = x, y = y }
end

function proxyMeta.__index(handle, key)
    local record = recordOf(handle)
    if not loaded[record.interfaceID] then error("read after interface unload: " .. tostring(key)) end
    if key == "destroyed" then return not active(record) end
    if not active(record) then error("read after native destruction: " .. tostring(key)) end
    if key == "interfaceID" or key == "staticID" or key == "categoryID" or key == "dynamicID" then
        return record[key]
    end
    if key == "parent" then return proxy(record.parent) end
    if key == "parentStatic" then return proxy(record.static) end
    if key == "children" or key == "dynamicComponents" or key == "renderChildren" then return children(record) end
    if key == "xyGlobal" then return globalPosition(record) end
    return methods[key] or record.props[key]
end

function proxyMeta.__newindex(handle, key, value)
    local record = recordOf(handle)
    if not loaded[record.interfaceID] then error("write after interface unload: " .. tostring(key)) end
    if not active(record) then error("write after native destruction: " .. tostring(key)) end
    record.props[key] = value
end

function proxyMeta.__eq(first, second)
    local left, right = recordOf(first), recordOf(second)
    if not left or not right then return false end
    return left.interfaceID == right.interfaceID
        and left.staticID == right.staticID
        and left.categoryID == right.categoryID
        and left.dynamicID == right.dynamicID
end

local function removeChild(record)
    if not record.parent then return end
    for index, child in ipairs(record.parent.children) do
        if child == record then
            table.remove(record.parent.children, index)
            break
        end
    end
end

function methods:SetPos(x, y, xParent, yParent, xSelf, ySelf)
    local props = recordOf(self).props
    props.position =
        { x = x, y = y, xParentPc = xParent or 0, yParentPc = yParent or 0, xSelfPc = xSelf or 0, ySelfPc = ySelf or 0 }
    local parent = recordOf(self).parent
    props.x = x + (parent and parent.props.width or 0) * (xParent or 0) - props.width * (xSelf or 0)
    props.y = y + (parent and parent.props.height or 0) * (yParent or 0) - props.height * (ySelf or 0)
end

function methods:SetSize(width, height, widthParent, heightParent)
    local props = recordOf(self).props
    props.size =
        { width = width, height = height, widthParentPc = widthParent or 0, heightParentPc = heightParent or 0 }
    local parent = recordOf(self).parent
    props.width = width + (parent and parent.props.width or 0) * (widthParent or 0)
    props.height = height + (parent and parent.props.height or 0) * (heightParent or 0)
end

function methods:SetX(x)
    local position = self.position
    self:SetPos(x, position.y, position.xParentPc, position.yParentPc, position.xSelfPc, position.ySelfPc)
end

function methods:SetY(y)
    local position = self.position
    self:SetPos(position.x, y, position.xParentPc, position.yParentPc, position.xSelfPc, position.ySelfPc)
end

function methods:SetWidth(width, anchor)
    local size = self.size
    self:SetSize(width, size.height, anchor or 0, size.heightParentPc)
end

function methods:SetHeight(height, anchor)
    local size = self.size
    self:SetSize(size.width, height, size.widthParentPc, anchor or 0)
end

function methods:SetScrollSize(width, height)
    self.scrollWidth, self.scrollHeight = width, height
end

function methods:SetScrollPos(x, y)
    self.scrollX, self.scrollY = x, y
end

function methods:Subscribe(hook, key, callback)
    nativeCaller()
    assert(type(key) == "string" and type(callback) == "function", "native subscriptions require a key")
    local hooks = callbacks[recordOf(self)]
    hooks[hook] = hooks[hook] or {}
    hooks[hook][key] = callback
end

function methods:Unsubscribe(hook, key)
    nativeCaller()
    if key == nil then error("anonymous native unsubscribe is unsafe") end
    assert(type(key) == "string", "native unsubscription requires a key")
    local hooks = callbacks[recordOf(self)]
    if hooks[hook] then hooks[hook][key] = nil end
end

function methods:IterateDynamicComponents(callback)
    for _, child in ipairs(recordOf(self).children) do
        if active(child) and callback(proxy(child), not child.props.hidden) then return end
    end
end

function methods:IterateStaticComponents(callback)
    local interfaceID = recordOf(self).interfaceID
    for _, host in pairs(namespaces[interfaceID]) do
        if active(host.static) and callback(proxy(host.static), host.static.props.visibleGlobal) then return end
    end
end

function methods:MoveToFront()
    local record = recordOf(self)
    removeChild(record)
    if record.parent then record.parent.children[#record.parent.children + 1] = record end
end

function methods:MoveToBack()
    local record = recordOf(self)
    removeChild(record)
    if record.parent then table.insert(record.parent.children, 1, record) end
end

local function destroyRecord(record)
    if record.destroyed then return end
    while #record.children > 0 do
        destroyRecord(record.children[#record.children])
    end
    record.destroyed = true
    removeChild(record)
    local host = namespaces[record.interfaceID] and namespaces[record.interfaceID][record.staticID]
    local category = host and host[record.categoryID]
    if category and category[record.dynamicID] == record then category[record.dynamicID] = nil end
end

function methods:Destroy()
    nativeCaller()
    destroyRecord(recordOf(self))
end

function methods:Setup(visibility, filter, length)
    self.visibility, self.filter, self.maxLength = visibility, filter, length
end

function methods:SetEntries(entries, selected)
    self.entries = entries
    self.selectedID, self.hasSelection = selected, selected ~= nil
    return true
end

function methods:Add(label, entryID)
    local entries = self.entries or {}
    entries[label] = entryID
    self.entries = entries
    return true
end

function methods:Remove(entryID)
    for label, id in pairs(self.entries or {}) do
        if id == entryID then
            self.entries[label] = nil
            return true
        end
    end
    return false
end

function methods:Clear()
    self.entries, self.selectedID, self.hasSelection = {}, nil, false
end

function methods:Select(entryID)
    self.selectedID, self.hasSelection = entryID, true
    return true
end

function methods.AddRectangle(_) end
function methods.AddGradientV(_) end
function methods.AddGradientH(_) end

function methods.ClearOpCursors(_) end
function methods.SetOpCursor(_) end
function methods.SetOp(_) end
function methods.ClearOp(_) end

local function allocation(parent, categoryID, dynamicID)
    local ancestor = parent and recordOf(parent)
    local interfaceID = ancestor and ancestor.interfaceID or 1
    if not ancestor then nextStaticID = nextStaticID + 1 end
    local static = ancestor and ancestor.static or nil
    local staticID = static and static.staticID or nextStaticID
    local category = categoryID or (ancestor and (ancestor.categoryID == -1 and 0 or ancestor.categoryID)) or -1
    local dynamic = dynamicID
    if ancestor and dynamic == nil then
        dynamic = ancestor.categoryID == -1 and 0 or ancestor.dynamicID + 1
        local host = namespaces[interfaceID] and namespaces[interfaceID][staticID]
        while host and host[category] and host[category][dynamic] and active(host[category][dynamic]) do
            dynamic = dynamic + 1
        end
    end
    return ancestor, interfaceID, static, staticID, category, dynamic
end

local function create(parent, kind, categoryID, dynamicID)
    local ancestor, interfaceID, static, staticID, category, dynamic = allocation(parent, categoryID, dynamicID)
    local record = {
        interfaceID = interfaceID,
        staticID = staticID,
        categoryID = category,
        dynamicID = dynamic or -1,
        parent = ancestor,
        static = static,
        children = {},
        props = {
            kind = kind,
            x = 0,
            y = 0,
            width = 0,
            height = 0,
            hidden = false,
            visibleGlobal = true,
            position = { x = 0, y = 0, xParentPc = 0, yParentPc = 0, xSelfPc = 0, ySelfPc = 0 },
            size = { width = 0, height = 0, widthParentPc = 0, heightParentPc = 0 },
            opConfig = { ClearOpCursors = methods.ClearOpCursors, SetOpCursor = methods.SetOpCursor },
            cursorConfig = {},
            dragConfig = {},
            entryText = {},
            text = {},
            containerSprite = {},
        },
    }
    record.static = static or record
    namespaces[interfaceID] = namespaces[interfaceID] or {}
    local host = namespaces[interfaceID][staticID] or { static = record }
    namespaces[interfaceID][staticID] = host
    host[category] = host[category] or {}
    host[category][record.dynamicID] = record
    if ancestor then ancestor.children[#ancestor.children + 1] = record end
    records[#records + 1] = record
    callbacks[record] = {}
    loaded[interfaceID] = true
    return proxy(record)
end

local function factory(kind)
    return { new = function(parent, categoryID, dynamicID) return create(parent, kind, categoryID, dynamicID) end }
end

local function countHooks(hooks)
    local count = 0
    for _, entries in pairs(hooks) do
        for _ in pairs(entries) do
            count = count + 1
        end
    end
    return count
end

function Fixture.new()
    records, namespaces, loaded, callbacks, events = {}, {}, {}, {}, {}
    nextStaticID = 0
    ui = {
        Layer = factory("layer"),
        Sprite = factory("sprite"),
        Rectangle = factory("rectangle"),
        Text = factory("text"),
        InputField = factory("input"),
        ComboField = factory("combo"),
        Canvas = factory("canvas"),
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
            ONCONTENTCHANGED = 11,
            ONSELECTIONCHANGED = 12,
        },
        Interfaces = {},
        Margin = { new = function(...) return { ... } end },
        AlignMode = { TOPLEFT = 1, CENTRE = 2 },
        TextContentVisibilityMode = { VISIBLE = 1 },
        InputFieldFilterMode = { NONE = 1 },
        InputFieldKeyHandlingMode = { DEFAULT = 1 },
        InputFieldActionResult = { CONTENT_CHANGE = 1, SUBMIT = 2, SUBMIT_ON_ESCAPE = 3, SUBMIT_ON_FOCUS_LOSS = 4 },
        SelectionChangeEvent = { SELECTED = 1 },
        DragRenderBehaviour = { INVISIBLE = 0, OPAQUE = 1, OPAQUE_OVERLAY = 2, TRANSPARENT_OVERLAY = 3 },
    }
    function ui.Interfaces.GetInterface(_, interfaceID)
        return loaded[interfaceID] and namespaces[interfaceID] or nil
    end
    function ui.Interfaces.GetComponent(_, interfaceID, staticID, categoryID, dynamicID)
        if staticID == nil then
            staticID, interfaceID = interfaceID % 65536, interfaceID // 65536
        end
        if categoryID ~= nil then
            assert(categoryID >= 0 and dynamicID >= 0, "native dynamic lookup IDs must be unsigned")
        end
        local host = namespaces[interfaceID] and namespaces[interfaceID][staticID]
        local record = categoryID == nil and host and host.static
            or host and host[categoryID] and host[categoryID][dynamicID]
        return record and active(record) and loaded[interfaceID] and proxy(record) or nil
    end
    local nextSprite = 10000
    id = {
        Sprite = setmetatable({}, {
            __index = function(table_, key)
                nextSprite = nextSprite + 1
                rawset(table_, key, nextSprite)
                return nextSprite
            end,
        }),
        Font = {
            MUSEO_SANS_15PT_REGULAR = 1,
            MUSEO_SANS_15PT_BOLD = 2,
            MUSEO_SANS_13PT_REGULAR = 3,
            CINZEL_13PT_BOLD = 4,
            MUSEO_SANS_11PT_REGULAR_MULTILINE = 5,
        },
        StyleSheet = { COMBO_DEFAULT = 1, INPUT_DEFAULT = 2 },
        VarPlayer = { TOPLEVEL_V2_SKINS_VARP = 12, TOPLEVEL_V2_TRANSPARENCY = -13, TOPLEVEL_V2_GENERAL_VARP = 14 },
        Component = { TOPLEVEL_V2__GAME_AREA = (1 << 16) | 1 },
    }
    local font = {
        baseline = 18,
        maxAscent = 14,
        maxDescent = 4,
        GetStringLineCount = function() return 1 end,
        GetStringWidth = function(_, text) return #text * 7 end,
        GetStringHeightAndLineCount = function() return 18 end,
    }
    config = {
        Font = {
            MUSEO_SANS_15PT_REGULAR = font,
            MUSEO_SANS_15PT_BOLD = font,
            MUSEO_SANS_13PT_REGULAR = font,
            CINZEL_13PT_BOLD = font,
            MUSEO_SANS_11PT_REGULAR_MULTILINE = font,
        },
        Cursor = setmetatable({}, {
            __index = function(table_, key)
                local cursor = { id = #key }
                rawset(table_, key, cursor)
                return cursor
            end,
        }),
    }
    Plugin = { resources = { image = { imageResource = true } } }
    local pointer = { x = 300, y = 200 }
    Mouse = { GetPosition = function() return pointer end }
    Keyboard = {
        IsAvailable = function() return true end,
        IsBlocked = function() return false end,
        IsAltDown = function() return false end,
    }
    game = { options = { InterfaceScale = { setting = 100 } } }
    GameKey = { ESCAPE = 27, FromID = function(key) return key == 27 and "ESCAPE" or nil end }
    for _, name in ipairs({
        "Logic",
        "Draw",
        "VarTransmit",
        "KeyDown",
        "KeyUp",
        "WindowFocusChanged",
        "MiniMenuReady",
        "SettingsLayerReady",
        "ContentLayerReady",
    }) do
        local listeners = {}
        events[name] = listeners
    end
    Event = {}
    for name, listeners in pairs(events) do
        Event[name] = {
            Subscribe = function(key, callback) listeners[key] = callback end,
            Unsubscribe = function(key)
                nativeCaller()
                listeners[key] = nil
            end,
        }
    end
    var = {
        VarPlayer = {
            TOPLEVEL_V2_LEGACY_INTERFACE = { value = 0 },
            TOPLEVEL_V2_CUSTOMIZATION_LOCK = { value = 0 },
            TOPLEVEL_V2_TRANSPARENCY = { value = 0, isVarBit = true, baseVar = { id = 12 }, varBitMask = 0xFF00 },
        },
    }
    Vector4 = { new = function(r, g, b, a) return { r = r, g = g, b = b, a = a } end }
    PersistentDB = {
        GetString = function() end,
        SetString = function() return true end,
        GetStructuredData = function() end,
        SetStructuredData = function() return true end,
        GetBool = function() end,
        SetBool = function() return true end,
        GetInt = function() end,
        SetInt = function() return true end,
    }
    local root = create(nil, "host")
    root:SetSize(1000, 700)
    local rootID = { root.interfaceID, root.staticID }
    return {
        pointer = pointer,
        root = function() return ui.Interfaces:GetComponent(rootID[1], rootID[2]) end,
        component = create,
        alias = function(handle) return proxy(recordOf(handle)) end,
        fire = function(handle, hook, key, ...)
            local bucket = callbacks[recordOf(handle)][hook] or {}
            return assert(bucket[key or "prettyui_control"], "missing native hook " .. tostring(hook))(handle, ...)
        end,
        dispatch = function(handle, hook, key) return (callbacks[recordOf(handle)][hook] or {})[key] end,
        retained = function()
            local count = 0
            for _, hooks in pairs(callbacks) do
                count = count + countHooks(hooks)
            end
            return count
        end,
        activeCallbacks = function()
            local count = 0
            for record, hooks in pairs(callbacks) do
                if active(record) and loaded[record.interfaceID] then count = count + countHooks(hooks) end
            end
            return count
        end,
        eventCount = function()
            local count = 0
            for _, listeners in pairs(events) do
                for _ in pairs(listeners) do
                    count = count + 1
                end
            end
            return count
        end,
        emit = function(name, payload)
            for _, callback in pairs(events[name]) do
                callback(payload or {})
            end
        end,
        event = function(name)
            local listeners = {}
            events[name] = listeners
            return {
                Subscribe = function(key, callback) listeners[key] = callback end,
                Unsubscribe = function(key)
                    nativeCaller()
                    listeners[key] = nil
                end,
            }
        end,
        unload = function(interfaceID) loaded[interfaceID] = nil end,
        reload = function(interfaceID) loaded[interfaceID] = true end,
        replace = function(handle)
            local old = recordOf(handle)
            local parent = proxy(old.parent)
            removeChild(old)
            old.destroyed = true
            return create(parent, old.props.kind, old.categoryID, old.dynamicID)
        end,
    }
end

return Fixture
