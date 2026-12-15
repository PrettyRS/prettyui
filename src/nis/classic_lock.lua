local Components = require("src/core/components")
local Lifetime = require("src/core/component_lifetime")
local NativeInterfaceSettings = require("src/core/native_interface_settings")
local Settings = require("src/settings")
local SpriteButton = require("src/sprite_button")
local WorldMap = require("src/core/world_map")

local ClassicLock = {}
local owners = setmetatable({}, { __mode = "k" })
local settingsOwner = {}
local button, parent
local SIZE = 18
local RIGHT_MARGIN = 22
local TOP = 223

local function loaded(panel)
    return panel and not panel._destroyed and panel.root and Lifetime.available(Lifetime.scope(panel.root)) ~= nil
end

local function activeOwner()
    for panel in pairs(owners) do
        if
            loaded(panel)
            and panel:IsActive()
            and panel.root.hidden ~= true
            and not panel._nisTopLevelHidden
            and panel.parent.visibleGlobal ~= false
        then
            return panel
        end
    end
end

local function destroyButton()
    if button then button:Destroy() end
    button, parent = nil, nil
end

local function createButton(owner)
    parent = owner.parent
    button = SpriteButton.new(
        parent,
        "LOCK",
        function()
            Settings.set("allowClassicMovement", not Settings.get("allowClassicMovement"))
        end,
        {
            _categoryPolicy = Components.policyOf(owner.root),
            size = SIZE,
            toggleable = true,
            disabled = Settings.get("allowClassicMovement"),
            tooltip = Settings.get("allowClassicMovement") and "Lock all PrettyUI components"
                or "Unlock all PrettyUI components",
        }
    )
end

function ClassicLock.sync()
    local owner = activeOwner()
    if button and (not button.root or ui.Interfaces:GetInterface(button.interfaceID) == nil) then destroyButton() end
    local visible = owner ~= nil
        and Settings.get("showClassicLockButton")
        and NativeInterfaceSettings.isClassicUI()
        and not WorldMap.isSuspended()
    if visible and (not button or not button.root or parent ~= owner.parent) then
        destroyButton()
        createButton(owner)
    end
    if not button or not button.root then return end
    local allowed = Settings.get("allowClassicMovement")
    if button.disabled ~= allowed then button:SetDisabled(allowed) end
    button:SetTooltip(allowed and "Lock all PrettyUI components" or "Unlock all PrettyUI components")
    if visible then
        local y = math.min(TOP, math.max(0, parent.height - SIZE))
        button.root:SetPos(-RIGHT_MARGIN, y, 1, 0, 1, 0)
        button.root:SetSize(SIZE, SIZE)
    end
    Components.setHidden(button.root, not visible)
    button.root.enabled = visible
    if visible then
        button.root:MoveToFront()
    elseif button.tooltip then
        button.tooltip:Hide()
    end
end

function ClassicLock.register(panel)
    local first = next(owners) == nil
    owners[panel] = true
    if first then Settings.watch(settingsOwner, ClassicLock.sync) end
    ClassicLock.sync()
end

function ClassicLock.unregister(panel)
    owners[panel] = nil
    if next(owners) == nil then
        Settings.unwatch(settingsOwner)
        destroyButton()
    else
        ClassicLock.sync()
    end
end

function ClassicLock.button()
    return button
end

return ClassicLock
