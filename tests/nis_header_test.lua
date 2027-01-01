local Fixture = require("tests/nis_fixture")
local nativeScene = require("tests/nis_native_fixture")
local run, rect = Fixture.run, Fixture.rect

run("hide_title_on_lock=false swaps slim headers to ghost variant when locked", function(f)
    local Sprites = require("src/core/sprites").NIS_PANEL
    local builds = 0
    f:slimHeaders(true)
    f:hideTitleOnLock(false)
    local panel = f:panel({
        width = 240,
        height = 180,
        tabText = "Loot",
        buildContent = function(owner)
            builds = builds + 1
            owner:AddText("Item")
        end,
    })

    f.expect(panel:_HeaderHeight(), 12, "unlocked slim header height")
    f.expect(panel.headerLeft.spriteID, Sprites.headerLeft, "unlocked slim left sprite")
    f.expect(panel.headerTop.spriteID, Sprites.headerTop, "unlocked slim top sprite")
    f.expect(panel.headerFill.spriteID, Sprites.headerFill, "unlocked slim fill sprite")
    f.expect(panel.headerRight.spriteID, Sprites.headerRight, "unlocked slim right sprite")
    assert(not panel.closeButton.hidden and panel.closeButton.enabled, "unlocked slim shows close button")
    assert(panel.closeBacking.hidden, "slim mode hides non-slim close backing")
    assert(panel.headerIcon.hidden and panel.headerTitle.hidden, "slim mode hides header icon and title")
    assert(panel.dragLayer.enabled, "unlocked slim enables dragging")

    f:lock(true)
    f.expect(panel:_HeaderHeight(), 12, "locked slim ghost keeps header height")
    assert(not panel.headerLeft.hidden and not panel.headerRight.hidden, "locked slim ghost keeps header visible")
    f.expect(panel.headerLeft.spriteID, Sprites.ghostHeaderLeft, "locked slim uses ghost left sprite")
    f.expect(panel.headerTop.spriteID, Sprites.ghostHeaderTop, "locked slim uses ghost top sprite")
    f.expect(panel.headerFill.spriteID, Sprites.ghostHeaderFill, "locked slim uses ghost fill sprite")
    f.expect(panel.headerRight.spriteID, Sprites.ghostHeaderRight, "locked slim uses ghost right sprite")
    assert(panel.closeButton.hidden and not panel.closeButton.enabled, "locked slim ghost hides close button")
    assert(panel.dragLayer.hidden and not panel.dragLayer.enabled, "locked slim ghost disables dragging")
    f.expect(panel.surface.container.y, 16, "content remains below slim ghost header")

    f:transparency(128)
    local expectedAlpha = 1 - 128 / 255
    f.expect(panel.headerLeft.alpha, expectedAlpha, "ghost header follows background transparency")
    f.expect(panel.headerFill.alpha, expectedAlpha, "ghost header fill follows background transparency")

    f:hideTitleOnLock(true)
    f.expect(panel:_HeaderHeight(), 0, "enabling hide_title_on_lock hides locked slim header")
    assert(panel.headerLeft.hidden and panel.headerFill.hidden, "hidden header hides sprites")
    f.expect(panel.surface.container.y, 4, "content shifts up when locked header hides")

    f:hideTitleOnLock(false, true)
    f:emit("Logic")
    f.expect(panel:_HeaderHeight(), 12, "local varbit change restores ghost header on Logic tick")
    f.expect(panel.headerLeft.spriteID, Sprites.ghostHeaderLeft, "restored header uses ghost art")
    f.expect(builds, 1, "header state transitions do not rebuild content")
end)

