local Components = require("src/core/components")
local Sprites = require("src/core/sprites")
local WorldMap = require("src/core/world_map")

local DragFeedback = {}
DragFeedback.__index = DragFeedback

local function sprite(parent, spriteID, tiled, flipped)
    local component = Components.new(ui.Sprite, parent)
    component.spriteID = spriteID
    component.clickthrough = true
    component.isTiling = tiled == true
    component.isFlippedHorizontally = flipped == true
    return component
end

local function layout(frame, parts, width, height, size)
    local border = math.min(size, math.floor(width / 2), math.floor(height / 2))
    frame:SetSize(width, height)
    parts.topLeft:SetPos(0, 0)
    parts.topLeft:SetSize(border, border)
    parts.topRight:SetPos(width - border, 0)
    parts.topRight:SetSize(border, border)
    parts.bottomLeft:SetPos(0, height - border)
    parts.bottomLeft:SetSize(border, border)
    parts.bottomRight:SetPos(width - border, height - border)
    parts.bottomRight:SetSize(border, border)
    parts.top:SetPos(border, 0)
    parts.top:SetSize(width - border * 2, border)
    parts.bottom:SetPos(border, height - border)
    parts.bottom:SetSize(width - border * 2, border)
    parts.left:SetPos(0, border)
    parts.left:SetSize(border, height - border * 2)
    parts.right:SetPos(width - border, border)
    parts.right:SetSize(border, height - border * 2)
end

local function createFrame(parent, root, sprites, size, rect)
    rect = rect or root
    local frame = Components.new(ui.Layer, parent, {
        _categoryPolicy = Components.policyOf(root),
    })
    frame.clickthrough = true
    frame:SetPos(rect.x, rect.y)
    local parts = {
        topLeft = sprite(frame, sprites.topLeft),
        topRight = sprite(frame, sprites.topLeft, false, true),
        bottomLeft = sprite(frame, sprites.bottomLeft),
        bottomRight = sprite(frame, sprites.bottomLeft, false, true),
        top = sprite(frame, sprites.top, true),
        bottom = sprite(frame, sprites.bottom, true),
        left = sprite(frame, sprites.left, true),
        right = sprite(frame, sprites.left, true, true),
    }
    layout(frame, parts, rect.width, rect.height, size)
    frame:MoveToFront()
    return frame, parts
end

function DragFeedback.new(parent, root, rect)
    local self = setmetatable({ root = root, interfaceID = parent.interfaceID }, DragFeedback)
    -- Siblings share the dragged surface's coordinates but not its movement.
    self.origin = createFrame(parent, root, Sprites.FEEDBACK_POSITION_FRAME, 10, rect)
    self.active, self.activeParts = createFrame(parent, root, Sprites.FEEDBACK_FINAL_FRAME, 8, rect)
    return self
end

function DragFeedback.newFinal(parent, root)
    local self = setmetatable({ root = root, interfaceID = parent.interfaceID }, DragFeedback)
    self.active, self.activeParts = createFrame(parent, root, Sprites.FEEDBACK_FINAL_FRAME, 8)
    self.activeSize = 8
    return self
end

function DragFeedback.newPosition(parent, root)
    local self = setmetatable({ root = root, interfaceID = parent.interfaceID }, DragFeedback)
    self.active, self.activeParts = createFrame(parent, root, Sprites.FEEDBACK_POSITION_FRAME, 10)
    self.activeSize = 10
    return self
end

function DragFeedback:SetTargetRect(x, y, width, height)
    local active = self.active
    if active.x ~= x or active.y ~= y then
        active:SetPos(x, y)
    end
    if active.width ~= width or active.height ~= height then
        layout(active, self.activeParts, width, height, self.activeSize or 8)
    end
end

function DragFeedback:Update()
    local root = self.root
    self:SetTargetRect(root.x, root.y, root.width, root.height)
end

function DragFeedback:Destroy()
    if self.origin then WorldMap.untrack(self.origin) end
    if self.active then WorldMap.untrack(self.active) end
    if ui.Interfaces:GetInterface(self.interfaceID) ~= nil then
        if self.origin then self.origin:Destroy() end
        if self.active then self.active:Destroy() end
    end
    self.origin = nil
    self.active = nil
    self.activeParts = nil
    self.root = nil
end

return DragFeedback
