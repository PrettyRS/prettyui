local Interfaces = require("tests/interface_fixture")

local function expect(actual, expected, message)
    assert(actual == expected, message .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local function moveInRenderOrder(component, front)
    local siblings = component.parent and component.parent.renderOrder
    if not siblings then return end
    for index, sibling in ipairs(siblings) do
        if sibling == component then
            table.remove(siblings, index)
            break
        end
    end
    table.insert(siblings, front and #siblings + 1 or 1, component)
end

-- Resolve native size anchors on access, including after an ancestor changes size.
local function component(parent, categoryID, dynamicID)
    local value = {
        parent = parent,
        x = 0,
        y = 0,
        hidden = false,
        subscriptions = {},
        opConfig = { ClearOpCursors = function() end, SetOpCursor = function() end },
        cursorConfig = {},
    }
    setmetatable(value, {
        __index = function(self, key)
            if key == "width" then return (self.w or 0) + (parent and parent.width or 0) * (self.wa or 0) end
            if key == "height" then return (self.h or 0) + (parent and parent.height or 0) * (self.ha or 0) end
        end,
    })
    function value:SetPos(x, y)
        self.x, self.y = x, y
    end
    function value:SetX(x) self.x = x end
    function value:SetY(y) self.y = y end
    function value:SetSize(w, h, wa, ha)
        self.w, self.h, self.wa, self.ha = w, h, wa, ha
    end
    function value:SetWidth(w, wa)
        self.w, self.wa = w, wa
    end
    function value:SetHeight(h, ha)
        self.h, self.ha = h, ha
    end
    function value:SetScrollSize(w, h)
        self.scrollWidth, self.scrollHeight = w, h
    end
    function value:SetScrollPos(x, y)
        self.scrollX, self.scrollY = x, y
    end
    function value:Subscribe(hook, name, callback) self.subscriptions[hook] = callback or name end
    function value:Unsubscribe(hook) self.subscriptions[hook] = nil end
    function value:MoveToFront() moveInRenderOrder(self, true) end
    function value:MoveToBack() moveInRenderOrder(self, false) end
    function value:Destroy() self.destroyed = true end
    Interfaces.component(value, parent, categoryID, dynamicID)
    if parent then
        -- Exercise a native default order where category-zero content precedes
        -- nonzero artwork, rather than assuming construction order wins.
        local siblings = parent.renderOrder or {}
        parent.renderOrder = siblings
        local position = #siblings + 1
        for index, sibling in ipairs(siblings) do
            if
                sibling.categoryID > value.categoryID
                or (sibling.categoryID == value.categoryID and sibling.dynamicID > value.dynamicID)
            then
                position = index
                break
            end
        end
        table.insert(siblings, position, value)
    end
    return value
end

local enum = setmetatable({}, { __index = function(_, key) return key end })
ui = {
    Layer = { new = component },
    Sprite = { new = component },
    Text = { new = component },
    Rectangle = { new = component },
    Hook = enum,
    AlignMode = enum,
}
id = { Sprite = enum, Font = enum }
ui.ObjectQuantityDisplayMode = enum
local font = {
    baseline = 18,
    GetStringLineCount = function() return 1 end,
    GetStringWidth = function(_, text) return #text * 7 end,
}
config = { Cursor = enum, Font = { MUSEO_SANS_15PT_REGULAR = font, CINZEL_13PT_BOLD = font } }
Keyboard = { IsAvailable = function() return false end }
Event = { Logic = { Subscribe = function() end, Unsubscribe = function() end } }

local Layout = require("src/core/layout")
local SimpleView = require("src/simple_view")

local COLUMNS = { { key = "a", label = "A", width = 100 } }
local noop = function() end
local parent = component()
parent:SetSize(1000, 800)

local function rectOf(control)
    local root = control.root or control
    return root.x, root.y, root.width, root.height
end

-- existing layout
-- Positions and sizes of a page that uses none of the flex options, captured on main before the
-- feature existed.
local EXPECTED = {
    { 14, 12, 354.0, 28.0 },
    { 14, 48.0, 354.0, 24.0 },
    { 14, 74.0, 354.0, 76.0 },
    { 14, 158.0, 40, 24.0 },
    { 62, 158.0, 40, 24.0 },
    { 14, 190.0, 100, 96.0 },
    { 0, 294.0, 382.0, 60.0 },
    { 14, 362.0, 72, 72.0 },
    { 14, 442.0, 354.0, 80.0 },
    { 0, 0, 88.0, 24.0 },
    { 0, 32, 88.0, 24.0 },
    { 0, 530.0, 382.0, 160.0 },
    { 14, 12, 354.0, 60.0 },
    { 14, 80, 354.0, 24.0 },
    { 14, 698.0, 24, 24.0 },
    { 14, 730.0, 72, 72.0 },
    { 14, 810.0, 354.0, 260.0 },
    { 14, 1078.0, 354.0, 260.0 },
    { 14, 1346.0, 354.0, 260.0 },
    { 14, 1614.0, 40, 40.0 },
    { 14, 1662.0, 40, 40.0 },
    { 14, 1710.0, 354.0, 160.0 },
    { 14, 1878.0, 354.0, 44.0 },
    { 14, 1930.0, 354.0, 44.0 },
    { 14, 1982.0, 24, 24.0 },
    { 14, 2014.0, 32, 32.0 },
    { 14, 2054.0, 354.0, 23.0 },
    { 14, 2085.0, 125, 27.0 },
    { 14, 2120.0, 24, 24.0 },
    contentHeight = 2158,
}

local snapshot = SimpleView.new(parent, { width = 400, height = 600 })
local controls = {
    snapshot:AddTitle("Title"),
    snapshot:AddText("Body text"),
    snapshot:AddList({ height = 76, entries = { "a", "b", "c" } }),
    snapshot:AddSimpleButton("One", noop),
    snapshot:AddSimpleButton("Two", noop, { inline = true }),
    snapshot:AddTable({ width = 300, height = 96, columns = COLUMNS, rows = {} }),
    snapshot:AddDivider({}),
    snapshot:AddSpinner({}),
}
local section = snapshot:AddCollapseButton("Section", { expanded = true })
controls[#controls + 1] = section
controls[#controls + 1] = section:AddSimpleButton("Inside one", noop)
controls[#controls + 1] = section:AddSimpleButton("Inside two", noop)
local snapshotTabs = snapshot:AddTabs({ "First", "Second" }, { height = 160 })
controls[#controls + 1] = snapshotTabs
controls[#controls + 1] = snapshotTabs:GetPage(1):AddList({ height = 60, entries = { "x" } })
controls[#controls + 1] = snapshotTabs:GetPage(1):AddText("In a tab")
-- Every other component this fixture can build. Text fields, keybind fields and combo boxes need a
-- native input field and are left to their own tests.
controls[#controls + 1] = snapshot:AddSprite(1, {})
controls[#controls + 1] = snapshot:AddBigSpinner({})
controls[#controls + 1] = snapshot:AddTimeGraph({ metric = { id = "gold" } })
controls[#controls + 1] = snapshot:AddBarChart({})
controls[#controls + 1] = snapshot:AddHistogram({})
controls[#controls + 1] = snapshot:AddItemSlot(nil, {})
controls[#controls + 1] = snapshot:AddItemGrid({}, {})
controls[#controls + 1] = snapshot:AddPanel({})
controls[#controls + 1] = snapshot:AddRadioButton({ "One", "Two" }, {})
controls[#controls + 1] = snapshot:AddCheckboxButton({ "One", "Two" }, {})
controls[#controls + 1] = snapshot:AddColourPicker({})
controls[#controls + 1] = snapshot:AddRibbonButton(1, noop, {})
controls[#controls + 1] = snapshot:AddSlider({})
controls[#controls + 1] = snapshot:AddFancyButton("Fancy", noop, {})
controls[#controls + 1] = snapshot:AddSpriteButton("menu", noop, {})

for index, control in ipairs(controls) do
    local x, y, width, height = rectOf(control)
    local want = EXPECTED[index]
    expect(table.concat({ x, y, width, height }, ","), table.concat(want, ","), "existing layout, control " .. index)
end
expect(snapshot.contentHeight, EXPECTED.contentHeight, "existing layout, content height")

-- grow
local growing = SimpleView.new(parent, { width = 400, height = 400 })
local top = growing:AddList({ height = 76, grow = 1, entries = { "a" } })
local button = growing:AddSimpleButton("Middle", noop)
local bottom = growing:AddList({ height = 96, grow = 1, entries = { "b" } })
-- fixed: 12 + 76 + 8 + 24 + 8 + 96 + 14 = 238, spare = 162, 81 each
expect(top.root.height, 157, "first grower takes half the spare height")
expect(bottom.root.height, 177, "second grower takes the other half")
expect(button.root.y, 12 + 157 + 8, "items below a grower move down")
expect(growing.contentHeight, 238, "content height stays the minimum the content needs")

growing:SetSize(400, 500)
expect(top.root.height, 207, "growers follow the host getting taller")
growing:SetSize(400, 200)
expect(top.root.height, 76, "growers return to their minimum when the content overflows")
expect(bottom.root.height, 96, "second grower returns to its minimum too")

growing:SetSize(400, 400)
button:Destroy()
-- the freed 24 + 8 is shared out: spare = 194, 97 each
expect(top.root.height, 173, "destroying a sibling gives its space to the growers")

local weighted = SimpleView.new(parent, { width = 400, height = 235 })
local a = weighted:AddList({ height = 40, grow = 2, entries = {} })
local b = weighted:AddList({ height = 40, grow = 1, entries = {} })
-- fixed 12 + 40 + 8 + 40 + 14 = 114, spare = 121 -> 80 and 40, remainder 1 to the last
expect(a.root.height, 120, "weight 2 takes two shares")
expect(b.root.height, 81, "the rounding pixel goes to the last grower")

-- a grown tabs block passes its height down, so a grower on its page fills it
local host = SimpleView.new(parent, { width = 400, height = 400 })
local tabs = host:AddTabs({ "One" }, { height = 100, grow = 1 })
local inner = tabs:GetPage(1):AddTable({ width = 300, height = 60, grow = 1, columns = COLUMNS, rows = {} })
-- tabs: 400 - 12 - 14 = 374. page: 374 - 42 (tab strip). table: 332 - 12 - 14
expect(tabs.root.height, 374, "tabs fill the host")
expect(inner.height, 306, "a table on the page fills the page")

inner:SetSize(nil, 400)
expect(inner.height, 400, "SetSize on a growing table becomes its new minimum")

-- containers
local page = SimpleView.new(parent, { width = 400, height = 400 })
local group = page:AddContainer()
local first = group:AddSimpleButton("First", noop)
local second = group:AddSimpleButton("Second", noop)
local after = page:AddSimpleButton("After", noop)
local firstRoot = first.root
expect(second.root.y, 24 + 8, "a container stacks its children with its gap")
expect(group.root.height, 24 + 8 + 24, "a container is as tall as its content")
expect(after.root.y, 12 + 56 + 8, "content below a container sits under it")

local filler = page:AddContainer({ grow = 1 })
local list = filler:AddList({ height = 40, grow = 1, entries = {} })
-- used so far: 12 + 56 + 8 + 24 + 8 = 108, bottom padding 14 -> the container gets 400 - 122 = 278
expect(filler.root.height, 278, "a growing container takes the host's spare height")
expect(list.root.height, 278, "a grower inside it fills the container")

page:SetSize(400, 300)
expect(filler.root.height, 178, "a grown container shrinks back with its host")

group:Destroy()
expect(firstRoot.destroyed, true, "destroying a container destroys its children")

-- rows
local wide = SimpleView.new(parent, { width = 600, height = 400, layout = { padding = 0, startY = 0 } })
local row = wide:AddContainer({ direction = "row", grow = 1 })
local left = row:AddContainer({ width = 250 })
local right = row:AddContainer({ grow = 1 })
local leftList = left:AddList({ grow = 1, height = 40, entries = {} })
local nested = right:AddContainer({ direction = "row" })
local half = nested:AddContainer({ grow = 1 })
local otherHalf = nested:AddContainer({ grow = 1 })

expect(left.root.width, 250, "a fixed child of a row keeps its width")
expect(right.root.x, 250 + 8, "the next child starts after the gap")
expect(right.root.width, 600 - 250 - 8, "a growing child takes the rest of the width")
expect(left.root.height, 400, "children of a row are as tall as the row")
expect(leftList.root.height, 400, "a grower inside a row's child fills it")
-- right is 342 wide, minus the 8 gap, split in two
expect(half.root.width, 167, "nested rows split their own width")
expect(otherHalf.root.width, 167, "nested rows split their own width evenly")

wide:SetSize(200, 400)
expect(right.root.width, 0, "a row narrower than its fixed children gives growers no extra width")

-- In the client, text re-wraps as soon as its width changes and reports its new height while the row
-- is still laying itself out. The row has to end up as tall as the re-wrapped content.
local wrapping = SimpleView.new(parent, { width = 300, height = 400 })
local wrapRow = wrapping:AddContainer({ direction = "row" })
local cell = wrapRow:AddContainer({ grow = 1 })
local label = cell:AddText("Wraps when narrow")
local setCellWidth = cell._SetFlowWidth
cell._SetFlowWidth = function(self, width)
    setCellWidth(self, width)
    Layout.resize(cell, label, 60)
end
wrapping:SetSize(200, 400)
expect(wrapRow.root.height, 60, "a row follows a child that gets taller while the row is laid out")

-- table width
local sized = SimpleView.new(parent, { width = 500, height = 300 })
local plain = sized:AddTable({ height = 60, columns = COLUMNS, rows = {} })
local filling = sized:AddTable({ height = 60, fillWidth = true, stretch = true, columns = COLUMNS, rows = {} })
local tableRow = sized:AddContainer({ direction = "row" })
local rowTable = tableRow:AddTable({ width = 200, height = 60, fillWidth = true, columns = COLUMNS, rows = {} })
expect(plain.width, 600, "a table keeps its default width unless asked to fill")
expect(filling.width, 500 - 14 - 14, "a fill-width table takes the host's content width")
expect(rowTable.width, 200, "a row decides the width of a fill-width table inside it")
sized:SetSize(400, 300)
expect(filling.width, 400 - 14 - 14, "a fill-width table follows the host's width")

-- Filling the width stretches the columns too, unless the caller turns that off.
local full = SimpleView.new(parent, { width = 500, height = 300 })
local fillOnly = full:AddTable({ height = 60, fillWidth = true, columns = COLUMNS, rows = {} })
local fixedColumns = full:AddTable({ height = 60, fillWidth = true, stretch = false, columns = COLUMNS, rows = {} })
expect(fillOnly.root.width, 500 - 14 - 14, "a fill-width table is drawn as wide as the host's content")
full:SetSize(700, 300)
expect(fillOnly.root.width, 700 - 14 - 14, "a fill-width table is drawn wider when the host grows")
expect(fixedColumns.root.width, 100, "a fill-width table keeps its column widths when stretch is off")

-- A growing table reports its grown height whenever its width changes. That is not a new minimum.
local filled = SimpleView.new(parent, { width = 500, height = 600 })
local grownTable =
    filled:AddTable({ height = 96, grow = 1, fillWidth = true, stretch = true, columns = COLUMNS, rows = {} })
filled:AddSimpleButton("Below", noop)
filled:SetSize(500, 100)
expect(grownTable.height, 96, "a growing fill-width table returns to its own minimum")

local flickers = 0
local steady = SimpleView.new(parent, { width = 400, height = 400 })
steady:RegisterWidthTarget({ _OnContentWidthChanged = function() flickers = flickers + 1 end })
steady:AddList({ height = 40, grow = 1, entries = {} })
for index = 1, 3 do
    steady:AddSimpleButton("Button " .. index, noop)
end
expect(flickers, 0, "adding below a grower doesn't show and hide the host's scrollbar")

-- The page's scrollbar appears because of the row's own content, while the row is laying itself out.
local narrowing = SimpleView.new(parent, { width = 400, height = 200 })
local columns = narrowing:AddContainer({ direction = "row" })
local tallColumn = columns:AddContainer({ grow = 1 })
local otherColumn = columns:AddContainer({ grow = 1 })
tallColumn:AddList({ height = 300, entries = {} })
expect(
    otherColumn.root.x + otherColumn.root.width,
    columns.root.width,
    "a row keeps its children inside it when the host's scrollbar appears"
)

-- The second column is exactly as tall as the row made it, so its height never changes.
local even = SimpleView.new(parent, { width = 600, height = 400 })
local evenRow = even:AddContainer({ direction = "row" })
local shrinking = evenRow:AddContainer({ grow = 1 })
local unchanged = evenRow:AddContainer({ grow = 1 })
local removable = {}
for index = 1, 3 do
    removable[index] = shrinking:AddSimpleButton("Left " .. index, noop)
    unchanged:AddSimpleButton("Right " .. index, noop)
end
removable[3]:Destroy()
removable[2]:Destroy()
expect(evenRow.root.height, 24 * 3 + 8 * 2, "a row stays as tall as its tallest column when another shrinks")

-- A section expands, the host's scrollbar appears and text re-wraps taller, all inside one layout pass.
local rewrapping = SimpleView.new(parent, { width = 400, height = 300 })
local paragraph = rewrapping:AddText("A long paragraph that wraps")
local expanding = rewrapping:AddCollapseButton("Section", { expanded = false })
expanding:AddList({ height = 200, entries = {} })
local lastGrower = rewrapping:AddList({ height = 100, grow = 1, entries = {} })
rewrapping:RegisterWidthTarget({
    _OnContentWidthChanged = function()
        Layout.resize(rewrapping, paragraph, rewrapping.content.width < 400 and 42 or 24)
    end,
})
expanding:SetExpanded(true)
expect(
    rewrapping.contentHeight,
    lastGrower.root.y + lastGrower.root.height + 14,
    "the host can scroll to all of its content after a child gets taller mid-layout"
)

local tabbed = SimpleView.new(parent, { width = 600, height = 400, layout = { padding = 0 } })
local tabRow = tabbed:AddContainer({ direction = "row" })
local rowTabs = tabRow:AddTabs({ "One" }, { height = 100 })
tabRow:AddContainer({ width = 200 })
expect(rowTabs.root.width, 600 - 200 - 8, "tabs take the width a row has left")
expect(rowTabs:GetPage(1).contentWidth, 600 - 200 - 8, "a tab page follows the width of its tabs")

local tabColumn = tabbed:AddContainer({ direction = "row" })
local columnTabs = tabColumn:AddContainer({ grow = 1 }):AddTabs({ "One" }, { height = 100 })
tabColumn:AddContainer({ width = 200 })
expect(columnTabs:GetPage(1).contentWidth, 600 - 200 - 8, "a tab page follows the container its tabs are in")

-- A slider places its thumb from its width, so it has to hear about a width the row gives it.
local sliderRow = tabbed:AddContainer({ direction = "row" })
local slider = sliderRow:AddSlider({ min = 0, max = 10, value = 10 })
local thumbAtFullWidth = slider.thumb.x
sliderRow:AddContainer({ width = 200 })
expect(slider.thumb.x < thumbAtFullWidth, true, "a slider in a row moves its thumb when the row narrows it")

print("flex_layout_test: ok")
