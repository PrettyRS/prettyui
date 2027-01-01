local Interfaces = require("tests/interface_fixture")

local function expect(actual, expected, message)
    assert(actual == expected, message .. ": expected " .. tostring(expected) .. ", got " .. tostring(actual))
end

-- Set while creating a root component that belongs to another interface.
local rootInterfaceID

-- Resolve native size anchors on access, including after an ancestor changes size.
local function component(parent)
    local value = {
        parent = parent,
        interfaceID = parent == nil and rootInterfaceID or nil,
        x = 0,
        y = 0,
        hidden = false,
        subscriptions = {},
        opConfig = { ClearOpCursors = function() end, SetOpCursor = function() end },
        cursorConfig = {},
    }
    setmetatable(value, {
        __index = function(self, key)
            if key == "width" then return (self.w or 0) + (parent and parent.width or 0) * (self.wa or 0) end
            if key == "height" then return (self.h or 0) + (parent and parent.height or 0) * (self.ha or 0) end
        end,
    })
    function value:SetPos(x, y)
        self.x, self.y = x, y
    end
    function value:SetY(y) self.y = y end
    function value:SetSize(w, h, wa, ha)
        self.w, self.h, self.wa, self.ha = w, h, wa, ha
    end
    function value:SetWidth(w, wa)
        self.w, self.wa = w, wa
    end
    function value:SetHeight(h, ha)
        self.h, self.ha = h, ha
    end
    function value:SetScrollSize(w, h)
        self.scrollWidth, self.scrollHeight = w, h
    end
    function value:SetScrollPos(x, y)
        self.scrollX, self.scrollY = x, y
    end
    function value:Subscribe(hook, name, callback)
        self.subscriptions[hook] = self.subscriptions[hook] or {}
        self.subscriptions[hook][name] = callback
    end
    function value:Unsubscribe(hook, name) self.subscriptions[hook][name] = nil end
    function value:MoveToFront() self.raised = (self.raised or 0) + 1 end
    function value.MoveToBack() end
    function value:Destroy() self.destroyed = true end
    return Interfaces.component(value, parent)
end

local enum = setmetatable({}, { __index = function(_, key) return key end })
ui = {
    Layer = { new = component },
    Sprite = { new = component },
    Text = { new = component },
    Rectangle = { new = component },
    Hook = enum,
    AlignMode = enum,
}
id = {
    Sprite = enum,
    Font = enum,
    VarPlayer = {
        TOPLEVEL_V2_CUSTOMIZATION_LOCK = 11,
        TOPLEVEL_V2_SKINS_VARP = 12,
        TOPLEVEL_V2_TRANSPARENCY = 13,
        TOPLEVEL_V2_GENERAL_VARP = 14,
    },
}
local font = {
    baseline = 18,
    GetStringLineCount = function() return 1 end,
    GetStringWidth = function(_, text) return #text * 7 end,
}
config = { Cursor = { TOPLEVEL_V2_MOVE = 194 }, Font = { MUSEO_SANS_15PT_REGULAR = font, CINZEL_13PT_BOLD = font } }
local altDown = false
Keyboard = {
    IsAvailable = function() return true end,
    IsBlocked = function() return false end,
    IsAltDown = function() return altDown end,
}
local varCallbacks, logicCallbacks = {}, {}
Event = {
    Logic = {
        Subscribe = function(name, callback) logicCallbacks[name] = callback end,
        Unsubscribe = function(name) logicCallbacks[name] = nil end,
    },
    VarTransmit = {
        Subscribe = function(name, callback) varCallbacks[name] = callback end,
        Unsubscribe = function(name) varCallbacks[name] = nil end,
    },
}
local lockValue, transparencyValue = 0, 0
local slimValue, hideTitleValue = 1, 1
local classicValue = 0
var = {
    VarPlayer = {
        TOPLEVEL_V2_CUSTOMIZATION_LOCK = setmetatable({}, { __index = function() return lockValue end }),
        TOPLEVEL_V2_SLIM_MODE = setmetatable({
            isVarBit = true,
            baseVar = { id = 12 },
        }, {
            __index = function(_, key)
                if key == "value" then return slimValue end
            end,
        }),
        TOPLEVEL_V2_HIDE_TITLE_ON_LOCK = setmetatable({
            isVarBit = true,
            baseVar = { id = 12 },
        }, {
            __index = function(_, key)
                if key == "value" then return hideTitleValue end
            end,
        }),
        TOPLEVEL_V2_TRANSPARENCY = setmetatable({}, { __index = function() return transparencyValue end }),
        TOPLEVEL_V2_LEGACY_INTERFACE = setmetatable({}, {
            __index = function(_, key)
                if key == "value" then return classicValue end
            end,
        }),
    },
}
local function listening()
    local count = 0
    for _ in pairs(varCallbacks) do
        count = count + 1
    end
    return count
