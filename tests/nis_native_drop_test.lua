local Fixture = require("tests/nis_fixture")
local nativeScene = require("tests/nis_native_fixture")

local function cycle(f)
    f:emit("Logic")
    f:emit("Draw")
end

local function dropOutline(area)
    for _, child in ipairs(area.renderChildren) do
        local corner = child.children[1]
        if corner and corner.spriteID == id.Sprite.RS3_FEEDBACK_FINAL_FRAME_0 then return child end
    end
end

local function expectPreview(target, frame)
    local outline = assert(dropOutline(target.parent), "missing docking outline")
    Fixture.rect(outline, target.root.x, target.root.y, frame.width, frame.height)
    assert(not target._nisNative, "a preview must not commit a drop")
end

local function setup(f, grouped)
    local scene = nativeScene(f)
    scene.notes.tabs.visible = grouped == true
    local target = f:panel({ id = "resident", x = 50, y = 180, width = 300, height = 220 })
    local frame = scene.notes.frame
    local cursor = { x = frame.xyGlobal.x + 42, y = frame.xyGlobal.y + 8 }
    Mouse.GetPosition = function() return cursor end
    local function move(x, y)
        frame:SetPos(x - scene.area.width, y, 1, 0)
        cursor.x, cursor.y = frame.xyGlobal.x + 42, frame.xyGlobal.y + 8
        cycle(f)
    end
    return scene, target, move, cursor
end

local function notesWithGuides(f)
    local scene = nativeScene(f)
    local notes, area = scene.notes, scene.area
    notes.tabs.visible = false
    notes:rebuild({}, nil)
    local frame = notes.frame
    local target = f:panel({ id = "nis-panel-test:v2:qa-a", x = 100, y = 100, width = 300, height = 200 })
    local cursor = { x = frame.xyGlobal.x + 82, y = frame.xyGlobal.y + 8 }
    Mouse.GetPosition = function() return cursor end
    local origin = scene.node(1477, 776, nil, frame.xyGlobal.x, frame.xyGlobal.y, frame.width, frame.height)
    local final = scene.node(1477, 767, nil, 0, 0, frame.width, frame.height)
    id.Component.TOPLEVEL_V2__LAYOUT_GUIDE_2 = (1477 << 16) | 776
    id.Component.TOPLEVEL_V2__LAYOUT_GUIDE = (1477 << 16) | 767
    local function guides(shown)
        origin.nativeShown, final.nativeShown = shown, shown
        final:SetPos(cursor.x - 82, cursor.y - 8)
        cycle(f)
    end
    guides(false)
    return target, frame, cursor, guides, area
end

for _, overlay in ipairs({ true, false }) do
    Fixture.run("Notes onto QA A with only native layout guides, overlay=" .. tostring(overlay), function(f)
        local target, frame, cursor, guides, area = notesWithGuides(f)
        cursor.x = area.xyGlobal.x + 208
        if not overlay then frame:SetPos(126, 100) end
        guides(true)
        expectPreview(target, frame)
        for _ = 1, 6 do
            guides(true)
        end
        assert(not target._nisNative, "pausing over the target must not commit a drag")
        guides(false)
        if overlay then frame:SetPos(126, 100) end
        cycle(f)
        assert(target._nisNative and target.root.hidden, "native release must select Notes")
        Fixture.rect(frame, 100, 100, 379, 357)
    end)
end

local function notesToC(f, scale)
    local _, frame, cursor, guides, area = notesWithGuides(f)
    area:SetSize(1600, 900)
    f:panel({ id = "nis-panel-test:v2:qa-b", x = 460, y = 100, width = 300, height = 260 })
    local target = f:panel({ id = "nis-panel-test:v2:qa-c", x = 820, y = 100, width = 300, height = 220 })
    Mouse.GetPosition = function() return { x = cursor.x * scale, y = cursor.y * scale } end
    guides(false)
    frame.isClicked = true
    frame:SetPos(840, 100)
    cursor.x = frame.xyGlobal.x + 82
    return target, frame, guides, area
end

