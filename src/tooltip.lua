local Components = require("src/core/components")
local Lifetime = require("src/core/component_lifetime")
local Sprites = require("src/core/sprites")
local clamp = require("src/core/math").clamp
local WorldMap = require("src/core/world_map")

local Tooltip = {}

local BORDER_SIZE = 10
local PADDING_X = 8
local PADDING_Y = 5
local OFFSET = 6
local CURSOR_OFFSET = 12
local DEFAULT_MAX_WIDTH = 240
local FALLBACK_LINE_HEIGHT = 18
local TEXT_COLOUR = 0xE3D7CFFF
local HOOK_ID = "prettyui_tooltip"
local contexts = {}
local lifetimeContexts = setmetatable({}, { __mode = "k" })
local ownerRecords = setmetatable({}, { __mode = "k" })
local ownerSequence = 0
local destroyContext

local function contextFor(collection)
    local key = Lifetime.key(collection)
    local context = key and contexts[key] or nil
    if context and context.scope == Lifetime.scope(collection) then return context end
    return nil
end

local function attempt(first, callback, ...)
    local ok, failure = Components.tryCleanup(callback, ...)
    if not ok and first == nil then return failure end
    return first
end

local function enclosingContext(scope)
    while scope do
        local context = contexts[scope.key]
        if context and context.active and context.scope == scope then return context end
        scope = scope.parent
    end
    return nil
end

local function resolveContext(collection)
    return collection ~= nil and enclosingContext(Lifetime.scope(collection)) or nil
end

local function ownershipContext(scope)
    local context = enclosingContext(scope)
    if context then return context end
    local lifetime = lifetimeContexts[scope]
    if not lifetime then
        lifetime = { ownedWidgets = {} }
        lifetimeContexts[scope] = lifetime
    end
    return lifetime
end

function Tooltip.own(owner, root, parent)
    if root == nil or type(owner) ~= "table" or type(owner.Destroy) ~= "function" then return end
    if getmetatable(owner) ~= Tooltip and owner.root == nil then return end
    local existing = ownerRecords[owner]
    if existing then return existing end
    local scope = Lifetime.scope(root)
    local parentScope = scope.parent or (parent and Lifetime.scope(parent)) or scope
    local context = ownershipContext(parentScope)
    ownerSequence = ownerSequence + 1
    local record = { widget = owner, context = context, order = ownerSequence }
    context.ownedWidgets = context.ownedWidgets or {}
    context.ownedWidgets[record] = true
    ownerRecords[owner] = record
    Lifetime.addOwner(root, record)
    if not record.scope then
        Tooltip.releaseOwner(owner)
        return nil
    end
    return record
end

function Tooltip.releaseOwner(owner)
    local record = ownerRecords[owner]
    if not record then return end
    ownerRecords[owner] = nil
    Lifetime.removeOwner(record)
    local context = record.context
    if context then context.ownedWidgets[record] = nil end
    record.widget, record.context = nil, nil
end

local function blockedByOwner(record, activeScopes, activeRecords)
    local context = record.context
    local host = context and context.ownerWindow
    local hostRecord = host and ownerRecords[host]
    if hostRecord and hostRecord ~= record and activeRecords[hostRecord] then return true end
    local scope = record.scope and record.scope.parent
    while scope do
        if activeScopes[scope] then return true end
        scope = scope.parent
    end
    return false
end

