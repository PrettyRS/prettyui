local Fixture = require("tests/nis_fixture")
local nativeScene = require("tests/nis_native_fixture")

local function startClassicLock(f)
    id.Component.TOPLEVEL_V2__GAME_AREA = (f.parent.interfaceID << 16) | f.parent.staticID
    local classicLock = require("src/nis/classic_lock")
    classicLock.start()
    return classicLock
end

local function setMode(f, classic)
    f.classicMode.value = classic and 1 or 0
    f:emit("VarTransmit", { var = { id = id.VarPlayer.TOPLEVEL_V2_GENERAL_VARP } })
end

Fixture.run("plugin startup exposes the global Classic lock without any NisPanels", function(f)
    f.classicMode.value = 1
    id.Component.TOPLEVEL_V2__GAME_AREA = (f.parent.interfaceID << 16) | f.parent.staticID
    for _, name in ipairs({ "MiniMenuReady", "MiniMenuOpened", "MiniMenuClosed", "MiniMenuEntrySelected" }) do
        Event[name] = f.event(name)
    end
    package.loaded.main = nil
    local prettyui = require("main")
    local classicLock = require("src/nis/classic_lock")
    local lock = assert(classicLock.button(), "startup creates a lock before any consumer UI")
    f.expect(f.hitAt(f.parent, lock.root.x + 1, lock.root.y + 1), lock.root, "lock is clickable without panels")
    Keyboard.IsAltDown = function() return true end
    local window = prettyui.Window.new(f.parent, {
        title = "Normal window",
        resizable = true,
        respectInterfaceLock = false,
    })
    local panel = prettyui.Panel.new(f.parent, { resizable = true, respectInterfaceLock = false })
    local popout = prettyui.Panel.new(f.parent, {
        popout = true,
        poppedOut = true,
        overlayParent = f.parent,
        resizable = true,
        respectInterfaceLock = false,
    })
    local function expectMovement(allowed)
        f.expect(window.locked, not allowed, "global Classic preference controls normal window movement")
        f.expect(window.resize.enabled, allowed, "global Classic preference controls normal window resizing")
        f.expect(panel.dockResize.enabled, allowed, "global Classic preference controls standalone panel resizing")
        f.expect(popout.overlayResize.enabled, allowed, "global Classic preference controls pop-out resizing")
        f.expect(panel.altDragSurface == panel.dock, allowed, "global Classic preference controls standalone Alt drag")
        f.expect(
            popout.altDragSurface == popout.overlay,
            allowed,
            "global Classic preference controls pop-out Alt drag"
        )
    end
    expectMovement(false)
    f.fire(lock.root, ui.Hook.ONCLICK)
    f.expect(require("src/settings").get("allowClassicMovement"), true, "click persists the global unlock")
    expectMovement(true)
    f.fire(lock.root, ui.Hook.ONCLICK)
    f.expect(require("src/settings").get("allowClassicMovement"), false, "click persists the global lock")
    expectMovement(false)
    window:Destroy()
    panel:Destroy()
    popout:Destroy()
    f:emit("Logic")
    assert(not lock.root.hidden and lock.root.enabled, "lock remains when all consumer UI is destroyed")
    _G.PluginShutdown()
    f.expect(classicLock.button(), nil, "plugin shutdown destroys its global lock")
    f:emit("Logic")
    f.expect(classicLock.button(), nil, "shutdown stops lock recreation")
    _G.PluginShutdown = nil
    package.loaded.main = nil
end)

