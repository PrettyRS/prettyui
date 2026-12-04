local Flex = require("src/core/flex")

local Layout = {}

local DEFAULT_PADDING = 14
local DEFAULT_START_Y = 12
local DEFAULT_COLUMN_GAP = 8
local DEFAULT_ROW_GAP = 8
-- A pass that something changed under runs again. The limit stops two changes chasing each other.
local MAX_FLEX_PASSES = 3

local function copyOptions(value)
    local copy = {}
    if type(value) == "table" then
        for key, option in pairs(value) do
            copy[key] = option
        end
    end
    return copy
end

local function finalizeRow(layout)
    if layout.row == nil then return end
    layout.nextY = layout.row.y + layout.row.height + layout.row.gap
    layout.row = nil
end

-- makes components with manually specified y positions occupy height in the layout.
local function stackBelowPositioned(layout, y, height, gap)
    if not layout.stackBelowPositioned then return end
    finalizeRow(layout)
    layout.nextY = math.max(layout.nextY, y + height + gap)
    layout.hasItems = true
end

local function growContent(owner, bottom)
    if owner.SetContentHeight == nil then return end
    local layout = owner._flowLayout
    owner:SetContentHeight(math.max(owner.contentHeight, bottom + layout.paddingBottom))
end

-- `viewport` is the box the content fills (any table with a numeric `height`). Hosts that pass one let
-- their growers follow its height.
function Layout.configure(owner, options, viewport)
    options = options or {}
    owner.interfaceID = owner.content.interfaceID
    local startY = options.startY or DEFAULT_START_Y
    owner._flowLayout = {
        startY = startY,
        nextY = startY,
        paddingLeft = options.paddingLeft or options.padding or DEFAULT_PADDING,
        paddingRight = options.paddingRight or options.padding or DEFAULT_PADDING,
        paddingBottom = options.paddingBottom or options.padding or DEFAULT_PADDING,
        columnGap = options.columnGap or DEFAULT_COLUMN_GAP,
        rowGap = options.rowGap or DEFAULT_ROW_GAP,
        stackBelowPositioned = options.stackBelowPositioned == true,
        direction = options.direction == "row" and "row" or nil,
        row = nil,
        hasItems = false,
        minimumContentHeight = owner.contentHeight or 0,
    }
    owner._managedFlowEntries = {}
    if viewport ~= nil then Layout.bindViewport(owner, viewport) end
end

local function placePosition(layout, options, width, height, gap, defaults)
    local absolute = options.absolute == true or options.y ~= nil
    options._flowAbsolute = absolute
    options._flowExplicitX = options.x ~= nil
    if absolute then
        options.x = options.x or layout.paddingLeft
        options.y = options.y or layout.nextY
        stackBelowPositioned(layout, options.y, height, gap)
    elseif (options.inline == true or layout.direction == "row") and layout.row ~= nil then
        options.x = options.x or layout.row.nextX
        options.y = layout.row.y + (options.offsetY or 0)
        layout.row.height = math.max(layout.row.height, (options.offsetY or 0) + height)
        layout.row.gap = math.max(layout.row.gap, gap)
        layout.row.nextX = options.x + math.max(0, width) + (options.columnGap or layout.columnGap)
    else
        finalizeRow(layout)
        local marginTop = options.marginTop
        if marginTop == nil then
            marginTop = layout.hasItems and (defaults.marginTop or 0) or (defaults.firstMarginTop or 0)
        end
        options.x = options.x or layout.paddingLeft
        options.y = layout.nextY + marginTop
        options._flowMarginTop = marginTop
        layout.row = {
            y = options.y,
            height = height,
            gap = gap,
            nextX = options.x + math.max(0, width) + (options.columnGap or layout.columnGap),
        }
        layout.hasItems = true
    end
    return absolute
end

local function placeWidth(owner, options, defaults, layout, absolute, width)
    if options.width ~= nil then return end
    if defaults.fillWidth ~= true then
        options.width = width
        return
    end
    options.width = -(layout.paddingLeft + layout.paddingRight)
    options.widthAnchor = options.widthAnchor == nil and 1.0 or options.widthAnchor
    options._flowFillWidth = options.inline == true and options.widthAnchor == 1.0
    if options._flowFillWidth then
        options.width = -(options.x + layout.paddingRight)
    end
    if options._flowFillWidth and not absolute and owner.contentWidth ~= nil then
        layout.row.nextX = options.x
            + math.max(0, owner.contentWidth + options.width)
            + (options.columnGap or layout.columnGap)
    end
