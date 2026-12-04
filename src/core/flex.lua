-- Shares a host's spare space between the items that asked for it with `grow`.
-- The flow layout stays in layout.lua; a host with no grower never gets here.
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
    component:_SetFlowHeight(height)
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

return Flex
