-- Shares a host's spare space between the items that asked for it with `grow`: spare height in a
-- host that stacks top to bottom, spare width in a row. The flow layout stays in layout.lua; a host
-- with no grower and no row direction never gets here.
local Flex = {}

-- The rounding remainder goes to the last entry so the shares always add up to the spare space.
function Flex.shares(spare, weights)
    local shares = {}
    local total = 0
    for _, weight in ipairs(weights) do
        total = total + weight
    end
    spare = math.max(0, math.floor(spare))
    local given = 0
    for index, weight in ipairs(weights) do
        shares[index] = total > 0 and math.floor(spare * weight / total) or 0
        given = given + shares[index]
    end
    if #shares > 0 and total > 0 then shares[#shares] = shares[#shares] + (spare - given) end
    return shares
end

function Flex.isGrower(entry)
    local component = entry.component
    return entry.placement._flowGrow ~= nil and type(component) == "table" and component._SetFlowHeight ~= nil
end

function Flex.hasGrowers(owner)
    for _, entry in ipairs(owner._managedFlowEntries or {}) do
        if Flex.isGrower(entry) then return true end
    end
    return false
end

function Flex.setHeight(entry, height)
    local component = entry.component
    if component.root == nil or component.root.height == height then return end
    -- Lets the layout tell a component repeating the height it was just given from one that needs a
    -- new height of its own.
    entry.placement._flowAssigning = true
    component:_SetFlowHeight(height)
    entry.placement._flowAssigning = nil
end

function Flex.setWidth(entry, width)
    local component = entry.component
    local root = component.root or component
    if root.width == width then return end
    if type(component) ~= "table" then
        root:SetWidth(width, 0)
    elseif component._SetFlowWidth ~= nil then
        component:_SetFlowWidth(width)
    else
        root:SetWidth(width, 0)
        -- Components that lay themselves out from their width, like a slider, listen for this.
        if component._OnContentWidthChanged ~= nil then component:_OnContentWidthChanged() end
    end
end

local function baseHeight(entry)
    if Flex.isGrower(entry) then return entry.placement._flowBaseHeight end
    return nil
end

-- `place(heightOf, dry)` runs the flow layout and returns the content bottom. `heightOf(entry)` may
-- return a height to use in place of the one the component has now, and `dry` measures without moving
-- anything.
function Flex.column(owner, place)
    local layout = owner._flowLayout
    -- Growers resize while this runs, and each resize would otherwise start another reflow.
    layout.reflowing = true

    local needed = place(baseHeight, true) + layout.paddingBottom
    -- The content height stays what the content needs, so the host only scrolls on real overflow. It
    -- is set before the spare space is read because a nested host is given its height during this call.
    if owner.SetContentHeight then owner:SetContentHeight(math.max(layout.minimumContentHeight, needed)) end

    local viewport = owner._flowViewport
    local growers, weights = {}, {}
    for _, entry in ipairs(owner._managedFlowEntries) do
        if Flex.isGrower(entry) then
            growers[#growers + 1] = entry
            weights[#weights + 1] = entry.placement._flowGrow
        end
    end
    local shares = Flex.shares((viewport and viewport.height or 0) - needed, weights)
    for index, entry in ipairs(growers) do
        Flex.setHeight(entry, entry.placement._flowBaseHeight + shares[index])
    end

    place(nil, false)
    layout.reflowing = false
end

local function stretches(entry)
    return type(entry.component) == "table" and entry.component._SetFlowHeight ~= nil
end

-- Children the row arranges. One placed with its own x and y stays where it was put.
local function rowEntries(owner)
    local entries = {}
    for _, entry in ipairs(owner._managedFlowEntries) do
        if entry.component ~= nil and not entry.placement._flowAbsolute then entries[#entries + 1] = entry end
    end
    return entries
end

-- Each child keeps its own width and growers share what is left, without ever going below it.
local function rowWidths(owner, entries, gap)
    local widths, growers, weights = {}, {}, {}
    local used = gap * math.max(0, #entries - 1)
    for index, entry in ipairs(entries) do
        widths[index] = entry.placement._flowBaseWidth or 0
        used = used + widths[index]
        if entry.placement._flowGrow ~= nil then
            growers[#growers + 1] = index
            weights[#weights + 1] = entry.placement._flowGrow
        end
    end
    local shares = Flex.shares((owner.contentWidth or 0) - used, weights)
    for position, index in ipairs(growers) do
        widths[index] = widths[index] + shares[position]
    end
    return widths
end

function Flex.row(owner)
    local layout = owner._flowLayout
    layout.reflowing = true

    local entries = rowEntries(owner)
    local gap = layout.columnGap
    local widths = rowWidths(owner, entries, gap)
    local tallest = 0
    for index, entry in ipairs(entries) do
        Flex.setWidth(entry, widths[index])
        local root = entry.component.root or entry.component
        -- A child that stretches reports the height it needs, not the one the row gave it last time.
        local natural = stretches(entry) and entry.placement._flowBaseHeight or root.height or 0
        tallest = math.max(tallest, natural)
    end

    -- The row is as tall as its tallest child, unless its own host gives it more during this call.
    owner:SetContentHeight(math.max(layout.minimumContentHeight, tallest + layout.paddingBottom))

    local x = layout.paddingLeft
    for index, entry in ipairs(entries) do
        if stretches(entry) then Flex.setHeight(entry, owner.height) end
        local root = entry.component.root or entry.component
        root:SetPos(x, layout.startY)
        x = x + widths[index] + gap
    end
    layout.reflowing = false
end

return Flex
