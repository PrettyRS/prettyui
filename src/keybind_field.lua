local TextField = require("src/text_field")
local Palette = require("src/core/control_palette")
local Wheel = require("src/core/wheel")
local Components = require("src/core/components")
local Tooltip = require("src/tooltip")
local Lifetime = require("src/core/component_lifetime")

local KeybindField = {}
KeybindField.__index = KeybindField

local EVENT_ID = "prettyui_keybind_field"
local DEFAULT_HEIGHT = 24
local CLEAR_SIZE = 16
local CLEAR_INSET = 4
local instances = {}
local active, hovered
local started = false

local function nativeAvailable(component)
    return component ~= nil and Lifetime.available(Lifetime.scope(component)) ~= nil
end

local function attempt(first, callback, ...)
    local ok, failure = Components.tryCleanup(callback, ...)
    if not ok and first == nil then return failure end
    return first
end

local function copy(value)
    local result = {}
    for i, key in ipairs(value or {}) do
        result[i] = key
    end
    return result
end

local function binding(value)
    local result = copy(value)
    assert(#result <= 2, "A keybind supports at most two keys")
    for i, key in ipairs(result) do
        assert(type(key) == "number" and GameKey.FromID(key) ~= nil, "A keybind must contain GameKey values")
        assert(i == 1 or key ~= result[1], "A keybind cannot repeat a key")
    end
    return result
end

local function available(field)
    return field
        and not field.disabled
        and nativeAvailable(field.root)
        and field.input
        and nativeAvailable(field.input.root)
        and field.root.visibleGlobal
end

function KeybindField.FormatValue(value)
    local labels = {}
    for i, key in ipairs(value or {}) do
        local name = GameKey.FromID(key)
        if name == "CONTROL" then
            name = "Ctrl"
        elseif name == "SHIFT" then
            name = "Shift"
        elseif name == "ALT" then
            name = "Alt"
        else
            name = name:gsub("^_", ""):gsub("_", " ")
        end
        labels[i] = name
    end
    return table.concat(labels, " + ")
end

function KeybindField.IsCapturing()
    if active and (not available(active) or Keyboard.IsBlocked()) then
        active:CancelListening()
    end
    return active ~= nil
end

function KeybindField.IsDown(value)
    if KeybindField.IsCapturing() or not value or #value == 0 or not Keyboard.IsAvailable() or Keyboard.IsBlocked() then
        return false
    end
    for _, key in ipairs(value) do
        if not Keyboard.IsGameKeyDown(key) then return false end
    end
    return true
end

local function stopEvents()
    if not started then return end
    Event.KeyDown.Unsubscribe(EVENT_ID)
    Event.KeyUp.Unsubscribe(EVENT_ID)
    Event.Logic.Unsubscribe(EVENT_ID)
    Event.WindowFocusChanged.Unsubscribe(EVENT_ID)
    Event.MiniMenuReady.Unsubscribe(EVENT_ID)
    started = false
end

local function startEvents()
    if started then return end
    started = true
    Event.KeyDown.Subscribe(EVENT_ID, function(event)
        if not KeybindField.IsCapturing() or event.isRepeat then return end
        local field, key = active, event.gameKey
        if field.releasing or field.ignored[key] or GameKey.FromID(key) == nil then return end
        for _, captured in ipairs(field.pending) do
            if captured == key then return end
        end
        if #field.pending == 2 then return end
        table.insert(field.pending, key)
        field.held[key] = true
        field:_UpdateState()
    end)
    Event.KeyUp.Subscribe(EVENT_ID, function(event)
        if not KeybindField.IsCapturing() then return end
        local field, key = active, event.gameKey
        field.ignored[key] = nil
        if not field.held[key] then return end
        field.held[key] = nil
        field.releasing = true
        if next(field.held) == nil then field:SetValue(field.pending, true) end
    end)
    Event.Logic.Subscribe(EVENT_ID, function()
        KeybindField.IsCapturing()
        if hovered and not available(hovered) then
            hovered.hovered = false
            hovered.clearHovered = false
            hovered:_UpdateState()
            hovered = nil
        end
    end)
    Event.WindowFocusChanged.Subscribe(EVENT_ID, function(event)
        if not event.hasFocus and active then active:CancelListening() end
    end)
    Event.MiniMenuReady.Subscribe(EVENT_ID, function(event)
        local field = hovered
        if not available(field) or field.defaultValue == nil then return end
        local menu = event.miniMenu
        menu:Add("Reset to default", function()
            if available(field) then field:SetValue(field.defaultValue, true) end
        end)
        -- Keep reset below the field's left-click action.
        if not field.clearHovered then
            menu:Add("Change keybind", function()
                if available(field) then field:_Click(false) end
            end)
        end
    end)
end

function KeybindField.getSize(options)
    local width = TextField.getSize(options)
    return width, options and options.height or DEFAULT_HEIGHT
end

local function buildKeybindField(parent, options)
    options = options or {}
    local self = setmetatable({}, KeybindField)
    self.value = binding(options.value)
    self.defaultValue = options.defaultValue ~= nil and binding(options.defaultValue) or nil
    self.onChange = options.onChange
    self.disabled = options.disabled == true
    self.textColour = options.colour or options.color or Palette.TEXT
    self.interfaceID = parent.interfaceID
    self.root = Components.new(ui.Layer, parent, options)
    Tooltip.own(self, self.root, parent)
    self.root:SetPos(options.x or 0, options.y or 0, options.xAnchor or 0, options.yAnchor or 0)
    local width, height = KeybindField.getSize(options)
    self.root:SetSize(width, height, options.widthAnchor or 0, options.heightAnchor or 0)
    self.root.clickthrough = true

    self.input = TextField.new(self.root, {
        width = 0,
        height = 0,
        widthAnchor = 1,
        heightAnchor = 1,
        stylesheetID = options.stylesheetID,
        inputSprite = options.inputSprite,
        disabled = self.disabled,
        maxLength = 1,
        colour = 0,
        caretColour = 0,
        selectionColour = 0,
        onChange = function(_, reason)
            self.input:SetText("")
            if reason == ui.InputFieldActionResult.SUBMIT_ON_FOCUS_LOSS then
                self:CancelListening()
            end
        end,
    })
    self.input.root.errorCaretRGBA = 0
    Wheel.bind(self.input.root, options)

    self.focusOutline = Components.new(ui.Rectangle, self.root)
    self.focusOutline:SetSize(0, 0, 1, 1)
    self.focusOutline.fill = false
    self.focusOutline.outlineThickness = 1
    self.focusOutline.clickthrough = true

    self.label = Components.new(ui.Text, self.root)
    self.label:SetPos(CLEAR_SIZE + CLEAR_INSET, 0)
    self.label:SetSize(-2 * (CLEAR_SIZE + CLEAR_INSET), 0, 1, 1)
    self.label.font = options.font or id.Font.MUSEO_SANS_15PT_REGULAR
    self.label.alignHorizontal = ui.AlignMode.CENTRE
    self.label.alignVertical = ui.AlignMode.CENTRE
    self.label.maxLines = 1
    self.label.isShadowed = options.shadowed ~= false
    self.label.clickthrough = true

    self.clearSprite = Components.new(ui.Sprite, self.root)
    self.clearSprite:SetSize(CLEAR_SIZE, CLEAR_SIZE)
    self.clearSprite:SetPos(-CLEAR_SIZE - CLEAR_INSET, -CLEAR_SIZE / 2, 1, 0.5)
    self.clearSprite.sprite = id.Sprite.RS3_CONTEXTUAL_INPUT_ERROR
    self.clearSprite.clickthrough = true
    self.clearSprite:MoveToFront()

    local parentContext = Tooltip.getContext(parent)
    self.tooltipContext = Tooltip.registerContext(
        self.root,
        parentContext and parentContext.parent or parent,
        function(target)
            local x, y
            if parentContext then
                x, y = parentContext.position(self.root)
            else
                x, y = self.root.x, self.root.y
            end
            return x + target.x, y + target.y
        end,
        parentContext
    )
    self.tooltip = Tooltip.attach(self.input.root, self.root, "change keybind", {
        followCursor = true,
        onMouseOver = function(tooltip)
            if available(self) then tooltip:Show() end
        end,
    })
    self.input.root.clickthrough = self.disabled

    local function overClear(x, y)
        local left, top = self.clearSprite.x, self.clearSprite.y
        return x >= left and x < left + CLEAR_SIZE and y >= top and y < top + CLEAR_SIZE
    end

    local function hover(_, x, y, repeated)
        if not available(self) or not nativeAvailable(self.clearSprite) or self.tooltip == nil then return false end
        hovered = self
        local clearHovered = overClear(x, y)
        if not self.hovered or self.clearHovered ~= clearHovered then
            self.hovered, self.clearHovered = true, clearHovered
            self:_UpdateState()
        end
        self.tooltip.cursorX, self.tooltip.cursorY = x, y
        local text = clearHovered and "Reset Keybind" or "change keybind"
        if self.tooltip.options.text ~= text then self.tooltip:SetText(text) end
        -- The attachment's follow-cursor hook already positions a visible
        -- tooltip on mouse repeat; do not raise and reposition it twice.
        if not repeated then self.tooltip:Show() end
        return true
    end
    Components.subscribe(self.input.root, ui.Hook.ONMOUSEOVER, "prettyui_control", hover)
    Components.subscribe(
        self.input.root,
        ui.Hook.ONMOUSEREPEAT,
        "prettyui_control",
        function(component, x, y)
            return hover(component, x, y, true)
        end
    )
    Components.subscribe(self.input.root, ui.Hook.ONMOUSELEAVE, "prettyui_control", function()
        if hovered == self then hovered = nil end
        self.hovered, self.clearHovered = false, false
        self:_UpdateState()
        return true
    end)
    Components.subscribe(self.input.root, ui.Hook.ONCLICK, "prettyui_control", function(_, x, y)
        self:_Click(self.hovered and overClear(x, y))
        return true
    end)
    instances[self] = true
    startEvents()
    self:_UpdateState()
    return self
end

function KeybindField.new(parent, options)
    return Components.withBatch(parent, function() return buildKeybindField(parent, options) end)
end

function KeybindField:_UpdateState()
    if self.tooltip and (self.disabled or not self.hovered) then self.tooltip:Hide() end
    if not nativeAvailable(self.root) then return end
    if
        not nativeAvailable(self.label)
        or not nativeAvailable(self.clearSprite)
        or not nativeAvailable(self.focusOutline)
    then
        return
    end
    self.label.content = KeybindField.FormatValue(self.pending or self.value)
    self.label.rgba = self.disabled and Palette.DISABLED_TEXT or self.textColour
    Components.setHidden(self.clearSprite, self.disabled or not self.hovered)
    Components.setHidden(self.focusOutline, self.disabled or not (self.hovered or active == self))
    self.focusOutline.rgba = active == self and Palette.CARET or Palette.SELECTED
end

function KeybindField:_Click(clear)
    if not available(self) then return end
    if clear then
        self:SetValue(self.defaultValue or {}, true)
    else
        self:StartListening()
    end
end

function KeybindField:StartListening()
    if not available(self) or not Keyboard.IsAvailable() or Keyboard.IsBlocked() then return end
    if active == self then return end
    if active then active:CancelListening() end
    self.pending, self.held, self.ignored = {}, {}, {}
    for _, key in ipairs(Keyboard.GetGameKeysDown()) do
        self.ignored[key] = true
    end
    self.releasing = false
    active = self
    self:_UpdateState()
end

function KeybindField:CancelListening()
    if active ~= self then return end
    active = nil
    self.pending, self.held, self.ignored = nil, nil, nil
    self.releasing = false
    self:_UpdateState()
end

function KeybindField:IsListening()
    return KeybindField.IsCapturing() and active == self
end

function KeybindField:GetValue()
    return copy(self.value)
end

function KeybindField:SetValue(value, notify)
    local nextValue = binding(value)
    self:CancelListening()
    self.value = nextValue
    self:_UpdateState()
    if notify == true and self.onChange then self.onChange(self, self:GetValue()) end
end

function KeybindField:SetDisabled(disabled)
    self.disabled = disabled == true
    if self.disabled then
        self:CancelListening()
        if hovered == self then hovered = nil end
        self.hovered, self.clearHovered = false, false
    end
    if self.input and nativeAvailable(self.input.root) then self.input:SetDisabled(self.disabled) end
    self:_UpdateState()
end

function KeybindField:Destroy()
    Tooltip.releaseOwner(self)
    local firstError = attempt(nil, self.CancelListening, self)
    if hovered == self then hovered = nil end
    instances[self] = nil
    if self.root then firstError = attempt(firstError, Tooltip.unregisterContext, self.root) end
    if self.input then
        firstError = attempt(firstError, self.input.Destroy, self.input)
        self.input = nil
    end
    if self.root then
        firstError = attempt(firstError, Components.destroy, self.root, self.interfaceID)
        self.root = nil
    end
    self.onChange = nil
    self.defaultValue = nil
    if next(instances) == nil then firstError = attempt(firstError, stopEvents) end
    if firstError ~= nil then error(firstError, 0) end
end

function KeybindField.Shutdown()
    if active then active:CancelListening() end
    if hovered then
        hovered.hovered, hovered.clearHovered = false, false
        hovered:_UpdateState()
    end
    hovered = nil
    stopEvents()
end

return KeybindField
