local Fixture = require("tests/nis_fixture")
local nativeScene = require("tests/nis_native_fixture")

local function nativeHook(component, kind)
    local _, callback = next(component.subscriptions[kind] or {})
    assert(callback and callback(component, 10, 10), "observer must leave native input enabled")
end

local function cycle(f)
    f:emit("Logic")
    f:emit("Draw")
end

local function standalonePair(f)
    local scene = nativeScene(f)
    local frame = scene.notes.frame
    scene.notes.tabs.visible = false
    frame:SetPos(-500, 100, 1, 0)
    local panel = f:panel({ id = "paired", x = 20, y = 480 })
    assert(panel:DockTo(frame))
    local group = panel._nisNative.group
    local hit = group.hosts[group.current].nativeTab.hit
    local cursor = { x = hit.xyGlobal.x + 10, y = hit.xyGlobal.y + 10 }
    Mouse.GetPosition = function() return cursor end
    local function move(dx, dy)
        cursor.x, cursor.y = cursor.x + dx, cursor.y + dy
        f.fire(hit, ui.Hook.ONHOLD, 10, 10)
    end
    return panel, scene, hit, move
end

Fixture.run("dragging the sole native tab leaves the plugin at the old frame bounds", function(f)
    local panel, scene, hit, move = standalonePair(f)
    local changes = 0
    panel.onBoundsChange = function() changes = changes + 1 end
    f.fire(hit, ui.Hook.ONCLICK, 10, 10)
    move(-350, 100)
    cycle(f)
    Fixture.rect(panel.root, 500, 100, 379, 357)
    Fixture.rect(scene.notes.frame, 150, 200, 379, 357)
    assert(not panel.root.hidden and not panel.headerLeft.hidden and scene.wrapper.y == 0)
    assert(f:saved("paired").native.selected, "preview keeps the saved dock and selection")
    f.expect(changes, 0, "preview does not notify bounds changes")
    move(-80, -70)
    f.fire(hit, ui.Hook.ONRELEASE)
    Fixture.rect(scene.notes.frame, 70, 130, 379, 357)
    f.expect(scene.notes.frame.position.xParentPc, 1, "native frame retains its right anchor")
    assert(hit.destroyed and not panel._nisNative and not panel._nisTabPress)
    f.expect(changes, 1, "drop publishes standalone bounds once")
    assert(not f:saved("paired").native)
    panel:Destroy()
    f:restart()
    panel = f:panel({ id = "paired" })
    Fixture.rect(panel.root, 500, 100, 379, 357)
end)

Fixture.run("clicking the sole native tab selects it without separating the pair", function(f)
    local panel, scene, hit, move = standalonePair(f)
    f.fire(hit, ui.Hook.ONCLICK, 10, 10)
    move(2, 1)
    f.fire(hit, ui.Hook.ONRELEASE)
    assert(panel._nisNative and panel.root.hidden and scene.wrapper.visibleGlobal)
    assert(not panel._nisTabPress and not hit.destroyed)
    assert(not f:saved("paired").native.selected)
end)

Fixture.run("repeated re-nesting and native separation survives a row rebuild and fast releases", function(f)
    local panel, scene = standalonePair(f)
    local frame = scene.notes.frame
    for pass = 1, 5 do
        local origin = frame.x
        if pass > 1 then
            Mouse.GetPosition = function() return nil end
            f:begin(panel)
            f:move(panel, origin + 24, frame.y + 8)
            f:emit("Draw")
            f:release(panel)
            scene.notes:rebuild({ 9001 }, 1)
            cycle(f)
        end
        local group = assert(panel._nisNative, "plugin did not dock again").group
        assert(not next(group.hooks), "no drag observers on the hidden native strip")
        local hit = group.hosts[group.current].nativeTab.hit
        local cursor = { x = hit.xyGlobal.x + 10, y = hit.xyGlobal.y + 10 }
        Mouse.GetPosition = function() return cursor end
        f.fire(hit, ui.Hook.ONCLICK, 10, 10)
        local delta = origin == 500 and -400 or 400
        cursor.x = cursor.x + delta
        if pass % 2 == 1 then
            f.fire(hit, ui.Hook.ONHOLD, 10, 10)
            cycle(f)
        end
        f.fire(hit, ui.Hook.ONRELEASE, 10 + delta, 10)
        cycle(f)
        assert(not panel._nisNative and not panel._nisTabPress and hit.destroyed, "failed on pass " .. pass)
        Fixture.rect(frame, origin + delta, 100, 379, 357)
        Fixture.rect(panel.root, origin, 100, 379, 357)
        f.expect(scene.wrapper.y, 0, "native inset is fully removed after each drag")
    end
end)

Fixture.run("dragging an already selected native page respects the interface lock", function(f)
    local panel, scene, hit, move = standalonePair(f)
    f:lock(true)
    f.fire(hit, ui.Hook.ONCLICK, 10, 10)
    move(-400, 100)
    f.fire(hit, ui.Hook.ONRELEASE)
    Fixture.rect(scene.notes.frame, 500, 100, 379, 357)
    assert(panel._nisNative and panel.root.hidden and not panel._nisTabPress)
    f:lock(false)
    move(400, -100)
    f.fire(hit, ui.Hook.ONCLICK, 10, 10)
    move(-400, 100)
    f.fire(hit, ui.Hook.ONDRAGCOMPLETE)
    Fixture.rect(scene.notes.frame, 100, 200, 379, 357)
    Fixture.rect(panel.root, 500, 100, 379, 357)
    assert(not panel._nisNative and not panel.root.hidden)
end)

Fixture.run("a native layout refresh takes precedence over a pending drag", function(f)
    local panel, scene, hit, move = standalonePair(f)
    f.fire(hit, ui.Hook.ONCLICK, 10, 10)
    move(-400, 100)
    scene.notes.frame:SetPos(250, 50)
    cycle(f)
    Fixture.rect(scene.notes.frame, 250, 50, 379, 357)
    assert(panel._nisNative and not panel._nisTabPress and hit.destroyed)
    assert(f:saved("paired").native.selected)
end)

for _, cancel in ipairs({ "escape", "lock", "focus", "return to strip", "no space" }) do
    Fixture.run("sole native tab rollback on " .. cancel, function(f)
        local panel, scene, hit, move = standalonePair(f)
        f.fire(hit, ui.Hook.ONCLICK, 10, 10)
        move(-400, 100)
        if cancel == "escape" then
            f:emit("KeyDown", { gameKey = GameKey.ESCAPE })
        elseif cancel == "lock" then
            f:lock(true)
        elseif cancel == "focus" then
            f:emit("WindowFocusChanged", { hasFocus = false })
        else
            if cancel == "return to strip" then
                move(400, -100)
            else
                scene.magic.frame:SetPos(0, 0)
                scene.magic.frame:SetSize(500, 700)
                scene.magic.frame.nativeShown = true
            end
            f.fire(hit, ui.Hook.ONRELEASE)
        end
        cycle(f)
        Fixture.rect(scene.notes.frame, 500, 100, 379, 357)
        assert(panel._nisNative and panel._nisNative.group.active == panel and not panel.root.hidden)
        assert(
            hit.destroyed and not panel._nisTabPress and not panel.dragFeedback and f:saved("paired").native.selected
        )
        f.expect(scene.wrapper.y, 28, "cancel restores the native page inset once")
    end)
end

local function assertMixedRow(f, scene, panel, remaining)
    local binding = assert(panel._nisNative, "panel detached from its nest")
    local tab = binding.tabs[binding.group.current]
    local left = remaining.frame.x + remaining.tabs.x
    local top = remaining.frame.y + remaining.tabs.y
    f.expect(remaining.backgrounds[1].x, 0, "first native tab starts the row")
    f.expect(tab.hit.x, left + 44, "own tab follows the first native tab")
    f.expect(remaining.backgrounds[2].x, 84, "second native tab follows the own tab")
    f.expect(f.hitAt(scene.area, left + 45, top + 10), tab.hit, "own tab receives input in the surviving nest")
end