Fixture.run("Classic floating panels share one global lock below the world-map control", function(f)
    f.classicMode.value = 1
    local settings = require("src/settings")
    local classicLock = startClassicLock(f)
    local geometry = { f.parent.x, f.parent.y, f.parent.width, f.parent.height }
    local a = f:panel({ x = 100, y = 100, width = 300, height = 200 })
    local b = f:panel({ x = 500, y = 100, width = 300, height = 200 })
    assert(a.content and b.content and not a.root.hidden and not b.root.hidden)
    assert(a.locked and b.locked, "Classic movement starts locked")
    assert(a.headerLeft.hidden and b.headerLeft.hidden, "locked Classic panels hide their headers")
    f.expect(a:_HeaderHeight(), 0, "locked Classic panels do not reserve header space")
    local lock = assert(classicLock.button(), "Classic owns one global lock button")
    f.expect(lock.root.width, 18, "global lock is larger than the old panel control")
    f.expect(lock.root.height, 18, "global lock uses a square hit target")
    f.expect(lock.root.x, 960, "global lock centers below the Classic world-map control")
    f.expect(lock.root.y, 223, "global lock clears the Classic world-map control")
    f.expect(f.hitAt(f.parent, lock.root.x + 1, lock.root.y + 1), lock.root, "global lock stays reachable")
    f.fire(lock.root, ui.Hook.ONCLICK)
    f.expect(settings.get("allowClassicMovement"), true, "global lock writes the Classic preference")
    assert(not a.locked and not b.locked, "one lock unlocks every NisPanel")
    assert(not a.headerLeft.hidden and not b.headerLeft.hidden, "unlocked Classic panels show their headers")
    assert(not a.closeButton.hidden and a.closeButton.enabled, "unlocked Classic panels show close controls")
    local close = f.hitAt(f.parent, a.root.x + a.root.width - 6, a.root.y + 6)
    f.expect(close, a.closeButton, "Classic close control owns the right header slot")
    f.fire(close, ui.Hook.ONCLICK)
    assert(not a:IsActive(), "Classic close control hides the panel")
    a:Show()
    assert(a:IsActive(), "a Classic panel closed by its control remains reusable")
    assert(lock.disabled, "global lock shows the unlocked artwork")
    settings.set("showClassicLockButton", false)
    assert(lock.root.hidden and not lock.root.enabled, "visibility preference hides and disables the lock button")
    f.expect(settings.get("allowClassicMovement"), true, "hiding the button does not change movement policy")
    f.expect(f.hitAt(f.parent, lock.root.x + 1, lock.root.y + 1), nil, "hidden lock button has no hit target")
    settings.set("showClassicLockButton", true)
    assert(not lock.root.hidden and lock.root.enabled, "visibility preference restores the lock button immediately")
    assert(a:DockTo(b), "Classic panels still use PrettyUI tab groups")
    a:SelectTab()
    assert(a._nisGroup == b._nisGroup and a._nisGroup.active == a)
    a:Undock()
    f.expect(a.resize.enabled, true, "Classic resize controller unlocks")
    a:SetSize(340, 200)
    f.expect(a.root.width, 340, "Classic floating panel resizes while globally unlocked")
    settings.set("allowClassicMovement", false)
    assert(a.locked and b.locked and a.headerLeft.hidden and b.headerLeft.hidden)
    f:resize(a, "e", 40, 0)
    f.expect(a.root.width, 340, "Classic lock blocks resize gestures")
    f.expect(f.hitAt(f.parent, lock.root.x + 1, lock.root.y + 1), lock.root, "locked control remains interactive")
    a:Hide()
    b:Hide()
    assert(not lock.root.hidden and lock.root.enabled, "hiding every NisPanel leaves the global lock available")
    a:Destroy()
    b:Destroy()
    f:emit("Logic")
    assert(not lock.root.hidden and lock.root.enabled, "destroying every NisPanel leaves the global lock available")
    f.fire(lock.root, ui.Hook.ONCLICK)
    f.expect(settings.get("allowClassicMovement"), true, "the ownerless lock still changes the global preference")
    f.expect(f.parent.x, geometry[1], "Classic panels do not shift native x")
    f.expect(f.parent.y, geometry[2], "Classic panels do not shift native y")
    f.expect(f.parent.width, geometry[3], "Classic panels do not reserve native width")
    f.expect(f.parent.height, geometry[4], "Classic panels do not reserve native height")
end)