run("non-slim headers render full art, flourish, tab icon, title font, and close button", function(f)
    local Sprites = require("src/core/sprites").NIS_PANEL
    f:slimHeaders(false)
    f:hideTitleOnLock(false)
    local panel = f:panel({
        x = 100,
        y = 100,
        width = 240,
        height = 200,
        tabIcon = Plugin.resources.image,
        tabText = "Encounter",
    })

    f.expect(panel:_HeaderHeight(), 32, "unlocked non-slim header height")
    f.expect(panel.headerLeft.spriteID, Sprites.fullHeaderLeft, "full left corner sprite")
    f.expect(panel.headerTop.spriteID, Sprites.fullHeaderTop, "full top tile sprite")
    f.expect(panel.headerFill.spriteID, Sprites.fullHeaderFill, "full header fill sprite")
    f.expect(panel.headerRight.spriteID, Sprites.fullHeaderRight, "full right corner sprite")
    f.expect(panel.headerFlourish.spriteID, Sprites.fullHeaderFlourish, "full right flourish sprite")
    assert(not panel.headerFlourish.hidden, "flourish displays at width >= 96")
    f.expect(panel.headerLeft.height, 32, "full corner height is 32")
    f.expect(panel.headerFill.height, 28, "full fill height is 28")
    f.expect(panel.headerFill.width, 240 - 96, "full fill stops before flourish and corners")
    f.expect(panel.surface.container.y, 36, "content begins below 32px header and 4px border")

    assert(not panel.headerIcon.hidden, "non-slim header shows tab icon")
    f.expect(panel.headerIcon.runtimeSprite.resource, Plugin.resources.image, "header icon supports runtime resources")
    f.expect(panel.headerIcon.width, 24, "header icon width")
    f.expect(panel.headerIcon.height, 24, "header icon height")
    f.expect(panel.headerIcon.alpha, 1, "unlocked header icon stays opaque")

    assert(not panel.headerTitle.hidden, "non-slim header shows title")
    f.expect(panel.headerTitle.content, "Encounter", "header title falls back to tabText")
    f.expect(panel.headerTitle.font, id.Font.CINZEL_13PT_BOLD, "header title uses Cinzel 13pt Bold")
    f.expect(panel.headerTitle.rgba, 0xF0BE79FF, "unlocked header title matches native RS3 gold")
    f.expect(panel.headerTitle.x, 37, "header title x aligns with native RS3 header")
    f.expect(panel.headerTitle.y, 3, "header title y aligns with native RS3 header")
    f.expect(panel.headerTitle.alignHorizontal, ui.AlignMode.TOPLEFT, "header title left-aligns beside icon")
    f.expect(panel.headerTitle.alignVertical, ui.AlignMode.CENTRE, "header title centers vertically")
    f.expect(panel.headerTitle.maxLines, 1, "header title stays single-line")
    f.expect(panel.headerTitle.isShadowed, true, "header title draws shadow")

    assert(not panel.closeBacking.hidden, "non-slim header shows close backing")
    f.expect(panel.closeBacking.spriteID, Sprites.closeBacking, "close backing uses RS3_CHILD_CLOSE_BUTTON_BACKING")
    f.expect(panel.closeBacking.width, 29, "close backing width")
    f.expect(panel.closeBacking.height, 29, "close backing height")
    assert(not panel.closeButton.hidden and panel.closeButton.enabled, "non-slim header enables close button")
    f.expect(panel.closeButton.width, 19, "non-slim close button width")
    f.expect(panel.closeButton.height, 19, "non-slim close button height")
    f.expect(panel.closeButton.x, 240 - 27, "non-slim close button x fits inside backing")
    f.expect(panel.closeButton.y, 8, "non-slim close button y fits inside backing")
    f.expect(panel.closeSprite.spriteID, Sprites.fullClose, "non-slim close default sprite")

    f.fire(panel.closeButton, ui.Hook.ONMOUSEOVER)
    f.expect(panel.closeSprite.spriteID, Sprites.fullCloseOver, "non-slim close hover sprite")
    f.fire(panel.closeButton, ui.Hook.ONMOUSELEAVE)
    f.expect(panel.closeSprite.spriteID, Sprites.fullClose, "non-slim close leave sprite")

    f.expect(f.hitAt(f.parent, 150, 120), panel.dragLayer, "non-slim drag layer receives input across 32px height")
    f.expect(f.hitAt(f.parent, 100 + 240 - 18, 100 + 16), panel.closeButton, "non-slim close button receives clicks")

    -- Locking with hide_title_on_lock=false swaps to ghost full header.
    f:lock(true)
    f.expect(panel:_HeaderHeight(), 32, "locked non-slim ghost preserves 32px height")
    f.expect(panel.headerLeft.spriteID, Sprites.fullGhostHeaderLeft, "ghost full left corner")
    f.expect(panel.headerTop.spriteID, Sprites.fullGhostHeaderTop, "ghost full top tile")
    f.expect(panel.headerFill.spriteID, Sprites.fullGhostHeaderFill, "ghost full fill tile")
    f.expect(panel.headerRight.spriteID, Sprites.fullGhostHeaderRight, "ghost full right corner")
    f.expect(panel.headerFlourish.spriteID, Sprites.fullGhostHeaderFlourish, "ghost full flourish")
    assert(panel.closeBacking.hidden and panel.closeButton.hidden, "locked non-slim ghost hides close controls")
    assert(panel.dragLayer.hidden and not panel.dragLayer.enabled, "locked non-slim ghost disables drag layer")
    assert(not panel.headerIcon.hidden and not panel.headerTitle.hidden, "ghost non-slim keeps icon and title")
    f.expect(panel.headerIcon.alpha, 1, "ghost header icon keeps full opacity")
    f.expect(panel.headerTitle.rgba, 0xF0BE79FF, "ghost header title keeps normal gold colour")

    -- Locking with hide_title_on_lock=true hides the entire non-slim header.
    f:hideTitleOnLock(true)
    f.expect(panel:_HeaderHeight(), 0, "hide_title_on_lock hides non-slim header")
    assert(panel.headerLeft.hidden and panel.headerFlourish.hidden, "hidden non-slim hides chrome")
    assert(panel.headerIcon.hidden and panel.headerTitle.hidden, "hidden non-slim hides icon and title")
    f.expect(panel.surface.container.y, 4, "content shifts up when non-slim header hides")
end)