end
local function transmit(varID)
    for _, callback in pairs(varCallbacks) do
        callback({ var = { id = varID } })
    end
end
local function tick()
    for _, callback in pairs(logicCallbacks) do
        callback()
    end
end

local NativeInterfaceSettings = require("src/core/native_interface_settings")
expect(NativeInterfaceSettings.isClassicUI(), false, "modern mode is read live")
expect(listening(), 0, "classic mode reading does not subscribe to variable transmissions")
classicValue = 1
expect(NativeInterfaceSettings.isClassicUI(), true, "legacy interface value one enables classic mode")
classicValue = 2
expect(NativeInterfaceSettings.isClassicUI(), false, "non-one legacy values are not classic mode")
classicValue = -1
expect(NativeInterfaceSettings.isClassicUI(), false, "negative legacy values are not classic mode")
classicValue = 0
expect(NativeInterfaceSettings.isClassicUI(), false, "returning to modern mode takes effect immediately")
expect(listening(), 0, "live mode reads never install setting watchers")
local Window = require("src/window")
local Panel = require("src/panel")
local parent = component()
parent:SetSize(1000, 800)

-- The module reports the current values at once, re-reads only the variables it
-- watches, and listens only while someone watches.
local seenLock, seenTransparency, lockCalls, transparencyCalls = nil, nil, 0, 0
expect(listening(), 0, "nothing listens before the first watcher")
lockValue, transparencyValue = 1, 51
NativeInterfaceSettings.watchLock("a", function(locked)
    seenLock, lockCalls = locked, lockCalls + 1
end)
expect(listening(), 1, "the first watcher subscribes to variable updates")
expect(seenLock, true, "watching reports the current lock at once")
NativeInterfaceSettings.watchTransparency("b", function(transparency)
    seenTransparency, transparencyCalls = transparency, transparencyCalls + 1
end)
expect(listening(), 1, "both settings share one subscription")
expect(seenTransparency, 0.2, "watching reports the current transparency at once")
lockValue = 0
transmit(99)
expect(seenLock, true, "an unrelated variable is not re-read")
transmit(11)
expect(seenLock, true, "the lock varbit's own id is not watched")
transmit(12)
expect(seenLock, false, "the lock varbit's base variable counts as a lock change")
expect(transparencyCalls, 1, "a lock transmit does not call transparency watchers")
transparencyValue = 255
transmit(13)
expect(seenTransparency, 1, "a transparency transmit is re-read")
expect(lockCalls, 2, "a transparency transmit does not call lock watchers")
NativeInterfaceSettings.unwatchLock("a")
expect(listening(), 1, "a transparency watcher keeps listening")
NativeInterfaceSettings.unwatchTransparency("b")
expect(listening(), 0, "the last watcher stops listening")

-- Header style varbits report current state immediately, react to base-var
-- transmits and local Logic polling, and unsubscribe cleanly.
local seenSlim, seenHideTitle, headerCalls = nil, nil, 0
expect(NativeInterfaceSettings.isSlimHeaders(), true, "slim headers read live")
expect(NativeInterfaceSettings.isHideTitleOnLock(), true, "hide title on lock reads live")
expect(listening(), 0, "live header style reads do not subscribe")
NativeInterfaceSettings.watchHeaderStyle("header", function(_, slim, hideTitle)
    seenSlim, seenHideTitle, headerCalls = slim, hideTitle, headerCalls + 1
end)
expect(listening(), 1, "header style watcher subscribes to variable updates")
expect(seenSlim, true, "header style reports slim mode immediately")
expect(seenHideTitle, true, "header style reports hide title on lock immediately")
expect(headerCalls, 1, "header style calls back once on watch")
slimValue, hideTitleValue = 0, 0
transmit(12)
expect(seenSlim, false, "base var transmit updates slim mode")
expect(seenHideTitle, false, "base var transmit updates hide title on lock")
expect(headerCalls, 2, "simultaneous varbit changes coalesce into one callback")
hideTitleValue = 1
tick()
expect(seenHideTitle, true, "local header style change updates on Logic tick")
expect(headerCalls, 3, "Logic tick emits updated header style")
NativeInterfaceSettings.unwatchHeaderStyle("header")
expect(listening(), 0, "unwatching header style releases VarTransmit")
expect(logicCallbacks.prettyui_native_interface_settings, nil, "unwatching header style releases Logic")
slimValue, hideTitleValue = 1, 1
lockValue, transparencyValue = 0, 0