Fixture.run("Classic lock visibility applies before the first button is created", function(f)
    f.classicMode.value = 1
    local settings = require("src/settings")
    settings.set("showClassicLockButton", false)
    local classicLock = startClassicLock(f)
    f.expect(classicLock.button(), nil, "hidden preference avoids allocating a lock button without panels")
    settings.set("showClassicLockButton", true)
    local lock = assert(classicLock.button(), "showing the preference creates the lock button")
    assert(not lock.root.hidden and lock.root.enabled)
end)

Fixture.run("the global Classic lock follows UI mode and remounts after interface unload", function(f)
    local settings = require("src/settings")
    settings.set("allowClassicMovement", true)
    id.Component.TOPLEVEL_V2__GAME_AREA = -1
    local classicLock = require("src/nis/classic_lock")
    classicLock.start()
    setMode(f, true)
    f.expect(classicLock.button(), nil, "startup waits for GAME_AREA without needing a panel")
    id.Component.TOPLEVEL_V2__GAME_AREA = (f.parent.interfaceID << 16) | f.parent.staticID
    f:emit("Logic")
    local lock = assert(classicLock.button(), "GAME_AREA becoming available creates the lock")
    assert(lock.disabled, "a late lock reflects the current global preference")
    setMode(f, false)
    assert(lock.root.hidden and not lock.root.enabled, "Modern mode hides the Classic-only control")
    f.classicMode.value = 1
    f:emit("Logic")
    assert(not lock.root.hidden and lock.root.enabled, "local mode changes restore the control without a transmit")
    local interfaceID, staticID = f.parent.interfaceID, f.parent.staticID
    f.Interfaces.unload(interfaceID)
    f:emit("Logic")
    f.expect(classicLock.button(), nil, "unload releases the old button without accessing dead handles")
    f.parent = f.component(nil, "replacement")
    f.parent.interfaceID, f.parent.staticID = interfaceID, staticID
    f.Interfaces.component(f.parent)
    f.parent:SetSize(800, 200)
    f:emit("Logic")
    local replacement = assert(classicLock.button(), "interface remount restores the global lock")
    f.expect(replacement.root.y, 182, "the button stays inside a shorter parent")
    f.fire(replacement.root, ui.Hook.ONCLICK)
    f.expect(settings.get("allowClassicMovement"), false, "the remounted lock updates the same global preference")
    f.parent:SetSize(1000, 700)
    f:emit("Logic")
    f.expect(replacement.root.y, 223, "parent resizing restores the normal world-map offset")
end)

Fixture.run("the ownerless Classic lock respects world-map and native HUD suppression", function(f)
    local scene = nativeScene(f)
    local hud = scene.node(1477, 199, scene.area, 0, 0, 1000, 700)
    id.Component.TOPLEVEL_V2__GAMEPLAY_HUDS = (1477 << 16) | 199
    local unmorph = scene.node(1633, 0, nil, 0, 0, 100, 30)
    id.Component.TRH61_UNMORPH__BUTTON_LAYER = 1633 << 16
    unmorph.nativeShown = false
    local focus = { configName = "WORLDMAP_FOCUS", value = -1 }
    var.VarClient = { WORLDMAP_FOCUS = focus }
    require("src/core/world_map").start(true)
    f.classicMode.value = 1
    local classicLock = startClassicLock(f)
    local lock = assert(classicLock.button())
    hud.nativeShown = false
    f:emit("Logic")
    assert(lock.root.hidden and not lock.root.enabled, "hidden native HUD suppresses the lock without panels")
    hud.nativeShown = true
    f:emit("Logic")
    assert(not lock.root.hidden and lock.root.enabled, "restoring the native HUD restores the lock")
    unmorph.nativeShown = true
    f:emit("Logic")
    assert(lock.root.hidden and not lock.root.enabled, "transmog suppresses the lock without panels")
    unmorph.nativeShown = false
    f:emit("Logic")
    focus.value = 0
    f:emit("VarTransmit", { var = focus, newValue = 0 })
    assert(lock.root.hidden and not lock.root.enabled, "world-map focus immediately suspends the lock")
    focus.value = -1
    f:emit("VarTransmit", { var = focus, newValue = -1 })
    f:emit("Logic")
    assert(not lock.root.hidden and lock.root.enabled, "closing the world map restores the ownerless lock")
end)

