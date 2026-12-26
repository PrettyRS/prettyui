local Interfaces = require("tests/interface_fixture")

local function expect(actual, expected, message)
    if actual ~= expected then
        error(message .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
    end
end

local function component(parent, categoryID, dynamicID)
    local result = {
        text = {},
        containerSprite = {},
        hooks = {},
        children = {},
        width = 0,
        height = 0,
    }
    function result:SetPos(x, y, xAnchor, yAnchor)
        self.x, self.y = x, y
        self.xAnchor, self.yAnchor = xAnchor or 0, yAnchor or 0
    end
    function result:SetSize(width, height, widthAnchor, heightAnchor)
        self.width, self.height = width, height
        self.widthAnchor, self.heightAnchor = widthAnchor or 0, heightAnchor or 0
    end
    function result.Setup() end
    function result:SetScrollSize(width, height)
        self.scrollWidth, self.scrollHeight = width, height
    end
    function result:SetScrollPos(x, y)
        self.scrollX, self.scrollY = x, y
    end
    function result:Subscribe(hook, name, callback)
        self.hooks[hook] = self.hooks[hook] or {}
        self.hooks[hook][name] = callback
    end
    function result:Unsubscribe(hook, name) self.hooks[hook][name] = nil end
    function result:MoveToFront() self.movedToFront = true end
    function result:MoveToBack() self.movedToFront = false end
    function result:Destroy()
        if self.destroyed then return end
        self.destroyed = true
        for _, child in ipairs(self.children) do
            child:Destroy()
        end
    end
    if parent then parent.children[#parent.children + 1] = result end
    return Interfaces.component(result, parent, categoryID, dynamicID)
end

ui = {
    Layer = {
        new = function(parent, categoryID, dynamicID)
            return component(parent, categoryID, dynamicID)
        end,
    },
    ComboField = {
        new = function(parent, categoryID, dynamicID)
            return component(parent, categoryID, dynamicID)
        end,
    },
    InputField = {
        new = function(parent, categoryID, dynamicID)
            return component(parent, categoryID, dynamicID)
        end,
    },
    Rectangle = {
        new = function(parent, categoryID, dynamicID)
            return component(parent, categoryID, dynamicID)
        end,
    },
    Sprite = {
        new = function(parent, categoryID, dynamicID)
            return component(parent, categoryID, dynamicID)
        end,
    },
    Text = {
        new = function(parent, categoryID, dynamicID)
            return component(parent, categoryID, dynamicID)
        end,
    },
    Margin = { new = function() return {} end },
    Hook = {
        ONCLICK = 1,
        ONCONTENTCHANGED = 2,
        ONHOLD = 3,
        ONRELEASE = 4,
        ONSCROLLWHEEL = 5,
        ONMOUSEOVER = 6,
        ONMOUSELEAVE = 7,
    },
    AlignMode = { CENTRE = 1 },
    TextContentVisibilityMode = { VISIBLE = 1 },
    InputFieldFilterMode = { NONE = 1 },
    InputFieldKeyHandlingMode = { DEFAULT = 1 },
    InputFieldActionResult = {
        CONTENT_CHANGE = 1,
        SUBMIT = 2,
        SUBMIT_ON_ESCAPE = 3,
        SUBMIT_ON_FOCUS_LOSS = 4,
    },
    SelectionChangeEvent = { SELECTED = 1 },
}
id = {
    StyleSheet = { COMBO_DEFAULT = 1, INPUT_DEFAULT = 2 },
    Font = { MUSEO_SANS_15PT_REGULAR = 1 },
}

local FakeList = {}
FakeList.__index = FakeList
function FakeList.new(_, options)
    local self = setmetatable({ root = component(), options = options }, FakeList)
    self.entries = {}
    return self
end
function FakeList:SetEntries(entries)
    self.entries = {}
    for _, entry in ipairs(entries) do
        self.entries[entry.id] = { label = entry.label, visible = true, selected = false }
    end
end
function FakeList:_SetEntriesVisible(visibleByID)
    for entryID, visible in pairs(visibleByID) do
        self.entries[entryID].visible = visible
    end
end
function FakeList:SetSelected(entryID, selected)
    for _, entry in pairs(self.entries) do
        entry.selected = false
    end
    self.entries[entryID].selected = selected
    return true
end
function FakeList:SetScrollPosition(value) self.scrollY = value end
function FakeList:SetSize(width, height) self.root:SetSize(width, height) end
function FakeList:SetDisabled(value) self.disabled = value end
function FakeList:Clear() self.entries = {} end
function FakeList:Destroy() self.root:Destroy() end
function FakeList:Click(entryID)
    self.options._onEntryClick(self, entryID, true)
end

package.loaded["src/list"] = FakeList
package.loaded["src/core/control_palette"] = {
    TEXT = 1,
    DISABLED_TEXT = 2,
    CARET = 3,
    SELECTED = 4,
}
local wheelBound = {}
package.loaded["src/core/wheel"] = {
    bind = function(target)
        wheelBound[#wheelBound + 1] = target
    end,
}
local contexts = setmetatable({}, { __mode = "k" })
package.loaded["src/tooltip"] = {
    getContext = function(parent) return contexts[parent] end,
    bind = function() end,
    set = function() return true end,
    unbind = function() end,
    own = function() end,
    releaseOwner = function() end,
    destroyOwned = function() end,
}
package.loaded["src/ordered_combo_box"] = nil

local OrderedComboBox = require("src/ordered_combo_box")
local changes = {}
local combo = OrderedComboBox.new(component(), {
    entries = {
        { label = "Zulu", id = 10 },
        { label = "Beta", id = 20, order = 2 },
        { label = "Alpha", id = 30, order = 2 },
        { label = "First", id = 40, order = 1 },
    },
    selectedID = 20,
    onChange = function(_, entryID, label, eventType)
        changes[#changes + 1] = { entryID, label, eventType }
    end,
})

expect(combo.entries[1].label, "First", "lowest order appears first")
expect(combo.entries[2].label, "Alpha", "equal orders sort alphabetically")
expect(combo.entries[4].label, "Zulu", "unordered entries appear last")
expect(combo:GetSelectedID(), 20, "constructor preserves selected ID")
expect(combo:GetSelectedLabel(), "Beta", "constructor preserves selected label")
expect(combo.input.content, "Beta", "closed input displays selected label")
expect(combo.input.stylesheetID, id.StyleSheet.INPUT_DEFAULT, "header input uses the native input text configuration")

combo:_Open()
expect(combo.open, true, "opening shows custom dropdown")
expect(combo.dropdown.root.hidden, false, "open dropdown is visible")
combo.input.hooks[ui.Hook.ONCONTENTCHANGED].prettyui_control(
    combo.input,
    ui.InputFieldActionResult.CONTENT_CHANGE,
    "alp"
)
expect(combo.dropdown.entries[30].visible, true, "filter keeps matching entry")
expect(combo.dropdown.entries[20].visible, false, "filter hides non-matching entry")

combo.dropdown:Click(30)
expect(combo:GetSelectedID(), 30, "row click changes selection")
expect(combo:GetSelectedLabel(), "Alpha", "row click restores clean label")
expect(combo.open, false, "row click closes dropdown")
expect(changes[1][1], 30, "row click reports selected ID")
expect(changes[1][2], "Alpha", "row click reports selected label")
combo.input.hooks[ui.Hook.ONCONTENTCHANGED].prettyui_control(
    combo.input,
    ui.InputFieldActionResult.CONTENT_CHANGE,
    "Alpha"
)
expect(combo.open, false, "programmatic selected-label event does not reopen dropdown")
expect(#combo._pendingInputContents, 0, "acknowledgement clears skipped intermediate values")

expect(combo:Select(40, false), true, "programmatic selection succeeds")
expect(#changes, 1, "silent programmatic selection does not emit callback")
combo:SetDisabled(true)
expect(combo.input.enabled, false, "disabled state reaches input")
expect(combo.dropdown.disabled, true, "disabled state reaches dropdown")

local validOrder, orderError = pcall(
    function()
        OrderedComboBox.sortEntries({ { label = "Invalid", order = 1.5 } })
    end
)
expect(validOrder, false, "fractional order is rejected")
expect(orderError:find("must be an integer", 1, true) ~= nil, true, "invalid order explains the requirement")

combo:Destroy()
expect(combo.root, nil, "destroy releases root")

-- Clip refresh uses native scroll ancestry, even when a dropdown is detached.
package.loaded["src/core/sprites"] = setmetatable({}, {
    __index = function(_, key) return key end,
})
local Scroll = require("src/core/scroll")
local viewRoot = component()
local outerContent = component(viewRoot)
local function clipScroll(content, height, parentScroll)
    local controller = setmetatable({
        content = content,
        height = height,
        scrollY = 0,
        clipTargets = {},
        childScrolls = {},
        parentScroll = parentScroll,
    }, Scroll)
    if parentScroll then parentScroll.childScrolls[controller] = true end
    return controller
end
local outerScroll = clipScroll(outerContent, 80)
local standalone = OrderedComboBox.new(outerContent, {
    y = 50,
    height = 30,
    _scrollController = outerScroll,
    entries = { { label = "First", id = 1 }, { label = "Second", id = 2 } },
})
expect(outerScroll.clipTargets[1], standalone, "combo registers with its scroll viewport")
standalone:_Open()
expect(standalone.dropdown.root.hidden, false, "no-window dropdown opens inside the viewport")
outerScroll.scrollY = 1
outerScroll:_RefreshClipTargets()
expect(standalone.open, true, "anchor fully inside its viewport keeps the dropdown open")
outerScroll.scrollY = 51
outerScroll:_RefreshClipTargets()
expect(standalone.open, false, "partially clipped upper edge closes detached dropdown")
expect(standalone.dropdown.root.hidden, true, "clipped dropdown disappears without a window")
outerScroll.scrollY = 0
outerScroll:_RefreshClipTargets()
expect(standalone.open, false, "scrolling back does not reopen a dismissed dropdown")
standalone:_Open()
expect(standalone.dropdown.root.hidden, false, "visible anchor can open again")
standalone.root:SetPos(0, 51)
outerScroll:_RefreshClipTargets()
expect(standalone.open, false, "partially clipped lower edge also closes dropdown")
standalone.root:SetPos(0, 50)
outerScroll:_RefreshClipTargets()
standalone:Destroy()
expect(#outerScroll.clipTargets, 0, "destroy unregisters the dropdown clip target")

local nestedContent = component(outerContent)
nestedContent:SetPos(0, 40)
local nestedScroll = clipScroll(nestedContent, 60, outerScroll)
local nestedCombo = OrderedComboBox.new(nestedContent, {
    y = 5,
    height = 30,
    _scrollController = nestedScroll,
    entries = { { label = "Nested", id = 3 } },
})
nestedCombo:_Open()
outerScroll.scrollY = 46
outerScroll:_RefreshClipTargets()
expect(nestedCombo.open, false, "parent viewport clips nested combo dropdown")
outerScroll.scrollY = 0
outerScroll:_RefreshClipTargets()
nestedCombo:_Open()
nestedScroll.scrollY = 6
outerScroll:_RefreshClipTargets()
expect(nestedCombo.open, false, "child viewport also clips nested combo dropdown")
nestedScroll.scrollY = 0
nestedContent.hidden = true
outerScroll:_RefreshClipTargets()
nestedCombo:_Open()
expect(nestedCombo.open, false, "hidden ancestor cannot reopen a detached dropdown")
nestedContent.hidden = false
outerScroll:_RefreshClipTargets()
nestedCombo:_Open()
expect(nestedCombo.open, true, "restored ancestor permits normal dropdown interaction")
nestedCombo:Destroy()
expect(#nestedScroll.clipTargets, 0, "nested target unregisters on destruction")

-- Check the selected word hides when clipped
local function expectWordAppearance(input, expected, message)
    expect(input.text.rgba, expected.textRGBA, message .. " (text colour)")
    expect(input.text.isShadowed, expected.isShadowed, message .. " (text shadow)")
    expect(input.emptyTextRGBA, expected.emptyTextRGBA, message .. " (placeholder colour)")
    expect(input.caretRGBA, expected.caretRGBA, message .. " (caret colour)")
    expect(input.errorCaretRGBA, expected.errorCaretRGBA, message .. " (error caret colour)")
    expect(input.selectionHighlightRGBA, expected.selectionHighlightRGBA, message .. " (selection colour)")
end
local hiddenWord = {
    textRGBA = 0,
    isShadowed = false,
    emptyTextRGBA = 0,
    caretRGBA = 0,
    errorCaretRGBA = 0,
    selectionHighlightRGBA = 0,
}
local customWord = {
    textRGBA = 0x12345680,
    isShadowed = true,
    emptyTextRGBA = 0x23456760,
    caretRGBA = 0x34567840,
    errorCaretRGBA = 0x56789A80,
    selectionHighlightRGBA = 0x45678920,
}
local function wordCombo(y)
    local result = OrderedComboBox.new(outerContent, {
        y = y,
        height = 30,
        _scrollController = outerScroll,
        colour = customWord.textRGBA,
        placeholderColour = customWord.emptyTextRGBA,
        caretColour = customWord.caretRGBA,
        selectionColour = customWord.selectionHighlightRGBA,
        entries = { { label = "Auto", id = 1, order = 1 }, { label = "Off", id = 2, order = 2 } },
    })
    result.input.errorCaretRGBA = customWord.errorCaretRGBA
    return result
end

local clippedWord = wordCombo(50)
expectWordAppearance(clippedWord.input, customWord, "word shows normally before clipping")

clippedWord.root:SetPos(0, 51)
outerScroll:_RefreshClipTargets()
expectWordAppearance(clippedWord.input, hiddenWord, "word is hidden when clipped")
expect(clippedWord.input.content, "Auto", "word is still selected while hidden")

outerScroll:_RefreshClipTargets()
expectWordAppearance(clippedWord.input, hiddenWord, "word stays hidden when clipped again")

clippedWord.root:SetPos(0, 50)
outerScroll:_RefreshClipTargets()
expectWordAppearance(clippedWord.input, customWord, "word returns to its original colours when unclipped")

clippedWord:Destroy()

local ownerWindow = { root = viewRoot, overlays = {} }
function ownerWindow:_RegisterOverlay(root, isVisible, layout)
    self.overlays[root] = { isVisible = isVisible, layout = layout }
end
function ownerWindow:_UnregisterOverlay(root) self.overlays[root] = nil end
function ownerWindow:_SyncOverlays(hidden)
    for root, overlay in pairs(self.overlays) do
        if not hidden then overlay.layout() end
        root.hidden = hidden or not overlay.isVisible()
    end
end
local overlayParent = component()
contexts[outerContent] = {
    active = true,
    parent = overlayParent,
    ownerWindow = ownerWindow,
    position = function(root) return root.x or 0, (root.y or 0) - outerScroll.scrollY end,
}
local windowCombo = OrderedComboBox.new(outerContent, {
    y = 30,
    height = 30,
    overlayParent = overlayParent,
    _scrollController = outerScroll,
    entries = { { label = "Visible", id = 4 }, { label = "Clickable", id = 5 } },
})
windowCombo:_Open()
windowCombo.dropdown:SetScrollPosition(12)
outerScroll.scrollY = 1
outerScroll:_RefreshClipTargets()
ownerWindow:_SyncOverlays(false)
expect(windowCombo.open, true, "scrolling a fully visible anchor retains its open state")
expect(windowCombo.dropdown.scrollY, 12, "overlay repositioning preserves dropdown scroll")
expect(windowCombo.dropdown.root.y, 59, "detached dropdown follows a visible anchor")
viewRoot.hidden = true
ownerWindow:_SyncOverlays(true)
expect(windowCombo.dropdown.root.hidden, true, "window hide conceals detached dropdown")
viewRoot.hidden = false
ownerWindow:_SyncOverlays(false)
expect(windowCombo.dropdown.root.hidden, false, "window show restores visible anchor dropdown")
outerScroll.scrollY = 31
outerScroll:_RefreshClipTargets()
ownerWindow:_SyncOverlays(false)
expect(windowCombo.open, false, "window scrolling closes clipped anchor dropdown")
expect(windowCombo.dropdown.root.hidden, true, "overlay sync cannot resurrect a clipped dropdown")
outerScroll.scrollY = 1
outerScroll:_RefreshClipTargets()
ownerWindow:_SyncOverlays(false)
expect(windowCombo.dropdown.root.hidden, true, "returning anchor to view does not reopen it")
windowCombo:_Open()
windowCombo.dropdown:Click(5)
expect(windowCombo:GetSelectedID(), 5, "restored dropdown remains interactive")
expect(windowCombo.open, false, "row selection closes restored dropdown")
local windowOverlay = windowCombo.dropdown.root
windowCombo:Destroy()
expect(ownerWindow.overlays[windowOverlay], nil, "destroy unregisters detached overlay")
expect(#outerScroll.clipTargets, 0, "destroy removes owner-window clip target")
contexts[outerContent] = nil

-- Exercise the detached dropdown with the real List.
package.loaded["src/list"] = nil
package.loaded["src/ordered_combo_box"] = nil
package.loaded["src/core/cursor"] = { apply = function() end }
config = { Cursor = { CURSOR_TICK = 1 } }
local RealCombo = require("src/ordered_combo_box")
local Components = require("src/core/components")
local host = component()
local autoOverlay = Components.new(ui.Layer, host, { categoryID = "auto" })
local autoOwner = Components.new(ui.Layer, autoOverlay)
local autoCombo = RealCombo.new(autoOwner, {
    categoryID = "auto",
    overlayParent = autoOverlay,
    entries = { { label = "A", id = 1 } },
})
expect(autoCombo.dropdown.root.parent, autoOverlay, "dropdown mounts on the detached overlay")
expect(autoCombo.dropdown.rows[1].root.categoryID, 0, "dropdown rows support raw extensions")
expect(ui.Layer.new(autoCombo.dropdown.rows[1].root).categoryID, 0, "raw dropdown row extensions inherit category zero")
autoCombo.dropdown.rows[1].root.hooks[ui.Hook.ONCLICK].prettyui_control()
expect(autoCombo:GetSelectedID(), 1, "real dropdown row remains selectable")
autoCombo:Destroy()

local legacyOwner = ui.Layer.new(host)
local legacyCombo = RealCombo.new(legacyOwner, {
    overlayParent = autoOverlay,
    entries = { { label = "Legacy", id = 2 } },
})
expect(
    legacyCombo.dropdown.rows[1].label.categoryID,
    0,
    "legacy dropdown controls do not inherit the auto overlay's policy"
)
legacyCombo:Destroy()

-- Opening or filtering a large dropdown mounts each visible row at most once.
local constructed = 0
local nativeNew = {}
for _, kind in ipairs({ "Layer", "Rectangle", "Sprite", "Text" }) do
    local new = ui[kind].new
    nativeNew[kind] = new
    ui[kind].new = function(...)
        constructed = constructed + 1
        return new(...)
    end
end
local worlds = {}
for index = 1, 137 do
    worlds[index] = { label = "World " .. index, id = index, order = index }
end
local largeCombo = RealCombo.new(ui.Layer.new(host), { overlayParent = autoOverlay, entries = worlds })
local function typeFilter(content)
    constructed = 0
    local onContentChanged = largeCombo.input.hooks[ui.Hook.ONCONTENTCHANGED].prettyui_control
    onContentChanged(largeCombo.input, ui.InputFieldActionResult.CONTENT_CHANGE, content)
end
constructed = 0
largeCombo:_Open()
expect(#largeCombo.dropdown.rows, 137, "large dropdown opens with every row")
expect(constructed, 0, "opening an unfiltered dropdown reuses its mounted rows")
typeFilter("world 13")
expect(#largeCombo.dropdown.rows, 9, "filter mounts only the matching rows")
expect(constructed <= 3 * 9, true, "filtering mounts each matching row once")
typeFilter("world 13")
expect(constructed, 0, "an unchanged filter reuses its mounted rows")
typeFilter("world")
expect(#largeCombo.dropdown.rows, 137, "widened filter restores every row")
expect(constructed <= 3 * 137, true, "widening the filter mounts each row once")
expect(largeCombo.dropdown.entriesByID[1].selected, true, "widened filter restores the selected row")
for kind, new in pairs(nativeNew) do
    ui[kind].new = new
end
largeCombo:Destroy()

local unsafeOverlay = Components.new(ui.Layer, autoOverlay)
local validOverlay = pcall(RealCombo.new, host, {
    categoryID = "auto",
    overlayParent = unsafeOverlay,
})
expect(validOverlay, false, "auto combo rejects nonzero overlay")

local originalLayer = ui.Layer.new
local partialRoot
ui.Layer.new = function(owner, categoryID, dynamicID)
    if owner == autoOverlay and categoryID == nil then
        error("late dropdown root failure")
    end
    local layer = originalLayer(owner, categoryID, dynamicID)
    if owner == autoOwner then partialRoot = layer end
    return layer
end
local built, buildError = pcall(RealCombo.new, autoOwner, {
    categoryID = "auto",
    overlayParent = autoOverlay,
})
ui.Layer.new = originalLayer
expect(built, false, "late dropdown failure propagates")
expect(
    buildError:find("late dropdown root failure", 1, true) ~= nil,
    true,
    "late dropdown preserves the original error"
)
expect(partialRoot.destroyed, true, "dual batch removes the partial combo shell")

local function hasWheelTarget(target)
    for _, bound in ipairs(wheelBound) do
        if bound == target then return true end
    end
    return false
end

local function testNonSearchableAndDismissal()
    local overlay = component()
    local container = component(overlay)
    wheelBound = {}
    local first = RealCombo.new(container, {
        overlayParent = overlay,
        searchable = false,
        selectedID = 2,
        entries = {
            { label = "Alpha", id = 1, order = 1 },
            { label = "Beta", id = 2, order = 2 },
            { label = "Gamma", id = 3, order = 3 },
        },
    })
    expect(first.shell.clickthrough, false, "combo shell receives hover and click when enabled")
    expect(first.input.clickthrough, true, "non-searchable combo input is clickthrough")
    expect(hasWheelTarget(first.root), true, "combo root forwards scroll wheel")
    expect(hasWheelTarget(first.shell), true, "combo shell forwards scroll wheel")
    expect(hasWheelTarget(first.input), true, "combo input forwards scroll wheel")

    first.shell.hooks[ui.Hook.ONCLICK].prettyui_control()
    expect(first.open, true, "clicking non-searchable combo opens dropdown")
    expect(first.input.clickthrough, true, "opening non-searchable combo keeps input clickthrough")
    expect(first.input.content, "Beta", "opening non-searchable combo keeps selected label")
    expect(#first.dropdown.rows, 3, "opening non-searchable combo shows all entries")
    expect(first.backdrop.hidden, false, "opening combo reveals click-outside backdrop")

    first.backdrop.hooks[ui.Hook.ONCLICK].prettyui_control()
    expect(first.open, false, "clicking outside closes combo dropdown")
    expect(first.backdrop.hidden, true, "clicking outside hides backdrop")

    first.shell.hooks[ui.Hook.ONCLICK].prettyui_control()
    first.backdrop.hooks[ui.Hook.ONSCROLLWHEEL].prettyui_control()
    expect(first.open, false, "scrolling outside closes combo dropdown")
    expect(first.backdrop.hidden, true, "scrolling outside hides backdrop")

    local second = RealCombo.new(container, {
        overlayParent = overlay,
        searchable = false,
        entries = { { label = "One", id = 1, order = 1 }, { label = "Two", id = 2, order = 2 } },
    })
    first.shell.hooks[ui.Hook.ONCLICK].prettyui_control()
    second.shell.hooks[ui.Hook.ONCLICK].prettyui_control()
    expect(first.open, false, "opening a second combo closes the first")
    expect(first.backdrop.hidden, true, "first combo backdrop hides when second opens")
    expect(second.open, true, "second combo stays open")

    second:Close()
    expect(second.open, false, "public Close() dismisses open dropdown")
    expect(second.backdrop.hidden, true, "public Close() hides backdrop")

    first:SetDisabled(true)
    expect(first.shell.clickthrough, true, "disabling combo makes shell clickthrough")
    first:SetDisabled(false)
    expect(first.shell.clickthrough, false, "re-enabling combo restores shell interaction")
    expect(first.input.clickthrough, true, "re-enabling non-searchable combo keeps input clickthrough")

    local searchable = RealCombo.new(container, {
        overlayParent = overlay,
        searchable = true,
        entries = { { label = "One", id = 1, order = 1 }, { label = "Two", id = 2, order = 2 } },
    })
    expect(searchable.shell.clickthrough, false, "searchable combo shell receives native hover and click")
    expect(searchable.input.clickthrough, false, "searchable combo input accepts first-click focus")
    searchable.shell.hooks[ui.Hook.ONCLICK].prettyui_control()
    expect(searchable.open, true, "clicking searchable combo shell opens dropdown")
    searchable:Close()
    expect(searchable.input.clickthrough, false, "closing searchable combo keeps input interactive")

    first:Destroy()
    second:Destroy()
    searchable:Destroy()
end

testNonSearchableAndDismissal()

local function expectRegion(region, x, y, width, height, widthAnchor, heightAnchor, hidden, label)
    expect(region.x, x, label .. " x")
    expect(region.y, y, label .. " y")
    expect(region.width, width, label .. " width")
    expect(region.height, height, label .. " height")
    expect(region.widthAnchor, widthAnchor, label .. " widthAnchor")
    expect(region.heightAnchor, heightAnchor, label .. " heightAnchor")
    expect(region.hidden, hidden, label .. " hidden")
end

local function testSearchableBackdropCutout()
    local overlay = component()
    overlay:SetSize(400, 300)
    local container = component(overlay)
    local searchable = RealCombo.new(container, {
        overlayParent = overlay,
        x = 40,
        y = 50,
        width = 120,
        height = 30,
        selectedID = 2,
        entries = {
            { label = "Alpha", id = 1, order = 1 },
            { label = "Beta", id = 2, order = 2 },
            { label = "Gamma", id = 3, order = 3 },
        },
    })
    expect(searchable.searchable, true, "ordered combo defaults to searchable")
    expect(searchable.backdrop.clickthrough, true, "searchable backdrop container is clickthrough")
    for _, name in ipairs({ "top", "bottom", "left", "right" }) do
        expect(searchable._backdropRegions[name].clickthrough, false, "searchable backdrop " .. name .. " blocks input")
    end

    searchable.button.hooks[ui.Hook.ONCLICK].prettyui_control()
    expect(searchable.open, true, "arrow button opens searchable combo")
    expect(searchable.backdrop.hidden, false, "opening searchable combo shows backdrop")
    expectRegion(searchable._backdropRegions.top, 0, 0, 0, 50, 1.0, 0, false, "top strip")
    expectRegion(searchable._backdropRegions.bottom, 0, 80, 0, -80, 1.0, 1.0, false, "bottom strip")
    expectRegion(searchable._backdropRegions.left, 0, 50, 40, 30, 0, 0, false, "left strip")
    expectRegion(searchable._backdropRegions.right, 160, 50, -160, 30, 1.0, 0, false, "right strip")

    searchable.input.content = "alp"
    searchable.input.hooks[ui.Hook.ONCONTENTCHANGED].prettyui_control(
        searchable.input,
        ui.InputFieldActionResult.CONTENT_CHANGE,
        "alp"
    )
    expect(#searchable.dropdown.rows, 1, "typing filters searchable dropdown rows")

    searchable.input.hooks[ui.Hook.ONCLICK].prettyui_control()
    expect(searchable.open, true, "clicking input while open keeps searchable dropdown open")
    expect(searchable.input.content, "alp", "clicking input while open preserves typed filter")
    expect(#searchable.dropdown.rows, 1, "clicking input while open keeps filtered rows")

    searchable._backdropRegions.top.hooks[ui.Hook.ONCLICK].prettyui_control()
    expect(searchable.open, false, "clicking top backdrop strip closes searchable dropdown")
    expect(searchable.backdrop.hidden, true, "closing searchable dropdown hides backdrop")
    expect(searchable.input.content, "Beta", "closing searchable dropdown restores selected label")

    searchable.button.hooks[ui.Hook.ONCLICK].prettyui_control()
    searchable._backdropRegions.right.hooks[ui.Hook.ONSCROLLWHEEL].prettyui_control()
    expect(searchable.open, false, "scrolling backdrop strip closes searchable dropdown")
    expect(searchable.backdrop.hidden, true, "scrolling backdrop strip hides backdrop")

    searchable.root:SetPos(0, 0)
    searchable:_LayoutDropdown()
    expect(searchable._backdropRegions.top.hidden, true, "top strip hides when header touches top edge")
    expect(searchable._backdropRegions.left.hidden, true, "left strip hides when header touches left edge")
    expect(searchable._backdropRegions.bottom.hidden, false, "bottom strip stays active at top-left edge")
    expect(searchable._backdropRegions.right.hidden, false, "right strip stays active at top-left edge")

    searchable.root:SetPos(280, 270)
    searchable:_LayoutDropdown()
    expect(searchable._backdropRegions.top.hidden, false, "top strip stays active at bottom-right edge")
    expect(searchable._backdropRegions.left.hidden, false, "left strip stays active at bottom-right edge")
    expect(searchable._backdropRegions.bottom.hidden, true, "bottom strip hides when header reaches bottom edge")
    expect(searchable._backdropRegions.right.hidden, true, "right strip hides when header reaches right edge")

    local backdrop, topRegion = searchable.backdrop, searchable._backdropRegions.top
    searchable:Destroy()
    expect(searchable._backdropRegions, nil, "destroy clears backdrop region references")
    expect(backdrop.destroyed, true, "destroy removes searchable backdrop container")
    expect(topRegion.destroyed, true, "destroy removes searchable backdrop regions")
end

testSearchableBackdropCutout()
print("ordered_combo_box_test: ok")
