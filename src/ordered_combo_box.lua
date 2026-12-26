local List = require("src/list")
local Lifetime = require("src/core/component_lifetime")
local Palette = require("src/core/control_palette")
local Tooltip = require("src/tooltip")
local Wheel = require("src/core/wheel")
local clamp = require("src/core/math").clamp
local Components = require("src/core/components")

local OrderedComboBox = {}
OrderedComboBox.__index = OrderedComboBox
local activeCombo = nil

local DEFAULT_WIDTH = 240
local DEFAULT_HEIGHT = 30
local DEFAULT_ENTRY_HEIGHT = 24
local DEFAULT_MAX_VISIBLE_ENTRIES = 8
local DEFAULT_TEXT_COLOUR = Palette.TEXT
local BUTTON_WIDTH = 24
local CONTENT_TOP_INSET = 3

local function isAvailable(component)
    return component ~= nil and Lifetime.available(Lifetime.scope(component)) ~= nil
end

local function anchorVisible(root)
    if root.visibleGlobal == false then return false end
    while root do
        if root.hidden == true then return false end
        root = root.parent
    end
    return true
end

local function entryParts(entry, fallbackID)
    if type(entry) == "table" then
        return tostring(entry.label or entry.text or ""), entry.id or entry.value or fallbackID
    end
    return tostring(entry), fallbackID
end

function OrderedComboBox.sortEntries(entries)
    local result = {}
    for index, entry in ipairs(entries or {}) do
        local label, entryID = entryParts(entry, index)
        local order = type(entry) == "table" and entry.order or nil
        if order ~= nil and (type(order) ~= "number" or order ~= math.floor(order)) then
            error("ComboBox entry order must be an integer")
        end
        result[index] = {
            id = entryID,
            label = label,
            order = order,
            index = index,
        }
    end
    table.sort(result, function(left, right)
        if left.order ~= right.order then
            if left.order == nil then return false end
            if right.order == nil then return true end
            return left.order < right.order
        end
        if left.label ~= right.label then return left.label < right.label end
        return left.index < right.index
    end)
    return result
end

local function findOwnerWindow(context)
    while context do
        if context.ownerWindow then return context.ownerWindow end
        context = context.parentContext
    end
end

local function resolveScroll(parent, options)
    if options._scrollController ~= nil then return options._scrollController end
    return Wheel.findScroll and Wheel.findScroll(parent) or nil
end

local function layoutButton(self)
    if self.searchable then
        self.button:SetPos(-BUTTON_WIDTH, 0, 1.0, 0)
        self.button:SetSize(BUTTON_WIDTH, 0, 0, 1.0)
    else
        self.button:SetPos(0, 0, 0, 0)
        self.button:SetSize(0, 0, 1.0, 1.0)
    end
end

local function buildHeader(self, parent, options)
    self.root = Components.new(ui.Layer, parent, options)
    Tooltip.own(self, self.root, parent)
    self.root:SetPos(options.x or 0, options.y or 0, options.xAnchor or 0, options.yAnchor or 0)
    self.root:SetSize(
        options.width or DEFAULT_WIDTH,
        options.height or DEFAULT_HEIGHT,
        options.widthAnchor or 0,
        options.heightAnchor or 0
    )
    Wheel.bind(self.root, options)

    -- Keep the native frame and dropdown-button artwork as the visual shell.
    self.shell = Components.new(ui.ComboField, self.root)
    self.shell.stylesheetID = options.stylesheetID or id.StyleSheet.COMBO_DEFAULT
    self.shell:SetSize(0, 0, 1.0, 1.0)
    self.shell.clickthrough = true

    self.input = Components.new(ui.InputField, self.root)
    self.input.stylesheetID = options.inputStylesheetID or id.StyleSheet.INPUT_DEFAULT
    self.input:SetSize(-BUTTON_WIDTH, 0, 1.0, 1.0)
    self.input:Setup(ui.TextContentVisibilityMode.VISIBLE, ui.InputFieldFilterMode.NONE, options.maxLength or 0)
    self.input.inputMode = options.inputMode or ui.InputFieldKeyHandlingMode.DEFAULT
    self.input.contentMargin = options.contentMargin or ui.Margin.new(8, CONTENT_TOP_INSET, 4, 0)
    self.input.text.font = options.font or id.Font.MUSEO_SANS_15PT_REGULAR
    self.input.text.rgba = options.colour or options.color or DEFAULT_TEXT_COLOUR
    self.input.text.isShadowed = options.shadowed ~= false
    self.input.emptyTextRGBA = options.placeholderColour or options.placeholderColor or Palette.DISABLED_TEXT
    self.input.caretRGBA = options.caretColour or options.caretColor or Palette.CARET
    self.input.selectionHighlightRGBA = options.selectionColour or options.selectionColor or Palette.SELECTED
    self.input.containerSprite.alpha = 0
    self.input.clickthrough = not self.searchable

    self.button = Components.new(ui.Layer, self.root)
    layoutButton(self)
    self.button.clickthrough = false
    Wheel.bind(self.input, options)
    Wheel.bind(self.button, options)
    self.input:MoveToFront()
    self.button:MoveToFront()