-- A window following both settings fades its background and freezes its frame. The lock
-- is followed by default.
local window = Window.new(parent, {
    title = "Settings",
    width = 400,
    height = 300,
    resizable = true,
    useNativeTransparency = true,
})
expect(window.background.alpha, 1, "opaque while the slider is at zero")
expect(window.resize.enabled, true, "resizable while unlocked")
expect(window.titleDrag.cursorConfig.mouseOverCursor, 194, "move cursor while unlocked")
transparencyValue = 102
transmit(13)
expect(window.background.alpha, 0.6, "background follows the transparency slider")
lockValue = 1
transmit(12)
expect(window.resize.enabled, false, "locking disables resizing")
expect(window.titleDrag.cursorConfig.mouseOverCursor, -1, "locking drops the move cursor")
local raised = window.root.raised
window.titleDrag.subscriptions[ui.Hook.ONCLICK].prettyui_control(window.titleDrag, 5, 5)
expect(window.root.raised, raised + 1, "a title click still raises a locked window")
expect(window.dragFeedback, nil, "a title click does not start moving a locked window")
lockValue = 0
transmit(12)
expect(window.resize.enabled, true, "unlocking restores resizing")
expect(window.titleDrag.cursorConfig.mouseOverCursor, 194, "unlocking restores the move cursor")
window:SetUseNativeTransparency(false)
expect(window.background.alpha, 1, "turning the option off restores opacity")
lockValue = 1
transmit(12)
window:SetRespectInterfaceLock(false)
expect(window.resize.enabled, true, "the window can opt out of the Modern lock")
window:SetRespectInterfaceLock(true)
expect(window.resize.enabled, false, "the window can opt back into the Modern lock")
window:Destroy()
expect(listening(), 0, "destroying the window stops listening")

-- A window without the options follows the lock but not the transparency slider.
lockValue, transparencyValue = 1, 255
local plain = Window.new(parent, { title = "Plain", width = 300, height = 200, resizable = true })
expect(listening(), 1, "a plain window listens for the lock")
expect(plain.background.alpha, nil, "a plain window never touches its background alpha")
expect(plain.resize.enabled, false, "a plain window locks with the interface")
plain:Destroy()
expect(listening(), 0, "destroying a plain window stops listening")

-- A window can opt out of the Modern lock without following transparency.
local unlocked = Window.new(parent, {
    title = "Unlocked",
    width = 300,
    height = 200,
    resizable = true,
    respectInterfaceLock = false,
})
expect(unlocked.background.alpha, nil, "an opted-out window never touches its background alpha")
expect(unlocked.resize.enabled, true, "an opted-out window stays resizable")
expect(unlocked.titleDrag.cursorConfig.mouseOverCursor, 194, "an opted-out window keeps the move cursor")
unlocked:Destroy()
lockValue, transparencyValue = 0, 0

-- A panel added through a window stops listening when the window is destroyed.
local host = Window.new(parent, { title = "Host", width = 300, height = 200, respectInterfaceLock = false })
host:AddPanel({ height = 90 })
expect(listening(), 1, "a nested panel listens for the lock")
host:Destroy()
expect(listening(), 0, "destroying the window releases its nested panel")

-- A panel scales both surfaces' own alpha by the slider and refuses Alt dragging
-- and resizing while locked.
local panel = Panel.new(parent, {
    width = 300,
    height = 200,
    resizable = true,
    backgroundAlpha = 0.5,
    popout = true,
    popoutBackgroundAlpha = 0.8,
    overlayParent = parent,
    useNativeTransparency = true,
})
expect(panel.dock.background.alpha, 0.5, "dock keeps its own alpha at zero transparency")
expect(panel.overlay.background.alpha, 0.8, "popout keeps its own alpha at zero transparency")
transparencyValue = 127.5
transmit(13)
expect(panel.dock.background.alpha, 0.25, "dock alpha scales with the slider")
expect(panel.overlay.background.alpha, 0.4, "popout alpha scales with the slider")
panel:SetPopoutBackgroundAlpha(0.6)
expect(panel.overlay.background.alpha, 0.3, "a new popout alpha is scaled too")
altDown = true
panel:_SetAltDragActive(true)
expect(panel.altDragSurface, panel.dock, "Alt enables dragging while unlocked")
expect(panel.dockResize.enabled, true, "resizable while unlocked")
lockValue = 1
transmit(12)
expect(panel.altDragSurface, nil, "locking ends Alt dragging")
expect(panel.dockDragLayer.enabled, false, "locking disables the drag layer")
expect(panel.dockResize.enabled, false, "locking disables resizing")
panel:_SetAltDragActive(true)
expect(panel.altDragSurface, nil, "Alt cannot drag a locked panel")
lockValue = 0
transmit(12)
expect(panel.altDragSurface, panel.dock, "unlocking restores Alt dragging")
expect(panel.dockResize.enabled, true, "unlocking restores resizing")
altDown = false
panel:Destroy()
expect(listening(), 0, "destroying the panel stops listening")