Fixture.run("rapid native selections leave a leading PrettyUI tab and five native slots intact", function(f)
    local scene = nativeScene(f)
    local hosts = {
        scene.notes,
        scene.ranged,
        scene.magic,
        scene.host(3000, "NECROMANCY", false),
        scene.host(3100, "MELEE", false),
    }
    local icons = { 9001, 9002, 9003, 9004, 9005 }
    for i, host in ipairs(hosts) do
        host.frame:SetPos(500, 100)
        host:rebuild(icons, i)
    end
    local panel = f:panel({ id = "rapid", x = 300, y = 480 })
    f:begin(panel)
    f:move(panel, 510, 128)
    f:release(panel)
    local pointer = { x = 0, y = 0 }
    Mouse.GetPosition = function() return pointer end
    local current = hosts[1]
    local function expectRow(host)
        local origin = host.tabs.xyGlobal
        local own = panel._nisNative.tabs[panel._nisNative.group.current]
        f.expect(scene.paintedAt(scene.area, origin.x + 12, origin.y + 12), own.artwork.children[2], "leading own icon")
        for i, icon in ipairs(icons) do
            local x = 40 + (i - 1) * 44
            f.expect(host.backgrounds[i].x, x, "no gap before native tab " .. i)
            local painted = scene.paintedAt(scene.area, origin.x + x + 20, origin.y + 12)
            f.expect(painted and painted.spriteID, icon, "native icon remains in slot " .. i)
        end
    end
    for _, index in ipairs({ 3, 4, 5, 4, 3, 5 }) do
        local nextHost = hosts[index]
        local source = current.backgrounds[index]
        pointer.x, pointer.y = source.xyGlobal.x + 10, source.xyGlobal.y + 10
        nativeHook(source, ui.Hook.ONCLICK)
        -- Native HOLD on a slightly moving click is not a native DRAG.
        for _, hold in pairs(source.subscriptions[ui.Hook.ONHOLD] or {}) do
            hold(source, 11, 10)
        end
        nextHost.frame.nativeShown = true
        nextHost.frame:MoveToFront()
        nativeHook(nextHost.tabs, ui.Hook.ONRELEASE)
        nextHost:rebuild(icons, index)
        f:emit("Draw")
        pointer.x = nextHost.tabs.xyGlobal.x + 12
        f:emit("Draw")
        expectRow(nextHost)
        current.frame.nativeShown = false
        current = nextHost
        f:emit("Draw") -- next click can precede Logic
    end
    cycle(f)
    for _, x in ipairs({ 241, 189, 98, 12 }) do
        pointer.x = current.tabs.xyGlobal.x + x
        cycle(f)
        expectRow(current)
    end
    f.expect(f:saved("rapid").native.beforeNative, 0, "selection never persists a reorder")
    assert(current.body.visibleGlobal and panel.root.hidden)
    assert(panel:SelectTab() and not panel.root.hidden, "own tab still selects content")
end)

local function dragAcrossLeadingTab(f, transferred)
    local scene = nativeScene(f)
    local panel = f:panel({ x = 300, y = 480 })
    f:begin(panel)
    f:move(panel, 510, 128)
    f:release(panel)
    local source, target = scene.notes.backgrounds[2], scene.ranged.backgrounds[2]
    local pointer = { x = source.xyGlobal.x + 10, y = source.xyGlobal.y + 10 }
    Mouse.GetPosition = function() return pointer end
    nativeHook(source, ui.Hook.ONCLICK)
    if not transferred then nativeHook(source, ui.Hook.ONDRAG) end
    scene.notes.frame.nativeShown, scene.ranged.frame.nativeShown = false, true
    if transferred then
        nativeHook(scene.ranged.tabs, ui.Hook.ONRELEASE)
        cycle(f)
        scene.notes.frame.nativeShown = true
        target.dragConfig.draggedComponent = target
    end
    pointer.x = scene.ranged.tabs.xyGlobal.x + 5
    cycle(f)
    local binding = assert(panel._nisNative)
    f.expect(binding.beforeNative, 1, "a real native drag can cross the leading PrettyUI tab")
    target.dragConfig.draggedComponent = nil
    -- The original hook need not get a release. Capture can end on the new
    -- strip, or the native drag target can disappear before its copy retires.
    if not transferred then nativeHook(scene.ranged.tabs, ui.Hook.ONDRAGCOMPLETE) end
    pointer.x = scene.ranged.tabs.xyGlobal.x + 250
    f:emit("Draw")
    f.expect(binding.beforeNative, 1, "hover after release cannot reopen the drag")
    scene.notes.frame.nativeShown = false
    scene.ranged:rebuild({ 9002, 9001 }, 1)
    scene.notes:rebuild({ 9002, 9001 }, 2)
    cycle(f)
    f.expect(scene.ranged.backgrounds[1].x, 0, "dropped native tab occupies the first slot")
    f.expect(scene.ranged.backgrounds[2].x, 84, "the native peer stays beyond the own tab")
    local tab = binding.tabs[binding.group.current]
    f.expect(tab.hit.x, scene.ranged.frame.x + scene.ranged.tabs.x + 44, "own input follows the committed row")
    assert(tab.hit.enabled and panel:SelectTab(), "release on the new copy restores own input")
end

Fixture.run("native drag released on a different copy", function(f) dragAcrossLeadingTab(f, false) end)
Fixture.run("native capture transferred after an early release", function(f) dragAcrossLeadingTab(f, true) end)