Fixture.run("Classic drag grouping does not depend on native placement indexing", function(f)
    f.classicMode.value = 1
    local settings = require("src/settings")
    settings.set("allowClassicMovement", true)
    local source = f:panel({ x = 100, y = 100, width = 300, height = 200 })
    local target = f:panel({ x = 500, y = 100, width = 300, height = 200 })
    local snap = require("src/core/snap")
    local collect = snap.collect
    snap.collect = function() error("native topology unavailable") end
    source.root.enabled, target.root.enabled = false, false
    local ok, problem = pcall(function()
        f:begin(source)
        f:move(source, 650, 130)
        f:release(source)
    end)
    snap.collect = collect
    assert(ok, problem)
    assert(source._nisGroup == target._nisGroup, "Classic drag still groups PrettyUI panels")
    assert(source._nisGroup.active == source and target.root.hidden, "Classic drop selects the dragged panel")
    assert(source._nisTabs.visible and #source._nisTabs.tabs == 2, "Classic group renders both tabs")
    assert(not source._nisTabs.root.hidden, "tab artwork does not inherit the shell layer's input state")
end)

Fixture.run("Classic panels remain draggable after plugin reload", function(f)
    f.classicMode.value = 1
    require("src/settings").set("allowClassicMovement", true)
    local panel = f:panel({ id = "classic-reload-drag" })
    panel:Destroy()
    f:restart()
    panel = f:panel({ id = "classic-reload-drag" })
    f:begin(panel)
    f:move(panel, 450, 300)
    f:release(panel)
    Fixture.rect(panel.root, 300, 294, 300, 200)
    f:resize(panel, "e", 40, 0)
    Fixture.rect(panel.root, 300, 294, 340, 200)
end)

Fixture.run("Modern-to-Classic restores overlapping positions before grouping", function(f)
    local scene = nativeScene(f)
    local settings = require("src/settings")
    settings.set("respectInterfaceLock", false)
    settings.set("allowClassicMovement", true)
    local a = f:panel({ id = "mode-overlap-a", x = 100, y = 100 })
    local b = f:panel({ id = "mode-overlap-b", x = 500, y = 100 })

    setMode(f, true)
    f:emit("Logic")
    assert(not a._nisGroup and not b._nisGroup, "separate Classic positions remain separate")
    a:_ApplyRect(250, 250, a.root.width, a.root.height)
    a:_NotifyBoundsChange()
    b:_ApplyRect(250, 250, b.root.width, b.root.height)
    b:_NotifyBoundsChange()

    setMode(f, false)
    Fixture.rect(a.root, 100, 100, 300, 200)
    Fixture.rect(b.root, 500, 100, 300, 200)
    assert(a:DockTo(scene.notes.frame) and b:DockTo(a), "Modern panels can share a native host")
    setMode(f, true)
    assert(not a._nisGroup and not b._nisGroup, "grouping waits until every mode position settles")
    assert(a._nisNativePending and b._nisNativePending, "Classic retains the Modern native binding")
    f:emit("Logic")

    assert(a._nisGroup and a._nisGroup == b._nisGroup, "overlapping Classic positions form one tab group")
    assert(a._nisGroup.active == b and a.root.hidden and not b.root.hidden)
    Fixture.rect(b.root, 250, 250, 300, 200)
    a:Undock()
    assert(a:DockTo(b), "a persisted Classic group can coexist with saved Modern native membership")
    b:SelectTab()
    setMode(f, false)
    assert(a._nisNative and b._nisNative, "Modern restores every native page from the Classic group")
    assert(a._nisNative.group == b._nisNative.group, "Modern pages return to one native tab group")
    assert(a._nisNative.group.active == b, "Modern restores the previously selected native page")
    a:Destroy()
    b:Destroy()
    f:restart()
    a = f:panel({ id = "mode-overlap-a" })
    b = f:panel({ id = "mode-overlap-b" })
    f:emit("Logic")
    assert(a._nisNative and b._nisNative, "reload restores every saved native page")
    assert(a._nisNative.group == b._nisNative.group, "reload does not duplicate a stale floating group")
    assert(not a._nisGroup and not b._nisGroup)
end)

Fixture.run("Classic rejects native nesting and Modern restores its saved binding", function(f)
    local scene = nativeScene(f)
    local settings = require("src/settings")
    settings.set("respectInterfaceLock", false)
    f:lock(false)
    local a = f:panel({ id = "classic-native-a", x = 100, y = 100 })
    local b = f:panel({ id = "classic-native-b", x = 450, y = 100 })
    assert(a:DockTo(scene.notes.frame), "Modern accepts the compatible native host")
    assert(b:DockTo(a), "Modern panel joins the native group")
    b:SelectTab()
    assert(b._nisNative and b._nisNative.group.active == b)
    setMode(f, true)
    assert(not a._nisNative and not b._nisNative, "Classic detaches every PrettyUI page from native hosts")
    assert(a._nisNativePending and b._nisNativePending, "Modern native membership remains pending")
    settings.set("allowClassicMovement", true)
    assert(not a:DockTo(scene.notes.frame), "Classic rejects explicit native docking while unlocked")
    assert(a:DockTo(b), "Classic retains PrettyUI-only grouping")
    a:Undock()
    assert(a._nisNativePending and b._nisNativePending, "Classic grouping preserves Modern native membership")
    scene.notes.frame.visibleGlobal = false
    setMode(f, false)
    assert(not a._nisNative and not b._nisNative, "Modern waits for its native host to settle")
    assert(a._nisNativePending and b._nisNativePending, "a missing host retains deferred native membership")
    scene.notes.frame.visibleGlobal = true
    f:emit("Logic")
    assert(a._nisNative, "Modern restores the first native page after the host settles")
    assert(b._nisNative, "Modern restores the second native page after the host settles")
    assert(b._nisNative.group.active == b, "Modern restores native selection")
end)

Fixture.run("Classic header space follows the global lock", function(f)
    f.classicMode.value = 1
    local settings = require("src/settings")
    local classicLock = startClassicLock(f)
    local a = f:panel({ width = 64, height = 21 })
    local b = f:panel({ x = 400, width = 64, height = 21 })
    f.expect(a:_HeaderHeight(), 0, "locked Classic panel hides its header")
    settings.set("allowClassicMovement", true)
    assert(a:DockTo(b))
    a:SelectTab()
    f.expect(a._nisTabs.root.y, a.root.y + 16, "unlocked Classic tabs begin below the header")
    settings.set("allowClassicMovement", false)
    f.expect(a:_HeaderHeight(), 0, "locking removes grouped header space")
    f.expect(a._nisTabs.root.y, a.root.y + 4, "locked tabs move to the frame edge")
    local lock = assert(classicLock.button())
    f.expect(lock.root.hidden, false, "global lock remains visible while panels are locked")
    setMode(f, false)
    f.expect(lock.root.hidden, true, "Modern mode hides the global Classic lock")
end)

Fixture.run("mode-only notifications relayout once even when effective lock is unchanged", function(f)
    local settings = require("src/settings")
    settings.set("respectInterfaceLock", false)
    settings.set("allowClassicMovement", true)
    local panel = f:panel()
    assert(not panel.locked)
    local layouts = 0
    local layout = panel._LayoutBody
    panel._LayoutBody = function(self)
        layouts = layouts + 1
        return layout(self)
    end
    setMode(f, true)
    f.expect(layouts, 1, "Modern to Classic relayouts despite staying unlocked")
    f.expect(panel._classicMode, true, "panel caches actual Classic mode")
    for _ = 1, 3 do
        setMode(f, true)
        f:emit("Logic")
    end
    f.expect(layouts, 1, "unchanged mode and lock events do not relayout content")
    setMode(f, false)
    f.expect(layouts, 2, "Classic to Modern relayouts despite staying unlocked")
end)