-- A panel that opts out of the lock can still be moved and resized.
lockValue = 1
local unlockedPanel = Panel.new(parent, {
    width = 300,
    height = 200,
    resizable = true,
    respectInterfaceLock = false,
})
expect(unlockedPanel.dockResize.enabled, true, "an opted-out panel stays resizable")
altDown = true
unlockedPanel:_SetAltDragActive(true)
expect(unlockedPanel.altDragSurface, unlockedPanel.dock, "an opted-out panel can be Alt-dragged")
altDown = false
unlockedPanel:Destroy()
lockValue = 0

local preferences = {}
PersistentDB = {
    GetBool = function(_, key) return preferences[key] end,
    SetBool = function(_, key, value)
        preferences[key] = value
        return true
    end,
}
local setPreference = require("src/settings").set
altDown = true
local liveWindow = Window.new(parent, { title = "Live", width = 300, height = 200, resizable = true })
local livePanel = Panel.new(parent, {
    width = 300,
    height = 200,
    popout = true,
    poppedOut = true,
    resizable = true,
})
local function movable(expected, message)
    expect(liveWindow.titleDrag.cursorConfig.mouseOverCursor, expected and 194 or -1, message .. ": window drag")
    expect(liveWindow.resize.enabled, expected, message .. ": window resize")
    expect(livePanel.overlayDragLayer.enabled, expected, message .. ": popped-out panel drag")
    expect(livePanel.overlayResize.enabled, expected, message .. ": popped-out panel resize")
end
classicValue = 1
tick()
movable(false, "switching to Classic locks even before the native lock changes")
lockValue = 1
tick()
setPreference("allowClassicMovement", true)
movable(true, "Classic unlock takes effect with Modern lock respect still on")
setPreference("allowClassicMovement", false)
setPreference("respectInterfaceLock", false)
movable(false, "the Modern preference does not unlock Classic")
setPreference("allowClassicMovement", true)
movable(true, "the Classic preference ignores the native lock")
classicValue = 0
tick()
setPreference("allowClassicMovement", false)
movable(true, "the Classic preference does not lock Modern")
setPreference("respectInterfaceLock", true)
movable(false, "restoring Modern lock respect updates existing widgets while locked")
lockValue = 0
tick()
movable(true, "a local Modern unlock restores movement without a transmit")
lockValue = 1
tick()
movable(false, "a local Modern lock disables movement without a transmit")
classicValue = 1
transmit(14)
liveWindow:SetRespectInterfaceLock(false)
livePanel:SetRespectInterfaceLock(false)
movable(false, "component-level Modern opt-outs do not unlock Classic")
classicValue = 0
transmit(14)
movable(true, "returning to Modern restores the component-level opt-outs")
liveWindow:Destroy()
livePanel:Destroy()
expect(logicCallbacks.prettyui_native_interface_settings, nil, "destroying movement followers stops polling")
expect(listening(), 0, "destroying movement followers releases the mode subscription")
altDown, lockValue = false, 0

