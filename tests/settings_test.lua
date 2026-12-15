local Interfaces = require("tests/interface_fixture")

local function expect(actual, expected, message)
    assert(actual == expected, message .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

local database = {}
local writes = {}
PersistentDB = {
    GetBool = function(_, key) return database[key] end,
    SetBool = function(_, key, value)
        database[key] = value
        writes[#writes + 1] = { key = key, value = value }
        return true
    end,
}

local interfaces = { [10] = true, [11] = true }
ui = {
    Hook = { ONRESIZE = 1 },
    Interfaces = { GetInterface = function(_, interfaceID) return interfaces[interfaceID] end },
}
id = { Font = { CINZEL_18PT_BOLD = 1 } }

local views = {}
local function newView(parent, viewOptions)
    local view = {
        parent = parent,
        interfaceID = parent.interfaceID,
        options = viewOptions,
        refreshes = 0,
        backgroundRefreshes = 0,
        controls = {},
        root = Interfaces.component({ subscriptions = {} }, parent),
    }
    function view.root:Subscribe(hook, key, callback)
        self.subscriptions[hook] = self.subscriptions[hook] or {}
        self.subscriptions[hook][key] = callback
    end
    function view.root:Unsubscribe(hook, key) self.subscriptions[hook][key] = nil end
    function view.root:Destroy() self.destroyed = true end
    function view.AddTitle(_, titleOptions) view.title = titleOptions end
    function view.AddText(_, textOptions) view.description = textOptions end
    function view.AddCheckboxButton(_, choices, controlOptions)
        local selected = {}
        for _, choice in ipairs(choices) do
            selected[choice.value] = choice.selected == true
        end
        local control = { choices = choices, options = controlOptions, selected = selected, updates = 0 }
        function control:IsSelected(key) return self.selected[key] == true end
        function control:SetSelected(key, value, notify)
            self.selected[key] = value == true
            self.updates = self.updates + 1
            if notify ~= false then self.options.onChange(self, nil, key, value == true) end
        end
        view.controls.movement = control
        return control
    end
    function view:Refresh() self.refreshes = self.refreshes + 1 end
    function view:RefreshRowBackgrounds() self.backgroundRefreshes = self.backgroundRefreshes + 1 end
    function view:Destroy()
        require("src/core/components").destroy(self.root, self.interfaceID)
        self.destroyed = true
    end
    views[#views + 1] = view
    return view
end

package.loaded["src/simple_view"] = { new = newView }
package.loaded["src/settings"] = nil
local Settings = require("src/settings")

Settings.load()
expect(#views, 0, "loading preferences creates no UI")
expect(Settings.get("allowClassicMovement"), false, "Classic movement defaults locked")
expect(Settings.get("respectInterfaceLock"), true, "Modern lock following defaults enabled")
expect(Settings.get("showClassicLockButton"), true, "Classic lock button defaults visible")

local movementCalls = 0
Settings.watch("movement-consumer", function(key)
    movementCalls = movementCalls + 1
    expect(database[key], Settings.get(key), "preference persists before movement notification")
end)
Settings.set("allowClassicMovement", true)
expect(movementCalls, 1, "changed preference notifies movement consumers")
Settings.set("allowClassicMovement", true)
expect(movementCalls, 1, "unchanged preference does not notify movement consumers")
expect(#writes, 2, "unchanged preference is still persisted")

local parent = Interfaces.component({ interfaceID = 10, destroyed = false })
Settings.mount({ component = parent })
local first = views[#views]
expect(first.parent, parent, "settings mount uses the client-owned parent")
expect(first.options.widthAnchor, 1, "settings view fills native width")
expect(first.options.heightAnchor, 1, "settings view fills native height")
expect(first.controls.movement:IsSelected("allowClassicMovement"), true, "mount reads saved Classic preference")
expect(first.controls.movement:IsSelected("respectInterfaceLock"), true, "mount reads saved Modern preference")
expect(first.controls.movement:IsSelected("showClassicLockButton"), true, "mount reads lock-button visibility")
expect(first.backgroundRefreshes, 1, "mount paints row backgrounds")
first.root.subscriptions[ui.Hook.ONRESIZE].prettyui_settings()
expect(first.refreshes, 1, "native resize refreshes the settings view")

first.controls.movement.options.onChange(nil, nil, "respectInterfaceLock", false)
expect(database.respectInterfaceLock, false, "checkbox edits persist preferences")
expect(movementCalls, 2, "checkbox edits notify movement consumers")
first.controls.movement.options.onChange(nil, nil, "showClassicLockButton", false)
expect(database.showClassicLockButton, false, "lock-button visibility persists from the checkbox")
expect(movementCalls, 3, "lock-button visibility notifies preference watchers")
local beforeSync = first.controls.movement.updates
Settings.set("allowClassicMovement", false)
expect(first.controls.movement:IsSelected("allowClassicMovement"), false, "global lock writes update mounted checkbox")
expect(first.controls.movement.updates, beforeSync + 1, "global lock synchronizes exactly once")
expect(movementCalls, 4, "checkbox synchronization does not recurse")

local replacementParent = Interfaces.component({ interfaceID = 11, destroyed = false })
Settings.mount({ component = replacementParent })
local replacement = views[#views]
expect(first.destroyed, true, "remount retires the old settings view")
expect(parent.destroyed, false, "remount preserves the old client parent")
expect(
    replacement.controls.movement:IsSelected("allowClassicMovement"),
    false,
    "remount reads current Classic preference"
)
expect(
    replacement.controls.movement:IsSelected("respectInterfaceLock"),
    false,
    "remount reads current Modern preference"
)
expect(
    replacement.controls.movement:IsSelected("showClassicLockButton"),
    false,
    "remount reads current lock-button visibility"
)
local retiredUpdates = first.controls.movement.updates
Settings.set("allowClassicMovement", true)
expect(first.controls.movement.updates, retiredUpdates, "retired controls no longer receive preference updates")
expect(
    replacement.controls.movement:IsSelected("allowClassicMovement"),
    true,
    "sole mounted checkbox remains synchronized"
)

local getInterface = ui.Interfaces.GetInterface
ui.Interfaces.GetInterface = function(api, interfaceID)
    if interfaceID == replacementParent.interfaceID then return nil end
    return getInterface(api, interfaceID)
end
local unloadedUpdates = replacement.controls.movement.updates
Settings.set("allowClassicMovement", false)
expect(replacement.controls.movement.updates, unloadedUpdates, "unloaded settings interfaces are not written")
ui.Interfaces.GetInterface = getInterface
Settings.unmount()
expect(replacement.destroyed, true, "unmount destroys the owned settings view")
expect(replacementParent.destroyed, false, "unmount preserves the client parent")
Settings.unmount()
expect(replacement.destroyed, true, "repeated unmount is a no-op")
Settings.unwatch("movement-consumer")

package.loaded["src/settings"] = nil
local RestartedSettings = require("src/settings")
RestartedSettings.load()
expect(RestartedSettings.get("allowClassicMovement"), false, "Classic preference survives restart")
expect(RestartedSettings.get("respectInterfaceLock"), false, "Modern preference survives restart")
expect(RestartedSettings.get("showClassicLockButton"), false, "lock-button visibility survives restart")
RestartedSettings.unmount()

print("settings_test: persistence and native mount lifecycle passed")
