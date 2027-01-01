-- Reads native interface settings and resolves the movement lock for PrettyUI widgets.
local Settings = require("src/settings")
local NativeInterfaceSettings = {}
local EVENT_ID = "prettyui_native_interface_settings"
local LOCK_VARBIT = "TOPLEVEL_V2_CUSTOMIZATION_LOCK"
-- The lock is a one-bit varbit: the server transmits only its base variable, so that is
-- the id watched, while the lock itself is read from the varbit.
local LOCK_BASE_VAR = "TOPLEVEL_V2_SKINS_VARP"
local SLIM_HEADERS_VARBIT = "TOPLEVEL_V2_SLIM_MODE"
local HIDE_TITLE_ON_LOCK_VARBIT = "TOPLEVEL_V2_HIDE_TITLE_ON_LOCK"
local CLASSIC_VARBIT = "TOPLEVEL_V2_LEGACY_INTERFACE"
local CLASSIC_BASE_VAR = "TOPLEVEL_V2_GENERAL_VARP"
local TRANSPARENCY_VAR = "TOPLEVEL_V2_TRANSPARENCY"
local TRANSPARENCY_MAX = 255

local function varValue(name)
    return var.VarPlayer[name].value
end

local function readValue(name, fallback)
    local ok, value = pcall(varValue, name)
    if ok and type(value) == "number" then return value end
    return fallback or 0
end

function NativeInterfaceSettings.isClassicUI()
    return readValue(CLASSIC_VARBIT) == 1
end

function NativeInterfaceSettings.isSlimHeaders()
    return readValue(SLIM_HEADERS_VARBIT, 1) ~= 0
end

function NativeInterfaceSettings.isHideTitleOnLock()
    return readValue(HIDE_TITLE_ON_LOCK_VARBIT, 1) ~= 0
end

function NativeInterfaceSettings.isTopLevelVisible(parent)
    if parent.visibleGlobal == false then return false end
    -- Transmogs hide native windows without hiding GAME_AREA or GAMEPLAY_HUDS.
    local unmorphID = id.Component.TRH61_UNMORPH__BUTTON_LAYER
    if type(unmorphID) == "number" and unmorphID >= 0 then
        local unmorph = ui.Interfaces:GetComponent(unmorphID)
        if unmorph and unmorph.visibleGlobal == true then return false end
    end
    local hudID = id.Component.TOPLEVEL_V2__GAMEPLAY_HUDS
    if type(hudID) ~= "number" then return true end
    local hud = ui.Interfaces:GetComponent(hudID)
    return hud == nil or hud.interfaceID ~= parent.interfaceID or hud.visibleGlobal ~= false
end

-- Resolved once at load in case the ids change between game updates. An id the client
-- does not know leaves its setting unwatchable: components then keep their own behaviour.
local function readID(name)
    local ok, varID = pcall(function() return id.VarPlayer[name] end)
    if ok and type(varID) == "number" then return varID end
    return nil
end

local function varTransmitID(name, fallbackBase)
    local varID = readID(name)
    if varID == nil then return fallbackBase and readID(fallbackBase) or nil end
    local ok, isVarBit = pcall(function()
        return var.VarPlayer[name].isVarBit
    end)
    if not ok or isVarBit ~= true then return varID end
    local baseOK, baseID = pcall(function()
        local base = var.VarPlayer[name].baseVar
        return base and base.id
    end)
    if baseOK and type(baseID) == "number" then return baseID end
    return fallbackBase and readID(fallbackBase) or nil
end

local lock = {
    varID = readID(LOCK_BASE_VAR),
    read = function() return readValue(LOCK_VARBIT) ~= 0 end,
    watchers = {},
}

local classicTransmitID = readID(CLASSIC_BASE_VAR)
local canWatchMovement = classicTransmitID ~= nil or lock.varID ~= nil
local movement = {
    read = function()
        if NativeInterfaceSettings.isClassicUI() then
            return Settings.get("allowClassicMovement") and "classic-unlocked" or "classic"
        end
        return Settings.get("respectInterfaceLock") and lock.read() and "modern"
    end,
    watchers = {},
}

local slimTransmitID = varTransmitID(SLIM_HEADERS_VARBIT, LOCK_BASE_VAR)
local hideTitleTransmitID = varTransmitID(HIDE_TITLE_ON_LOCK_VARBIT, LOCK_BASE_VAR)
local canWatchHeaderStyle = slimTransmitID ~= nil or hideTitleTransmitID ~= nil
local headerStyle = {
    read = function()
        local slim = NativeInterfaceSettings.isSlimHeaders()
        local hideTitleOnLock = NativeInterfaceSettings.isHideTitleOnLock()
        return (slim and 2 or 0) + (hideTitleOnLock and 1 or 0)
    end,
    watchers = {},
}