end

local function buildBackdrop(self, policy)
    local backdrop = Components.new(ui.Layer, self.overlayParent, { _categoryPolicy = policy })
    backdrop:SetPos(0, 0)
    backdrop:SetSize(0, 0, 1.0, 1.0)
    Components.setHidden(backdrop, true)

    local function bindDismiss(target)
        target.clickthrough = false
        Components.subscribe(target, ui.Hook.ONCLICK, "prettyui_control", function()
            self:_Close()
            return false
        end)
        Components.subscribe(target, ui.Hook.ONSCROLLWHEEL, "prettyui_control", function()
            self:_Close()
            return false
        end)
    end

    if self.searchable then
        backdrop.clickthrough = true
        self._backdropRegions = {}
        for _, name in ipairs({ "top", "bottom", "left", "right" }) do
            local region = Components.new(ui.Layer, backdrop)
            bindDismiss(region)
            self._backdropRegions[name] = region
        end
    else
        bindDismiss(backdrop)
    end
    return backdrop
end

local function registerOverlays(self)
    if not self.ownerWindow then return end
    local function isOverlayVisible()
        return self.open and not self._clipped and anchorVisible(self.root)
    end
    self.ownerWindow:_RegisterOverlay(self.backdrop, isOverlayVisible, function() end)
    self.ownerWindow:_RegisterOverlay(self.dropdown.root, isOverlayVisible, function()
        if not self.open then return end
        if isAvailable(self.backdrop) then self.backdrop:MoveToFront() end
        self:_LayoutDropdown()
        if isAvailable(self.dropdown.root) then self.dropdown.root:MoveToFront() end
    end)
end

