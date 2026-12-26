local Fixture = require("tests/nis_fixture")
local run, rect = Fixture.run, Fixture.rect

run("lock, transparency and resizing preserve mounted content", function(f)
    local builds = 0
    f:lock(true)
    local panel = f:panel({
        buildContent = function(owner)
            builds = builds + 1
            for index = 1, 16 do
                owner:AddText("Row " .. index)
            end
        end,
    })
    local content = panel.content
    assert(panel.scrollbarVisible)
    assert(not panel.dragLayer.enabled and not panel.resize.handles.e.enabled)

    f:lock(false)
    assert(panel.dragLayer.enabled and panel.resize.handles.e.enabled)
    rect(panel.root, 100, 100, 300, 200)
    assert(f.hitAt(f.parent, 250, 106) == panel.dragLayer, "header must receive input above the body")
    f:resize(panel, "e", 40, 0)
    rect(panel.root, 100, 100, 340, 200)
    panel:SetSize(32, 8)
    rect(panel.root, 100, 100, 64, 21)
    assert(panel.viewport.height > 0, "minimum size must leave usable content")
    f:transparency(128)
    f.expect(panel.surface.background.alpha, 1 - 128 / 255, "native background opacity")
    f.expect(panel.root.alpha or 1, 1, "consumer content stays opaque")
    f:lock(true)
    assert(not panel.dragLayer.enabled)
    f.expect(panel.content, content, "settings and resize retain controls")
    f.expect(builds, 1, "settings and resize do not rebuild content")
end)