end

-- `grow` shares out spare height, so it only applies to an item that owns its row and its own height.
local function growWeight(options, absolute)
    local grow = options.grow
    if type(grow) ~= "number" or grow <= 0 then return nil end
    if absolute or options.inline == true or (options.heightAnchor or 0) ~= 0 then return nil end
    return grow
end

-- In a row `grow` shares out spare width. A component that would fill the width of a page shares it
-- too, unless it was given a width of its own.
local function placeRowWidth(options, defaults, width)
    width = math.max(0, width)
    -- A width anchored to the whole host is a request to fill, not a width of the component's own.
    local fills = defaults.fillWidth == true
        and options._flowWidth == nil
        and (options.width == nil or options.widthAnchor == 1.0)
    local grow = options.grow
    if type(grow) == "number" and grow > 0 then
        options._flowGrow = grow
    elseif fills then
        options._flowGrow = 1
    end
    -- The row sets every child's width itself.
    options._flowBaseWidth = width
    options.width = width
    options.widthAnchor = 0
end

function Layout.place(owner, value, defaults)
    defaults = defaults or {}
    if owner._flowLayout == nil then Layout.configure(owner) end

    local layout = owner._flowLayout
    local options = copyOptions(value)
    if options._onScrollWheel == nil then options._onScrollWheel = owner._onScrollWheel end
    if options._scrollController == nil then options._scrollController = owner._scroll end
    local width = options._flowWidth or options.width or options.size or defaults.width or 0
    local height = options.height or options.size or defaults.height or 0
    local gap = options.marginBottom
    if gap == nil then gap = defaults.gap or layout.rowGap end
    options._flowGap = gap

    local absolute = placePosition(layout, options, width, height, gap, defaults)
    if layout.direction == "row" then
        placeRowWidth(options, defaults, width)
    else
        placeWidth(owner, options, defaults, layout, absolute, width)
        options._flowGrow = growWeight(options, absolute)
    end
    if options.height == nil then options.height = height end
    options._flowBaseHeight = height

    if options._flowBreakAfter and not absolute then finalizeRow(layout) end
    -- A host that shares out its space sets its content height when the new item is managed. Growing
    -- it here first would count the grown heights and show the scrollbar for a moment.
    if layout.direction ~= "row" and not Flex.hasGrowers(owner) then growContent(owner, options.y + height) end
    return options
end

function Layout.manage(owner, component, placement)
    Layout.track(owner, component, placement)
    -- Applies `grow` while a page is being built.
    Layout.viewportResized(owner)

    -- Component:Destroy() removes the native UI object, but the flow layout also
    -- needs to forget its row. Decorate managed Lua components so callers do not
    -- need a separate layout cleanup operation.
    if type(component) == "table" and type(component.Destroy) == "function" then
        local destroy = component.Destroy
        component.Destroy = function(self, ...)
            if owner._destroyingManagedFlow ~= true then Layout.remove(owner, self) end
            return destroy(self, ...)
        end
    end

    return component
end

function Layout.track(owner, component, placement)
    table.insert(owner._managedFlowEntries, {
        component = component,
        native = type(component) ~= "table" or component.root == nil,
        placement = placement or {},
    })
    return component
end

local function componentRoot(component)
    return component and (component.root or component) or nil
end

local function flowHeight(root, placement)
    if (placement.heightAnchor or 0) ~= 0 then return placement.height or 0 end
    return root.height or placement.height or 0
end

local function setFlowPosition(owner, root, placement, x, y, dry)
    if not dry then
        root:SetPos(x, y, placement.xAnchor or 0, placement.yAnchor or 0)
        if placement._flowFillWidth then
            root:SetWidth(-(x + owner._flowLayout.paddingRight), placement.widthAnchor)
        end
    end
    return placement._flowWidth or root.width or placement.width or placement.size or 0
end

