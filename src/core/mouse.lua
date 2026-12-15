local Lifetime = require("src/core/component_lifetime")

local InterfaceMouse = {}

local DEFAULT_SCALE_PERCENT = 100
local activeCaptures = {}
local captureHandles = setmetatable({}, { __mode = "k" })
local calibratedScale
local calibratedInterfaceScale

local function captureFor(component, ending)
    local key = Lifetime.key(component)
    local active = activeCaptures[key]
    if not ending then
        if active and not captureHandles[component] then captureHandles[component] = active end
        return active
    end
    local cached = captureHandles[component]
    if cached then return cached == active and active or nil end
    if not active or active.scope ~= Lifetime.scope(component) then return nil end
    captureHandles[component] = active
    return active
end

local function getInterfaceScale()
    local options = game and game.options
    local interfaceScale = options and options.InterfaceScale
    local percent = interfaceScale and tonumber(interfaceScale.setting) or DEFAULT_SCALE_PERCENT
    if percent <= 0 then percent = DEFAULT_SCALE_PERCENT end
    return percent / DEFAULT_SCALE_PERCENT
end

local function screenScale(raw, expectedX, expectedY)
    local scaleX = math.abs(expectedX) >= 32 and raw.x / expectedX or nil
    local scaleY = math.abs(expectedY) >= 32 and raw.y / expectedY or nil
    if scaleX ~= nil and (scaleX < 0.5 or scaleX > 4) then scaleX = nil end
    if scaleY ~= nil and (scaleY < 0.5 or scaleY > 4) then scaleY = nil end
    if scaleX ~= nil and scaleY ~= nil then
        local average = (scaleX + scaleY) / 2
        if math.abs(scaleX - scaleY) <= average * 0.1 then
            return math.abs(expectedX) >= math.abs(expectedY) and scaleX or scaleY
        end
        return nil
    end
    return scaleX or scaleY
end

local function currentScreenScale()
    local interfaceScale = getInterfaceScale()
    if calibratedInterfaceScale == interfaceScale then return calibratedScale end
    return interfaceScale
end

local function beginCapture(component, x, y, withScreenScale)
    if component == nil then return end
    local key = Lifetime.key(component)
    local origin = {}
    if withScreenScale then
        local originX, originY = component.x or 0, component.y or 0
        local raw = Mouse.GetPosition()
        origin.screenScale = raw and screenScale(raw, originX + x, originY + y) or currentScreenScale()
    end
    local scope = Lifetime.retain(component)
    if not scope then return end
    origin.key, origin.scope = key, scope
    local previous = activeCaptures[key]
    if previous then Lifetime.drop(previous.scope) end
    activeCaptures[key] = origin
    captureHandles[component] = origin
end

-- Hook positions are in interface units; raw mouse positions may additionally
-- include OS display scaling. A native hook supplies both coordinate systems.
function InterfaceMouse.CalibrateFromHook(component, x, y)
    if component == nil or type(x) ~= "number" or type(y) ~= "number" then return false end
    local raw = Mouse.GetPosition()
    local origin = component.xyGlobal
    if raw == nil or origin == nil then return false end
    local scale = screenScale(raw, origin.x + x, origin.y + y)
    if scale == nil then return false end
    calibratedScale = scale
    calibratedInterfaceScale = getInterfaceScale()
    return true
end

function InterfaceMouse.FromRawPosition(raw)
    if raw == nil then return nil end
    local scale = currentScreenScale()
    return { x = raw.x / scale, y = raw.y / scale }
end

-- Pointer hooks supply coordinates in interface units relative to their
-- component. Prefer those coordinates when available because raw window pixels
-- are also affected by OS display scaling. Adding the component position returns
-- coordinates in its parent's interface space.
function InterfaceMouse.GetPosition(component, x, y)
    if component ~= nil and type(x) == "number" and type(y) == "number" then
        local origin = captureFor(component, false)
        if origin and origin.screenScale then
            local raw = Mouse.GetPosition()
            if raw ~= nil then
                return {
                    x = raw.x / origin.screenScale,
                    y = raw.y / origin.screenScale,
                }
            end
        end
        return {
            x = (component.x or 0) + x,
            y = (component.y or 0) + y,
        }
    end

    return InterfaceMouse.FromRawPosition(Mouse.GetPosition())
end

function InterfaceMouse.BeginScreenCapture(component, x, y)
    beginCapture(component, x, y, true)
end

function InterfaceMouse.BeginCapture(component)
    beginCapture(component)
end

function InterfaceMouse.EndCapture(component)
    if component == nil then return end
    local origin = captureFor(component, true)
    if origin == nil then return end
    if activeCaptures[origin.key] == origin then
        activeCaptures[origin.key] = nil
        Lifetime.drop(origin.scope)
    end
end

return InterfaceMouse
