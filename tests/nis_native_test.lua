local Fixture = require("tests/nis_fixture")
local nativeScene = require("tests/nis_native_fixture")
local run, rect = Fixture.run, Fixture.rect

local function nativeClick(f, component)
    local delivered = false
    for key, callback in pairs(component.subscriptions[ui.Hook.ONCLICK] or {}) do
        if key ~= "consumer" then
            delivered = true
            assert(callback(component, 10, 10), "observer must preserve native click handling")
        end
    end
    assert(delivered, "native tab must remain selectable")
    f:emit("Logic")
    f:emit("Draw")
end

local function tab(panel)
    return panel._nisNative.tabs[panel._nisNative.group.current]
end

local function reorder(f, panel, x, commit)
    local hit = tab(panel).hit
    local pointer = { x = hit.xyGlobal.x + 12, y = hit.xyGlobal.y + 12 }
    Mouse.GetPosition = function() return pointer end
    f.fire(hit, ui.Hook.ONCLICK, 12, 12)
    pointer.x = f.parent.xyGlobal.x + x
    f.fire(hit, ui.Hook.ONHOLD, 12, 12)
    if commit then
        f.fire(hit, ui.Hook.ONRELEASE)
    else
        f:emit("KeyDown", { gameKey = GameKey.ESCAPE })
    end
    Mouse.GetPosition = function() return nil end
end
local function hoverTab(entry)
    local callback = assert(entry.hit.subscriptions[ui.Hook.ONMOUSEOVER].prettyui_tooltip)
    assert(callback(entry.hit, 10, 10), "tab hover is handled by its tooltip attachment")
    return assert(entry.tooltipAttachment._parts, "hover immediately constructs the native tab tooltip")
end

