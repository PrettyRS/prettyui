local Components = require("src/core/components")
local ContentMethods = require("src/core/content_methods")
local Layout = require("src/core/layout")
local Scroll = require("src/core/scroll")
local Tooltip = require("src/tooltip")
local Wheel = require("src/core/wheel")
local WorldMap = require("src/core/world_map")

-- An invisible host: it groups components and lays them out, and draws nothing itself.
local Container = {}
Container.__index = Container

local DEFAULT_GAP = 8

function Container.getSize(options)
    options = options or {}
    return options.width or 0, options.height or 0
end

local function buildContainer(parent, options)
    options = options or {}
    local width, height = Container.getSize(options)
    local gap = options.gap or DEFAULT_GAP

    local self = setmetatable({}, Container)
    self.direction = options.direction == "row" and "row" or "column"
    self.minimumHeight = height
    self.height = height
    self.contentHeight = 0
    self._onScrollWheel = options._onScrollWheel
    self._scroll = options._scrollController

    self.interfaceID = parent.interfaceID
    self.root = Components.newContent(parent, options)
    self.root:SetPos(options.x or 0, options.y or 0, options.xAnchor or 0, options.yAnchor or 0)
    self.root:SetSize(width, height, options.widthAnchor or 0, 0)
    self.root.clickthrough = true
    Wheel.bind(self.root, options)
    self.content = self.root
    self.contentWidth = self.root.width
    -- The container is its own viewport: growers inside it share the height it was given.
    Layout.configure(self, { startY = 0, padding = 0, rowGap = gap, columnGap = gap, direction = self.direction }, self)

    local parentContext = Tooltip.getContext(parent)
    local tooltipParent = parentContext and parentContext.parent or parent
    self.tooltipContext = Tooltip.registerContext(self.content, tooltipParent, function(target)
        local rootX = self.root.x or 0
        local rootY = self.root.y or 0
        if parentContext then
            rootX, rootY = parentContext.position(self.root)
        end
        return rootX + (target.x or 0), rootY + (target.y or 0)
    end, parentContext)
    -- The page can change width without this container being resized by a row, so it listens for it.
    self.widthScroll = Scroll.findContaining(parentContext)
    if self.widthScroll then self.widthScroll:RegisterWidthTarget(self) end
    return self
end

function Container.new(parent, options)
    return Components.withBatch(parent, function()
        return buildContainer(parent, options)
    end)
end

function Container:_NaturalHeight()
    return math.max(self.minimumHeight, self.contentHeight)
end

-- A container never scrolls. It gets as tall as its content and its host scrolls.
function Container:SetContentHeight(height)
    local previous = self:_NaturalHeight()
    self.contentHeight = height
    local natural = self:_NaturalHeight()
    -- An unchanged height is not reported, or a grown container would overwrite the height its host
    -- just gave it.
    if natural == previous then return end
    self.height = natural
    if self.flowOwner then
        Layout.resizeToContent(self.flowOwner, self, natural)
    else
        self.root:SetHeight(natural)
    end
end

function Container:_SetFlowHeight(height)
    self.root:SetHeight(height)
    self.height = height
    Layout.viewportResized(self)
end

function Container:_SetContentWidth(width)
    if width == self.contentWidth then return end
    self.contentWidth = width
    Layout.widthChanged(self)
end

function Container:_SetFlowWidth(width)
    self.root:SetWidth(width, 0)
    self:_SetContentWidth(width)
end

function Container:_OnContentWidthChanged()
    if self.root then self:_SetContentWidth(self.root.width) end
end

function Container:RefreshLayout()
    Layout.refresh(self)
end

function Container:BindFlow(owner)
    self.flowOwner = owner
    self.contentWidth = self.root.width
    return self
end

-- Hiding keeps the container's space, like hiding any other component.
function Container:SetHidden(hidden)
    Components.setHidden(self.root, hidden == true)
end

ContentMethods.installSingle(Container)

function Container:Destroy()
    local loaded = ui.Interfaces:GetInterface(self.interfaceID) ~= nil
    if self.content then
        Tooltip.unregisterContext(self.content)
        self.tooltipContext = nil
    end
    Layout.destroyManaged(self)
    if self.widthScroll then
        self.widthScroll:UnregisterWidthTarget(self)
        self.widthScroll = nil
    end
    if self.root then
        WorldMap.untrack(self.root)
        if loaded then self.root:Destroy() end
        self.root = nil
        self.content = nil
    end
end

return Container
