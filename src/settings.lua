local Components = require("src/core/components")
local Settings = {}

local GENERAL_OPTIONS = { "allowClassicMovement", "respectInterfaceLock", "showClassicLockButton" }
local DESCRIPTION_COLOUR = 0xB4A092FF
local ROW_BACKGROUND_COLOURS = { 0x24211EFF, 0x2E2825FF }

-- Definition keys are also the persisted keys; keep them stable across releases.
local definitions = {
    allowClassicMovement = { default = false, text = "Unlock PrettyUI in classic UI mode" },
    respectInterfaceLock = {
        default = true,
        text = "Follow native interface lock in modern UI mode",
    },
    showClassicLockButton = { default = true, text = "Show Classic UI lock button" },
}

local values, watchers = {}, {}
local settingsView
for key, definition in pairs(definitions) do
    values[key] = definition.default
end

local function normalize(definition, value)
    if value == nil then return definition.default end
    return value == true
end

local function update(key, value)
    if values[key] == value then return end
    values[key] = value
    for _, callback in pairs(watchers) do
        callback(key)
    end
end

function Settings.load()
    for key, definition in pairs(definitions) do
        update(key, normalize(definition, PersistentDB:GetBool(key)))
    end
end

function Settings.get(key)
    return values[key]
end

function Settings.set(key, value)
    value = normalize(definitions[key], value)
    PersistentDB:SetBool(key, value)
    update(key, value)
end

function Settings.watch(owner, callback)
    watchers[owner] = callback
end

function Settings.unwatch(owner)
    watchers[owner] = nil
end

local function addSection(host, title, description)
    host:AddTitle({ text = title, marginBottom = 2, rowBackgroundGroup = title })
    host:AddText({
        text = description,
        colour = DESCRIPTION_COLOUR,
        marginBottom = 8,
        rowBackgroundGroup = title,
    })
end

function Settings.mount(event)
    Settings.unmount()
    local SimpleView = require("src/simple_view")
    local host = SimpleView.new(event.component, {
        categoryID = "auto",
        width = 0,
        height = 0,
        widthAnchor = 1,
        heightAnchor = 1,
    })
    settingsView = host
    Components.subscribe(host.root, ui.Hook.ONRESIZE, "prettyui_settings", function() host:Refresh() end)
    host:AddTitle({ text = "PrettyUI settings", font = id.Font.CINZEL_18PT_BOLD, rowBackground = false })
    local general = "General"
    addSection(host, general, "These options apply to all PrettyUI windows and panels.")
    local choices = {}
    for index, key in ipairs(GENERAL_OPTIONS) do
        local definition = definitions[key]
        choices[index] = { text = definition.text, tooltip = definition.tooltip, value = key, selected = values[key] }
    end
    local movement = host:AddCheckboxButton(choices, {
        rowBackgroundGroup = general,
        maxLines = 0,
        onChange = function(_, _, key, selected) Settings.set(key, selected) end,
    })

    Settings.watch(host, function(key)
        if ui.Interfaces:GetInterface(host.interfaceID) ~= nil then
            movement:SetSelected(key, Settings.get(key), false)
        end
    end)
    host.rowBackgroundColours = ROW_BACKGROUND_COLOURS
    host:RefreshRowBackgrounds()
end

function Settings.unmount()
    if not settingsView then return end
    Settings.unwatch(settingsView)
    settingsView:Destroy()
    settingsView = nil
end

return Settings