run("hide unmounts scoped resources; show rebuilds and restores scrolling", function(f)
    local signal, order = f.event("Content"), {}
    local rowA, rowB
    local a = f:panel({
        contentHeight = 500,
        buildContent = function(owner)
            rowA = owner:AddText("A")
            owner:OnCleanup(function()
                assert(not rowA.destroyed, "cleanup must run before controls are destroyed")
                order[#order + 1] = "first"
            end)
            owner:Subscribe(signal, function(value) rowA.content = value end)
            owner:OnCleanup(function() order[#order + 1] = "last" end)
            return function() order[#order + 1] = "returned" end
        end,
    })
    local b = f:panel({
        buildContent = function(owner)
            rowB = owner:AddText("B")
            owner:Subscribe(signal, function(value) rowB.content = value end)
        end,
    })
    a:SetScrollPosition(64)
    local oldRow, oldThumb = rowA, a._scroll.thumbDrag
    a:Hide()
    f.expect(table.concat(order, ","), "returned,last,first", "cleanup order")
    assert(oldRow.destroyed and oldThumb.destroyed and a.content == nil)
    f:emit("Content", "still subscribed")
    f.expect(rowB.content, "still subscribed", "another panel keeps its subscription")
    assert(not pcall(a.Subscribe, a, signal, function() end), "unmounted subscriptions are rejected")
    a:Show()
    assert(rowA ~= oldRow and not rowA.destroyed)
    f.expect(a.scrollY, 64, "remount restores scroll position")
    a:Destroy()
    b:Destroy()
    assert(next(f.events.Content) == nil, "destroy must release every scoped subscription")
end)

run("builder and cleanup failures still release controls and subscriptions", function(f)
    local signal, partial = f.event("Failure"), nil
    local ok, problem = pcall(function()
        f:panel({
            buildContent = function(owner)
                partial = owner:AddText("Partial")
                owner:Subscribe(signal, function() error("leaked subscription") end)
                owner:OnCleanup(function() error("secondary cleanup failure") end)
                error("builder failure")
            end,
        })
    end)
    assert(not ok and problem:find("builder failure", 1, true), "rollback must preserve the original error")
    assert(partial.destroyed and next(f.events.Failure) == nil)

    local cleaned = false
    local panel = f:panel({
        buildContent = function(owner)
            partial = owner:AddText("Mounted")
            owner:Subscribe(signal, function() end)
            owner:OnCleanup(function() cleaned = true end)
            owner:OnCleanup(function() error("cleanup failure") end)
        end,
    })
    ok, problem = pcall(panel.Hide, panel)
    assert(not ok and problem:find("cleanup failure", 1, true))
    assert(
        cleaned and partial.destroyed and next(f.events.Failure) == nil,
        "one failed cleanup must not prevent the remaining cleanup"
    )
end)

run("inactive construction, close and destroy have distinct lifecycles", function(f)
    local builds, closes = 0, 0
    local panel = f:panel({
        active = false,
        buildContent = function() builds = builds + 1 end,
        onClose = function() closes = closes + 1 end,
    })
    assert(panel.content == nil and builds == 0)
    panel:Show()
    assert(panel:IsActive() and builds == 1)
    panel:Hide()
    f.expect(closes, 0, "Hide is not Close")
    panel:Show()
    panel:Close()
    assert(not panel:IsActive() and panel.root ~= nil and closes == 1)
    local disposable = f:panel({ destroyOnClose = true })
    disposable:Close()
    assert(disposable.root == nil, "destroyOnClose releases the shell")
end)

run("default mount supports large content without mutating caller options", function(f)
    id.Component.TOPLEVEL_V2__GAME_AREA = (f.parent.interfaceID << 16) | f.parent.staticID
    local first, last
    local options = {
        buildContent = function(owner)
            first = owner:AddText("First")
            for index = 1, 260 do
                last = owner:AddText("Row " .. index)
            end
        end,
    }
    local panel = f.NisPanel.new(options)
    assert(panel.parent == f.parent and first.categoryID ~= last.categoryID)
    assert(options.categoryID == nil)
    panel:Destroy()
    id.Component.TOPLEVEL_V2__GAME_AREA = -1
    assert(not pcall(f.NisPanel.new, {}), "missing default mount must fail before building")
end)

run("interface unload releases an active gesture without touching dead handles", function(f)
    local panel = f:panel()
    f:begin(panel)
    f:move(panel, 460, 450)
    f.Interfaces.unload(panel.interfaceID)
    f:emit("Logic")
    assert(panel.root == nil and panel.dragState == nil and panel.dragFeedback == nil)
    panel:Destroy()
end)

run("wrapping reflows following rows and scrolling without rebuilding", function(f)
    f.font.maxAscent, f.font.maxDescent = 14, 4
    f.font.GetStringLineCount = function(_, text, width)
        local count, used = 1, 0
        for word in text:gsub("<[^>]+>", ""):gmatch("%S+") do
            local length = #word * 7
            if used > 0 and used + 7 + length > width then
                count, used = count + 1, length
            else
                used = used == 0 and length or used + 7 + length
            end
        end
        return count
    end
    local title, body, tail
    local panel = f:panel({
        width = 300,
        height = 160,
        buildContent = function(owner)
            title = owner:AddTitle("word word word word word word")
            body = owner:AddText("<col=ff0000>word word word word word word</col>")
            tail = owner:AddText("End")
        end,
    })
    local content = panel.content
    panel:SetSize(110, 160)
    f.expect(title.height, 114, "title wraps to available width")
    f.expect(body.y, title.y + title.height + 8, "body clears wrapped title")
    f.expect(tail.y, body.y + body.height + 2, "tail clears wrapped body")
    assert(panel.scrollbarVisible)
    panel:SetScrollPosition(10000)
    f.expect(panel.scrollY, panel.contentHeight - panel._scroll.height, "last row remains reachable")
    panel:SetSize(300, 160)
    assert(not panel.scrollbarVisible and panel.scrollY == 0)
    f.expect(title.height, 28, "widening unwraps title")
    f.expect(panel.content, content, "reflow retains mounted controls")
end)

run("plugin-owned RibbonButton remounts and toggles one reusable NisPanel", function(f)
    config.Cursor.CURSOR_OPEN = { id = 7 }
    local SimpleView = require("src/simple_view")
    local contentView, panel, toggleButton
    local builds = 0
    local function ensurePanel()
        if panel then return panel, false end
        panel = f.NisPanel.new(f.parent, {
            id = "consumer:panel",
            active = false,
            toggleButton = toggleButton,
            buildContent = function(owner)
                builds = builds + 1
                owner:AddText("Panel content")
            end,
        })
        f.panels[#f.panels + 1] = panel
        return panel, true
    end
    local function togglePanel()
        local current, created = ensurePanel()
        if created or not current:IsActive() then
            current:Show()
        else
            current:Hide()
        end
    end
    local function mount(event)
        if contentView then contentView:Destroy() end
        contentView = SimpleView.new(event.component, {
            width = 0,
            height = 0,
            widthAnchor = 1,
            heightAnchor = 1,
        })
        toggleButton = contentView:AddRibbonButton(9001, togglePanel, { tooltip = "Toggle panel" })
        if panel then panel:SetToggleButton(toggleButton) end
    end
    Event.ContentLayerReady.Subscribe("consumer-content", mount)
    local firstParent = f.component(f.parent, "native-content-layer")
    firstParent:SetSize(300, 400)
    f:emit("ContentLayerReady", { component = firstParent })
    local firstView, firstButton = contentView, toggleButton
    assert(not toggleButton.active, "launcher starts inactive before lazy panel construction")
    f.fire(toggleButton.root, ui.Hook.ONCLICK)
    assert(panel:IsActive() and panel.content and toggleButton.active and builds == 1)
    f.fire(toggleButton.root, ui.Hook.ONCLICK)
    assert(not panel:IsActive() and panel.content == nil and not toggleButton.active)
    f.fire(toggleButton.root, ui.Hook.ONCLICK)
    assert(panel:IsActive() and toggleButton.active and builds == 2)

    local replacementParent = f.component(f.parent, "replacement-content-layer")
    replacementParent:SetSize(300, 400)
    f:emit("ContentLayerReady", { component = replacementParent })
    f.expect(firstView.root, nil, "native layer remount destroys the old owned view")
    f.expect(firstButton.root, nil, "native layer remount destroys the old launcher")
    assert(toggleButton.active, "replacement launcher reflects the open panel")
    f.expect(firstParent.destroyed, nil, "native layer remount preserves the client parent")
    f.fire(toggleButton.root, ui.Hook.ONCLICK)
    assert(not panel:IsActive() and not toggleButton.active, "replacement launcher toggles the same panel")

    Event.ContentLayerReady.Unsubscribe("consumer-content")
    contentView:Destroy()
    contentView = nil
    panel:Destroy()
    panel = nil
    f.expect(f.events.ContentLayerReady["consumer-content"], nil, "shutdown unsubscribes native content mount")
    f.expect(replacementParent.destroyed, nil, "shutdown preserves the client-owned parent")
end)

local function renderIndex(container, target)
    for index, child in ipairs(container.renderChildren) do
        if child == target then return index end
    end
    return nil
end

local function overlayIndex(panel, target)
    for index, component in ipairs(panel.overlayOrder) do
        if component == target then return index end
    end
    return nil
end

run("overlay synchronization preserves registration order and cleans up", function(f)
    local Components = require("src/core/components")
    local panel = f:panel({
        width = 300,
        height = 180,
        buildContent = function(owner)
            for index = 1, 14 do
                owner:AddText("Row " .. index)
            end
        end,
    })
    assert(panel.scrollbarVisible, "overflow rows enable scrolling for overlay sync")

    local backdrop = Components.new(ui.Layer, f.parent)
    backdrop:SetPos(0, 0)
    backdrop:SetSize(0, 0, 1.0, 1.0)
    backdrop.clickthrough = false
    local dropdown = Components.new(ui.Layer, f.parent)
    dropdown:SetPos(140, 140)
    dropdown:SetSize(120, 80)
    dropdown.clickthrough = false

    panel:_RegisterOverlay(backdrop, function() return true end, function() end)
    panel:_RegisterOverlay(dropdown, function() return true end, function()
        backdrop:MoveToFront()
        dropdown:MoveToFront()
    end)

    local function assertDropdownAboveBackdrop(stage)
        local backdropOrder = overlayIndex(panel, backdrop)
        local dropdownOrder = overlayIndex(panel, dropdown)
        assert(backdropOrder and dropdownOrder and backdropOrder < dropdownOrder, stage .. " keeps overlayOrder")
        assert(
            renderIndex(f.parent, backdrop) < renderIndex(f.parent, dropdown),
            stage .. " renders dropdown above backdrop"
        )
        f.expect(f.hitAt(f.parent, 160, 160), dropdown, stage .. " hits dropdown instead of backdrop")
        f.expect(f.hitAt(f.parent, 10, 10), backdrop, stage .. " hits backdrop outside dropdown")
    end

    panel:_SyncOverlays(false)
    assertDropdownAboveBackdrop("initial sync")

    panel:ScrollBy(16)
    assertDropdownAboveBackdrop("scroll sync")

    panel:SetSize(340, 180)
    assertDropdownAboveBackdrop("resize sync")

    f:lock(true)
    assertDropdownAboveBackdrop("lock sync")
    f:lock(false)
    assertDropdownAboveBackdrop("unlock sync")

    panel:_UnregisterOverlay(backdrop)
    f.expect(panel.overlays[backdrop], nil, "unregister removes overlay entry")
    f.expect(overlayIndex(panel, backdrop), nil, "unregister removes overlay from overlayOrder")
    assert(overlayIndex(panel, dropdown) ~= nil, "unregister preserves remaining overlays")

    panel:Destroy()
    f.expect(#panel.overlayOrder, 0, "destroy clears NisPanel overlayOrder")
    assert(next(panel.overlays) == nil, "destroy clears NisPanel overlays")
    Components.destroy(backdrop, f.parent.interfaceID)
    Components.destroy(dropdown, f.parent.interfaceID)

    local failedOverlay
    local ok, failure = pcall(function()
        f:panel({
            buildContent = function(owner)
                failedOverlay = Components.new(ui.Layer, f.parent)
                owner:_RegisterOverlay(failedOverlay, function() return true end, function() end)
                error("overlay build failure")
            end,
        })
    end)
    assert(not ok and failure:find("overlay build failure", 1, true), "failed builder propagates original error")
    assert(failedOverlay and failedOverlay.destroyed, "failed builder discards registered overlay")
end)