function Tooltip.destroyOwned(collection)
    if collection == nil then return end
    local pending = Lifetime.owners(collection)
    local first
    while #pending > 0 do
        local activeScopes, activeRecords = {}, {}
        for _, record in ipairs(pending) do
            if record.widget and record.scope then
                activeScopes[record.scope] = true
                activeRecords[record] = true
            end
        end

        local frontier = {}
        for _, record in ipairs(pending) do
            if record.widget and record.scope and not blockedByOwner(record, activeScopes, activeRecords) then
                frontier[#frontier + 1] = record
            end
        end
        table.sort(frontier, function(left, right) return left.order > right.order end)

        for _, record in ipairs(frontier) do
            local widget = record.widget
            if widget then
                Tooltip.releaseOwner(widget)
                first = attempt(first, widget.Destroy, widget)
            end
        end

        local remaining = {}
        for _, record in ipairs(pending) do
            if record.widget and record.scope then remaining[#remaining + 1] = record end
        end
        pending = remaining
    end
    if Lifetime.scope(collection).releasing then
        for _, context in ipairs(Lifetime.contexts(collection)) do
            first = attempt(first, destroyContext, context)
        end
    end
    if first ~= nil then error(first, 0) end
end

local function sprite(parent, spriteID)
    local component = Components.new(ui.Sprite, parent)
    component.spriteID = spriteID
    component.clickthrough = true
    return component
end

local function normalize(value)
    if type(value) == "table" then return value end
    return { text = tostring(value or "") }
end

local TAB_GAP = 2
local function measure(text, options)
    local font = config.Font.MUSEO_SANS_11PT_REGULAR_MULTILINE
    local maxWidth = options.maxWidth or DEFAULT_MAX_WIDTH
    local width = options.width
    if width == nil then
        local succeeded, textWidth = pcall(function() return font:GetStringWidth(text, false) end)
        width = math.min(maxWidth, (succeeded and textWidth or #text * 7) + PADDING_X * 2)
    end
    width = math.max(BORDER_SIZE * 2 + 1, width)

    local contentWidth = math.max(1, width - PADDING_X * 2)
    local height = options.height
    if height == nil then
        local succeeded, textHeight = pcall(
            function()
                return font:GetStringHeightAndLineCount(text, contentWidth, font.baseline, false, false, false)
            end
        )
        if succeeded then
            height = textHeight + PADDING_Y * 2
        else
            local lines = math.max(1, math.ceil((#text * 7) / contentWidth))
            height = lines * FALLBACK_LINE_HEIGHT + PADDING_Y * 2
        end
    end
    return width, math.max(BORDER_SIZE * 2 + 1, height)
end

local RIGHT_ORDER = { "right", "left", "below", "above" }
local LEFT_ORDER = { "left", "right", "below", "above" }
local BELOW_ORDER = { "below", "above", "right", "left" }
local ABOVE_ORDER = { "above", "below", "right", "left" }
local RIGHT_ONLY = { "right" }
local LEFT_ONLY = { "left" }
local BELOW_ONLY = { "below" }
local ABOVE_ONLY = { "above" }

local function placementOrder(preferred, fallback)
    if fallback == false then
        if preferred == "left" then return LEFT_ONLY end
        if preferred == "below" then return BELOW_ONLY end
        if preferred == "above" then return ABOVE_ONLY end
        return RIGHT_ONLY
    end
    if preferred == "left" then return LEFT_ORDER end
    if preferred == "below" then return BELOW_ORDER end
    if preferred == "above" then return ABOVE_ORDER end
    return RIGHT_ORDER
end

local function placedPosition(placement, targetX, targetY, targetWidth, targetHeight, width, height, offset)
    if placement == "left" then return targetX - width - offset, targetY end
    if placement == "below" then return targetX, targetY + targetHeight + offset end
    if placement == "above" then return targetX, targetY - height - offset end
    return targetX + targetWidth + offset, targetY
end

local function fitsParent(x, y, width, height, parentWidth, parentHeight, margin)
    return x >= margin and y >= margin and x + width <= parentWidth - margin and y + height <= parentHeight - margin
end

function Tooltip.getContext(collection)
    return contextFor(collection)
end

function Tooltip.registerContext(collection, parent, position, parentContext)
    local key = Lifetime.key(collection)
    local context = {
        key = key,
        scope = Lifetime.scope(collection),
        collection = collection,
        parent = parent,
        position = position,
        parentContext = parentContext,
        children = {},
        tooltips = {},
        ownedWidgets = {},
        active = true,
    }
    Lifetime.setContext(collection, context)
    contexts[key] = context
    if parentContext then table.insert(parentContext.children, context) end
    return context
end

local function unlinkContext(context)
    local parent = context.parentContext
    context.parentContext = nil
    if not parent then return end
    for index = #parent.children, 1, -1 do
        if parent.children[index] == context then
            table.remove(parent.children, index)
            break
        end
    end
end

destroyContext = function(context)
    if context == nil or not context.active then return end
    context.active = false
    if contexts[context.key] == context then contexts[context.key] = nil end
    unlinkContext(context)
    local first = attempt(nil, Tooltip.destroyOwned, context.collection)
    while #context.children > 0 do
        first = attempt(first, destroyContext, context.children[#context.children])
    end
    while #context.tooltips > 0 do
        local tooltip = context.tooltips[#context.tooltips]
        table.remove(context.tooltips)
        first = attempt(first, tooltip.Destroy, tooltip)
    end
    Lifetime.clearContext(context.scope, context)
    context.ownedWidgets = {}
    context.children = {}
    context.tooltips = {}
    context.ownerWindow = nil
    context.key, context.scope, context.collection, context.parent, context.position = nil, nil, nil, nil, nil
    if first ~= nil then error(first, 0) end
end

function Tooltip.unregisterContext(collection)
    destroyContext(contextFor(collection))
end

local function moveContextTooltipsToFront(context)
    if context == nil or not context.active then return end
    for _, tooltip in ipairs(context.tooltips) do
        local parts = tooltip._parts
        if parts ~= nil and ui.Interfaces:GetInterface(tooltip.interfaceID) ~= nil and parts.root.hidden ~= true then
            parts.root:MoveToFront()
        end
    end
    for _, child in ipairs(context.children) do
        moveContextTooltipsToFront(child)
    end
end

function Tooltip.moveContextTooltipsToFront(collection)
    moveContextTooltipsToFront(contextFor(collection))
end

local function hideContextTooltips(context)
    if context == nil or not context.active then return end
    for _, tooltip in ipairs(context.tooltips) do
        tooltip:Hide()
    end
    for _, child in ipairs(context.children) do
        hideContextTooltips(child)
    end
end

function Tooltip.hideContextTooltips(collection)
    hideContextTooltips(contextFor(collection))
end

function Tooltip.bind(owner, target, parent, value, field)
    field = field or "tooltip"
    Tooltip.own(owner, owner.root or target, parent)
    owner._tooltipBindings = owner._tooltipBindings or {}
    local binding = {
        target = target,
        parent = parent,
        targetScope = Lifetime.scope(target),
        parentScope = Lifetime.scope(parent),
        active = true,
    }
    owner._tooltipBindings[field] = binding
    owner[field] = Tooltip.attach(target, parent, value)
    return owner[field]
end

function Tooltip.set(owner, value, field)
    field = field or "tooltip"
    local bindings = owner and owner._tooltipBindings
    local binding = bindings and bindings[field]
    if binding == nil or not binding.active then return false end
    if not Lifetime.available(binding.targetScope) or not Lifetime.available(binding.parentScope) then return false end

    local attachment = owner[field]
    if attachment ~= nil and value ~= nil and type(value) ~= "table" then
        return attachment:SetText(value)
    end
    if attachment ~= nil then attachment:Destroy() end
    owner[field] = Tooltip.attach(binding.target, binding.parent, value)
    return true
end

function Tooltip.unbind(owner, field)
    field = field or "tooltip"
    local bindings = owner and owner._tooltipBindings
    local binding = bindings and bindings[field]
    if binding == nil or not binding.active then return false end

    binding.active = false
    local attachment = owner[field]
    if attachment ~= nil then attachment:Destroy() end
    owner[field] = nil
    bindings[field] = nil
    if next(bindings) == nil then owner._tooltipBindings = nil end
    return true
end

local function buildParts(self)
    local parts = {}
    parts.root = Components.newContent(self.parent, { _categoryPolicy = self._categoryPolicy })
    parts.root:SetSize(self.width, self.height)
    Components.setHidden(parts.root, true)
    parts.root.clickthrough = true

    local frame = Sprites.CONTENT_FRAME

    parts.centre = sprite(parts.root, frame.centre)
    parts.centre:SetPos(BORDER_SIZE, BORDER_SIZE)
    parts.centre:SetSize(-BORDER_SIZE * 2, -BORDER_SIZE * 2, 1.0, 1.0)
    parts.centre.isTiling = true

    parts.top = sprite(parts.root, frame.top)
    parts.top:SetPos(BORDER_SIZE, 0)
    parts.top:SetSize(-BORDER_SIZE * 2, BORDER_SIZE, 1.0)
    parts.top.isTiling = true

    parts.bottom = sprite(parts.root, frame.bottom)
    parts.bottom:SetPos(BORDER_SIZE, -BORDER_SIZE, 0, 1.0)
    parts.bottom:SetSize(-BORDER_SIZE * 2, BORDER_SIZE, 1.0)
    parts.bottom.isTiling = true

    parts.right = sprite(parts.root, frame.right)
    parts.right:SetPos(-BORDER_SIZE, BORDER_SIZE, 1.0)
    parts.right:SetSize(BORDER_SIZE, -BORDER_SIZE * 2, 0, 1.0)
    parts.right.isTiling = true

    parts.left = sprite(parts.root, frame.left)
    parts.left:SetPos(0, BORDER_SIZE)
    parts.left:SetSize(BORDER_SIZE, -BORDER_SIZE * 2, 0, 1.0)
    parts.left.isTiling = true

    parts.topRight = sprite(parts.root, frame.topRight)
    parts.topRight:SetPos(-BORDER_SIZE, 0, 1.0)
    parts.topRight:SetSize(BORDER_SIZE, BORDER_SIZE)

    parts.topLeft = sprite(parts.root, frame.topLeft)
    parts.topLeft:SetSize(BORDER_SIZE, BORDER_SIZE)

    parts.bottomRight = sprite(parts.root, frame.bottomRight)
    parts.bottomRight:SetPos(-BORDER_SIZE, -BORDER_SIZE, 1.0, 1.0)
    parts.bottomRight:SetSize(BORDER_SIZE, BORDER_SIZE)

    parts.bottomLeft = sprite(parts.root, frame.bottomLeft)
    parts.bottomLeft:SetPos(0, -BORDER_SIZE, 0, 1.0)
    parts.bottomLeft:SetSize(BORDER_SIZE, BORDER_SIZE)

    parts.label = Components.new(ui.Text, parts.root)
    parts.label:SetPos(PADDING_X, PADDING_Y)
    parts.label:SetSize(-PADDING_X * 2, -PADDING_Y * 2, 1.0, 1.0)
    parts.label.content = tostring(self.options.text or "")
    parts.label.font = id.Font.MUSEO_SANS_11PT_REGULAR_MULTILINE
    parts.label.rgba = TEXT_COLOUR
    if self.options._nisTab then parts.label.isShadowed = true end
    parts.label.maxLines = 0
    parts.label.clickthrough = true
    self._parts = parts
end

local function build(self)
    return Components.withBatch(self.parent, function()
        buildParts(self)
    end)
end

local function release(self)
    if self._parts == nil then return end
    local parts = self._parts
    self._parts = nil
    Components.destroy(parts.root, self.interfaceID)
end

local PARTS = {
    root = true,
    label = true,
    centre = true,
    top = true,
    bottom = true,
    left = true,
    right = true,
    topLeft = true,
    topRight = true,
    bottomLeft = true,
    bottomRight = true,
}

function Tooltip:__index(key)
    if not PARTS[key] then return Tooltip[key] end
    if self._parts == nil and self.target ~= nil and Lifetime.available(self.targetScope) then
        build(self)
    end
    if self._parts == nil then return nil end
    self.keepBuilt = true
    return self._parts[key]
end

local function installHooks(self, target, options, hoverHandlers)
    target.clickthrough = false
    Components.subscribe(target, ui.Hook.ONMOUSEOVER, HOOK_ID, function(_, x, y)
        if self.followCursor then
            self.cursorX, self.cursorY = x, y
        end
        if hoverHandlers and hoverHandlers.onMouseOver then
            hoverHandlers.onMouseOver(self)
        elseif
            not options._nisTab or (not target.hidden and target.enabled ~= false and not WorldMap.isSuspended())
        then
            self:Show()
        end
        return true
    end)
    Components.subscribe(target, ui.Hook.ONMOUSELEAVE, HOOK_ID, function()
        if hoverHandlers and hoverHandlers.onMouseLeave then
            hoverHandlers.onMouseLeave(self)
        else
            self:Hide()
        end
        return true
    end)

    if self.followCursor then
        Components.subscribe(target, ui.Hook.ONMOUSEREPEAT, HOOK_ID, function(_, x, y)
            if
                self._parts ~= nil
                and Lifetime.available(Lifetime.scope(self._parts.root))
                and self._parts.root.hidden ~= true
            then
                self.cursorX, self.cursorY = x, y
                self:Show()
            end
            return true
        end)
    end
end

local function buildTooltip(target, parent, value, hoverHandlers)
    if value == nil then return nil end
    local options = normalize(value)
    local width, height = measure(tostring(options.text or ""), options)

    local self = setmetatable({}, Tooltip)
    self.target = target
    self.targetClickthrough = target.clickthrough
    self.options = options
    self.followCursor = hoverHandlers and hoverHandlers.followCursor == true
    self.width = width
    self.height = height
    self.context = options.parent == nil and resolveContext(parent) or nil
    self.parent = options.parent or (self.context and self.context.parent) or parent
    self.interfaceID = self.parent.interfaceID
    self.targetScope = Lifetime.scope(target)
    self.parentScope = Lifetime.scope(self.parent)

    self._categoryPolicy = Components.checkContentParent(self.parent, {
        _categoryPolicy = Components.policyOf(target, options, parent),
    })
    -- callers with their own leave handling reuse one tooltip across hovers so only the rest release on hide
    self.keepBuilt = hoverHandlers ~= nil and hoverHandlers.onMouseLeave ~= nil

    Tooltip.own(self, target, parent)
    if self.context then table.insert(self.context.tooltips, self) end
    local ok, failure = pcall(installHooks, self, target, options, hoverHandlers)
    if not ok then
        pcall(self.Destroy, self)
        error(failure, 0)
    end
    return self
end

function Tooltip.attach(target, parent, value, hoverHandlers)
    if value == nil then return nil end
    local options = normalize(value)
    local context = options.parent == nil and resolveContext(parent) or nil
    local attachmentParent = options.parent or (context and context.parent) or parent
    return Components.withBatch(
        attachmentParent,
        function()
            return buildTooltip(target, parent, value, hoverHandlers)
        end
    )
end

local function contextPosition(context, target, targetScope)
    local scope = targetScope and targetScope.parent
    if not scope or scope == context.scope then return context.position(target) end
    local offsetX, offsetY = target.x or 0, target.y or 0
    while scope.parent and scope.parent ~= context.scope do
        local layer = Lifetime.available(scope)
        if layer then
            offsetX = offsetX + (layer.x or 0)
            offsetY = offsetY + (layer.y or 0)
        end
        scope = scope.parent
    end
    if scope.parent ~= context.scope then return context.position(target) end
    local top = Lifetime.available(scope)
    if not top then return target.x or 0, target.y or 0 end
    local x, y = context.position(top)
    return x + offsetX, y + offsetY
end

local function placementAnchor(self)
    local targetX = self.target.x or 0
    local targetY = self.target.y or 0
    if self.context and self.context.active then
        targetX, targetY = contextPosition(self.context, self.target, self.targetScope)
    end
    local targetWidth = self.target.width or 0
    local targetHeight = self.target.height or 0

    if self.followCursor and self.cursorX ~= nil and self.cursorY ~= nil then
        -- Hover coordinates are local interface units; reuse the overlay context origin.
        return targetX + self.cursorX, targetY + self.cursorY, 0, 0, CURSOR_OFFSET
    end
    return targetX, targetY, targetWidth, targetHeight, OFFSET
end

local function tabPosition(x, y, width, height, tipWidth, tipHeight, margin)
    x = x + math.floor((width - tipWidth) / 2)
    local above = y - tipHeight - TAB_GAP
    if above >= margin then return x, above end
    return x, y + height + TAB_GAP
end

function Tooltip:Show()
    if self.target == nil or not Lifetime.available(self.targetScope) or not Lifetime.available(self.parentScope) then
        return
    end
    if self._parts == nil then build(self) end
    local targetX, targetY, targetWidth, targetHeight, offset = placementAnchor(self)
    local parentWidth = self.parent and (self.parent.width or 0) or 0
    local parentHeight = self.parent and (self.parent.height or 0) or 0
    local margin = self.options.boundsMargin or OFFSET
    local x, y
    if self.options._nisTab then
        x, y = tabPosition(targetX, targetY, targetWidth, targetHeight, self.width, self.height, margin)
    else
        for _, placement in ipairs(placementOrder(self.options.placement, self.options.placementFallback)) do
            x, y =
                placedPosition(placement, targetX, targetY, targetWidth, targetHeight, self.width, self.height, offset)
            if
                parentWidth <= 0
                or parentHeight <= 0
                or fitsParent(x, y, self.width, self.height, parentWidth, parentHeight, margin)
            then
                break
            end
        end
    end
    x = self.options.x or x
    y = self.options.y or y
    if self.options.constrainToParent ~= false and parentWidth > 0 and parentHeight > 0 then
        local maxX = math.max(margin, parentWidth - self.width - margin)
        local maxY = math.max(margin, parentHeight - self.height - margin)
        x = clamp(x, margin, maxX)
        y = clamp(y, margin, maxY)
    end
    self._parts.root:SetPos(x, y)
    Components.setHidden(self._parts.root, false)
    self._parts.root:MoveToFront()
end

function Tooltip:_RefreshIfVisible()
    local parts = self._parts
    if parts and Lifetime.available(Lifetime.scope(parts.root)) and not parts.root.hidden then self:Show() end
end

function Tooltip:SetText(text)
    if self.target == nil or not Lifetime.available(self.targetScope) or not Lifetime.available(self.parentScope) then
        return false
    end

    text = tostring(text or "")
    self.options.text = text
    self.width, self.height = measure(text, self.options)
    if self._parts == nil then return true end
    self._parts.root:SetSize(self.width, self.height)
    self._parts.label.content = text

    if self._parts.root.hidden ~= true then self:Show() end
    return true
end

function Tooltip:Hide()
    self.cursorX, self.cursorY = nil, nil
    if not self.keepBuilt then
        release(self)
    elseif self._parts ~= nil and Lifetime.available(Lifetime.scope(self._parts.root)) then
        Components.setHidden(self._parts.root, true)
    end
end

function Tooltip:Destroy()
    Tooltip.releaseOwner(self)
    local target = self.target
    if target then
        Components.unsubscribe(target, ui.Hook.ONMOUSEOVER, HOOK_ID)
        Components.unsubscribe(target, ui.Hook.ONMOUSELEAVE, HOOK_ID)
        if self.followCursor then Components.unsubscribe(target, ui.Hook.ONMOUSEREPEAT, HOOK_ID) end
        local available = Lifetime.available(self.targetScope)
        if available then available.clickthrough = self.targetClickthrough end
    end
    self.target, self.targetScope = nil, nil
    release(self)
    self.parent, self.parentScope = nil, nil
    if self.context then
        local attachments = self.context.tooltips
        for index = #attachments, 1, -1 do
            if attachments[index] == self then
                table.remove(attachments, index)
                break
            end
        end
        self.context = nil
    end
end

Components.setLifetimeCleanup(Tooltip.destroyOwned)

return Tooltip
