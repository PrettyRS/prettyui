local Components = require("src/core/components")
local Sprites = require("src/core/sprites")
local Tooltip = require("src/tooltip")
local Lifetime = require("src/core/component_lifetime")

local OverheadBar = {}
OverheadBar.__index = OverheadBar

local variants = Sprites.OVERHEAD_BARS
OverheadBar.Variants = variants

local byName = {}
for _, variant in ipairs(variants) do
    byName[variant.name] = variant
end
local active = {}
local nextID = 0

local function sprite(parent, spriteID, width, height)
    local component = Components.new(ui.Sprite, parent)
    component.spriteID = spriteID
    component:SetSize(width, height)
    component.clickthrough = true
    return component
end

local function build(entity, targetType, options, parent)
    local variant = byName[options.variant or "health.default"]
    assert(variant, "Unknown overhead bar variant: " .. tostring(options.variant))
    local value = options.value == nil and 1 or options.value
    assert(
        type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge,
        "Overhead bar value must be a finite fraction"
    )
    local heightAboveGround = options.heightAboveGround
    if heightAboveGround == nil then
        if targetType == "loc" then heightAboveGround = 512 end
        if targetType == "player" then heightAboveGround = 1024 end
    end

    nextID = nextID + 1
    local self = setmetatable({
        entity = entity,
        targetType = targetType,
        parent = parent,
        interfaceID = parent.interfaceID,
        eventID = "prettyui_overhead_bar_" .. nextID,
        variant = variant,
        value = 0,
        heightAboveGround = heightAboveGround,
        offsetX = options.offsetX or 0,
        offsetY = options.offsetY == nil and 8 or options.offsetY,
        visible = options.hidden ~= true,
    }, OverheadBar)
    self.root = Components.new(ui.Layer, parent, options)
    Tooltip.own(self, self.root, parent)
    self.root:SetSize(variant.width, variant.height)
    self.root.clickthrough = true
    Components.setHidden(self.root, true)
    self.background = sprite(self.root, variant.background, variant.width, variant.height)
    self.fillClip = Components.new(ui.Layer, self.root)
    self.fillClip:SetSize(0, variant.height)
    self.fillClip.clickthrough = true
    self.fill = sprite(self.fillClip, variant.fill, variant.width, variant.height)
    active[self] = true
    self:SetValue(value)
    self:Update()
    if self.root == nil then return nil end
    Event.Logic.Subscribe(self.eventID, function() self:Update() end)
    return self
end

local function create(entity, targetType, options)
    if entity == nil or entity.isValid ~= true then return nil end
    options = options or {}
    local parent = options.parent
        or ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__ROOT)
        or ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__GAME_AREA)
    if parent == nil then return nil end
    return Components.withBatch(parent, function() return build(entity, targetType, options, parent) end)
end

function OverheadBar.forNPC(npc, options)
    return create(npc, "npc", options)
end

function OverheadBar.forPlayer(player, options)
    return create(player, "player", options)
end

function OverheadBar.forLoc(loc, options)
    return create(loc, "loc", options)
end

function OverheadBar:SetValue(value)
    if self.root == nil then return false end
    assert(
        type(value) == "number" and value == value and value ~= math.huge and value ~= -math.huge,
        "Overhead bar value must be a finite fraction"
    )
    self.value = math.max(0, math.min(1, value))
    self.fillClip:SetSize(math.floor(self.variant.width * self.value + 0.5), self.variant.height)
    return true
end

function OverheadBar:SetVariant(name)
    if self.root == nil then return false end
    local variant = byName[name]
    if variant == nil then return false end
    self.variant = variant
    self.root:SetSize(variant.width, variant.height)
    self.background.spriteID = variant.background
    self.background:SetSize(variant.width, variant.height)
    self.fill.spriteID = variant.fill
    self.fill:SetSize(variant.width, variant.height)
    self:SetValue(self.value)
    self:Update()
    return true
end

function OverheadBar:Update()
    if self.root == nil then return false end
    if Lifetime.available(Lifetime.scope(self.root)) == nil or not self.entity.isValid then
        self:Destroy()
        return false
    end
    if not self.visible then
        Components.setHidden(self.root, true)
        return false
    end
    if self.targetType == "loc" and (self.entity.isHidden or self.entity.isRoofRemoved) then
        Components.setHidden(self.root, true)
        return false
    end

    local succeeded, screen = pcall(function()
        local position = self.entity.position
        local heightAboveGround = self.heightAboveGround
        if heightAboveGround == nil then
            local overlayHeight = self.entity.config.overlayHeight
            heightAboveGround = overlayHeight >= 0 and overlayHeight or self.entity.aabb.maxY - position.y
        end
        return ScreenConvert.Vector3ToScreen(position + Vector3.new(0, heightAboveGround, 0))
    end)
    if not self.entity.isValid then
        self:Destroy()
        return false
    end
    if
        not succeeded
        or screen == nil
        or screen.x < 0
        or screen.y < 0
        or screen.x > self.parent.width
        or screen.y > self.parent.height
    then
        Components.setHidden(self.root, true)
        return false
    end
    local width, height = self.variant.width, self.variant.height
    local x = math.floor(screen.x - width / 2 + self.offsetX + 0.5)
    local y = math.floor(screen.y - height - self.offsetY + 0.5)
    x = math.max(0, math.min(self.parent.width - width, x))
    y = math.max(0, math.min(self.parent.height - height, y))
    if x ~= self.root.x or y ~= self.root.y then self.root:SetPos(x, y) end
    Components.setHidden(self.root, false)
    return true
end

function OverheadBar:Show()
    self.visible = true
    return self:Update()
end

function OverheadBar:Hide()
    self.visible = false
    if self.root and Lifetime.available(Lifetime.scope(self.root)) then Components.setHidden(self.root, true) end
end

function OverheadBar:Destroy()
    Tooltip.releaseOwner(self)
    Event.Logic.Unsubscribe(self.eventID)
    active[self] = nil
    local firstError
    if self.root then
        local ok, err = pcall(Components.destroy, self.root, self.interfaceID)
        if not ok then firstError = err end
        self.root = nil
    end
    self.fill = nil
    self.fillClip = nil
    self.background = nil
    self.entity = nil
    self.parent = nil
    if firstError ~= nil then error(firstError, 0) end
end

function OverheadBar.Shutdown()
    for bar in pairs(active) do
        bar:Destroy()
    end
end

return OverheadBar
