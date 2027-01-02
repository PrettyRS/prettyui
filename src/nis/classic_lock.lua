local Components = require("src/core/components")
local Lifetime = require("src/core/component_lifetime")
local NativeInterfaceSettings = require("src/core/native_interface_settings")
local Settings = require("src/settings")
local SpriteButton = require("src/sprite_button")
local WorldMap = require("src/core/world_map")

local ClassicLock = {}
local EVENT_ID = "prettyui_classic_lock"
local classicTransmitID = id.VarPlayer.TOPLEVEL_V2_GENERAL_VARP
local started = false
local button, parent, parentHeight
local SIZE = 18
local RIGHT_MARGIN = 22
local TOP = 223

local function destroyButton()
    if button then button:Destroy() end
    button, parent, parentHeight = nil, nil, nil
end

local function createButton(area)
    parent = area
    button = SpriteButton.new(
        parent,
        "LOCK",
        function()
            Settings.set("allowClassicMovement", not Settings.get("allowClassicMovement"))
        end,
        {
            categoryID = "auto",
            size = SIZE,
            toggleable = true,
            disabled = Settings.get("allowClassicMovement"),
            tooltip = Settings.get("allowClassicMovement") and "Lock all PrettyUI components"
                or "Unlock all PrettyUI components",
        }
    )
end

function ClassicLock.sync()
    if not started then return end
    if button and not Lifetime.available(Lifetime.scope(button.root)) then destroyButton() end
    local wanted = Settings.get("showClassicLockButton")
        and NativeInterfaceSettings.isClassicUI()
        and not WorldMap.isSuspended()
    local area = wanted and ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__GAME_AREA) or nil
    local visible = area ~= nil and NativeInterfaceSettings.isTopLevelVisible(area)
    if visible and (not button or not Components.sameComponent(parent, area)) then
        destroyButton()
        createButton(area)
    end
    if not button then return end
    local allowed = Settings.get("allowClassicMovement")
    if button.disabled ~= allowed then
        button:SetDisabled(allowed)
        button:SetTooltip(allowed and "Lock all PrettyUI components" or "Unlock all PrettyUI components")
    end
    if visible and parentHeight ~= area.height then
        parentHeight = area.height
        local y = math.min(TOP, math.max(0, parentHeight - SIZE))
        button.root:SetPos(-RIGHT_MARGIN, y, 1, 0, 1, 0)
    end
    Components.setHidden(button.root, not visible)
    button.root.enabled = visible
    if visible then
        button.root:MoveToFront()
    elseif button.tooltip then
        button.tooltip:Hide()
    end
end

local function onVarTransmit(event)
    if event.var.id == classicTransmitID then ClassicLock.sync() end
end

function ClassicLock.start()
    if started then return end
    started = true
    Settings.watch(ClassicLock, ClassicLock.sync)
    Event.Logic.Subscribe(EVENT_ID, ClassicLock.sync)
    Event.VarTransmit.Subscribe(EVENT_ID, onVarTransmit)
    WorldMap.watch(ClassicLock, ClassicLock.sync)
end

function ClassicLock.shutdown()
    if not started then return end
    started = false
    Settings.unwatch(ClassicLock)
    Event.Logic.Unsubscribe(EVENT_ID)
    Event.VarTransmit.Unsubscribe(EVENT_ID)
    WorldMap.unwatch(ClassicLock)
    destroyButton()
end

function ClassicLock.button()
    return button
end

return ClassicLock
