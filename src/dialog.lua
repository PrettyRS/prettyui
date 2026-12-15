local Window = require("src/window")
local FancyButton = require("src/fancy_button")
local Components = require("src/core/components")
local Lifetime = require("src/core/component_lifetime")

local Dialog = {}
Dialog.__index = Dialog

local DEFAULT_WIDTH = 328
local DEFAULT_HEIGHT = 150
local ACTION_GAP = 10
local ACTION_PAD = 10
local ACTION_Y = -35
local DIM_ALPHA = 0.4
local WINDOW_BORDER = 8

local records = {}
local activeRecords = {}

local function resolve(options)
    options = options or {}
    return {
        title = options.title or "",
        width = options.width or DEFAULT_WIDTH,
        height = options.height or DEFAULT_HEIGHT,
        modal = options.modal ~= false,
        content = options.content,
        actions = options.actions or {},
        categoryID = options.categoryID,
        _categoryPolicy = options._categoryPolicy,
        onDismiss = options.onDismiss,
        hideCloseButton = options.hideCloseButton == true,
    }
end

local function recordOf(parent, create)
    if parent == nil then return nil end
    local key = Lifetime.cachedKey(parent)
    if not key then key = Lifetime.key(parent) end
    local record = records[key]
    if record and record.token == Lifetime.scope(parent) then return record end
    if not create then return nil end

    local token = Lifetime.scope(parent)
    record = {
        key = key,
        parent = parent,
        interfaceID = token.interfaceID,
        token = token,
        stack = {},
    }
    records[key] = record
    activeRecords[record] = true
    return record
end

function Dialog.depth(parent)
    local record = recordOf(parent, false)
    return record and #record.stack or 0
end

local function destroyChrome(record)
    local existing = record.chrome
    if existing == nil then return end
    record.chrome = nil
    Components.destroy(existing.blocker, record.interfaceID)
    Components.destroy(existing.dim, record.interfaceID)
end

local function ensureChrome(record, firstFrame)
    local existing = record.chrome
    if existing ~= nil then return existing.dim, existing.blocker end

    local parent = Lifetime.available(record.token)
    if parent == nil then return nil, nil end
    local dim = Components.new(ui.Layer, parent, {
        _categoryPolicy = Components.policyOf(firstFrame.window.root),
    })
    dim:SetPos(0, 0)
    dim:SetSize(0, 0, 1.0, 1.0)
    dim.clickthrough = false

    local rect = Components.new(ui.Rectangle, dim)
    rect.fill = true
    rect.clickthrough = false
    rect:SetPos(0, 0)
    rect:SetSize(0, 0, 1.0, 1.0)
    rect.colour = Vector4.new(0, 0, 0, DIM_ALPHA)

    local blocker = Components.new(ui.Layer, parent, {
        _categoryPolicy = Components.policyOf(firstFrame.window.root),
    })
    blocker:SetPos(0, 0)
    blocker:SetSize(0, 0, 1.0, 1.0)
    blocker.clickthrough = false

    local hit = Components.new(ui.Rectangle, blocker)
    hit.fill = true
    hit.clickthrough = false
    hit:SetPos(0, 0)
    hit:SetSize(0, 0, 1.0, 1.0)
    hit.colour = Vector4.new(0, 0, 0, 0)

    record.chrome = { dim = dim, blocker = blocker }
    return dim, blocker
end

local function raise(component)
    if component == nil then return end
    if component.Show ~= nil then
        component:Show()
        return
    end
    component:MoveToFront()
end

