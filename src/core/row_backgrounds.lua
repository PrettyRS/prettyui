local Components = require("src/core/components")
local RowBackgrounds = {}
local BACKGROUND_PADDING = 4
local shapes = setmetatable({}, { __mode = "k" })

local function destroyBackground(background, interfaceID)
    shapes[background] = nil
    Components.destroy(background, interfaceID)
end

function RowBackgrounds.clear(backgrounds, interfaceID)
    for _, background in ipairs(backgrounds or {}) do
        destroyBackground(background, interfaceID)
    end
end

local function trim(backgrounds, count, interfaceID)
    for index = #backgrounds, count + 1, -1 do
        destroyBackground(backgrounds[index], interfaceID)
        backgrounds[index] = nil
    end
end

local function recordRow(rowsByY, entry)
    local placement = entry.placement or {}
    if placement._flowAbsolute == true then return end
    local component = entry.component
    local root = component and (type(component) == "table" and component.root or component) or nil
    local y = math.floor(tonumber(root and root.y) or tonumber(placement.y) or 0)
    local height = math.max(0, math.floor(tonumber(root and root.height) or tonumber(placement.height) or 0))
    local row = rowsByY[y]
    if row == nil then
        row = { top = y, bottom = y + height }
        rowsByY[y] = row
    else
        row.bottom = math.max(row.bottom, y + height)
    end
    if placement.rowBackground == false then return end
    row.included = true
    local group = placement.rowBackgroundGroup
    if group == nil then return end
    if row.groupSet and row.group ~= group then
        error("Components sharing a flow row must use the same rowBackgroundGroup")
    end
    row.group = group
    row.groupSet = true
end

local function buildRegions(rowsByY)
    local rowYs = {}
    for y in pairs(rowsByY) do
        rowYs[#rowYs + 1] = y
    end
    table.sort(rowYs)
    local regions = {}
    for _, y in ipairs(rowYs) do
        local row = rowsByY[y]
        local region = regions[#regions]
        if row.included ~= true then
            regions[#regions + 1] = {
                top = row.top,
                bottom = row.bottom,
                excluded = true,
            }
        elseif
            row.groupSet
            and region
            and region.excluded ~= true
            and region.groupSet
            and region.group == row.group
        then
            region.bottom = math.max(region.bottom, row.bottom)
        else
            regions[#regions + 1] = {
                top = row.top,
                bottom = row.bottom,
                group = row.group,
                groupSet = row.groupSet,
            }
        end
    end
    return regions
end

local function drawRegion(
    content,
    region,
    previous,
    following,
    colour,
    edgeToEdge,
    contentHeight,
    paddingLeft,
    paddingRight,
    background
)
    local top = region.top
    local bottom = region.bottom
    local left = paddingLeft
    local width = -(paddingLeft + paddingRight)
    if edgeToEdge == true then
        top = previous == nil and 0 or math.floor((previous.bottom + region.top) * 0.5 + 0.5)
        bottom = following == nil and contentHeight or math.floor((region.bottom + following.top) * 0.5 + 0.5)
        left = 0
        width = 0
    else
        top = top - BACKGROUND_PADDING
        bottom = bottom + BACKGROUND_PADDING
        left = left - BACKGROUND_PADDING
        width = width + BACKGROUND_PADDING * 2
    end
    local created = background == nil
    if created then
        background = Components.new(ui.Rectangle, content)
        background.fill = true
        background.clickthrough = true
    end
    local shape = shapes[background]
    if shape == nil then
        shape = {}
        shapes[background] = shape
    end
    local height = math.max(0, bottom - top)
    if shape.left ~= left or shape.top ~= top then
        background:SetPos(left, top)
        shape.left, shape.top = left, top
    end
    if shape.width ~= width or shape.height ~= height then
        background:SetSize(width, height, 1.0, 0)
        shape.width, shape.height = width, height
    end
    if shape.colour ~= colour then
        background.rgba = colour
        shape.colour = colour
    end
    if created then background:MoveToBack() end
    return background
end

function RowBackgrounds.apply(content, viewportHeight, owner, colours, edgeToEdge, backgrounds)
    backgrounds = backgrounds or {}
    if type(colours) ~= "table" or #colours == 0 then
        trim(backgrounds, 0, owner.interfaceID)
        return backgrounds
    end

    local rowsByY = {}
    for _, entry in ipairs(owner._managedFlowEntries or {}) do
        recordRow(rowsByY, entry)
    end
    local regions = buildRegions(rowsByY)

    local contentHeight = 0
    local paddingLeft = 0
    local paddingRight = 0
    if edgeToEdge == true then
        contentHeight = math.max(tonumber(viewportHeight) or 0, tonumber(owner.contentHeight) or 0)
    else
        local layout = owner._flowLayout or {}
        paddingLeft = tonumber(layout.paddingLeft) or 0
        paddingRight = tonumber(layout.paddingRight) or 0
    end

    local colourIndex = 0
    for index, region in ipairs(regions) do
        if region.excluded ~= true then
            colourIndex = colourIndex + 1
            backgrounds[colourIndex] = drawRegion(
                content,
                region,
                regions[index - 1],
                regions[index + 1],
                colours[(colourIndex - 1) % #colours + 1],
                edgeToEdge,
                contentHeight,
                paddingLeft,
                paddingRight,
                backgrounds[colourIndex]
            )
        end
    end

    trim(backgrounds, colourIndex, owner.interfaceID)
    return backgrounds
end

return RowBackgrounds
