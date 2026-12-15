local Fixture = require("tests/nis_fixture")
local nativeScene = require("tests/nis_native_fixture")
local run, rect = Fixture.run, Fixture.rect

run("header drag fits native gaps only on commit", function(f)
    local scene = nativeScene(f)
    local left = scene.node(1477, 100, scene.area, 0, 300, 400, 400)
    local right = scene.node(1477, 101, scene.area, 520, 300, 480, 400)
    function scene.area.IterateStaticComponents(_, callback)
        callback(left)
        callback(right)
    end
    local panel = f:panel()
    f:begin(panel)
    f:release(panel)
    rect(panel.root, 100, 100, 300, 200)
    f:begin(panel)
    f:move(panel, 460, 450)
    rect(panel.dragFeedback.active, 400, 300, 120, 400)
    rect(panel.root, 310, 444, 300, 200)
    f:release(panel)
    rect(panel.root, 400, 300, 120, 400)
    assert(panel.dragFeedback == nil and panel.dragState == nil)
end)

run("resize respects live obstacles and refuses unverified geometry", function(f)
    local scene = nativeScene(f)
    local obstacle = scene.node(1477, 100, scene.area, 450, 0, 100, 700)
    local fail = false
    function scene.area.IterateStaticComponents(_, callback)
        if fail then error("native enumeration unavailable") end
        callback(obstacle, obstacle.visibleGlobal)
    end
    local panel = f:panel()
    f:resize(panel, "e", 600, 0)
    rect(panel.root, 100, 100, 350, 200)
    obstacle.nativeShown = false
    f:resize(panel, "e", 50, 0)
    rect(panel.root, 100, 100, 400, 200)
    fail = true
    f:resize(panel, "e", 50, 0)
    rect(panel.root, 100, 100, 400, 200)
end)

run("raw pointer coordinates respect interface scale and parent origin", function(f)
    f.parent:SetPos(80, 40)
    game.options.InterfaceScale.setting = 150
    local pointer = { x = (80 + 250) * 1.5, y = (40 + 106) * 1.5 }
    Mouse.GetPosition = function() return pointer end
    local panel = f:panel()
    f:begin(panel)
    pointer.x, pointer.y = (80 + 450) * 1.5, (40 + 300) * 1.5
    f.fire(panel.dragLayer, ui.Hook.ONHOLD, 150, 6)
    pointer.x, pointer.y = (80 + 500) * 1.5, (40 + 350) * 1.5
    f:release(panel)
    rect(panel.root, 350, 344, 300, 200)
end)

local function unpositioned(f, options)
    local panel = f.NisPanel.new(f.parent, options or {})
    f.panels[#f.panels + 1] = panel
    return panel
end

run("omitted geometry uses clamped window offsets", function(f)
    local panel = unpositioned(f)
    rect(panel.root, 80, 80, 300, 400)
end)

for _, case in ipairs({
    { name = "explicit x", options = { x = 25 }, x = 25, y = 80 },
    { name = "explicit y", options = { y = 37 }, x = 80, y = 37 },
    { name = "x anchor", options = { xAnchor = 0.5 }, x = 500, y = 80 },
    { name = "y anchor", options = { yAnchor = 0.5, height = 200 }, x = 80, y = 350 },
    { name = "explicit origin", options = { x = 0, y = 0 }, x = 0, y = 0 },
}) do
    run("default placement preserves " .. case.name, function(f)
        local options = f.copy(case.options)
        options.active = false
        local panel = unpositioned(f, options)
        panel:Show()
        rect(panel.root, case.x, case.y, 300, case.options.height or 400)
        if options.xAnchor then
            f.expect(panel.root.position.xParentPc, options.xAnchor, "explicit x anchor")
        end
        if options.yAnchor then
            f.expect(panel.root.position.yParentPc, options.yAnchor, "explicit y anchor")
        end
    end)
end

run("default placement is parent-relative and clamps to available space", function(f)
    local original = f.parent
    f.parent = f.component(nil, "custom-parent")
    f.parent:SetPos(180, 140)
    f.parent:SetSize(900, 600)
    local panel = unpositioned(f)
    rect(panel.root, 80, 80, 300, 400)
    panel:Destroy()

    f.parent = original
    original:SetSize(220, 140)
    panel = unpositioned(f, { width = 200, height = 120 })
    rect(panel.root, 20, 20, 200, 120)
    panel:Destroy()

    original:SetSize(180, 100)
    panel = unpositioned(f, { width = 200, height = 120 })
    rect(panel.root, 0, 0, 200, 120)
end)

run("hidden first Show uses current parent bounds", function(f)
    local panel = unpositioned(f, { active = false, width = 200, height = 120 })
    f.parent:SetSize(220, 140)
    panel:Show()
    rect(panel.root, 20, 20, 200, 120)
end)

run("hidden restart remains pending and saved resized bounds override defaults", function(f)
    local pending = unpositioned(f, { id = "pending", active = false, width = 200, height = 120 })
    assert(pending.content == nil)
    pending:Destroy()
    f:restart()
    f.parent:SetSize(220, 140)
    pending = unpositioned(f, { id = "pending", width = 200, height = 120 })
    assert(not pending:IsActive(), "saved inactive state overrides the constructor default")
    pending:Show()
    rect(pending.root, 20, 20, 200, 120)

    f.parent:SetSize(1000, 700)

    local saved = unpositioned(f, { id = "saved" })
    saved:SetSize(340, 180)
    rect(saved.root, 80, 80, 340, 180)
    saved:Destroy()
    f:restart()
    saved = unpositioned(f, { id = "saved", x = 5, y = 10, width = 100, height = 80 })
    rect(saved.root, 80, 80, 340, 180)
end)

run("first placement waits for world-map suspension to end", function(f)
    local focus = { configName = "WORLDMAP_FOCUS", value = -1 }
    var.VarClient = { WORLDMAP_FOCUS = focus }
    f.parent.interfaceID, f.parent.staticID, f.parent.visibleGlobal = 1477, 61, true
    f.Interfaces.component(f.parent)
    require("src/core/world_map").start(true)
    local panel = unpositioned(f, { id = "suspended", active = false })
    focus.value = 0
    f:emit("VarTransmit", { var = focus, newValue = 0 })
    panel:Show()
    assert(panel.root.hidden)
    assert(panel._nisAutoX and panel._nisAutoY, "both omitted axes stay pending while the map is open")
    focus.value = -1
    f:emit("VarTransmit", { var = focus, newValue = -1 })
    f:emit("Logic")
    rect(panel.root, 80, 80, 300, 400)
    assert(panel.content ~= nil, "resumed Show mounts content")
    f.expect(require("src/core/world_map").isSuspended(), false, "world map suspension ends")
    f.expect(panel:_IsTopLevelVisible(), true, "resumed game area is top-level visible")
    f.expect(panel.root.hidden, false, "resumed Show restores shell visibility")
end)