local function buildOrderedComboBox(parent, options, overlayParent, policy)
    options = options or {}
    local self = setmetatable({}, OrderedComboBox)
    self.parent = parent
    self.context = Tooltip.getContext(parent)
    self.overlayParent = overlayParent
    self.overlayInterfaceID = overlayParent.interfaceID
    self.ownerWindow = findOwnerWindow(self.context)
    self.onChange = options.onChange
    self._scrollController = resolveScroll(parent, options)
    self.disabled = options.disabled == true
    self.searchable = options.searchable ~= false
    self.open = false
    self.entryHeight = options.entryHeight or DEFAULT_ENTRY_HEIGHT
    self.maxVisibleEntries = options.maxVisibleEntries
        or options.dropdownMaxVisibleEntries
        or DEFAULT_MAX_VISIBLE_ENTRIES
    self.entries = {}
    self.entriesByID = {}
    self._pendingInputContents = {}

    self.interfaceID = parent.interfaceID
    buildHeader(self, parent, options)

    self.backdrop = buildBackdrop(self, policy)
    self.dropdown = List.new(self.overlayParent, {
        _categoryPolicy = policy,
        width = options.width or DEFAULT_WIDTH,
        height = self.entryHeight + 2,
        entryHeight = self.entryHeight,
        font = options.font,
        colour = options.colour or options.color,
        disabledColour = options.disabledTextColour or options.disabledTextColor,
        backgroundColour = options.dropdownBackgroundColour or options.dropdownBackgroundColor,
        borderColour = options.dropdownBorderColour or options.dropdownBorderColor,
        hoverColour = options.hoverColour or options.hoverColor,
        selectedColour = options.selectedColour or options.selectedColor,
        shadowed = options.shadowed,
        _onEntryClick = function(_, entryID)
            self:Select(entryID, true, ui.SelectionChangeEvent.SELECTED)
            self:_Close()
        end,
    })
    Components.setHidden(self.dropdown.root, true)

    Components.subscribe(self.input, ui.Hook.ONCLICK, "prettyui_control", function()
        if not self.disabled and not self.open then self:_Open() end
        return false
    end)
    Components.subscribe(self.button, ui.Hook.ONCLICK, "prettyui_control", function()
        if self.disabled then return false end
        if self.open then
            self:_Close()
        else
            self:_Open()
        end
        return false
    end)
    Components.subscribe(self.input, ui.Hook.ONCONTENTCHANGED, "prettyui_control", function(_, reason, content)
        for index, pending in ipairs(self._pendingInputContents) do
            if pending == content then
                -- Content events are asynchronous and some client builds omit
                -- intermediate values when assignments occur in quick succession.
                for _ = 1, index do
                    table.remove(self._pendingInputContents, 1)
                end
                return false
            end
        end
        if reason == ui.InputFieldActionResult.SUBMIT_ON_ESCAPE then
            self:_Close()
            return false
        end
        if reason == ui.InputFieldActionResult.SUBMIT_ON_FOCUS_LOSS then
            if not self.dropdown.root.isMouseOver and not self.button.isMouseOver then
                self:_Close()
            end
            return false
        end
        self:_Filter(content)
        if reason == ui.InputFieldActionResult.SUBMIT then
            local first = self:_FirstVisibleEntry()
            if first then self:Select(first.id, true) end
            self:_Close()
        elseif not self.open then
            self:_Open(false)
        end
        return false
    end)

    self:SetEntries(options.entries or options.choices or {}, options.selectedID or options.selected)
    self:SetDisabled(self.disabled)
    Tooltip.bind(self, self.root, parent, options.tooltip)

    registerOverlays(self)
    if self._scrollController then self._scrollController:RegisterClipTarget(self) end
    return self
end

function OrderedComboBox.new(parent, options)
    options = options or {}
    local context = Tooltip.getContext(parent)
    local overlayParent = options.overlayParent or (context and context.parent) or parent
    local policy = Components.policyOf(parent, options)
    if policy == "auto" then
        Components.checkContentParent(overlayParent, { _categoryPolicy = policy })
    end
    return Components.withBatch(parent, function()
        return Components.withBatch(
            overlayParent,
            function()
                return buildOrderedComboBox(parent, options, overlayParent, policy)
            end
        )
    end)
end