run("non-slim title option, SetTitle, narrow truncation, flourish threshold, and minHeight", function(f)
    f:slimHeaders(false)
    f:hideTitleOnLock(false)
    local titled = f:panel({
        width = 320,
        height = 180,
        title = "Boss Encounter Log",
        tabText = "Bosses",
    })
    f.expect(titled.headerTitle.content, "Boss Encounter Log", "explicit title overrides tabText in header")
    f.expect(titled.tabText, "Bosses", "tabText stays distinct for tab tooltips")

    local titleOnly = f:panel({
        x = 400,
        width = 240,
        height = 180,
        title = "Solo Title",
    })
    f.expect(titleOnly.headerTitle.content, "Solo Title", "title-only panel renders header title")
    f.expect(titleOnly.tabText, "Solo Title", "title-only panel supplies tabText fallback")

    titled:SetTitle("Very Long Encounter Tracker Title")
    f.expect(titled.headerTitle.content, "Very Long Encounter Tracker Title", "SetTitle updates header text")

    -- Narrowing truncates with ellipsis and hides flourish below 96px.
    titled:SetSize(120, 180)
    assert(not titled.headerTitle.hidden, "narrow panel still shows truncated title")
    assert(titled.headerTitle.content:sub(-3) == "...", "overflowing title truncates with ellipsis")
    assert(#titled.headerTitle.content * 7 <= titled.headerTitle.width, "truncated title fits available width")
    assert(not titled.headerFlourish.hidden, "flourish visible at width 120")

    titled:SetSize(84, 180)
    assert(titled.headerFlourish.hidden, "flourish hides below 96px")
    f.expect(titled.headerFill.width, 84 - 64, "fill expands between corners when flourish hides")

    -- Minimum size in non-slim mode leaves usable content (41px) and hides title cleanly at 64px.
    titled:SetSize(32, 8)
    rect(titled.root, 100, 100, 64, 41)
    assert(titled.viewport.height > 0, "non-slim minimum size keeps usable content")
    assert(titled.headerTitle.hidden, "64px unlocked non-slim hides title instead of overlapping close button")
    assert(not titled.headerIcon.hidden and not titled.closeButton.hidden, "64px keeps icon and close button")

    -- Switching back to slim mode restores 21px minimum height.
    f:slimHeaders(true)
    titled:SetSize(32, 8)
    rect(titled.root, 100, 100, 64, 21)
    assert(titled.viewport.height > 0, "slim minimum size remains 21px")
end)

run("grouped panels update tabs, top border, and click blocking across non-slim and ghost states", function(f)
    f:slimHeaders(false)
    f:hideTitleOnLock(false)
    local a = f:panel({ x = 100, y = 100, width = 260, height = 200, tabText = "Alpha" })
    local b = f:panel({ x = 420, y = 100, width = 260, height = 200, tabText = "Beta" })
    assert(a:DockTo(b))
    f.expect(a._nisGroup.active, a, "docking selects Alpha")
    f.expect(a.headerTitle.content, "Alpha", "active tab drives non-slim header title")
    f.expect(a._nisTabs.root.y, a.root.y + 36, "grouped tabs begin below 32px header + 4px gap")
    assert(a.surface.top.hidden, "grouped panel with visible header omits redundant top border")

    b:SelectTab()
    f.expect(b.headerTitle.content, "Beta", "switching tabs updates visible header title")
    f.expect(b._nisTabs.root.y, b.root.y + 36, "selected tab preserves non-slim tab band offset")

    -- Lock with ghost header visible: header stays at 32px, tabs stay at +36, top border stays hidden,
    -- and header blocks clicks even though root is clickthrough for grouped tabs.
    f:lock(true)
    f.expect(b:_HeaderHeight(), 32, "grouped locked panel keeps 32px ghost header")
    f.expect(b._nisTabs.root.y, b.root.y + 36, "grouped tabs stay below ghost header")
    assert(b.surface.top.hidden, "grouped panel with ghost header keeps top border hidden")
    local ghostHit = f.hitAt(f.parent, b.root.x + 120, b.root.y + 16)
    assert(ghostHit ~= nil and ghostHit ~= b.dragLayer, "locked grouped ghost header blocks clicks")

    -- Hiding title on lock moves tabs to +4 and restores the top border.
    f:hideTitleOnLock(true)
    f.expect(b:_HeaderHeight(), 0, "hiding locked grouped header collapses header height")
    f.expect(b._nisTabs.root.y, b.root.y + 4, "grouped tabs move to top frame edge")
    assert(not b.surface.top.hidden, "grouped panel without header shows top border")

    -- Switching to slim with ghost restores 12px header and +16 tab offset.
    f:slimHeaders(true)
    f:hideTitleOnLock(false)
    f.expect(b:_HeaderHeight(), 12, "slim ghost grouped header height is 12")
    f.expect(b._nisTabs.root.y, b.root.y + 16, "grouped tabs move below 12px slim ghost header")
end)

run("Classic UI ignores Modern non-slim and ghost header varbits and Modern restores them", function(f)
    f:slimHeaders(false)
    f:hideTitleOnLock(false)
    local panel = f:panel({ width = 240, height = 180, tabText = "Classic Check" })
    f.expect(panel:_HeaderHeight(), 32, "Modern starts in non-slim mode")

    f.classicMode.value = 1
    f:emit("VarTransmit", { var = { id = id.VarPlayer.TOPLEVEL_V2_GENERAL_VARP } })
    assert(panel.locked, "Classic starts locked")
    f.expect(panel:_HeaderHeight(), 0, "locked Classic hides header even when hide_title_on_lock is false")
    assert(panel.headerLeft.hidden, "locked Classic hides header sprites")

    require("src/settings").set("allowClassicMovement", true)
    f.expect(panel:_HeaderHeight(), 12, "unlocked Classic uses slim header")
    assert(panel.headerIcon.hidden and panel.headerTitle.hidden, "unlocked Classic omits full header icon and title")

    f.classicMode.value = 0
    f:emit("VarTransmit", { var = { id = id.VarPlayer.TOPLEVEL_V2_GENERAL_VARP } })
    f.expect(panel:_HeaderHeight(), 32, "returning to Modern restores non-slim header")
    assert(not panel.headerIcon.hidden and not panel.headerTitle.hidden, "Modern restores icon and title")
end)

run("native-docked panels hide PrettyUI header and native drops accept non-slim native headers", function(f)
    local scene = nativeScene(f)
    f:slimHeaders(false)
    f:hideTitleOnLock(false)
    local panel = f:panel({ width = 240, height = 180, tabText = "Native Dock" })
    assert(panel:DockTo(scene.notes.frame))
    f.expect(panel:_HeaderHeight(), 0, "native-docked panel hides its own header")
    assert(panel.headerLeft.hidden and panel.headerIcon.hidden and panel.headerTitle.hidden)
    f:lock(true)
    f.expect(panel:_HeaderHeight(), 0, "locked native-docked panel keeps its own header hidden")
    f:lock(false)
    panel:Undock()
    f.expect(panel:_HeaderHeight(), 32, "undocking restores non-slim header")

    -- NativeDrop recognizes a press at y=24 inside a 32px non-slim native header.
    scene.notes.tabs.visible = false
    local target = f:panel({ x = 50, y = 180, width = 300, height = 220, tabText = "Target" })
    local frame = scene.notes.frame
    local cursor = { x = frame.xyGlobal.x + 42, y = frame.xyGlobal.y + 24 }
    Mouse.GetPosition = function() return cursor end
    frame.isClicked = true
    f:emit("Logic")
    f:emit("Draw")
    frame:SetPos(target.root.x - scene.area.width, target.root.y, 1, 0)
    cursor.x, cursor.y = target.root.xyGlobal.x + 42, target.root.xyGlobal.y + 24
    f:emit("Logic")
    f:emit("Draw")
    frame.isClicked = false
    f:emit("Logic")
    f:emit("Draw")
    assert(target._nisNative ~= nil, "dropping a non-slim native window by its 32px header docks onto target")
end)

run("native-docked big header reflects the selected NisPanel and restores native header", function(f)
    local scene = nativeScene(f)
    local notes = scene.notes

    -- Simulate a non-slim native window with its own border, header corner, icon, and title.
    local border = scene.node(1477, 550, notes.frame, 0, 0, notes.frame.width, notes.frame.height)
    id.Component.TOPLEVEL_V2__NOTES_WINDOW_BORDER = (1477 << 16) | 550
    notes.backdrop:SetPos(0, 36)
    notes.tabs:SetPos(4, 36)
    notes.body:SetPos(4, 64)
    notes.scroll:SetPos(4, 64)

    local function withLiveVisible(node)
        local baseMeta = getmetatable(node)
        setmetatable(node, {
            __index = function(self, key)
                if key == "visible" then return self.nativeShown ~= false and not self.hidden end
                return baseMeta.__index(self, key)
            end,
            __newindex = baseMeta.__newindex,
        })
        node.nativeShown = true
        return node
    end

    local cornerLeft = withLiveVisible(f.component(border, "sprite", 0, 0))
    cornerLeft.type = 3
    cornerLeft:SetPos(0, 0)
    cornerLeft:SetSize(32, 32)
    cornerLeft.spriteID = id.Sprite.RS3_CHILD_HEADER_CORNER_LEFT

    local nativeIcon = withLiveVisible(f.component(border, "sprite", 0, 1))
    nativeIcon.type = 3
    nativeIcon:SetPos(2, 0)
    nativeIcon:SetSize(32, 32)
    nativeIcon.spriteID = 18734

    local nativeTitle = withLiveVisible(f.component(border, "text", 0, 2))
    nativeTitle.type = 2
    nativeTitle:SetPos(37, 3)
    nativeTitle:SetSize(180, 27)
    nativeTitle.font = id.Font.CINZEL_13PT_BOLD
    nativeTitle.content = "PRAYERS"

    local clientHiddenTitle = withLiveVisible(f.component(border, "text", 0, 3))
    clientHiddenTitle.type = 2
    clientHiddenTitle.nativeShown = false
    clientHiddenTitle:SetPos(37, 3)
    clientHiddenTitle:SetSize(180, 27)
    clientHiddenTitle.font = id.Font.CINZEL_13PT_BOLD
    clientHiddenTitle.content = "HIDDEN"

    f:slimHeaders(false)
    f:hideTitleOnLock(false)
    local a = f:panel({
        width = 240,
        height = 180,
        tabIcon = Plugin.resources.image,
        title = "QA A",
        tabText = "Alpha",
    })
    local b = f:panel({
        x = 400,
        width = 240,
        height = 180,
        tabIcon = 9102,
        tabText = "QA B",
    })

    assert(a:DockTo(notes.frame))
    assert(b:DockTo(a))
    local group = a._nisNative.group
    local host = group.hosts[group.current]

    -- B is selected after docking onto A: native header shows B's icon & title, hiding native ones.
    f.expect(group.active, b, "docking selects B")
    assert(not cornerLeft.hidden, "native header corner background remains visible")
    assert(nativeIcon.hidden and nativeTitle.hidden, "native header icon and title hide while NisPanel is active")
    assert(host.headerIcon and not host.headerIcon.hidden, "native chrome shows active NisPanel icon")
    f.expect(host.headerIcon.spriteID, 9102, "native chrome icon matches active NisPanel")
    f.expect(host.headerIcon.alpha, 1, "unlocked native chrome icon is opaque")
    assert(host.headerTitle and not host.headerTitle.hidden, "native chrome shows active NisPanel title")
    f.expect(host.headerTitle.content, "QA B", "native chrome title matches active NisPanel")
    f.expect(host.headerTitle.font, id.Font.CINZEL_13PT_BOLD, "native chrome title uses Cinzel 13pt Bold")
    f.expect(host.headerTitle.rgba, 0xF0BE79FF, "native chrome title uses native gold colour")

    -- Repeated Logic/Draw audit cycles must keep native header concealed without flickering.
    for tick = 1, 20 do
        f:emit("Logic")
        f:emit("Draw")
        assert(nativeIcon.hidden and nativeTitle.hidden, "native header stays hidden on tick " .. tick)
        assert(not clientHiddenTitle.hidden, "client-hidden header child stays untouched on tick " .. tick)
    end

    -- Switching to A updates icon (including runtime resource) and title.
    a:SelectTab()
    f.expect(host.headerIcon.runtimeSprite.resource, Plugin.resources.image, "switching tab updates icon resource")
    f.expect(host.headerTitle.content, "QA A", "switching tab updates native header title")

    -- SetTitle updates docked native header immediately.
    a:SetTitle("Updated QA A")
    f.expect(host.headerTitle.content, "Updated QA A", "SetTitle updates docked native header")

    -- Locking with hide_title_on_lock=false keeps icon opacity and title colour unchanged.
    f:lock(true)
    f:emit("Logic")
    assert(nativeIcon.hidden and nativeTitle.hidden, "ghost locked native header stays concealed for active NisPanel")
    f.expect(host.headerIcon.alpha, 1, "locked native chrome icon keeps full opacity")
    f.expect(host.headerTitle.rgba, 0xF0BE79FF, "locked native chrome title keeps normal gold colour")

    -- Enabling hide_title_on_lock hides the native header overlay and restores native children.
    f:hideTitleOnLock(true)
    f:emit("Logic")
    assert(not nativeIcon.hidden and not nativeTitle.hidden, "hiding locked header restores native children")
    assert(host.headerIcon.hidden and host.headerTitle.hidden, "hiding locked header hides overlay")

    -- Restoring non-slim unlocked header re-conceals native children and shows A again.
    f:hideTitleOnLock(false)
    f:lock(false)
    f:emit("Logic")
    assert(nativeIcon.hidden and nativeTitle.hidden, "unlocking re-conceals native header")
    assert(not host.headerIcon.hidden and not host.headerTitle.hidden, "unlocking restores NisPanel header overlay")

    -- Switching to slim mode restores native header children and hides overlay.
    f:slimHeaders(true)
    f:emit("Logic")
    assert(not nativeIcon.hidden and not nativeTitle.hidden, "slim mode restores native header children")
    assert(host.headerIcon.hidden and host.headerTitle.hidden, "slim mode hides non-slim overlay")

    -- Back to non-slim, then clicking a native tab restores native header icon & title.
    f:slimHeaders(false)
    f:emit("Logic")
    assert(nativeIcon.hidden and nativeTitle.hidden, "returning to non-slim re-applies NisPanel header")
    f.fire(notes.backgrounds[1], ui.Hook.ONCLICK, 10, 10)
    f:emit("Logic")
    assert(group.active == nil, "clicking native tab selects native page")
    assert(not nativeIcon.hidden and not nativeTitle.hidden, "selecting native tab restores native header")
    assert(host.headerIcon.hidden and host.headerTitle.hidden, "selecting native tab hides NisPanel header overlay")

    -- Re-selecting A then undocking both restores native header cleanly.
    a:SelectTab()
    assert(nativeIcon.hidden and nativeTitle.hidden, "re-selecting NisPanel conceals native header again")
    a:Undock()
    b:Undock()
    assert(not nativeIcon.hidden and not nativeTitle.hidden, "undocking restores native header")
end)

run("destroying NisPanel releases header style listeners", function(f)
    local panel = f:panel({ tabText = "Cleanup" })
    assert(f.events.VarTransmit.prettyui_native_interface_settings ~= nil, "panel watches VarTransmit")
    assert(f.events.Logic.prettyui_native_interface_settings ~= nil, "panel polls Logic for header style")
    panel:Destroy()
    f.expect(f.events.VarTransmit.prettyui_native_interface_settings, nil, "destroy unsubscribes VarTransmit")
    f.expect(f.events.Logic.prettyui_native_interface_settings, nil, "destroy unsubscribes Logic")
end)