Fixture.run("native tear-out leaves the mixed row in the original nest without a release hook", function(f)
    local scene = nativeScene(f)
    local emotes, first, last = scene.notes, scene.ranged, scene.magic
    local inventory = scene.host(3000, "INVENTORY_WINDOW", true, { 8000 })
    inventory.frame:SetPos(10, 100)
    inventory.tabs.visible = false
    last.frame:SetPos(500, 100)
    for index, host in ipairs({ first, emotes, last }) do
        host:rebuild({ 9001, 9002, 9003 }, index)
    end
    first.frame.nativeShown, emotes.frame.nativeShown = true, false

    local panel = f:panel({ id = "nested", x = 300, y = 480 })
    f:begin(panel)
    f:move(panel, 560, 128)
    f:release(panel)
    assert(panel._nisNative and not panel.root.hidden)
    nativeHook(first.backgrounds[2], ui.Hook.ONCLICK)
    first.frame.nativeShown, emotes.frame.nativeShown = false, true
    cycle(f)
    assert(panel.root.hidden and not emotes.body.hidden, "native page selected before tear-out")

    local source = emotes.backgrounds[2]
    nativeHook(source, ui.Hook.ONCLICK)
    nativeHook(source, ui.Hook.ONRELEASE)
    last.frame.nativeShown = true -- the client hands capture between coincident frame copies
    f:emit("Draw")
    emotes.frame:SetPos(200, 20)
    emotes:rebuild({ 9002 }, 1)
    emotes.tabs.visible = false
    last:rebuild({ 9001, 9003 }, 2)
    -- The hidden copy still has three tabs. Do not wait for hover, release or another Logic tick.
    f:emit("Draw")
    assertMixedRow(f, scene, panel, last)
    f.expect(emotes.backgrounds[1].x, 0, "departing page has no borrowed offset")
    first:rebuild({ 9001, 9003 }, 1)
    cycle(f)

    -- The client repaints the remaining row on mouseover using the same handles.
    last.backgrounds[2]:SetPos(44, 0)
    last.tabs.children[4]:SetPos(54, 2)
    f:emit("Draw")
    assertMixedRow(f, scene, panel, last)

    emotes.frame:SetPos(inventory.frame.x, inventory.frame.y)
    inventory.tabs.visible, emotes.tabs.visible = true, true
    inventory.frame.nativeShown = false
    emotes:rebuild({ 8000, 9002 }, 2)
    inventory:rebuild({ 8000, 9002 }, 1)
    cycle(f)
    assertMixedRow(f, scene, panel, last)
    f.expect(emotes.backgrounds[2].x, 44, "destination nest has only native tabs")
    emotes.frame.nativeShown, inventory.frame.nativeShown = false, true
    cycle(f)
    assertMixedRow(f, scene, panel, last)
    assert(panel:SelectTab() and not panel.root.hidden and not inventory.body.hidden)
    f.expect(panel.root.x, last.frame.x + last.body.x, "own content opens in the source nest")
    f.expect(#f:saved("nested").native.frames, 2, "only remaining native frames are persisted")
end)

Fixture.run("a native split published after release keeps the plugin in the original row", function(f)
    local scene = nativeScene(f)
    local moving, staying, hidden = scene.notes, scene.ranged, scene.magic
    hidden.frame:SetPos(staying.frame.x, staying.frame.y)
    for index, host in ipairs({ moving, staying, hidden }) do
        host:rebuild({ 9001, 9002, 9003 }, index)
    end
    local panel = f:panel({ id = "late-split", x = 300, y = 480 })
    f:begin(panel)
    f:move(panel, 610, 128)
    f:release(panel)
    nativeHook(moving.backgrounds[1], ui.Hook.ONCLICK)
    nativeHook(moving.backgrounds[1], ui.Hook.ONRELEASE)
    cycle(f)

    -- The dragged frame still paints a tab before the client hides its strip.
    moving.frame:SetPos(180, 90)
    moving:rebuild({ 9001 }, 1)
    staying.frame.nativeShown = true
    staying:rebuild({ 9002, 9003 }, 1)
    hidden:rebuild({ 9002, 9003 }, 2)
    cycle(f)
    assertMixedRow(f, scene, panel, staying)
    moving.tabs.visible = false
    cycle(f)
    assertMixedRow(f, scene, panel, staying)
    f.expect(#f:saved("late-split").native.frames, 2, "only the remaining native frames are saved")
    assert(panel:SelectTab())
    f.expect(panel.root.x, staying.frame.x + staying.body.x, "own content opens in the source nest")
end)

local function splitToStandalone(f)
    local scene = nativeScene(f)
    local panel = f:panel()
    assert(panel:DockTo(scene.notes.frame))
    local source = scene.notes.backgrounds[2] -- the hook belongs to Notes, the dragged page is Ranged
    nativeHook(source, ui.Hook.ONCLICK)
    nativeHook(source, ui.Hook.ONDRAG)
    scene.ranged.frame.nativeShown = true
    scene.ranged.frame:SetPos(30, 300)
    for index, host in ipairs({ scene.notes, scene.ranged }) do
        host:rebuild({ 9000 + index }, 1)
        host.tabs.visible = false
        host.body:SetPos(4, 16)
    end
    -- Release can precede Logic/Draw and must not paint the old row one last time.
    nativeHook(source, ui.Hook.ONDRAGCOMPLETE)
    f:emit("Draw")
    return scene, panel
end

Fixture.run("a two-page nest retains its last native page and restores its standalone content", function(f)
    local scene, panel = splitToStandalone(f)
    local binding = assert(panel._nisNative)
    local tab = binding.tabs[binding.group.current]
    f.expect(tab.hit.x, scene.notes.frame.x + 4 + 40, "own tab follows the single remaining native tab")
    assert(tab.hit.enabled and not tab.hit.hidden and not scene.ranged.body.hidden)
    f.expect(scene.wrapper.y, 28, "only the surviving standalone page reserves a tab band")
    panel:Undock()
    f.expect(scene.wrapper.y, 0, "undocking returns standalone native content to its original bounds")
end)

Fixture.run("redocking to the last native page replaces the standalone tab and inset", function(f)
    local scene, panel = splitToStandalone(f)
    local notes = scene.notes
    local binding = panel._nisNative
    local synthetic = binding.group.hosts[binding.group.current].nativeTab.hit
    scene.ranged.frame:SetPos(notes.frame.x, notes.frame.y)
    scene.ranged.frame.nativeShown = false
    notes.tabs.visible = true
    notes.body:SetPos(4, 44)
    notes:rebuild({ 9001, 9002 }, 1)
    f:emit("Draw")
    assert(synthetic.destroyed, "the standalone tab must not cover the real native tab")
    f.expect(scene.wrapper.y, 0, "native content no longer needs an extra tab inset")
    local tab = binding.tabs[binding.group.current]
    assert(tab.hit.enabled and not tab.hit.hidden and notes.body.visibleGlobal)
    local ownX = tab.hit.x - notes.frame.x - notes.tabs.x
    local second = notes.backgrounds[2]
    assert(ownX + tab.hit.width == second.x or second.x + second.width == ownX, "disjoint adjacent tabs on return")
end)

Fixture.run("a cancelled tear-out restores the original mixed nest", function(f)
    local scene = nativeScene(f)
    local panel = f:panel()
    assert(panel:DockTo(scene.notes.frame))
    local source = scene.notes.backgrounds[1]
    nativeHook(source, ui.Hook.ONCLICK)
    nativeHook(source, ui.Hook.ONDRAG)
    scene.ranged.frame.nativeShown = true
    scene.notes.frame:SetPos(240, 125)
    cycle(f)
    scene.notes.frame:SetPos(500, 100)
    scene.ranged.frame.nativeShown = false
    cycle(f)
    local binding = assert(panel._nisNative)
    local tab = binding.tabs[binding.group.current]
    f.expect(tab.hit.x, scene.notes.frame.x + 4 + 88, "cancelled split restores the original trailing tab")
    assert(tab.hit.enabled and not tab.hit.hidden)
end)

local function checkOwnTab(f, scene, host, panel, slot)
    local binding = assert(panel._nisNative)
    local tab = binding.tabs[binding.group.current]
    local left, top = host.frame.x + host.tabs.x + slot, host.frame.y + host.tabs.y
    f.expect(tab.hit.x, left, "own input follows its mixed slot")
    f.expect(f.hitAt(scene.area, left + 2, top + 12), tab.hit, "own slot remains clickable")
    local origin = scene.area.xyGlobal
    local painted = scene.paintedAt(scene.area, origin.x + left + 2, origin.y + top + 12)
    f.expect(painted, tab.background, "own tab is painted above the native strip")
end

local function checkFivePaintedTabs(f, scene, host)
    local origin = host.tabs.xyGlobal
    local iconWidths, tabWidths = {}, {}
    for x = 0, host.tabs.width - 1 do
        local icon = scene.paintedAt(scene.area, origin.x + x, origin.y + 12)
        if icon then iconWidths[icon.spriteID] = (iconWidths[icon.spriteID] or 0) + 1 end
        local bg = scene.paintedAt(scene.area, origin.x + x, origin.y + 1)
        if bg then tabWidths[bg] = (tabWidths[bg] or 0) + 1 end
    end
    for _, icon in ipairs({ 9001, 9004, 9005, 9003, 9002 }) do
        f.expect(iconWidths[icon], 24, "hover must paint the entire icon " .. icon)
    end
    local complete = 0
    for bg, width in pairs(tabWidths) do
        if bg.spriteID == id.Sprite.RS3_CHILD_TAB_SELECTED or bg.spriteID == id.Sprite.RS3_CHILD_TAB_UNSELECTED then
            f.expect(width, bg.width, "hover must not cover even the edge of a tab")
            complete = complete + 1
        end
    end
    f.expect(complete, 5, "all five backgrounds paint during the held drag")
end

local function paintHeld(f, scene, host, slot, x, iconX, checkAll)
    host.backgrounds[slot]:SetPos(x, 0)
    local icon = host.tabs.children[2 * slot]
    icon:SetPos(iconX or x + 10, 2)
    host.frame:MoveToFront()
    f:emit("Draw")
    if checkAll ~= false then checkFivePaintedTabs(f, scene, host) end
    f.expect(host.backgrounds[slot].x, x, "preview must not move the captured tab away from the pointer")
    f.expect(icon.x, iconX or x + 10, "preview must not move the native drag icon")
end

local function hoverOver(f, scene, returning, staying, keepHeld)
    local x, y = returning.frame.x, returning.frame.y
    returning.frame:SetPos(staying.frame.x, staying.frame.y)
    returning.tabs.visible = true
    returning:rebuild({ 9001, 9003, 9002 }, 3)
    local backdrop = returning.backdrop
    local buffer = f.component(backdrop, "sprite")
    buffer.spriteID = id.Sprite.RS3_CHILD_TAB_BUFFER_TILE
    buffer:SetSize(backdrop.width, 24)
    -- Peers stay at discrete slots around the hovered gap instead of trailing
    -- the dragged tab pixel-by-pixel, then reconcile cleanly at the next gap.
    for _, ghostX in ipairs({ 168, 84, 44, 0, 168 }) do
        paintHeld(f, scene, returning, 3, ghostX)
    end
    paintHeld(f, scene, returning, 3, 58, nil, false)
    f.expect(returning.backgrounds[1].x, 0, "left native peer stays at slot 0")
    f.expect(returning.backgrounds[2].x, 168, "right native peer stays locked to its discrete slot without trailing")
    paintHeld(f, scene, returning, 3, 151, nil, false)
    f.expect(returning.backgrounds[2].x, 124, "right native peer reconciles to 124 once the drag passes its midpoint")
    returning.backgrounds[2]:SetPos(0, 0) -- peer is repainted beneath the first tab
    paintHeld(f, scene, returning, 3, 168, 107, false) -- icon still at last frame's position
    f.expect(returning.backgrounds[2].x, 124, "repainted peer restores to its discrete slot")
    returning:rebuild({ 9002, 9001, 9003 }, 1)
    paintHeld(f, scene, returning, 1, 168)
    f.expect(returning.backgrounds[2].x, 0, "resident tabs keep their order as the provisional insertion changes")
    f.expect(#f:saved("redock").native.frames, 2, "hover does not save a provisional native frame")
    if keepHeld then return end
    returning.frame:SetPos(x, y)
    returning.tabs.visible = false
    returning:rebuild({ 9002 }, 1)
    cycle(f)
    f.expect(returning.backgrounds[1].x, 0, "leaving the preview returns the floating strip to native layout")
    f.expect(#f:saved("redock").native.frames, 2, "a cancelled hover does not join the floating frame")
end

local function dividerAtDrop(f, host, selected)
    local backdrop = host.backdrop
    local function tile(index, x, width, anchor)
        local item = f.component(backdrop, "sprite", 0, index)
        item.type, item.visible, item.spriteID = 3, true, id.Sprite.RS3_CHILD_TAB_BAR_TILE
        item:SetSize(width, 4)
        item:SetPos(x, 0, anchor, 1, anchor, 1)
        return item
    end
    local left = tile(5, 4, (selected - 1) * 44, 0)
    tile(6, -4, backdrop.width - 8 - selected * 44, 1)
    return left
end

local function redock(f, returningSelected, dropHeld)
    local scene = nativeScene(f)
    local staying, returning, hidden = scene.notes, scene.ranged, scene.magic
    hidden.frame:SetPos(staying.frame.x, staying.frame.y)
    for index, host in ipairs({ staying, returning, hidden }) do
        host:rebuild({ 9001, 9002, 9003 }, index)
    end
    local panel = f:panel({ id = "redock", tabIcon = 9004, x = 40, y = 480 })
    f:begin(panel)
    f:move(panel, 560, 128)
    f:release(panel)
    local second = f:panel({ id = "redock-second", tabIcon = 9005, x = 340, y = 480 })
    f:begin(second)
    f:move(second, 640, 128)
    f:release(second)
    checkOwnTab(f, scene, staying, panel, 44)
    checkOwnTab(f, scene, staying, second, 128)
    f.expect(staying.backgrounds[3].x, 168, "native / own / native / own / native before tear-out")
    nativeHook(staying.backgrounds[2], ui.Hook.ONCLICK)
    staying.frame.nativeShown, returning.frame.nativeShown = false, true
    cycle(f)
    nativeHook(returning.backgrounds[2], ui.Hook.ONCLICK)
    nativeHook(returning.backgrounds[2], ui.Hook.ONDRAG)
    returning.frame:SetPos(200, 20)
    returning:rebuild({ 9002 }, 1)
    returning.tabs.visible = false
    staying.frame.nativeShown = true
    staying:rebuild({ 9001, 9003 }, 1)
    hidden:rebuild({ 9001, 9003 }, 2)
    cycle(f)
    checkOwnTab(f, scene, staying, panel, 44)
    checkOwnTab(f, scene, staying, second, 84)
    f.expect(staying.backgrounds[2].x, 124, "trailing native page stays after both own tabs")

    -- The held drag can repaint the background independently of its icon
    -- and badges, several times between Logic ticks.
    for _, nativeX in ipairs({ 44, 0, 0, 44 }) do
        staying.backgrounds[2]:SetPos(nativeX, 0)
        f:emit("Draw")
        f.expect(staying.backgrounds[2].x, 124, "native drag repaint cannot cover either own tab")
        checkOwnTab(f, scene, staying, panel, 44)
        checkOwnTab(f, scene, staying, second, 84)
    end
    hoverOver(f, scene, returning, staying, dropHeld)
    if not dropHeld then
        checkOwnTab(f, scene, staying, panel, 44)
        checkOwnTab(f, scene, staying, second, 84)
        -- A new insertion can preview at the end but commit in the middle.
        staying:rebuild({ 9001, 9003, 9002 }, 1)
        hidden:rebuild({ 9001, 9003, 9002 }, 2)
        cycle(f)
        f.expect(staying.backgrounds[3].x, 168, "preview includes the incoming page")
    end

    returning.frame:SetPos(staying.frame.x, staying.frame.y)
    returning.tabs.visible = true
    returning.frame.nativeShown, staying.frame.nativeShown = returningSelected, not returningSelected
    local target = returningSelected and returning or staying
    -- Only the visible copy rebuilds at drop time. The others still have their old strips.
    local finalOrder = dropHeld and { 9001, 9003, 9002 } or { 9001, 9002, 9003 }
    local selected = dropHeld and 3 or returningSelected and 2 or 1
    target:rebuild(finalOrder, selected)
    local leftEdge = dividerAtDrop(f, target, selected)
    if returningSelected then
        staying.frame.visible, hidden.frame.visible = false, false
    end
    target.tabs.clickthrough = false
    f:emit("Logic")
    target.frame:MoveToFront() -- native drop scripts finish between Logic and Draw
    f:emit("Draw")
    checkOwnTab(f, scene, target, panel, 44)
    checkOwnTab(f, scene, target, second, 84)
    checkFivePaintedTabs(f, scene, target)
    f.expect(target.backgrounds[2].x, 124, "second native tab follows both own tabs")
    f.expect(target.backgrounds[3].x, 168, "last native tab keeps its own slot at release")
    assert(panel.root.hidden and second.root.hidden and target.body.visibleGlobal, "native page remains selected")
    if dropHeld then
        local origin = target.tabs.xyGlobal
        local line = scene.paintedAt(scene.area, origin.x + 127, origin.y + 26, id.Sprite.RS3_CHILD_TAB_UNSELECTED)
        f.expect(line, leftEdge, "the old native opening must not leave a slit under the inactive tab")
        local opening = scene.paintedAt(target.backdrop, origin.x + 190, origin.y + 26)
        f.expect(opening, nil, "only the selected native tab has an opening in the divider")
    end

    for index, host in ipairs({ staying, returning, hidden }) do
        if host ~= target then host:rebuild(finalOrder, index) end
    end
    cycle(f)
    checkOwnTab(f, scene, target, panel, 44)
    checkOwnTab(f, scene, target, second, 84)
    f.expect(#f:saved("redock").native.frames, 3, "all pages rejoin when their copies catch up")
    panel:Undock()
    second:Undock()
    f.expect(target.backgrounds[2].x, 44, "undock releases the second tab's displacement")
    f.expect(target.backgrounds[3].x, 88, "undock releases the returning tab's displacement")
end

Fixture.run("redock keeps the resident native page selected", function(f) redock(f, false) end)
Fixture.run("redock selects the returning page before the resident strips rebuild", function(f) redock(f, true) end)
Fixture.run("dropping the held native preview at the end keeps all five tabs", function(f) redock(f, true, true) end)

local function magicWrapper(scene)
    local wrapper = scene.node(1417, 9, scene.magic.body, 0, 0, 371, 309)
    wrapper:SetSize(0, 0, 1, 1)
    id.Component.TOPLEVEL_V2_WINDOW_ABILITY_BOOK_MAGIC__MAIN_LAYER = (1417 << 16) | 9
    return wrapper
end

local function mergeAndSplit(f, useNotes, incomingFirst, released)
    local scene = nativeScene(f)
    local moving, staying, hidden = scene.notes, scene.ranged, scene.magic
    local wrapper = scene.wrapper
    if not useNotes then
        moving, staying, hidden = scene.magic, scene.notes, scene.ranged
        wrapper = magicWrapper(scene)
    end
    moving.frame.nativeShown, staying.frame.nativeShown, hidden.frame.nativeShown = true, true, false
    moving.frame:SetPos(30, 200)
    moving:rebuild({ 9003 }, 1)
    moving.tabs.visible = false
    hidden.frame:SetPos(500, 100)
    staying:rebuild({ 9001, 9002 }, 1)
    hidden:rebuild({ 9001, 9002 }, 2)
    local a = f:panel({ id = "incoming-a", x = 20, y = 400 })
    local b = f:panel({ id = "incoming-b", x = 320, y = 400 })
    local c = f:panel({ id = "resident", x = 620, y = 400 })
    if not incomingFirst then assert(c:DockTo(staying.frame)) end
    assert(a:DockTo(moving.frame))
    assert(b:DockTo(moving.frame))
    if incomingFirst then assert(c:DockTo(staying.frame)) end
    cycle(f)
    local stack = c._nisNative.group
    local departing = a._nisNative.group.hosts[1].spec.name
    local oldHit = a._nisNative.tabs[1].hit
    assert(wrapper.y == 28)
    moving.frame:SetPos(500, 100)
    moving.tabs.visible = true
    staying.frame.nativeShown = false
    moving:rebuild({ 9001, 9002, 9003 }, 3)
    if released then cycle(f) end
    staying:rebuild({ 9001, 9002, 9003 }, 1)
    if released then
        cycle(f)
        assert(a._nisNative.group == stack, "one stale hidden copy must not keep the merged tabs suspended")
    end
    hidden:rebuild({ 9001, 9002, 9003 }, 2)
    cycle(f)
    assert(a._nisNative and b._nisNative and c._nisNative, "merge ejected a plugin")
    assert(a._nisNative.group == stack and b._nisNative.group == stack and c._nisNative.group == stack, "two owners")
    assert(#stack.members == 3 and stack.hosts[stack.current].frame == moving.frame)
    assert(oldHit.destroyed and #f:saved("incoming-a").native.frames == 3)
    assert(wrapper.y == 0)
    local source = moving.backgrounds[3]
    nativeHook(source, ui.Hook.ONCLICK)
    if released then
        nativeHook(source, ui.Hook.ONRELEASE)
        cycle(f)
    else
        nativeHook(source, ui.Hook.ONDRAG)
    end
    moving.frame:SetPos(30, 200)
    moving:rebuild({ 9003 }, 1)
    -- The torn-out page can paint its own one-tab row before the remaining
    -- stack becomes visible or the client hides the single tab.
    if released then
        cycle(f)
        assert(stack.transient, "the moving frame must not take ownership while the stack rebuilds")
    end
    staying.frame.nativeShown = true
    staying:rebuild({ 9001, 9002 }, 1)
    hidden:rebuild({ 9001, 9002 }, 2)
    cycle(f)
    assert(stack.hosts[stack.current].frame == staying.frame, "plugins followed the departing tab")
    moving.tabs.visible = false
    cycle(f)
    assert(#stack.members == 3 and #stack.hosts == 2)
    for _, panel in ipairs({ a, b, c }) do
        assert(panel._nisNative and panel._nisNative.group == stack)
        assert(panel:SelectTab() and not panel.root.hidden)
        f.expect(panel.root.x, staying.frame.x + staying.body.x, "plugin stays with the residual stack")
        local saved = f:saved(panel._nisPersistenceID).native
        assert(#saved.frames == 2 and saved.frame ~= departing)
        assert(saved.frames[1] ~= departing and saved.frames[2] ~= departing)
        assert(not moving.body.hidden and wrapper.y == 0)
    end
    for _, panel in ipairs({ a, b, c }) do
        panel:Destroy()
    end
    f:restart()
    local restored = f:panel({ id = "incoming-a" })
    cycle(f)
    local group = assert(restored._nisNative).group
    assert(group.hosts[group.current].frame == staying.frame and #group.hosts == 2)
end

Fixture.run(
    "Notes merges into a mixed stack and leaves its plugins behind",
    function(f)
        mergeAndSplit(f, true, false, false)
    end
)
Fixture.run(
    "Magic merges into a mixed stack and leaves its plugins behind after release",
    function(f)
        mergeAndSplit(f, false, true, true)
    end
)

Fixture.run("two single-native docks leave both plugins with the stationary window", function(f)
    local scene = nativeScene(f)
    local staying, moving = scene.notes, scene.magic
    local wrapper = magicWrapper(scene)
    moving.frame.nativeShown = true
    staying.tabs.visible, moving.tabs.visible = false, false
    staying:rebuild({ 9001 }, 1)
    local a = f:panel({ id = "traveller", x = 20, y = 400 })
    local b = f:panel({ id = "stationary", x = 410, y = 400 })
    assert(a:DockTo(moving.frame) and b:DockTo(staying.frame))
    local old = a._nisNative.free
    cycle(f)
    moving.frame:SetPos(500, 100)
    moving.frame.nativeShown = false
    staying.tabs.visible, moving.tabs.visible = true, true
    staying:rebuild({ 9003, 9001 }, 2)
    moving:rebuild({ 9003, 9001 }, 1)
    cycle(f)
    local stack = assert(b._nisNative).group
    assert(a._nisNative.group == stack and #stack.hosts == 2)
    assert(wrapper.y == 0 and scene.wrapper.y == 0)
    nativeHook(staying.backgrounds[1], ui.Hook.ONCLICK)
    staying.frame.nativeShown, moving.frame.nativeShown = false, true
    cycle(f)
    nativeHook(moving.backgrounds[1], ui.Hook.ONCLICK)
    nativeHook(moving.backgrounds[1], ui.Hook.ONDRAG)
    moving.frame:SetPos(50, 200)
    staying.frame.nativeShown = true
    staying.tabs.visible, moving.tabs.visible = false, false
    staying:rebuild({ 9001 }, 1)
    moving:rebuild({ 9003 }, 1)
    cycle(f)
    assert(#stack.hosts == 1 and stack.hosts[1].frame == staying.frame)
    assert(scene.wrapper.y == 28 and wrapper.y == 0)
    for _, panel in ipairs({ a, b }) do
        assert(panel._nisNative.group == stack)
        local hit = panel._nisNative.tabs[1].hit
        f.expect(f.hitAt(scene.area, hit.x + 2, hit.y + 2), hit, "plugin tab still receives input")
        f.fire(hit, ui.Hook.ONCLICK, 2, 2)
        f.fire(hit, ui.Hook.ONRELEASE)
        cycle(f)
        assert(stack.active == panel and not panel.root.hidden)
    end
    a:Undock()
    Fixture.rect(a.root, old.x, old.y, old.width, old.height)
end)

local function staggeredSplit(f, first)
    local scene = nativeScene(f)
    local moving, staying, hidden = scene.notes, scene.ranged, scene.magic
    hidden.frame:SetPos(500, 100)
    for index, host in ipairs({ moving, staying, hidden }) do
        host:rebuild({ 9001, 9002, 9003 }, index)
    end
    local panels = {}
    for i = 1, 3 do
        local panel = f:panel({ id = "mixed-" .. i, x = 20 + i * 120, y = 480 })
        assert(panel:DockTo(moving.frame))
        panels[i] = panel
    end
    nativeHook(moving.backgrounds[1], ui.Hook.ONCLICK)
    nativeHook(moving.backgrounds[1], ui.Hook.ONRELEASE)
    cycle(f)
    moving.frame:SetPos(60, 200)
    if first == "position" or first == "cancel" then f:emit("Draw") end
    staying.frame.nativeShown = first ~= "hidden stack" and first ~= "hidden rebuild"
    if first == "departing" or first == "hidden stack" then
        moving:rebuild({ 9001 }, 1)
    elseif first == "remaining" or first == "hidden rebuild" then
        staying:rebuild({ 9002, 9003 }, 1)
        hidden:rebuild({ 9002, 9003 }, 2)
    end
    for _ = 1, 12 do
        cycle(f)
    end
    if first == "cancel" then
        moving.frame:SetPos(500, 100)
        staying.frame.nativeShown = false
        cycle(f)
        for i, panel in ipairs(panels) do
            assert(panel:SelectTab() and not panel.root.hidden)
            assert(#f:saved("mixed-" .. i).native.frames == 3)
        end
        return
    end
    if first == "remaining" then
        local group = panels[1]._nisNative.group
        assert(group.hosts[group.current].frame == staying.frame and not group.transient)
    end
    staying.frame.nativeShown = true
    moving:rebuild({ 9001 }, 1)
    staying:rebuild({ 9002, 9003 }, 1)
    hidden:rebuild({ 9002, 9003 }, 2)
    cycle(f)
    local group = assert(panels[1]._nisNative).group
    assert(group.hosts[group.current].frame == staying.frame, "plugins followed the departing window")
    moving.tabs.visible = false
    cycle(f)
    for i, panel in ipairs(panels) do
        assert(panel._nisNative and panel._nisNative.group == group)
        local hit = panel._nisNative.tabs[group.current].hit
        assert(hit.enabled and not hit.hidden and hit.x >= staying.frame.x)
        f.fire(hit, ui.Hook.ONCLICK, 2, 2)
        f.fire(hit, ui.Hook.ONRELEASE)
        cycle(f)
        assert(group.active == panel and not panel.root.hidden)
        f.expect(panel.root.x, staying.frame.x + staying.body.x, "plugin stayed at original stack")
        local saved = f:saved("mixed-" .. i).native
        assert(#saved.frames == 2 and saved.frames[1] ~= "TOPLEVEL_V2__NOTES_WINDOW")
        assert(saved.frames[2] ~= "TOPLEVEL_V2__NOTES_WINDOW")
    end
end

Fixture.run("a cancelled late split restores all three plugins", function(f) staggeredSplit(f, "cancel") end)

for _, first in ipairs({ "position", "departing", "remaining", "hidden stack", "hidden rebuild" }) do
    Fixture.run(
        "three plugins stay when the client publishes " .. first .. " first",
        function(f)
            staggeredSplit(f, first)
        end
    )
end

local function nestedPage(f, lateContent)
    local scene = nativeScene(f)
    local notes, resident, peer = scene.notes, scene.ranged, scene.magic
    notes.frame.nativeShown, resident.frame.nativeShown = false, true
    notes.tabs.visible = false
    peer.frame:SetPos(500, 100)
    resident:rebuild({ 9001, 9002 }, 1)
    peer:rebuild({ 9001, 9002 }, 2)
    local a = f:panel({ id = "qa-a", x = 20, y = 480 })
    local b = f:panel({ id = "qa-b", x = 360, y = 480 })
    assert(a:DockTo(resident.frame) and b:DockTo(resident.frame))
    if lateContent then notes.body.hidden = true end
    notes.scroll.hidden = true
    notes.tabs.visible = true
    notes.frame.nativeShown, resident.frame.nativeShown = true, false
    for i, host in ipairs({ resident, peer, notes }) do
        host:rebuild({ 9001, 9002, 9003 }, i)
    end
    cycle(f)
    if lateContent then notes.body.hidden = false end
    assert(a:SelectTab() and not a.root.hidden and not scene.wrapper.visibleGlobal)
    nativeHook(notes.backgrounds[3], ui.Hook.ONCLICK)
    return scene, a, b
end

Fixture.run("selecting a newly nested page restores native content during a strip rebuild", function(f)
    local scene, a, b = nestedPage(f)
    scene.notes:rebuild({})
    cycle(f)
    assert(a.root.hidden and b.root.hidden and scene.wrapper.visibleGlobal, "neither page was visible")
    scene.notes:rebuild({ 9001, 9002, 9003 }, 3)
    cycle(f)
    assert(scene.wrapper.visibleGlobal and not a._nisNative.group.active)
    assert(b:SelectTab() and not b.root.hidden)
end)

Fixture.run("native click recovers its plugin tabs while a hidden frame still has an old strip", function(f)
    local scene, a, b = nestedPage(f)
    -- A second copy can briefly appear at its old position while selection changes.
    scene.ranged.frame:SetPos(100, 100)
    scene.ranged.frame.nativeShown = true
    cycle(f)
    scene.ranged.frame.nativeShown = false
    scene.magic:rebuild({ 9001, 9002 }, 2)
    cycle(f)
    assert(scene.wrapper.visibleGlobal and a.root.hidden and b.root.hidden, "native page stayed blank")
    for _, panel in ipairs({ a, b }) do
        local binding = panel._nisNative
        local hit = binding.tabs[binding.group.current].hit
        assert(hit.enabled and not hit.hidden, "missing plugin tab")
        f.expect(f.hitAt(scene.area, hit.x + 2, hit.y + 2), hit, "plugin input is available without a second click")
    end
end)

Fixture.run("a newly nested page can finish loading behind a plugin before the first native click", function(f)
    local scene, a, b = nestedPage(f, true)
    cycle(f)
    assert(a.root.hidden and b.root.hidden and scene.wrapper.visibleGlobal, "restored a stale hidden flag")
    assert(scene.notes.scroll.hidden, "a client-hidden control must remain hidden")
end)

local function selectStandaloneNative(f, group)
    local hit = group.hosts[group.current].nativeTab.hit
    f.fire(hit, ui.Hook.ONCLICK, 10, 10)
    f.fire(hit, ui.Hook.ONRELEASE)
    cycle(f)
    assert(not group.active and group.nativeRoots[1].component.visibleGlobal)
end

local function dragHeader(f, scene, mode, cursor, combinedRow)
    local source = scene.notes
    local guide = scene.node(1477, 776, nil, source.frame.xyGlobal.x, source.frame.xyGlobal.y, 379, 357)
    id.Component.TOPLEVEL_V2__LAYOUT_GUIDE_2 = (1477 << 16) | 776
    if mode ~= "fast" then
        source.frame.isClicked = mode ~= "preview" and mode ~= "draw"
        cycle(f)
    end
    source.frame:SetPos(500, 100)
    cursor.x = source.frame.xyGlobal.x + 70
    if mode == "draw" or mode == "fast" then f:emit("Draw") end
    if mode == "fast" then return guide end
    if mode == "reflow" then
        scene.wrapper:SetPos(0, 0)
        scene.wrapper:SetSize(0, 0, 1, 1)
    elseif mode == "strip" or mode == "cancel" or mode == "draw" then
        source.tabs.visible = true
        source:rebuild({})
    elseif mode == "preview" then
        combinedRow()
    end
    for _ = 1, 8 do
        cycle(f)
    end
    return guide
end

local function headerMerge(f, mode, nativeFocused)
    local scene = nativeScene(f)
    local source, target, sibling = scene.notes, scene.ranged, scene.magic
    scene.area:SetSize(1600, 900)
    target.frame.nativeShown = true
    sibling.frame:SetPos(500, 100)
    target:rebuild({ 9001, 9002 }, 1)
    sibling:rebuild({ 9001, 9002 }, 2)
    source.frame:SetPos(20, 100)
    source.tabs.visible = false
    source:rebuild({ 9003 }, 1)
    local a = f:panel({ id = "a", x = 20, y = 500 })
    local b = f:panel({ id = "b", x = 500, y = 500 })
    local c = f:panel({ id = "c", x = 950, y = 500 })
    assert(a:DockTo(source.frame) and b:DockTo(source.frame) and c:DockTo(target.frame))
    local group, resident = a._nisNative.group, c._nisNative.group
    if nativeFocused then selectStandaloneNative(f, group) end
    local cursor = { x = source.frame.xyGlobal.x + 70, y = source.frame.xyGlobal.y + 8 }
    Mouse.GetPosition = function() return cursor end
    cycle(f)
    local function combinedRow()
        source.tabs.visible = true
        source.frame.nativeShown, target.frame.nativeShown = nativeFocused == true, not nativeFocused
        for i, host in ipairs({ target, sibling, source }) do
            host:rebuild({ 9001, 9002, 9003 }, i)
        end
    end
    local guide = dragHeader(f, scene, mode, cursor, combinedRow)
    assert(
        a._nisNative and b._nisNative and a._nisNative.group == group and b._nisNative.group == group,
        "moving the header separated the plugins"
    )
    source.frame.isClicked, guide.nativeShown = false, false
    if nativeFocused and mode == "strip" then
        source.tabs.visible = true
        target.frame.nativeShown = false
        source:rebuild({})
        for _ = 1, 4 do
            cycle(f)
            assert(a._nisNative and b._nisNative, "released plugins while the visible native strip was rebuilding")
        end
    end
    if mode == "cancel" then
        source.tabs.visible = false
        source:rebuild({ 9003 }, 1)
        source.frame:SetPos(20, 100)
        cycle(f)
        assert(a._nisNative.group == group and b._nisNative.group == group and #group.members == 2)
        assert(c._nisNative.group == resident and #resident.members == 1)
        assert(b:SelectTab() and c:SelectTab())
        return
    elseif mode == "release" or mode == "fast" then
        scene.wrapper:SetPos(0, 0)
        scene.wrapper:SetSize(0, 0, 1, 1)
        for _ = 1, 8 do
            cycle(f)
        end
        assert(scene.wrapper.y == 28 and a._nisNative and b._nisNative, "release reflow lost the plugin tabs")
    end
    if mode ~= "preview" then combinedRow() end
    if mode == "repaint" then
        -- Changing the viewport extent can trigger another native layout
        -- between capturing the row and positioning its children.
        local setExtent = source.tabs.SetScrollSize
        function source.tabs:SetScrollSize(...)
            setExtent(self, ...)
            source.backgrounds[3]:SetPos(74, 0)
            self.SetScrollSize = setExtent
        end
    end
    cycle(f)
    assert(#resident.members == 3 and #resident.hosts == 3)
    for _, panel in ipairs({ a, b, c }) do
        assert(panel._nisNative.group == resident)
        assert(#f:saved(panel._nisPersistenceID).native.frames == 3)
    end
    return scene, a, b, c, cursor
end

local function pullPlugin(f, panel, cursor, quick)
    local binding = panel._nisNative
    local hit = binding.tabs[binding.group.current].hit
    cursor.x, cursor.y = hit.xyGlobal.x + 10, hit.xyGlobal.y + 10
    f.fire(hit, ui.Hook.ONCLICK, 10, 10)
    cursor.x, cursor.y = 1190, 350
    if not quick then
        f.fire(hit, ui.Hook.ONHOLD, 10, 10)
        cycle(f)
    end
    f.fire(hit, ui.Hook.ONRELEASE)
    cycle(f)
    assert(not panel._nisNative and not panel._nisGroup and not panel.root.hidden, "tab did not detach alone")
    assert(not f:saved(panel._nisPersistenceID).native)
end

Fixture.run("cancelling a header merge preserves both mixed stacks", function(f) headerMerge(f, "cancel") end)

for _, mode in ipairs({ "strip", "draw", "repaint", "fast" }) do
    Fixture.run("focused native header merge survives " .. mode, function(f)
        local previousLog, warnings = log, {}
        log = function(message) warnings[#warnings + 1] = message end
        local scene, a, b, c, cursor = headerMerge(f, mode, true)
        cycle(f)
        log = previousLog
        assert(#warnings == 0, warnings[1])
        assert(a._nisNative.group == c._nisNative.group and a:SelectTab())
        pullPlugin(f, b, cursor, false)
        assert(a:SelectTab() and c:SelectTab() and scene.notes.frame.visibleGlobal)
    end)
end

for index, mode in ipairs({ "reflow", "strip", "quick", "release", "preview" }) do
    Fixture.run("header merges both plugin tabs and a tab leaves alone during " .. mode, function(f)
        local scene, a, b, c, cursor = headerMerge(f, mode)
        local stack = c._nisNative.group
        local panels = { a, b, c }
        local leaving = table.remove(panels, math.min(index, #panels))
        pullPlugin(f, leaving, cursor, mode == "quick")
        assert(#stack.members == 2)
        for _, other in ipairs(panels) do
            assert(other._nisNative.group == stack and other:SelectTab() and not other.root.hidden)
        end
        Fixture.rect(scene.ranged.frame, 500, 100, 379, 357)
    end)
end

Fixture.run("trailing DockTo and dragged tabs stay disjoint after native lift and return", function(f)
    local scene = nativeScene(f)
    local staying, returning, hidden = scene.notes, scene.ranged, scene.magic
    hidden.frame:SetPos(staying.frame.x, staying.frame.y)
    for index, host in ipairs({ staying, returning, hidden }) do
        host:rebuild({ 9001, 9002, 9003 }, index)
    end
    local first = f:panel({ id = "trail-dock", tabIcon = 9004, x = 40, y = 480 })
    assert(first:DockTo(staying.frame))
    local second = f:panel({ id = "trail-drag", tabIcon = 9005, x = 340, y = 480 })
    f:begin(second)
    f:move(second, 700, 128)
    f:release(second)
    checkOwnTab(f, scene, staying, first, 132)
    checkOwnTab(f, scene, staying, second, 172)

    nativeHook(staying.backgrounds[2], ui.Hook.ONCLICK)
    staying.frame.nativeShown, returning.frame.nativeShown = false, true
    cycle(f)
    nativeHook(returning.backgrounds[2], ui.Hook.ONCLICK)
    nativeHook(returning.backgrounds[2], ui.Hook.ONDRAG)
    returning.frame:SetPos(200, 20)
    returning:rebuild({ 9002 }, 1)
    returning.tabs.visible = false
    staying.frame.nativeShown = true
    staying:rebuild({ 9001, 9003 }, 1)
    hidden:rebuild({ 9001, 9003 }, 2)
    cycle(f)
    checkOwnTab(f, scene, staying, first, 88)
    checkOwnTab(f, scene, staying, second, 128)
    f.expect(first._nisNative.beforeNative, 2, "DockTo tab updates beforeNative on split")
    f.expect(second._nisNative.beforeNative, 2, "dragged tab updates beforeNative on split")

    returning.frame:SetPos(staying.frame.x, staying.frame.y)
    returning.tabs.visible = true
    returning.frame.nativeShown, staying.frame.nativeShown = true, false
    returning:rebuild({ 9001, 9003, 9002 }, 3)
    staying:rebuild({ 9001, 9003, 9002 }, 1)
    hidden:rebuild({ 9001, 9003, 9002 }, 2)
    cycle(f)
    checkOwnTab(f, scene, returning, first, 88)
    checkOwnTab(f, scene, returning, second, 128)
    f.expect(returning.backgrounds[3].x, 168, "returning native tab sits cleanly after both own tabs")
    checkFivePaintedTabs(f, scene, returning)
end)

Fixture.run("legacy nil beforeNative before an explicit slot repairs without gap or overlap", function(f)
    local scene = nativeScene(f)
    local staying, returning, hidden = scene.notes, scene.ranged, scene.magic
    hidden.frame:SetPos(staying.frame.x, staying.frame.y)
    for index, host in ipairs({ staying, returning, hidden }) do
        host:rebuild({ 9001, 9002, 9003 }, index)
    end
    local first = f:panel({ id = "legacy-nil", tabIcon = 9004, x = 40, y = 480 })
    assert(first:DockTo(staying.frame))
    local second = f:panel({ id = "legacy-int", tabIcon = 9005, x = 340, y = 480 })
    assert(second:DockTo(staying.frame))
    -- Simulate pre-fix state where an earlier member kept beforeNative = nil
    -- while a later member decremented to 2 before the third native tab returned.
    first._nisNative.beforeNative = nil
    second._nisNative.beforeNative = 2
    cycle(f)
    checkOwnTab(f, scene, staying, second, 88)
    f.expect(staying.backgrounds[3].x, 128, "third native tab sits between the two own tabs")
    checkOwnTab(f, scene, staying, first, 172)
    checkFivePaintedTabs(f, scene, staying)
end)

Fixture.run("settling a native preview rebases transient mid-drag peer coordinates instead of detaching", function(f)
    local scene = nativeScene(f)
    local staying, returning, hidden = scene.notes, scene.ranged, scene.magic
    hidden.frame:SetPos(staying.frame.x, staying.frame.y)
    for index, host in ipairs({ staying, returning, hidden }) do
        host:rebuild({ 9001, 9002, 9003 }, index)
    end
    local panel = f:panel({ id = "rebase-a", tabIcon = 9004, x = 40, y = 480 })
    assert(panel:DockTo(staying.frame))
    local second = f:panel({ id = "rebase-b", tabIcon = 9005, x = 340, y = 480 })
    assert(second:DockTo(staying.frame))

    -- Lift 9002 out of the 3-native-tab dock.
    nativeHook(staying.backgrounds[2], ui.Hook.ONCLICK)
    staying.frame.nativeShown, returning.frame.nativeShown = false, true
    cycle(f)
    nativeHook(returning.backgrounds[2], ui.Hook.ONCLICK)
    nativeHook(returning.backgrounds[2], ui.Hook.ONDRAG)
    returning.frame:SetPos(200, 20)
    returning:rebuild({ 9002 }, 1)
    returning.tabs.visible = false
    staying.frame.nativeShown = true
    staying:rebuild({ 9001, 9003 }, 1)
    hidden:rebuild({ 9001, 9003 }, 2)
    cycle(f)

    -- Hover 9002 back over slot 2 while the client paints peer 9003 at a
    -- transient mid-drag x (66 instead of 88, overlapping slot 2 at 44..88).
    returning.frame:SetPos(staying.frame.x, staying.frame.y)
    returning.tabs.visible = true
    returning:rebuild({ 9001, 9002, 9003 }, 2)
    returning.backgrounds[3]:SetPos(66, 0)
    returning.tabs.children[6]:SetPos(76, 2)
    returning.backgrounds[2]:SetPos(60, 0)
    returning.tabs.children[4]:SetPos(70, 2)
    returning.frame:MoveToFront()
    cycle(f)

    -- Drop 9002 at its settled slot 2 (44) while the resident peers hide.
    staying.frame.nativeShown, hidden.frame.nativeShown = false, false
    returning.backgrounds[2]:SetPos(44, 0)
    returning.tabs.children[4]:SetPos(54, 2)
    cycle(f)
    assert(panel._nisNative and second._nisNative, "settling must not detach nested panels")
    f.expect(returning.backgrounds[1].x, 0, "first native tab stays at 0")
    f.expect(returning.backgrounds[2].x, 44, "dropped native tab settles at 44")
    f.expect(returning.backgrounds[3].x, 88, "peer rebases to 88 instead of reverting to 66")
    checkOwnTab(f, scene, returning, panel, 132)
    checkOwnTab(f, scene, returning, second, 172)
    checkFivePaintedTabs(f, scene, returning)
    panel:Undock()
    second:Undock()
    f.expect(returning.backgrounds[3].x, 88, "undocking restores peer to 88, not transient 66")
end)

Fixture.run("dropping a native tab between two NisPanel tabs commits between them", function(f)
    local scene = nativeScene(f)
    local staying, returning, hidden = scene.notes, scene.ranged, scene.magic
    hidden.frame:SetPos(staying.frame.x, staying.frame.y)
    for index, host in ipairs({ staying, returning, hidden }) do
        host:rebuild({ 9001, 9002, 9003 }, index)
    end
    local panel = f:panel({ id = "between-a", tabIcon = 9004, x = 40, y = 480 })
    f:begin(panel)
    f:move(panel, 560, 128)
    f:release(panel)
    local second = f:panel({ id = "between-b", tabIcon = 9005, x = 340, y = 480 })
    f:begin(second)
    f:move(second, 640, 128)
    f:release(second)

    nativeHook(staying.backgrounds[2], ui.Hook.ONCLICK)
    staying.frame.nativeShown, returning.frame.nativeShown = false, true
    cycle(f)
    nativeHook(returning.backgrounds[2], ui.Hook.ONCLICK)
    nativeHook(returning.backgrounds[2], ui.Hook.ONDRAG)
    returning.frame:SetPos(200, 20)
    returning:rebuild({ 9002 }, 1)
    returning.tabs.visible = false
    staying.frame.nativeShown = true
    staying:rebuild({ 9001, 9003 }, 1)
    hidden:rebuild({ 9001, 9003 }, 2)
    cycle(f)

    -- Hover 9002 between panel (44..84) and second (84..124), then release.
    returning.frame:SetPos(staying.frame.x, staying.frame.y)
    returning.tabs.visible = true
    returning:rebuild({ 9001, 9002, 9003 }, 2)
    paintHeld(f, scene, returning, 2, 84)

    staying.frame.nativeShown, hidden.frame.nativeShown = false, false
    returning:rebuild({ 9001, 9002, 9003 }, 2)
    cycle(f)
    f.expect(returning.backgrounds[1].x, 0, "first native tab at 0")
    checkOwnTab(f, scene, returning, panel, 44)
    f.expect(returning.backgrounds[2].x, 84, "dropped native tab commits between the two NisPanel tabs")
    checkOwnTab(f, scene, returning, second, 128)
    f.expect(returning.backgrounds[3].x, 168, "trailing native tab at 168")
    f.expect(panel._nisNative.beforeNative, 1, "left NisPanel tab stays before dropped native tab")
    f.expect(second._nisNative.beforeNative, 2, "right NisPanel tab moves after dropped native tab")
    checkFivePaintedTabs(f, scene, returning)
end)

Fixture.run("dropping a native tab between NisPanel tabs still splits them when RS3 appends it", function(f)
    local scene = nativeScene(f)
    local staying, returning, hidden = scene.notes, scene.ranged, scene.magic
    hidden.frame:SetPos(staying.frame.x, staying.frame.y)
    for index, host in ipairs({ staying, returning, hidden }) do
        host:rebuild({ 9001, 9002, 9003 }, index)
    end
    local panel = f:panel({ id = "append-a", tabIcon = 9004, x = 40, y = 480 })
    assert(panel:DockTo(staying.frame))
    local second = f:panel({ id = "append-b", tabIcon = 9005, x = 340, y = 480 })
    assert(second:DockTo(staying.frame))

    nativeHook(staying.backgrounds[2], ui.Hook.ONCLICK)
    staying.frame.nativeShown, returning.frame.nativeShown = false, true
    cycle(f)
    nativeHook(returning.backgrounds[2], ui.Hook.ONCLICK)
    nativeHook(returning.backgrounds[2], ui.Hook.ONDRAG)
    returning.frame:SetPos(200, 20)
    returning:rebuild({ 9002 }, 1)
    returning.tabs.visible = false
    staying.frame.nativeShown = true
    staying:rebuild({ 9001, 9003 }, 1)
    hidden:rebuild({ 9001, 9003 }, 2)
    cycle(f)

    -- Both NisPanels sit at the end (88..128, 128..168). Hover 9002 between
    -- them at 128 and release; RS3 commits {9001, 9003, 9002} (slot 3).
    returning.frame:SetPos(staying.frame.x, staying.frame.y)
    returning.tabs.visible = true
    returning:rebuild({ 9001, 9003, 9002 }, 3)
    paintHeld(f, scene, returning, 3, 128)

    staying.frame.nativeShown, hidden.frame.nativeShown = false, false
    returning:rebuild({ 9001, 9003, 9002 }, 3)
    cycle(f)
    f.expect(returning.backgrounds[1].x, 0, "first native tab at 0")
    f.expect(returning.backgrounds[2].x, 44, "second native tab at 44")
    checkOwnTab(f, scene, returning, panel, 88)
    f.expect(returning.backgrounds[3].x, 128, "dropped native tab sits between the two trailing NisPanel tabs")
    checkOwnTab(f, scene, returning, second, 172)
    f.expect(panel._nisNative.beforeNative, 2, "left NisPanel tab stays before dropped native tab")
    f.expect(second._nisNative.beforeNative, 3, "right NisPanel tab moves after dropped native tab")
    checkFivePaintedTabs(f, scene, returning)
end)