-- Runs the flow layout over every managed entry and returns the content bottom. `heightOf` supplies
-- each entry's height, and `dry` measures without moving anything.
local function placeEntries(owner, heightOf, dry)
    local layout = owner._flowLayout
    layout.nextY = layout.startY
    layout.row = nil
    layout.hasItems = false
    local contentBottom = layout.startY
    for _, entry in ipairs(owner._managedFlowEntries or {}) do
        local root = componentRoot(entry.component)
        local placement = entry.placement
        if root ~= nil then
            local height = heightOf(root, placement, entry)
            local gap = placement._flowGap or layout.rowGap

            if placement._flowAbsolute == true then
                local y = root.y or placement.y or 0
                contentBottom = math.max(contentBottom, y + height)
                stackBelowPositioned(layout, y, height, gap)
            elseif placement.inline == true and layout.row ~= nil then
                local x = placement._flowExplicitX and placement.x or layout.row.nextX
                local y = layout.row.y + (placement.offsetY or 0)
                local width = setFlowPosition(owner, root, placement, x, y, dry)
                layout.row.height = math.max(layout.row.height, (placement.offsetY or 0) + height)
                layout.row.gap = math.max(layout.row.gap, gap)
                layout.row.nextX = x + math.max(0, width) + (placement.columnGap or layout.columnGap)
                contentBottom = math.max(contentBottom, y + height)
            else
                finalizeRow(layout)
                local marginTop = placement._flowMarginTop or 0
                local x = placement._flowExplicitX and placement.x or layout.paddingLeft
                local y = layout.nextY + marginTop
                local width = setFlowPosition(owner, root, placement, x, y, dry)
                layout.row = {
                    y = y,
                    height = height,
                    gap = gap,
                    nextX = x + math.max(0, width) + (placement.columnGap or layout.columnGap),
                }
                layout.hasItems = true
                contentBottom = math.max(contentBottom, y + height)
            end
            if placement._flowBreakAfter and placement._flowAbsolute ~= true then
                finalizeRow(layout)
            end
        end
    end
    return contentBottom
end

local function reflow(owner)
    local layout = owner._flowLayout
    if layout == nil then return end
    if layout.reflowing then
        -- Something changed under the pass in progress, so it runs once more when it finishes.
        layout.dirty = true
        return
    end

    if layout.direction ~= "row" and not Flex.hasGrowers(owner) then
        local contentBottom = placeEntries(owner, flowHeight, false)
        if owner.SetContentHeight then
            owner:SetContentHeight(math.max(layout.minimumContentHeight, contentBottom + layout.paddingBottom))
        end
        return
    end

    local function place(heightOf, dry)
        local function entryHeight(root, placement, entry)
            return heightOf and heightOf(entry) or flowHeight(root, placement)
        end
        return placeEntries(owner, entryHeight, dry)
    end
    for _ = 1, MAX_FLEX_PASSES do
        layout.dirty = false
        if layout.direction == "row" then
            Flex.row(owner)
        else
            Flex.column(owner, place)
        end
        if not layout.dirty then break end
    end
end

function Layout.remove(owner, component)
    local removed = false
    local entries = owner._managedFlowEntries or {}
    for index = #entries, 1, -1 do
        if entries[index].component == component then
            table.remove(entries, index)
            removed = true
        end
    end

    if removed and ui.Interfaces:GetInterface(owner.interfaceID) ~= nil then reflow(owner) end
    return removed
end

local function refreshRowBackgrounds(owner)
    if type(owner.RefreshRowBackgrounds) == "function" then
        owner:RefreshRowBackgrounds()
    end
end

function Layout.refresh(owner)
    for _, entry in ipairs(owner._managedFlowEntries or {}) do
        if entry.placement._remeasure then entry.placement._remeasure() end
        local component = entry.component
        if type(component) == "table" and component.RefreshLayout then component:RefreshLayout() end
    end
    reflow(owner)
    refreshRowBackgrounds(owner)
end

-- A component's own height is the minimum it grows from, so a new one has to be remembered. The
-- height the layout is giving it right now is not its own, unless the component `declared` it.
-- Returns whether the height was the component's own, and whether it differs from the one remembered.
local function setBaseHeight(owner, component, height, declared)
    local own, changed = false, false
    for _, entry in ipairs(owner._managedFlowEntries or {}) do
        local placement = entry.placement
        if entry.component == component and (declared or not placement._flowAssigning) then
            own = true
            changed = changed or placement._flowBaseHeight ~= height
            placement._flowBaseHeight = height
        end
    end
    return own, changed
end