-- 0 is opaque and 1 fully transparent.
local transparency = {
    varID = varTransmitID(TRANSPARENCY_VAR),
    read = function() return readValue(TRANSPARENCY_VAR) / TRANSPARENCY_MAX end,
    watchers = {},
}

local function anyWatched()
    return next(lock.watchers) ~= nil
        or next(transparency.watchers) ~= nil
        or (canWatchMovement and next(movement.watchers) ~= nil)
        or (canWatchHeaderStyle and next(headerStyle.watchers) ~= nil)
end

local function anyPolled()
    return (canWatchMovement and next(movement.watchers) ~= nil)
        or (canWatchHeaderStyle and next(headerStyle.watchers) ~= nil)
end

local function refresh(setting)
    if next(setting.watchers) == nil then return end
    local value = setting.read()
    if value == setting.value then return end
    setting.value = value
    for _, callback in pairs(setting.watchers) do
        callback(value)
    end
end

local function onVarTransmit(event)
    local varID = event.var.id
    -- Both varbits may share one base variable; refresh every affected setting.
    if varID == lock.varID then refresh(lock) end
    if varID == transparency.varID then refresh(transparency) end
    if varID == classicTransmitID or varID == lock.varID then refresh(movement) end
    if varID == slimTransmitID or varID == hideTitleTransmitID then refresh(headerStyle) end
end

-- VarTransmit only reports server updates. The client's own interface controls
-- can change the effective lock, mode, or header style without a matching transmission.
local function pollSettings()
    refresh(movement)
    refresh(headerStyle)
end

-- Calls back with the current value at once and again whenever it changes.
-- Subscribe to native updates only while a watched setting has a transmit ID.
local function watch(setting, owner, callback)
    local wasWatching = anyWatched()
    local wasPolled = anyPolled()
    if next(setting.watchers) == nil then setting.value = setting.read() end
    setting.watchers[owner] = callback
    if not wasWatching and anyWatched() then Event.VarTransmit.Subscribe(EVENT_ID, onVarTransmit) end
    if not wasPolled and anyPolled() then Event.Logic.Subscribe(EVENT_ID, pollSettings) end
    callback(setting.value)
end

local function unwatch(setting, owner)
    if setting.watchers[owner] == nil then return end
    local wasWatching = anyWatched()
    local wasPolled = anyPolled()
    setting.watchers[owner] = nil
    if wasWatching and not anyWatched() then Event.VarTransmit.Unsubscribe(EVENT_ID) end
    if wasPolled and not anyPolled() then Event.Logic.Unsubscribe(EVENT_ID) end
end

function NativeInterfaceSettings.isLocked() return lock.read() end
function NativeInterfaceSettings.isNativeEditingLocked()
    if NativeInterfaceSettings.isClassicUI() then return not Settings.get("allowClassicMovement") end
    return NativeInterfaceSettings.isLocked()
end
function NativeInterfaceSettings.watchLock(owner, callback)
    if lock.varID ~= nil then watch(lock, owner, callback) end
end
function NativeInterfaceSettings.unwatchLock(owner) unwatch(lock, owner) end
function NativeInterfaceSettings.watchTransparency(owner, callback)
    if transparency.varID ~= nil then watch(transparency, owner, callback) end
end
function NativeInterfaceSettings.unwatchTransparency(owner) unwatch(transparency, owner) end
function NativeInterfaceSettings.watchHeaderStyle(owner, callback)
    watch(headerStyle, owner, function(state)
        callback(owner, state >= 2, state % 2 == 1)
    end)
end
function NativeInterfaceSettings.unwatchHeaderStyle(owner) unwatch(headerStyle, owner) end

local function onMovementPreferenceChanged(key)
    if key == "allowClassicMovement" or key == "respectInterfaceLock" then refresh(movement) end
end

function NativeInterfaceSettings.watchMovementLock(owner, callback)
    if next(movement.watchers) == nil then
        Settings.watch(movement, onMovementPreferenceChanged)
    end
    watch(
        movement,
        owner,
        function(state)
            callback(owner, state == "classic" or (state == "modern" and owner.respectInterfaceLock))
        end
    )
end

function NativeInterfaceSettings.unwatchMovementLock(owner)
    if movement.watchers[owner] == nil then return end
    unwatch(movement, owner)
    if next(movement.watchers) == nil then
        Settings.unwatch(movement)
    end
end

return NativeInterfaceSettings