function OrderedComboBox:_SetInput(value)
    local content = tostring(value or "")
    if self.input.content == content then return end
    self._pendingInputContents[#self._pendingInputContents + 1] = content
    self.input.content = content
end

local function setRegion(region, x, y, width, height, widthAnchor, heightAnchor, hidden)
    if not isAvailable(region) then return end
    region:SetPos(x, y)
    region:SetSize(width, height, widthAnchor, heightAnchor)
    Components.setHidden(region, hidden)
end

function OrderedComboBox:_LayoutBackdrop(x, y, width, height)
    local regions = self._backdropRegions
    if not regions or not isAvailable(self.backdrop) then return end
    local parentWidth = self.overlayParent and (self.overlayParent.width or 0) or 0
    local parentHeight = self.overlayParent and (self.overlayParent.height or 0) or 0
    local left, top = math.max(0, x), math.max(0, y)
    local right, bottom = math.max(left, x + width), math.max(top, y + height)
    if parentWidth > 0 then
        left, right = math.min(left, parentWidth), math.min(right, parentWidth)
    end
    if parentHeight > 0 then
        top, bottom = math.min(top, parentHeight), math.min(bottom, parentHeight)
    end
    local cutHeight = bottom - top
    setRegion(regions.top, 0, 0, 0, top, 1.0, 0, top <= 0)
    setRegion(regions.bottom, 0, bottom, 0, -bottom, 1.0, 1.0, parentHeight > 0 and bottom >= parentHeight)
    setRegion(regions.left, 0, top, left, cutHeight, 0, 0, left <= 0 or cutHeight <= 0)
    setRegion(
        regions.right,
        right,
        top,
        -right,
        cutHeight,
        1.0,
        0,
        cutHeight <= 0 or (parentWidth > 0 and right >= parentWidth)
    )
end

function OrderedComboBox:_LayoutDropdown()
    local x, y = self.root.x or 0, self.root.y or 0
    if self.context and self.context.active then
        x, y = self.context.position(self.root)
    end
    local width = math.max(1, self.root.width or DEFAULT_WIDTH)
    local visible = 0
    for _, entry in ipairs(self.entries) do
        if entry.visible then visible = visible + 1 end
    end
    local rows = clamp(visible, 1, self.maxVisibleEntries)
    local height = rows * self.entryHeight + 2
    local rootHeight = self.root.height or DEFAULT_HEIGHT
    local dropdownY = y + rootHeight
    local parentHeight = self.overlayParent and (self.overlayParent.height or 0) or 0
    if parentHeight > 0 and dropdownY + height > parentHeight and y >= height then
        dropdownY = y - height
    end
    self:_LayoutBackdrop(x, y, width, rootHeight)
    self.dropdown.root:SetPos(x, dropdownY)
    self.dropdown:SetSize(width, height)
end

function OrderedComboBox:_FirstVisibleEntry()
    for _, entry in ipairs(self.entries) do
        if entry.visible then return entry end
    end
end

function OrderedComboBox:_Filter(value)
    local query = string.lower(tostring(value or ""))
    local visibleByID = {}
    for _, entry in ipairs(self.entries) do
        entry.visible = query == "" or string.find(string.lower(entry.label), query, 1, true) ~= nil
        visibleByID[entry.id] = entry.visible
    end
    self.dropdown:_SetEntriesVisible(visibleByID)
    if self.selectedID and self.entriesByID[self.selectedID] and self.entriesByID[self.selectedID].visible then
        self.dropdown:SetSelected(self.selectedID, true, false)
    end
    self.dropdown:SetScrollPosition(0)
    self:_LayoutDropdown()
end

function OrderedComboBox:_Open(clearInput)
    if self.disabled or self._clipped or not anchorVisible(self.root) then return end
    if activeCombo and activeCombo ~= self then activeCombo:_Close() end
    self.open = true
    activeCombo = self
    if self.searchable then
        if clearInput ~= false then self:_SetInput("") end
        self:_Filter(self.input.content)
    else
        self:_Filter("")
    end
    if isAvailable(self.backdrop) then
        Components.setHidden(self.backdrop, false)
        self.backdrop:MoveToFront()
    end
    Components.setHidden(self.dropdown.root, false)
    self.dropdown.root:MoveToFront()
end

function OrderedComboBox:_Close()
    if activeCombo == self then activeCombo = nil end
    self.open = false
    if isAvailable(self.backdrop) then Components.setHidden(self.backdrop, true) end
    if self.dropdown and isAvailable(self.dropdown.root) then Components.setHidden(self.dropdown.root, true) end
    if isAvailable(self.input) then self:_SetInput(self.selectedLabel or "") end
end

function OrderedComboBox:Close()
    self:_Close()
end

function OrderedComboBox:Add(label, entryID)
    if entryID == nil or self.entriesByID[entryID] then return false end
    local entries = {}
    for _, entry in ipairs(self.entries) do
        entries[#entries + 1] = { label = entry.label, id = entry.id, order = entry.order }
    end
    entries[#entries + 1] = { label = tostring(label), id = entryID }
    self:SetEntries(entries, self.selectedID)
    return true
end

function OrderedComboBox:Remove(entryID)
    if not self.entriesByID[entryID] then return false end
    local entries = {}
    for _, entry in ipairs(self.entries) do
        if entry.id ~= entryID then
            entries[#entries + 1] = { label = entry.label, id = entry.id, order = entry.order }
        end
    end
    self:SetEntries(entries, self.selectedID == entryID and nil or self.selectedID)
    return true
end

function OrderedComboBox:Clear()
    self.entries = {}
    self.entriesByID = {}
    self.selectedID = nil
    self.selectedLabel = nil
    self.dropdown:Clear()
    self:_Close()
end

function OrderedComboBox:SetEntries(entries, selectedID)
    self.entries = OrderedComboBox.sortEntries(entries)
    self.entriesByID = {}
    local listEntries = {}
    for _, entry in ipairs(self.entries) do
        entry.visible = true
        self.entriesByID[entry.id] = entry
        listEntries[#listEntries + 1] = { label = entry.label, id = entry.id }
    end
    self.dropdown:SetEntries(listEntries)
    local selectionID = self.entriesByID[selectedID] and selectedID or (self.entries[1] and self.entries[1].id)
    if selectionID then
        self:Select(selectionID, false)
    else
        self:_Close()
    end
end

function OrderedComboBox:Select(entryID, triggerEvents, eventType)
    local entry = self.entriesByID[entryID]
    if not entry then return false end
    self.selectedID = entry.id
    self.selectedLabel = entry.label
    self.dropdown:SetSelected(entry.id, true, false)
    self:_SetInput(entry.label)
    if triggerEvents == true and self.onChange then
        self.onChange(self, entry.id, entry.label, eventType or ui.SelectionChangeEvent.SELECTED)
    end
    return true
end

function OrderedComboBox:GetSelectedID()
    return self.selectedID
end

function OrderedComboBox:GetSelectedLabel()
    return self.selectedLabel
end

-- Hide native dropdown input text that isn't clipped by scrolling
-- Restore it once the dropdown scrolls back into view
local function setInputContentClipped(self, clipped)
    local input = self.input
    if input == nil or self.root == nil then return end
    local appearance = self._unclippedAppearance
    if clipped then
        if appearance then return end
        self._unclippedAppearance = {
            textRGBA = input.text.rgba,
            isShadowed = input.text.isShadowed,
            emptyTextRGBA = input.emptyTextRGBA,
            caretRGBA = input.caretRGBA,
            errorCaretRGBA = input.errorCaretRGBA,
            selectionHighlightRGBA = input.selectionHighlightRGBA,
        }
        input.text.rgba = 0
        input.text.isShadowed = false
        input.emptyTextRGBA = 0
        input.caretRGBA = 0
        input.errorCaretRGBA = 0
        input.selectionHighlightRGBA = 0
    elseif appearance then
        input.text.rgba = appearance.textRGBA
        input.text.isShadowed = appearance.isShadowed
        input.emptyTextRGBA = appearance.emptyTextRGBA
        input.caretRGBA = appearance.caretRGBA
        input.errorCaretRGBA = appearance.errorCaretRGBA
        input.selectionHighlightRGBA = appearance.selectionHighlightRGBA
        self._unclippedAppearance = nil
    end
end

function OrderedComboBox:_SetContentClipped(clipped)
    setInputContentClipped(self, clipped)
    self._clipped = clipped or not anchorVisible(self.root)
    if self._clipped and self.open then self:_Close() end
end

function OrderedComboBox:SetDisabled(disabled)
    self.disabled = disabled == true
    self.shell.enabled = not self.disabled
    self.input.enabled = not self.disabled
    self.input.clickthrough = self.disabled or not self.searchable
    self.button.enabled = not self.disabled
    self.button.clickthrough = self.disabled
    self.dropdown:SetDisabled(self.disabled)
    if self.disabled then self:_Close() end
end

function OrderedComboBox:SetTooltip(value)
    return Tooltip.set(self, value)
end

function OrderedComboBox:Destroy()
    if activeCombo == self then activeCombo = nil end
    Tooltip.releaseOwner(self)
    if self._scrollController then
        self._scrollController:UnregisterClipTarget(self)
        self._scrollController = nil
    end
    Tooltip.unbind(self)
    if self.ownerWindow then
        if self.backdrop then self.ownerWindow:_UnregisterOverlay(self.backdrop) end
        if self.dropdown and self.dropdown.root then self.ownerWindow:_UnregisterOverlay(self.dropdown.root) end
    end
    if self.backdrop then
        Components.destroy(self.backdrop, self.overlayInterfaceID)
        self.backdrop = nil
    end
    self._backdropRegions = nil
    if self.dropdown then
        self.dropdown:Destroy()
        self.dropdown = nil
    end
    if self.root then
        Components.destroy(self.root, self.interfaceID)
        self.root = nil
    end
    self.entries = {}
    self.entriesByID = {}
    self._pendingInputContents = {}
end

return OrderedComboBox