run("native-docked tab hover stays above and selection re-raises the same tooltip", function(f)
    local scene = nativeScene(f)
    local panel = f:panel({ tabText = "Magic" })
    assert(panel:DockTo(scene.notes.frame))
    nativeClick(f, scene.notes.backgrounds[1])
    local own = tab(panel)
    local tooltip = assert(own.tooltipAttachment)
    f.expect(tooltip._parts, nil, "an idle native tab allocates no tooltip tree")
    local before = #scene.area.children
    tooltip:_RefreshIfVisible()
    f.expect(#scene.area.children, before, "idle tab refresh cannot allocate hidden components")
    local parts = hoverTab(own)
    local root, hit = parts.root, own.hit
    f.expect(parts.label.font, id.Font.MUSEO_SANS_11PT_REGULAR_MULTILINE, "docked tab uses native desktop font")
    f.expect(root.width, #"Magic" * 6 + 16, "native tab measures compact font")
    f.expect(root.height, 26, "compact text determines native tab height")
    f.expect(root.x, hit.x + (hit.width - root.width) / 2, "tooltip centers on native tab")
    f.expect(root.y, hit.y - root.height - 2, "native tab tooltip prefers above")
    f.expect(scene.area.renderChildren[#scene.area.renderChildren], root, "hover raises tooltip over native artwork")
    f.fire(hit, ui.Hook.ONCLICK, 10, 10)
    f:emit("Logic")
    f:emit("Draw")
    assert(panel._nisNative.group.active == panel and not panel.root.hidden, "tab selects the PrettyUI page")
    f.expect(tooltip._parts.root, root, "selection does not allocate another hovered tooltip")
    f.expect(root.hidden, false, "hovered tab tooltip stays visible through selection")
    f.expect(root.x, hit.x + (hit.width - root.width) / 2, "selected tab tooltip remains centered")
    f.expect(root.y, hit.y - root.height - 2, "selected tab tooltip remains above")
    f.expect(scene.area.renderChildren[#scene.area.renderChildren], root, "selected page does not cover tooltip")
    local origin = scene.area.xyGlobal
    f.expect(
        scene.paintedAt(scene.area, origin.x + root.x + 2, origin.y + root.y + 2),
        parts.topLeft,
        "tooltip border paints above selected page"
    )
    tooltip:Hide()
    local withoutTooltip = #scene.area.children
    f:emit("Logic")
    f:emit("Draw")
    f.expect(tooltip._parts, nil, "idle ticks do not rebuild a hidden tab tooltip")
    f.expect(#scene.area.children, withoutTooltip, "idle native tab allocates no hidden components")
end)

run("native-docked top-right tab hover falls below without covering the tab", function(f)
    local scene = nativeScene(f)
    scene.notes.frame:SetPos(621, 0)
    scene.notes:rebuild({ 9001, 9002, 9003, 9004, 9005, 9006 }, 1)
    local panel = f:panel({ tabText = "Magic abilities available when selecting this tab" })
    assert(panel:DockTo(scene.notes.frame))
    local own = tab(panel)
    local parts = hoverTab(own)
    local root, hit = parts.root, own.hit
    f.expect(root.width, 240, "long native tab tooltip respects the default maximum width")
    f.expect(root.x, scene.area.width - root.width - 6, "right-edge tooltip clamps horizontally")
    f.expect(root.y, hit.y + hit.height + 2, "top-edge tooltip falls completely below its tab")
    assert(root.y >= hit.y + hit.height, "tooltip must not overlap the tab")
    assert(root.x >= 6 and root.x + root.width <= scene.area.width - 6, "tooltip stays inside game area")
    local origin = scene.area.xyGlobal
    f.expect(
        scene.paintedAt(scene.area, origin.x + root.x + 2, origin.y + root.y + 2),
        parts.topLeft,
        "below-tab tooltip paints above native content"
    )
    f.fire(hit, ui.Hook.ONCLICK, 10, 10)
    assert(panel._nisNative.group.active == panel, "edge tab selects its page")
    f.expect(own.tooltipAttachment._parts.root, root, "selection retains the hovered edge tooltip")
    f.expect(root.y, hit.y + hit.height + 2, "selection cannot move the tooltip over the edge tab")
    f.expect(scene.area.renderChildren[#scene.area.renderChildren], root, "selected content stays behind tooltip")
    f.expect(
        scene.paintedAt(scene.area, origin.x + root.x + 2, origin.y + root.y + 2),
        parts.topLeft,
        "tooltip remains painted above selected content"
    )
end)

run("idle nesting leaves unrelated rows alone and follows same-ID input replacements", function(f)
    local scene = nativeScene(f)
    local panel = f:panel()
    assert(panel:DockTo(scene.notes.frame))
    nativeClick(f, scene.notes.backgrounds[1])
    local scans = 0
    local iterate = scene.magic.tabs.IterateDynamicComponents
    scene.magic.tabs.IterateDynamicComponents = function(tabs, callback)
        scans = scans + 1
        return iterate(tabs, callback)
    end
    for _ = 1, 12 do
        f:emit("Logic")
        f:emit("Draw")
    end
    f.expect(scans, 0, "an unrelated window is not walked to maintain an unchanged nest")
    scene.notes:rebuild({ 9001, 9002 }, 1)
    f:emit("Logic")
    nativeClick(f, scene.notes.backgrounds[1])
    panel:SelectTab()
    assert(not panel.root.hidden and scene.notes.body.hidden, "both pages remain selectable after the idle rebuild")
end)

for _, grouped in ipairs({ true, false }) do
    for _, ownPage in ipairs({ true, false }) do
        local kind = grouped and "grouped" or "standalone"
        local page = ownPage and "PrettyUI" or "native"
        run("settled " .. kind .. " " .. page .. " page avoids full native alignment each Logic", function(f)
            local scene = nativeScene(f)
            if not grouped then
                scene.notes.tabs.visible = false
            end
            local panel = f:panel()
            assert(panel:DockTo(scene.notes.frame))
            local group = panel._nisNative.group
            if not ownPage then
                if grouped then
                    nativeClick(f, scene.notes.backgrounds[1])
                else
                    f.fire(group.hosts[group.current].nativeTab.hit, ui.Hook.ONCLICK, 10, 10)
                end
            end
            f:emit("Logic")
            f:emit("Draw")
            local alignments = 0
            for _, host in ipairs(group.hosts) do
                local layout = host.overflow.Layout
                host.overflow.Layout = function(view, ...)
                    alignments = alignments + 1
                    return layout(view, ...)
                end
            end
            for _ = 1, 8 do
                f:emit("Logic")
            end
            assert(alignments <= #group.hosts * 2, "idle Logic must not fully align the native group every tick")
            assert(panel._nisNative.group == group and panel.root.hidden == not ownPage)
            scene.notes.frame:SetPos(520, 120)
            f:emit("Logic")
            f.expect(group.hosts[group.current].chrome.x, 520, "frame motion wakes native alignment on first Logic")
            scene.notes.body:SetSize(400, scene.notes.body.height)
            f:emit("Logic")
            f.expect(panel.root.width, 400, "content resize wakes native alignment on first Logic")
        end)
    end
end

run("native window motion between Logic ticks carries the tab, input and page on each Draw", function(f)
    local scene = nativeScene(f)
    local panel = f:panel()
    local frame = scene.notes.frame
    assert(panel:DockTo(frame))
    f:emit("Logic")
    f:emit("Draw")
    local own, content = tab(panel), panel.content
    local offsetX, offsetY = own.hit.x - frame.x, own.hit.y - frame.y
    local resizes = 0
    panel.root:Subscribe(ui.Hook.ONRESIZE, "motion", function() resizes = resizes + 1 end)
    for _, pos in ipairs({ { 475, 126 }, { 467, 144 }, { 483, 111 } }) do
        frame:SetPos(pos[1], pos[2])
        f:emit("Draw")
        f.expect(own.visual.xyGlobal.x, frame.xyGlobal.x + offsetX, "tab follows the frame horizontally")
        f.expect(own.visual.xyGlobal.y, frame.xyGlobal.y + offsetY, "tab follows the frame vertically")
        f.expect(own.hit.xyGlobal.x, own.visual.xyGlobal.x, "tab hit follows the artwork")
        f.expect(own.hit.xyGlobal.y, own.visual.xyGlobal.y, "tab hit follows the artwork")
        f.expect(content.xyGlobal.x, scene.notes.body.xyGlobal.x, "page stays inside the native body")
        f.expect(content.xyGlobal.y, scene.notes.body.xyGlobal.y, "page stays inside the native body")
    end
    frame:SetPos(490, 133)
    f:emit("Logic")
    f.expect(content.xyGlobal.y, scene.notes.body.xyGlobal.y, "Logic continues from the last drawn position")
    assert(panel.content == content and tab(panel) == own and not panel.root.hidden)
    f.expect(resizes, 0, "translation does not resize the page")
end)

run("same-ID native input replacement rebinds on first Logic and repaint on Draw", function(f)
    local previousLog, warnings = log, {}
    log = function(message) warnings[#warnings + 1] = message end
    local scene = nativeScene(f)
    local panel = f:panel()
    assert(panel:DockTo(scene.notes.frame))
    local binding = panel._nisNative
    f:emit("Logic")
    f:emit("Draw")
    local retired = scene.notes.backgrounds[1]
    scene.notes:rebuild({ 9001, 9002 }, 1)
    f:emit("Logic")
    local replacement = scene.notes.backgrounds[1]
    assert(retired.destroyed and replacement ~= retired)
    f.expect(
        binding.group.hosts[binding.group.current].children[1],
        replacement,
        "the first Logic adopts the new native input handle"
    )
    assert(
        replacement.subscriptions[ui.Hook.ONCLICK] and replacement.subscriptions[ui.Hook.ONCLICK][binding.group.hookID],
        "replacement receives the native click observer before another Draw"
    )
    nativeClick(f, replacement)
    panel:SelectTab()
    scene.notes:rebuild({ 9001, 9002 }, 1)
    replacement = scene.notes.backgrounds[1]
    f:emit("Draw")
    f.expect(
        binding.group.hosts[binding.group.current].children[1],
        replacement,
        "a native repaint after Logic adopts replacement inputs before paint"
    )
    nativeClick(f, replacement)
    panel:SelectTab()
    assert(panel._nisNative == binding and not panel.root.hidden)
    log = previousLog
    assert(#warnings == 0, warnings[1])
end)

run("a native drag hook cleared before locking does not break the dock", function(f)
    local scene = nativeScene(f)
    local panel = f:panel()
    assert(panel:DockTo(scene.notes.frame))
    local binding = panel._nisNative
    local background = scene.notes.backgrounds[1]
    background.subscriptions[ui.Hook.ONDRAG] = nil
    f:lock(true)
    f:emit("Logic")
    assert(panel._nisNative == binding and not binding.group.failure, binding.group.failure)
    f:lock(false)
    assert(background.subscriptions[ui.Hook.ONDRAG][binding.group.hookID])
    nativeClick(f, background)
end)

run("native preview cancels cleanly; docking retains content and undocking restores bounds", function(f)
    local scene = nativeScene(f)
    local panel = f:panel({
        x = 50,
        y = 450,
        width = 280,
        height = 180,
        tabIcon = Plugin.resources.image,
        buildContent = function(owner) owner:AddTitle("Page") end,
    })
    local content = panel.content
    f:begin(panel)
    f:move(panel, 650, 130)
    f:emit("Draw")
    assert(
        panel.root.hidden and not scene.notes.body.hidden and panel._nisNative == nil,
        "native dock preview persists when Draw precedes the next Logic"
    )
    f:emit("KeyDown", { gameKey = GameKey.ESCAPE })
    assert(not panel.root.hidden and panel.content == content)
    f:begin(panel)
    f:move(panel, 650, 130)
    f:release(panel)
    assert(panel._nisNative and panel.content == content and scene.notes.body.hidden)
    f.expect(tab(panel).artwork.children[2].runtimeSprite.resource, Plugin.resources.image, "custom native icon")
    scene.notes.frame:SetPos(520, 120)
    f:emit("Logic")
    rect(panel.root, 524, 164, 371, 309)
    nativeClick(f, scene.notes.tabs)
    assert(panel.content == nil and not scene.notes.body.hidden)
    panel:SelectTab()
    assert(panel.content ~= content and panel.content ~= nil and scene.notes.body.hidden)
    panel:Undock()
    rect(panel.root, 50, 450, 280, 180)
    assert(not scene.notes.body.hidden, "undock returns native content")
end)

run("grouped native drop detaches every source before native tab construction", function(f)
    nativeScene(f)
    local a = f:panel({ id = "group-a", tabText = "A", x = 100, y = 450 })
    local b = f:panel({ id = "group-b", tabText = "B", x = 450, y = 450 })
    local c = f:panel({ id = "group-c", tabText = "C", x = 800, y = 450 })
    assert(b:DockTo(a) and c:DockTo(b))
    a:SelectTab()

    local newLayer = ui.Layer.new
    ui.Layer.new = function(...)
        if a._nisNative or b._nisNative or c._nisNative then
            assert(not a._nisGroup and not b._nisGroup and not c._nisGroup, "source group must detach atomically")
        end
        return newLayer(...)
    end
    f:begin(a)
    f:move(a, 650, 130)
    assert(a.dragState.nativeTarget, "three-panel group shows a native preview")
    f:release(a)
    ui.Layer.new = newLayer

    assert(a._nisNative and b._nisNative and c._nisNative, "previewed three-panel group commits on release")
    assert(a._nisNative.group == b._nisNative.group and b._nisNative.group == c._nisNative.group)
    assert(#a._nisNative.group.members == 3 and a._nisNative.group.active == a)
end)

run("native docking ignores both bounds of members across grouped copies and resizes", function(f)
    local scene = nativeScene(f)
    local panel = f:panel({ maxWidth = 300, maxHeight = 200, minHeight = 160 })
    scene.ranged.body:SetSize(scene.ranged.body.width, 150)
    f:begin(panel)
    f:move(panel, 650, 130)
    assert(panel.dragState.nativeTarget, "oversized native page still previews")
    f:release(panel)
    local binding = assert(panel._nisNative, "native dock accepts a page outside member limits")
    local group = binding.group
    assert(#group.hosts == 2, "hidden native page belongs to the same group")
    scene.notes.body:SetSize(scene.notes.body.width, 1)
    f:emit("Logic")
    assert(panel._nisNative == binding and panel.root.height == 1, "visible host shrinking keeps membership")
    scene.notes.frame.nativeShown = false
    scene.ranged.frame.nativeShown = true
    f:emit("Logic")
    panel:SelectTab()
    assert(
        panel._nisNative == binding and not panel.root.hidden and panel.root.height == 150,
        "undersized hidden page remains attached and selectable"
    )
    scene.ranged.body:SetSize(scene.ranged.body.width, 0)
    f:emit("Logic")
    assert(panel._nisNative == binding and panel.root.height == 0, "zero-height host has a nonnegative client page")
    scene.ranged.body:SetSize(scene.ranged.body.width, 309)
    f:emit("Logic")
    assert(panel._nisNative == binding and panel.root.height == 309, "expansion retains membership and bounds")
end)

run("standalone native root and client page remain nonnegative through extreme resizing", function(f)
    local scene = nativeScene(f)
    scene.notes.tabs.visible = false
    scene.notes.body:SetSize(scene.notes.body.width, 20)
    local panel = f:panel({ minHeight = 160 })
    assert(panel:DockTo(scene.notes.frame))
    local binding = panel._nisNative
    assert(panel.root.height == 0 and scene.wrapper.height == 0, "initial tiny host clips its tab inset")
    scene.notes.body:SetSize(scene.notes.body.width, 8)
    f:emit("Logic")
    assert(panel._nisNative == binding and panel.root.height == 0 and scene.wrapper.height == 0)
    scene.notes.body:SetSize(scene.notes.body.width, 100)
    f:emit("Logic")
    assert(panel._nisNative == binding and panel.root.height == 72 and scene.wrapper.height == 72)
    panel:Undock()
    assert(scene.wrapper.height == 100 and scene.wrapper.y == 0, "native inset restores after undock")
end)

run("undersized hidden native copy does not defer saved membership on reload", function(f)
    local scene = nativeScene(f)
    local panel = f:panel({ id = "undersized", minHeight = 400 })
    assert(panel:DockTo(scene.notes.frame))
    panel:Destroy()
    f:restart()
    scene.ranged.body:SetSize(scene.ranged.body.width, 1)
    panel = f:panel({ id = "undersized", minHeight = 400 })
    f:emit("Logic")
    assert(panel._nisNative and not panel._nisNativePending, "restore joins even with an undersized hidden peer")
    scene.notes.frame.nativeShown = false
    scene.ranged.frame.nativeShown = true
    f:emit("Logic")
    panel:SelectTab()
    assert(
        panel._nisNative and not panel.root.hidden and panel.root.height == 1,
        "restored hidden page remains selectable"
    )
end)

run("leaving a native dock clamps old grouped bounds only on standalone restoration", function(f)
    local scene = nativeScene(f)
    local source = f:panel({ maxWidth = 220, minHeight = 420 })
    local target = f:panel({ x = 500, width = 460, height = 260 })
    assert(source:DockTo(target))
    assert(source:DockTo(scene.notes.frame))
    assert(source._nisNative and target._nisNative and source._nisNative.group == target._nisNative.group)
    source:Undock()
    assert(source.root.width == 220 and source.root.height == 420, "standalone limits return on native undock")
    assert(target._nisNative, "other native group members remain attached")
end)

run("failed native hook registration rolls back and allows a later dock", function(f)
    local scene = nativeScene(f)
    local panel = f:panel()
    local subscribe = scene.notes.tabs.Subscribe
    function scene.notes.tabs:Subscribe(hook, name, callback)
        if hook == ui.Hook.ONDRAG then error("registration failure") end
        return subscribe(self, hook, name, callback)
    end
    assert(not panel:DockTo(scene.notes.frame))
    assert(panel._nisNative == nil and not scene.notes.body.hidden)
    rect(panel.root, 100, 100, 300, 200)
    scene.notes.tabs.Subscribe = subscribe
    assert(panel:DockTo(scene.notes.frame), "rollback must release ownership for a later attempt")
end)

run("mixed tab reorder preserves native hit targets and restores borrowed positions", function(f)
    local scene = nativeScene(f)
    local nativeHit = f.component(scene.notes.tabs, "native input", 0, 20)
    nativeHit:SetPos(0, 0)
    nativeHit:SetSize(44, 28)
    nativeHit.clickthrough = false
    local clicks = 0
    nativeHit:Subscribe(ui.Hook.ONCLICK, "consumer", function(self)
        clicks = clicks + 1
        nativeClick(f, self)
    end)
    local panel = f:panel({ id = "mixed" })
    assert(panel:DockTo(scene.notes.frame))
    reorder(f, panel, 516, false)
    f.expect(scene.notes.backgrounds[1].x, 0, "cancel restores native row")
    reorder(f, panel, 516, true)
    f.expect(scene.notes.backgrounds[1].x, 40, "own tab precedes first native tab")
    f.expect(nativeHit.x, 40, "native input moves with its artwork")
    f.expect(f:saved("mixed").native.beforeNative, 0, "committed insertion is saved")
    local hit = f.hitAt(scene.area, 556, 128)
    f.expect(hit, nativeHit, "shifted native hit remains reachable")
    f.fire(hit, ui.Hook.ONCLICK, 12, 12)
    assert(clicks == 1 and panel.root.hidden)
    panel:SelectTab()
    panel:Undock()
    f.expect(nativeHit.x, 0, "undock restores native input")
    f.expect(scene.notes.backgrounds[2].x, 44, "undock restores original native spacing")
end)

run("native rebuilds and lock changes retain membership, selection and tab painting", function(f)
    local scene = nativeScene(f)
    local panel = f:panel({ tabIcon = Plugin.resources.image })
    assert(panel:DockTo(scene.notes.frame))
    local binding, content = panel._nisNative, panel.content
    require("src/settings").set("respectInterfaceLock", false)
    f:lock(true)
    scene.notes:rebuild({ 9001, 9002 }, 1)
    scene.ranged:rebuild({ 9001, 9002 }, 2)
    f:emit("Logic")
    f:emit("Draw")
    assert(panel._nisNative == binding and panel.content == content)
    local ownTab = tab(panel)
    local point = ownTab.visual.xyGlobal
    f.expect(
        scene.paintedAt(scene.area, point.x + 2, point.y + 12),
        ownTab.background,
        "tab background must paint above the strip fill"
    )
    f.expect(
        f.hitAt(scene.area, ownTab.hit.x + 2, ownTab.hit.y + 12),
        ownTab.hit,
        "painted tab and hit target remain aligned"
    )
    nativeClick(f, scene.notes.backgrounds[1])
    assert(panel.root.hidden)
    panel:SelectTab()
    assert(not panel.root.hidden)
    ownTab = tab(panel)
    f.fire(ownTab.hit, ui.Hook.ONCLICK, 10, 10)
    f.fire(ownTab.hit, ui.Hook.ONHOLD, 200 - ownTab.hit.x, 450 - ownTab.hit.y)
    f.fire(ownTab.hit, ui.Hook.ONRELEASE)
    assert(panel._nisNative == binding and panel.dragState == nil, "locked tab must not tear out")
    f:lock(false)
    f.expect(
        tab(panel).artwork.children[2].runtimeSprite.resource,
        Plugin.resources.image,
        "custom icon survives replacement native children"
    )
end)

run("a native strip can disappear between two row rebuilds without a lock change", function(f)
    local scene = nativeScene(f)
    scene.ranged.tabs.visible = false
    local panel = f:panel()
    assert(panel:DockTo(scene.notes.frame))
    local binding = panel._nisNative
    for _ = 1, 3 do
        scene.notes.tabs.visible = false
        for _ = 1, 6 do
            f:emit("Draw")
        end
        f:emit("Logic")
        assert(panel._nisNative == binding and not binding.group.failure)
        scene.notes.tabs.visible = true
        f:emit("Logic")
        assert(panel._nisNative == binding and not panel.root.hidden)
    end
end)

run("a lock repaint can briefly hide the only available native strip", function(f)
    local scene = nativeScene(f)
    scene.ranged.tabs.visible = false
    local panel = f:panel()
    assert(panel:DockTo(scene.notes.frame))
    local binding, content = panel._nisNative, panel.content
    scene.notes.tabs.visible = false
    f:lock(true)
    f:emit("Draw")
    f:emit("Logic")
    f:emit("Draw")
    scene.notes.tabs.visible = true
    f:emit("Logic")
    f:emit("Draw")
    assert(panel._nisNative == binding and panel.content == content and not panel.root.hidden)

    scene.notes.tabs.visible = false
    f:lock(false)
    for _ = 1, 8 do
        f:emit("Logic")
    end
    assert(not panel._nisNative and not panel.root.hidden, "a permanently unsupported host still releases the panel")
end)

run("overflow scrolls the mixed row without changing selection and restores native scroll state", function(f)
    local scene = nativeScene(f)
    for _, host in ipairs({ scene.notes, scene.ranged }) do
        host.frame:SetSize(88, host.frame.height)
        host.body:SetSize(80, host.body.height)
        host.scroll:SetSize(80, host.scroll.height)
        host.tabs:SetPos(15, host.tabs.y)
        host.tabs:SetSize(58, 28)
        host.tabs:SetScrollSize(88, 28)
        host.tabs:SetScrollPos(30, 0)
        host.tabControls:SetSize(80, 28)
    end
    local panel = f:panel()
    assert(panel:DockTo(scene.notes.frame))
    local group = panel._nisNative.group
    local host = group.hosts[group.current]
    local overflow = host.overflow
    assert(not tab(panel).hit.hidden, "joining reveals the selected overflowing tab")
    f.expect(host.tabs.scrollWidth, 128, "scroll extent includes the own tab")
    f:emit("Logic")
    f:emit("Draw")
    local left, top = overflow.leftHit.x, overflow.rightHit.y
    host.frame:SetPos(host.frame.x - 20, host.frame.y + 35)
    f:emit("Draw")
    f.expect(overflow.leftHit.x, left - 20, "left scroll button follows the window")
    f.expect(overflow.rightHit.y, top + 35, "right scroll button follows the window")
    for _ = 1, 6 do
        f.fire(overflow.leftHit, ui.Hook.ONCLICK)
    end
    assert(group.tabScroll == 0 and group.active == panel)
    assert(tab(panel).hit.hidden, "offscreen tab must not intercept native clicks")
    f:lock(true)
    for _ = 1, 6 do
        f.fire(overflow.rightHit, ui.Hook.ONCLICK)
    end
    assert(not overflow.rightHit.enabled and not tab(panel).hit.hidden)
    panel:Undock()
    for _, restored in ipairs({ scene.notes, scene.ranged }) do
        f.expect(restored.tabs.x, 15, "original native viewport origin")
        f.expect(restored.tabs.width, 58, "original native viewport width")
        f.expect(restored.tabs.scrollWidth, 88, "original native scroll extent")
        f.expect(restored.tabs.scrollX, 30, "original native scroll position")
        assert(not restored.tabControls.hidden)
    end
end)

run("native membership waits for a late host and restores reverse-loaded selection", function(f)
    local scene = nativeScene(f)
    local a = f:panel({ id = "a" })
    local b = f:panel({ id = "b" })
    assert(a:DockTo(scene.notes.frame) and b:DockTo(a))
    a:SelectTab()
    b:Destroy()
    a:Destroy()
    f:restart()
    f:lock(true)
    scene.notes.frame.visible = false
    b = f:panel({ id = "b" })
    assert(b._nisNative == nil and not b.root.hidden, "missing native host leaves usable standalone content")
    scene.notes.frame.visible = true
    f:emit("Logic")
    assert(b._nisNative and b._nisNative.group.active == nil, "missing selected plugin does not steal native focus")
    a = f:panel({ id = "a" })
    local group = a._nisNative.group
    assert(group.members[1] == a and group.members[2] == b and group.active == a)
    b:Hide()
    a:Undock()
    a:Destroy()
    b:Destroy()
    f:restart()
    a = f:panel({ id = "a" })
    b = f:panel({ id = "b" })
    assert(a._nisNative == nil and not b:IsActive())
    b:Show()
    assert(b._nisNative and b._nisNative.group.active == b, "reopening restores remembered native host")
end)

run("HUD suppression and transmog hide input without losing placement or native membership", function(f)
    local scene = nativeScene(f)
    local hud = scene.node(1477, 199, scene.area, 0, 0, 1000, 700)
    id.Component.TOPLEVEL_V2__GAMEPLAY_HUDS = (1477 << 16) | 199
    local unmorph = scene.node(1633, 0, nil, 0, 0, 100, 30)
    id.Component.TRH61_UNMORPH__BUTTON_LAYER = 1633 << 16
    unmorph.nativeShown = false
    local standalone = f:panel({ x = 140, y = 440, width = 220, height = 140, contentHeight = 400 })
    local docked = f:panel()
    assert(docked:DockTo(scene.notes.frame))
    local binding, content = docked._nisNative, standalone.content
    standalone:SetScrollPosition(64)
    hud.nativeShown = false
    f:emit("Logic")
    assert(standalone.root.hidden and docked.root.hidden)
    hud.nativeShown = true
    f:emit("Logic")
    f:emit("Logic")
    assert(not standalone.root.hidden and docked._nisNative == binding)
    unmorph.nativeShown = true
    scene.notes.frame.nativeShown = false
    f:emit("Logic")
    f:emit("Logic")
    standalone:Show()
    assert(standalone.root.hidden and standalone.dragLayer.hidden and standalone._scroll.thumbDrag.hidden)
    assert(docked.root.hidden and docked._nisNative == binding)
    local late = f:panel()
    assert(late.root.hidden and late.content == nil)
    unmorph.nativeShown = false
    scene.notes.frame.nativeShown = true
    f:emit("Logic")
    f:emit("Logic")
    assert(not standalone.root.hidden and not docked.root.hidden and late.content ~= nil)
    assert(standalone.content == content and standalone.scrollY == 64)
    rect(standalone.root, 140, 440, 220, 140)
    local header = f.hitAt(scene.area, 250, 446)
    f.expect(header, standalone.dragLayer, "restored header stays above body input")
    f.fire(header, ui.Hook.ONCLICK, 110, 6)
    f.fire(header, ui.Hook.ONHOLD, 140, 26)
    f.fire(header, ui.Hook.ONRELEASE)
    rect(standalone.root, 170, 460, 220, 140)
end)

run("unloading a native host does not touch stale components during cleanup", function(f)
    local scene = nativeScene(f)
    local panel = f:panel()
    assert(panel:DockTo(scene.notes.frame))
    f.Interfaces.unload(1477)
    f:emit("Logic")
    panel:Destroy()
    assert(panel.root == nil)
end)

run("native sorting can rebuild the row mid-drag without ejecting the own page", function(f)
    local scene = nativeScene(f)
    local panel = f:panel()
    assert(panel:DockTo(scene.notes.frame))
    reorder(f, panel, 560, true)
    local binding = panel._nisNative
    local source = scene.notes.backgrounds[2]
    local function hook(kind, ...)
        for _, callback in pairs(source.subscriptions[kind] or {}) do
            assert(callback(source, ...), "native sort observer preserves client handling")
        end
    end
    nativeClick(f, source)
    hook(ui.Hook.ONDRAG, 12, 12)
    source:SetPos(-12, 0)
    f:emit("Draw")
    assert(
        panel._nisNative == binding and source.x == -12 and not tab(panel).hit.enabled,
        "Draw updates native drag preview without moving the client's captured source"
    )
    f:emit("Logic")
    assert(panel._nisNative == binding and source.x == -12, "mixed layout must not fight the native drag")
    assert(not tab(panel).hit.enabled, "own tab cannot steal native drag capture")
    scene.notes:rebuild({ 9002, 9001 }, 2)
    f:emit("Draw")
    assert(
        panel._nisNative == binding and not tab(panel).hit.enabled,
        "same-ID native sort repaint keeps client capture through Draw"
    )
    f:emit("Logic")
    hook(ui.Hook.ONRELEASE, 12, 12)
    scene.ranged:rebuild({ 9002, 9001 }, 1)
    for _ = 1, 3 do
        f:emit("Logic")
    end
    assert(panel._nisNative == binding, "replacement row retains native membership")
    panel:SelectTab()
    assert(not panel.root.hidden, "own page remains selectable after native sorting")
end)

run("world-map suspension keeps native membership and restores the selected page", function(f)
    local scene = nativeScene(f)
    local focus = { configName = "WORLDMAP_FOCUS", value = -1 }
    var.VarClient = { WORLDMAP_FOCUS = focus }
    local panel = f:panel()
    assert(panel:DockTo(scene.notes.frame))
    local binding = panel._nisNative
    focus.value = 0
    f:emit("VarTransmit", { var = focus, newValue = 0 })
    f:emit("Logic")
    assert(panel.root.hidden and panel._nisNative == binding)
    focus.value = -1
    f:emit("VarTransmit", { var = focus, newValue = -1 })
    f:emit("Logic")
    f:emit("Logic")
    assert(not panel.root.hidden and panel._nisNative == binding)
end)