Fixture.run("Notes can reach QA C when GAME_AREA omits the moving window", function(f)
    local target, frame, guides, area = notesToC(f, 1)
    function area.IterateStaticComponents() end
    guides(true)
    expectPreview(target, frame)
    frame.isClicked = false
    guides(false)
    assert(target._nisNative and target.root.hidden)
    Fixture.rect(frame, 820, 100, 379, 357)
end)

Fixture.run("a stale press on another same-sized window does not consume the Notes drag", function(f)
    local target, frame, guides = notesToC(f, 1)
    local other = ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__ABILITY_WINDOW_MAGIC)
    other.nativeShown = true
    other.dragConfig.draggedComponent = other
    frame.isClicked = false
    cycle(f)
    frame.isClicked = true
    guides(true)
    expectPreview(target, frame)
    frame.isClicked = false
    guides(false)
    assert(target._nisNative and target.root.hidden)
    Fixture.rect(other, 50, 200, 379, 357)
end)

Fixture.run("Notes onto QA C when the native input starts outside scaled mouse coordinates", function(f)
    local target, frame, guides = notesToC(f, 1.5)
    guides(true)
    expectPreview(target, frame)
    frame.isClicked = false
    guides(false)
    cycle(f)
    assert(target._nisNative and target.root.hidden)
    Fixture.rect(frame, 820, 100, 379, 357)
end)

Fixture.run("a guided move identifies Notes after the click flag expires", function(f)
    local target, frame, guides, area = notesToC(f, 1)
    local other = ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__ABILITY_WINDOW_MAGIC)
    other.nativeShown = true
    function area.IterateStaticComponents() end
    frame.isClicked = false
    frame:SetPos(740, 100)
    cycle(f)
    guides(true)
    assert(not dropOutline(area), "a same-sized frame under the pointer alone must not preview")
    frame:SetPos(840, 100)
    guides(true)
    expectPreview(target, frame)
    guides(false)
    assert(target._nisNative and target.root.hidden)
    Fixture.rect(other, 50, 200, 379, 357)
end)

Fixture.run("Notes onto QA C waits for the page to reappear after release", function(f)
    local target, frame, guides = notesToC(f, 1)
    local wrapper = ui.Interfaces:GetComponent(id.Component.NOTES_CHILD__WRAPPER)
    wrapper.hidden = true
    guides(true)
    expectPreview(target, frame)
    frame.isClicked = false
    guides(false)
    cycle(f)
    assert(not target._nisNative)
    wrapper.hidden = false
    cycle(f)
    assert(target._nisNative and target.root.hidden)
    Fixture.rect(frame, 820, 100, 379, 357)
end)

Fixture.run("an explicit Notes drop replaces QA C's pending restore to a closed host", function(f)
    local target, frame, guides = notesToC(f, 1)
    target._nisNativePending = {
        frame = "TOPLEVEL_V2__ABILITY_WINDOW_MAGIC",
        frames = { "TOPLEVEL_V2__ABILITY_WINDOW_MAGIC" },
    }
    require("src/nis/native").register(target)
    assert(target._nisNativePending and not target._nisNative)
    guides(true)
    frame.isClicked = false
    guides(false)
    cycle(f)
    assert(target._nisNative and not target._nisNativePending)
    Fixture.rect(frame, 820, 100, 379, 357)
    assert(f:saved("nis-panel-test:v2:qa-c").native.frame == "TOPLEVEL_V2__NOTES_WINDOW")
end)

Fixture.run("moving off QA C before Notes catches up cancels a preview", function(f)
    local target, frame, cursor, guides, area = notesWithGuides(f)
    area:SetSize(1600, 900)
    target:Hide()
    local c = f:panel({ id = "nis-panel-test:v2:qa-c", x = 820, y = 100, width = 300, height = 220 })
    guides(false)
    frame.isClicked = true
    frame:SetPos(840, 100)
    cursor.x = frame.xyGlobal.x + 82
    guides(true)
    expectPreview(c, frame)
    cursor.x = area.xyGlobal.x + 1350
    guides(true)
    assert(not dropOutline(area), "moving off the target should clear the outline")
    frame.isClicked = false
    guides(false)
    cycle(f)
    assert(not c._nisNative and not c.root.hidden)
end)