-- Transparency and lock may share a base variable: both varbits must refresh
-- from the same transmission, never from the transparency varbit's own ID.
local transparencyVar = var.VarPlayer.TOPLEVEL_V2_TRANSPARENCY
id.VarPlayer.TOPLEVEL_V2_TRANSPARENCY = -13
var.VarPlayer.TOPLEVEL_V2_TRANSPARENCY = setmetatable({
    isVarBit = true,
    baseVar = { id = 12 },
}, {
    __index = function(_, key)
        if key == "value" then return transparencyValue end
    end,
})
package.loaded["src/core/native_interface_settings"] = nil
package.loaded["src/window"] = nil
local BitSettings = require("src/core/native_interface_settings")
local BitWindow = require("src/window")
lockValue, transparencyValue = 0, 51
local bitCalls = 0
BitSettings.watchTransparency("bit", function() bitCalls = bitCalls + 1 end)
local bitWindow = BitWindow.new(parent, {
    title = "Varbit",
    width = 300,
    height = 200,
    resizable = true,
    useNativeTransparency = true,
})
expect(bitCalls, 1, "a varbit watcher reads the current transparency")
expect(bitWindow.background.alpha, 0.8, "native-following window reads the transparency varbit")
expect(bitWindow.resize.enabled, true, "shared-base lock starts unlocked")
transparencyValue = 102
lockValue = 1
transmit(-13)
transmit(99)
expect(bitCalls, 1, "own and unrelated variable transmissions do not refresh the varbit")
expect(bitWindow.background.alpha, 0.8, "unrelated transmissions do not fade the window")
transmit(12)
expect(bitCalls, 2, "the base variable transmission refreshes the transparency watcher")
expect(bitWindow.background.alpha, 0.6, "the base variable transmission fades the window")
expect(bitWindow.resize.enabled, false, "shared-base transmission also updates interface lock")
bitWindow:Destroy()
BitSettings.unwatchTransparency("bit")
expect(listening(), 0, "destroying the varbit followers releases their subscription")
id.VarPlayer.TOPLEVEL_V2_TRANSPARENCY = 13
var.VarPlayer.TOPLEVEL_V2_TRANSPARENCY = transparencyVar

-- A variable the client does not know leaves its setting unwatched: no listening, no
-- callback, and the component keeps its own behaviour. The other setting still works.
id.VarPlayer.TOPLEVEL_V2_TRANSPARENCY = nil
for _, name in ipairs({ "src/core/native_interface_settings", "src/window", "src/panel" }) do
    package.loaded[name] = nil
end
local MissingSettings = require("src/core/native_interface_settings")
local MissingWindow = require("src/window")
local called = false
MissingSettings.watchTransparency("c", function() called = true end)
expect(listening(), 0, "an unknown variable is not listened for")
expect(called, false, "an unknown variable never calls back")
transparencyValue, lockValue = 255, 1
local unaffected = MissingWindow.new(parent, {
    title = "Missing",
    width = 300,
    height = 200,
    resizable = true,
    useNativeTransparency = true,
})
expect(unaffected.background.alpha, nil, "without the transparency variable the background alpha is untouched")
expect(unaffected.resize.enabled, false, "the lock still applies")
unaffected:Destroy()
expect(listening(), 0, "destroying it stops listening")

-- A setting change after the interface has unloaded must not touch the dead components,
-- while a popout in an interface that is still loaded keeps following the slider.
id.VarPlayer.TOPLEVEL_V2_TRANSPARENCY = 13
for _, name in ipairs({ "src/core/native_interface_settings", "src/window", "src/panel" }) do
    package.loaded[name] = nil
end
local LiveWindow = require("src/window")
local LivePanel = require("src/panel")
lockValue, transparencyValue = 0, 0
rootInterfaceID = 2
local otherInterface = component()
rootInterfaceID = nil
otherInterface:SetSize(1000, 800)
local orphanWindow = LiveWindow.new(parent, {
    title = "Orphan",
    width = 300,
    height = 200,
    resizable = true,
    useNativeTransparency = true,
})
local orphanPanel = LivePanel.new(parent, {
    width = 300,
    height = 200,
    resizable = true,
    useNativeTransparency = true,
})
local splitPanel = LivePanel.new(parent, {
    width = 300,
    height = 200,
    popout = true,
    overlayParent = otherInterface,
    useNativeTransparency = true,
})
local splitOverlay = LivePanel.new(otherInterface, {
    width = 300,
    height = 200,
    popout = true,
    overlayParent = parent,
    useNativeTransparency = true,
})
Interfaces.unload(parent.interfaceID)
transparencyValue = 102
transmit(13)
expect(splitPanel.overlay.background.alpha, 0.6, "a popout in a loaded interface follows the slider")
expect(splitOverlay.dock.background.alpha, 0.6, "a dock in a loaded interface follows the slider")
lockValue = 1
transmit(12)
orphanWindow:Destroy()
orphanPanel:Destroy()
splitPanel:Destroy()
splitOverlay:Destroy()
expect(listening(), 0, "destroying orphaned components stops listening")

print("native_interface_settings_test: module, window and panel passed")