local function resize(owner, component, height, declared)
    local root = componentRoot(component)
    if root == nil then return end

    height = math.max(0, math.floor(height))
    local sameHeight = height == root.height
    -- A component repeating the height it already has says nothing new. A grown table does this
    -- whenever its width changes, and that must not become its minimum.
    if sameHeight and not declared then return end
    local own, changed = setBaseHeight(owner, component, height, declared)
    if sameHeight and not changed then return end
    root:SetHeight(height)

    local layout = owner._flowLayout
    if layout ~= nil and layout.reflowing then
        -- The pass in progress places it, and runs again if this was not the height it gave.
        if own then layout.dirty = true end
        return
    end
    reflow(owner)
    refreshRowBackgrounds(owner)
end

function Layout.resize(owner, component, height)
    resize(owner, component, height, false)
end

-- For a host that fits its content. The layout may already have stretched it to this very height,
-- and still has to learn that the content now needs it.
function Layout.resizeToContent(owner, component, height)
    resize(owner, component, height, true)
end

-- Persist an interactive origin adjustment so later row reflows keep it.
function Layout.resizeRect(owner, component, x, y, width, height)
    local root = componentRoot(component)
    if root == nil then return end
    local dy = y - root.y
    local widthChanged = width ~= root.width
    local hasRow = false
    for _, entry in ipairs(owner._managedFlowEntries or {}) do
        if entry.component == component then
            local placement = entry.placement
            if not placement._flowAbsolute and placement.inline and hasRow then
                placement.offsetY = (placement.offsetY or 0) + dy
            elseif not placement._flowAbsolute then
                placement._flowMarginTop = (placement._flowMarginTop or 0) + dy
            end
            placement.x, placement.y = x, y
            placement.xAnchor, placement.yAnchor = 0, 0
            placement.height = height
            placement._flowExplicitX = true
            if widthChanged then
                placement.width, placement.widthAnchor = width, 0
                placement._flowFillWidth = false
                placement._flowWidth = nil
            end
            break
        end
        if not entry.placement._flowAbsolute then
            hasRow = not entry.placement._flowBreakAfter
        end
    end
    root:SetPos(x, y)
    if widthChanged then
        root:SetSize(width, height)
    else
        root:SetHeight(height)
    end
    reflow(owner)
    refreshRowBackgrounds(owner)
end

function Layout.bindViewport(owner, viewport)
    owner._flowViewport = viewport
    viewport.onHeightChanged = function()
        Layout.viewportResized(owner)
    end
end

function Layout.viewportResized(owner)
    local layout = owner._flowLayout
    -- A pass reads the viewport's height after it reports its content height, which is the only point
    -- where a host gives it a new one. So a pass in progress already has it.
    if layout == nil or layout.reflowing then return end
    if layout.direction ~= "row" and not Flex.hasGrowers(owner) then return end
    reflow(owner)
    refreshRowBackgrounds(owner)
end

-- The width a component gets when it fills its host. A row hands out widths itself, so it has none.
function Layout.contentWidth(owner)
    local layout = owner._flowLayout
    if layout == nil or layout.direction == "row" then return nil end
    -- The content layer is read first: a host's own contentWidth is synced after its width targets run.
    local width = owner.content and owner.content.width or owner.contentWidth
    if width == nil then return nil end
    return width - layout.paddingLeft - layout.paddingRight
end

-- A host whose width changed without its scroll view changing lays its row out again and tells its
-- children, which may fill it.
function Layout.widthChanged(owner)
    local layout = owner._flowLayout
    if layout ~= nil and layout.direction == "row" then
        reflow(owner)
        refreshRowBackgrounds(owner)
    end
    for _, entry in ipairs(owner._managedFlowEntries or {}) do
        local component = entry.component
        if type(component) == "table" and component._OnContentWidthChanged ~= nil then
            component:_OnContentWidthChanged()
        end
    end
end

function Layout.destroyManaged(owner)
    local entries = owner._managedFlowEntries or {}
    local loaded = ui.Interfaces:GetInterface(owner._scroll and owner._scroll.interfaceID or owner.interfaceID) ~= nil
    owner._destroyingManagedFlow = true
    for index = #entries, 1, -1 do
        local entry = entries[index]
        if not entry.native or loaded then entry.component:Destroy() end
    end
    owner._destroyingManagedFlow = nil
    owner._managedFlowEntries = {}
end

return Layout