for _, action in ipairs({ "hide", "escape", "expire" }) do
    Fixture.run("pending Notes drop ends on " .. action, function(f)
        local target, frame, guides = notesToC(f, 1)
        local wrapper = ui.Interfaces:GetComponent(id.Component.NOTES_CHILD__WRAPPER)
        wrapper.hidden = true
        guides(true)
        frame.isClicked = false
        guides(false)
        if action == "hide" then
            target:Hide()
        elseif action == "escape" then
            f:emit("KeyDown", { gameKey = GameKey.ESCAPE })
        else
            for _ = 1, 8 do
                cycle(f)
            end
        end
        wrapper.hidden = false
        cycle(f)
        assert(not target._nisNative and not f:saved("nis-panel-test:v2:qa-c").native)
    end)
end

Fixture.run("Notes with only the final guide can drop after the frame catches up", function(f)
    local target, frame, cursor, guides, area = notesWithGuides(f)
    id.Component.TOPLEVEL_V2__LAYOUT_GUIDE_2 = nil
    cursor.x = area.xyGlobal.x + 208
    guides(true)
    guides(false)
    frame:SetPos(126, 100)
    cycle(f)
    assert(target._nisNative and target.root.hidden)
end)

Fixture.run("a cancelled guide-only Notes drag never attaches", function(f)
    local target, frame, cursor, guides, area = notesWithGuides(f)
    cursor.x = area.xyGlobal.x + 208
    frame:SetPos(126, 100)
    guides(true)
    f:emit("KeyDown", { gameKey = GameKey.ESCAPE })
    guides(true)
    guides(false)
    cycle(f)
    assert(not target._nisNative and not target.root.hidden)
end)

Fixture.run("native header dropped on plugin keeps its position and selects the incoming page", function(f)
    local scene, target, move = setup(f)
    local frame = scene.notes.frame
    frame.isClicked = true
    cycle(f)
    move(70, 180)
    assert(not target._nisNative and not f:saved("resident").native, "preview does not dock")
    frame.isClicked = false
    cycle(f)
    local binding = assert(target._nisNative, "missing native dock")
    assert(not binding.group.active and target.root.hidden and scene.wrapper.visibleGlobal)
    Fixture.rect(frame, 50, 180, 379, 357)
    f.expect(frame.position.xParentPc, 1, "preserve native anchor")
    f.expect(binding.beforeNative, 0, "plugin goes first")
    local saved = f:saved("resident").native
    assert(not saved.selected and saved.beforeNative == 0)
    target:SelectTab()
    assert(not target.root.hidden and not scene.wrapper.visibleGlobal)
    target:Undock()
    Fixture.rect(target.root, 50, 180, 300, 220)
    assert(scene.wrapper.visibleGlobal and scene.wrapper.y == 0)
end)