local function syncChrome(record)
    local stack = record.stack
    if #stack == 0 then
        destroyChrome(record)
        if records[record.key] == record then records[record.key] = nil end
        activeRecords[record] = nil
        record.parent, record.token = nil, nil
        return
    end

    if Lifetime.available(record.token) == nil then
        destroyChrome(record)
        return
    end

    local firstModal
    for _, frame in ipairs(stack) do
        if frame.options.modal then
            firstModal = frame
            break
        end
    end

    local top = stack[#stack]
    local dim, blocker
    if firstModal then
        dim, blocker = ensureChrome(record, firstModal)
    else
        destroyChrome(record)
    end

    raise(dim)
    for index = 1, #stack - 1 do
        raise(stack[index].window)
    end
    if top.options.modal then raise(blocker) end
    raise(top.window)
end

local function pop(frame, skipDestroy)
    if frame.closed then return end
    frame.closed = true

    local record = frame.record
    local stack = record.stack
    for index = #stack, 1, -1 do
        if stack[index] == frame then
            table.remove(stack, index)
            break
        end
    end

    local ok, failure = true, nil
    if not skipDestroy and frame.window ~= nil then
        frame.window.onClose = nil
        ok, failure = pcall(frame.window.Destroy, frame.window)
    end
    local synced, syncFailure = pcall(syncChrome, record)
    if not ok then error(failure, 0) end
    if not synced then error(syncFailure, 0) end
end

local function dismissRecord(record)
    local stack, first = record.stack, nil
    while #stack > 0 do
        local ok, failure = pcall(pop, stack[#stack], false)
        if not ok and first == nil then first = failure end
    end
    if first ~= nil then error(first, 0) end
end

function Dialog.dismissAll(parent)
    local record = recordOf(parent, false)
    if record then dismissRecord(record) end
end

function Dialog.Shutdown()
    local pending = {}
    for record in pairs(activeRecords) do
        pending[#pending + 1] = record
    end
    for _, record in ipairs(pending) do
        dismissRecord(record)
    end
end

local function footerWidth(actions)
    if actions == nil or #actions == 0 then return 0 end
    local total = ACTION_PAD * 2
    for index, action in ipairs(actions) do
        if index > 1 then total = total + ACTION_GAP end
        total = total + FancyButton.getSize(action.label or "")
    end
    return total
end

local function resolveWindowWidth(options)
    local footer = footerWidth(options.actions) + WINDOW_BORDER * 2
    return math.max(options.width, footer)
end

local function bindAction(frame, slot)
    return function()
        if frame.closed or slot.disabled then return end
        if slot.action.onClick == nil or slot.action.onClick() == true then
            pop(frame, false)
        end
    end
end

local function mountActions(window, frame, actions)
    local slots = {}
    frame.actionSlots = slots
    local x = -ACTION_PAD
    for index = #actions, 1, -1 do
        local action = actions[index]
        local label = action.label or ""
        local width = FancyButton.getSize(label)
        x = x - width
        local slot = {
            action = action,
            disabled = action.disabled == true,
        }
        slots[action] = slot
        slot.button = window:AddFancyButton(label, bindAction(frame, slot), {
            variant = action.variant or "neutral",
            disabled = slot.disabled,
            tooltip = action.tooltip,
            xAnchor = 1,
            yAnchor = 1,
            x = x,
            y = ACTION_Y,
        })
        x = x - ACTION_GAP
    end
end

function Dialog.new(parent, options)
    if parent == nil then error("Dialog requires a parent component") end
    options = resolve(options)

    local self = setmetatable({
        window = nil,
        options = options,
        closed = false,
    }, Dialog)

    local width, height = resolveWindowWidth(options), options.height
    local window = Window.new(parent, {
        categoryID = options.categoryID,
        _categoryPolicy = options._categoryPolicy,
        title = options.title,
        x = -math.floor(width / 2),
        y = -math.floor(height / 2),
        xAnchor = 0.5,
        yAnchor = 0.5,
        width = width,
        height = height,
        minWidth = width,
        minHeight = height,
        maxWidth = width,
        maxHeight = height,
        destroyOnClose = true,
        onClose = function()
            if self.closed then return end
            if options.onDismiss ~= nil then options.onDismiss() end
            pop(self, true)
        end,
        hideCloseButton = options.hideCloseButton == true,
    })

    self.window = window
    local innerDestroy = window.Destroy
    function window.Destroy(windowSelf)
        local popped, failure = pcall(pop, self, true)
        local destroyed, destroyFailure = pcall(innerDestroy, windowSelf)
        if not popped then error(failure, 0) end
        if not destroyed then error(destroyFailure, 0) end
    end

    local record = recordOf(parent, true)
    self.record = record
    record.stack[#record.stack + 1] = self
    local built, failure = pcall(function()
        if options.content ~= nil then options.content(window) end
        mountActions(window, self, options.actions)
        syncChrome(record)
    end)
    if not built then
        pcall(window.Destroy, window)
        error(failure, 0)
    end
    return self
end

function Dialog:SetActionDisabled(action, disabled)
    local slot = self.actionSlots[action]
    if slot == nil then error("Dialog:SetActionDisabled: unknown action") end
    slot.disabled = disabled == true
    local button = slot.button
    if button ~= nil and button.SetDisabled ~= nil then
        button:SetDisabled(slot.disabled)
    end
end

function Dialog:Destroy()
    pop(self, false)
end

return Dialog