Fixture.run("a native group can be dropped on a plugin tab strip", function(f)
    local scene, target, move = setup(f, true)
    local other = f:panel({ id = "second", x = 600, y = 420 })
    assert(other:DockTo(target))
    local frame = scene.notes.frame
    scene.area.dragConfig.draggedComponent = frame
    cycle(f)
    move(70, 204)
    scene.area.dragConfig.draggedComponent = nil
    cycle(f)
    local group = assert(target._nisNative).group
    assert(other._nisNative.group == group and not group.active and #group.hosts == 2)
    assert(group.members[1] == target and group.members[2] == other)
    f.expect(scene.notes.backgrounds[1].x, 80, "both plugin tabs precede native tabs")
    assert(other:SelectTab() and not other.root.hidden)
end)

Fixture.run("native-first docking and separation can repeat without leaving a stale drop target", function(f)
    local scene, target, move, cursor = setup(f)
    local frame = scene.notes.frame
    for _ = 1, 3 do
        cursor.x, cursor.y = frame.xyGlobal.x + 42, frame.xyGlobal.y + 8
        frame.isClicked = true
        cycle(f)
        move(70, 180)
        frame.isClicked = false
        cycle(f)
        local group = assert(target._nisNative).group
        local hit = group.hosts[group.current].nativeTab.hit
        cursor.x, cursor.y = hit.xyGlobal.x + 10, hit.xyGlobal.y + 10
        f.fire(hit, ui.Hook.ONCLICK, 10, 10)
        cursor.x, cursor.y = cursor.x + 450, cursor.y - 80
        f.fire(hit, ui.Hook.ONHOLD, 10, 10)
        cycle(f)
        f.fire(hit, ui.Hook.ONRELEASE)
        cycle(f)
        Fixture.rect(frame, 500, 100, 379, 357)
        Fixture.rect(target.root, 50, 180, 379, 357)
        assert(not target._nisNative and not target.root.hidden)
    end
    target:Destroy()
    for _, event in ipairs({ "Logic", "KeyDown", "WindowFocusChanged" }) do
        assert(not f.events[event].prettyui_nis_native_drop)
    end
end)

Fixture.run("a native release can precede the final frame position by one Logic tick", function(f)
    local scene, target, move, cursor = setup(f)
    local handle = f.component(scene.notes.frame, "native header", 0, 3)
    handle:SetSize(300, 16)
    handle.isClicked = true
    cycle(f)
    cursor.x, cursor.y = target.root.xyGlobal.x + 62, target.root.xyGlobal.y + 8
    cycle(f)
    handle.isClicked = false
    cycle(f)
    assert(not target._nisNative)
    move(70, 180)
    assert(target._nisNative and target.root.hidden)
    target:Destroy()
    f:restart()
    local restored = f:panel({ id = "resident" })
    cycle(f)
    assert(restored._nisNative and restored.root.hidden and scene.wrapper.visibleGlobal)
    restored:Undock()
    Fixture.rect(restored.root, 50, 180, 300, 220)
end)

Fixture.run("failed reverse docking restores the client's release position", function(f)
    local scene, target, move = setup(f, true)
    local frame = scene.notes.frame
    frame.isClicked = true
    cycle(f)
    move(70, 180)
    local tried = false
    function scene.notes.tabs.Subscribe()
        tried = true
        error("registration failure")
    end
    frame.isClicked = false
    cycle(f)
    assert(tried and not target._nisNative and not target.root.hidden)
    Fixture.rect(frame, 70, 180, 379, 357)
    Fixture.rect(target.root, 50, 180, 300, 220)
end)

for _, action in ipairs({ "escape", "focus", "lock", "close", "move away", "body", "resize", "passive" }) do
    Fixture.run("native drop is ignored on " .. action, function(f)
        local scene, target, move = setup(f)
        local frame = scene.notes.frame
        frame.isClicked = action ~= "passive"
        cycle(f)
        move(70, action == "body" and 260 or 180)
        if action == "escape" then
            f:emit("KeyDown", { gameKey = GameKey.ESCAPE })
        elseif action == "focus" then
            f:emit("WindowFocusChanged", { hasFocus = false })
        elseif action == "lock" then
            f:lock(true)
        elseif action == "close" then
            target:Hide()
        elseif action == "move away" then
            move(450, 160)
        elseif action == "resize" then
            frame:SetSize(400, 357)
        end
        frame.isClicked = false
        cycle(f)
        assert(not target._nisNative and not f:saved("resident").native)
        assert(scene.wrapper.y == 0)
    end)
end

Fixture.run("a synthetic native tab can transfer directly to another plugin", function(f)
    local scene, target, _, cursor = setup(f)
    local original = f:panel({ id = "source", x = 600, y = 420 })
    assert(original:DockTo(scene.notes.frame))
    local group = original._nisNative.group
    local hit = group.hosts[group.current].nativeTab.hit
    cursor.x, cursor.y = hit.xyGlobal.x + 10, hit.xyGlobal.y + 10
    f.fire(hit, ui.Hook.ONCLICK, 10, 10)
    cursor.x, cursor.y = target.root.xyGlobal.x + 80, target.root.xyGlobal.y + 8
    f.fire(hit, ui.Hook.ONHOLD, 10, 10)
    cycle(f)
    f.fire(hit, ui.Hook.ONRELEASE)
    cycle(f)
    assert(target._nisNative and target.root.hidden and not original._nisNative)
    Fixture.rect(original.root, 500, 100, 379, 357)
    Fixture.rect(scene.notes.frame, 50, 180, 379, 357)
    assert(f:saved("resident").native and not f:saved("source").native)
end)
