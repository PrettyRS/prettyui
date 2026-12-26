local Fixture = require("tests/reload_leak_fixture")
local f = Fixture.new()
local Components = require("src/core/components")
local Lifetime = require("src/core/component_lifetime")
local Window = require("src/window")
local SimpleView = require("src/simple_view")
local ComboBox = require("src/combo_box")
local TextField = require("src/text_field")
local SpriteButton = require("src/sprite_button")
local ColourPicker = require("src/colour_picker")
local SimpleButton = require("src/simple_button")
local Text = require("src/text")
local KeybindField = require("src/keybind_field")
local BarChart = require("src/bar_chart")
local Table = require("src/table")
local Resize = require("src/core/resize")
local InterfaceMouse = require("src/core/mouse")
local Dialog = require("src/dialog")
local Tooltip = require("src/tooltip")
local NisPanel = require("src/nis_panel")

local function collect(weak, label)
    collectgarbage("collect")
    collectgarbage("collect")
    for index = 1, weak.count or 0 do
        assert(weak[index] == nil, label .. ": old callback payload " .. index .. " is retained")
    end
end

local function payload(weak, events, label)
    local value = { label = label }
    weak.count = (weak.count or 0) + 1
    weak[weak.count] = value
    return function(...)
        events[#events + 1] = value.label
        return ...
    end
end

local function checked(name, scenario, retained)
    local weak = setmetatable({}, { __mode = "v" })
    scenario(weak)
    collect(weak, name)
    if retained == "inert" then
        assert(f.retained() > 0, name .. ": fixture must retain inert callbacks after unavailable destruction")
    else
        assert(f.retained() == (retained or 0), name .. ": native callback store has unexpected hooks")
    end
    assert(f.activeCallbacks() == 0, name .. ": active native callbacks remain")
    assert(f.eventCount() == 0, name .. ": Lua event registrations remain")
    print(name .. ": ok")
end

local function call(handle, hook, ...)
    return f.fire(handle, hook, "prettyui_control", ...)
end

local function controlled(parent, weak, events, name)
    return TextField.new(parent, { onChange = payload(weak, events, name), tooltip = "field" })
end

local function counted(widget, counts, label)
    local destroy = widget.Destroy
    widget.Destroy = function(self, ...)
        counts[label] = (counts[label] or 0) + 1
        return destroy(self, ...)
    end
    return widget
end

checked("native cleanup preserves the Lua owner environment", function(weak)
    local events = {}
    local function exercise()
        local parent = f.root()
        local window = Window.new(parent, { title = "Native cleanup", resizable = true })
        window:AddColourPicker({ _onScrollWheel = payload(weak, events, "wheel") })
        local root = Components.new(ui.Layer, window.content)
        Components.subscribe(root, ui.Hook.ONCLICK, "cleanup", payload(weak, events, "click"))
        Components.destroy(root)
        local attachment = Tooltip.attach(window.root, parent, "Static overlay parent")
        attachment:Show()
        attachment:Hide()
        attachment:Destroy()
        local ok, failure = Components.tryCleanup(function()
            error("original cleanup failure")
        end)
        assert(not ok and failure:find("original cleanup failure", 1, true))
        window:Destroy()
    end
    exercise()
    assert(#events == 0, "construction and destruction must not invoke consumer callbacks")
end)

checked("child context cleanup can reenter its ancestor", function(weak)
    local events = {}
    local function exercise()
        local window = Window.new(f.root(), { resizable = false })
        local checkbox = window:AddCheckboxButton({ "Child context" })
        local cleaned = false
        NisPanel.new(checkbox.root, {
            buildContent = function(host)
                controlled(host.content, weak, events, "reentrant content")
                return function()
                    cleaned = true
                    window:Destroy()
                end
            end,
        })
        debug.sethook(function()
            io.stderr:write("child-first context cleanup exceeded its instruction budget\n")
            os.exit(1)
        end, "", 1000000)
        local ok, failure = pcall(checkbox.Destroy, checkbox)
        debug.sethook()
        assert(ok, failure)
        assert(cleaned and window.root == nil and checkbox.root == nil)
    end
    exercise()
end)

checked("individual controls and title hover", function(weak)
    local events = {}
    local function exercise()
        local parent = f.root()
        local comboChanged = payload(weak, events, "native-combo")
        local native = ComboBox.new(parent, {
            entries = { { label = "First", id = 1 }, { label = "Second", id = 2 } },
            selectedID = 1,
            onChange = function(box, idValue, label, eventType)
                assert(idValue == 2 and label == "Second" and eventType == ui.SelectionChangeEvent.SELECTED)
                return comboChanged(box, idValue, label, eventType)
            end,
        })
        native.root.selectedID = 2
        assert(call(native.root, ui.Hook.ONSELECTIONCHANGED, 2, ui.SelectionChangeEvent.SELECTED) == false)
        assert(native:GetSelectedLabel() == "Second")
        native:Destroy()

        local ordered = ComboBox.new(parent, {
            entries = { { label = "Second", id = 2, order = 2 }, { label = "First", id = 1, order = 1 } },
            onChange = payload(weak, events, "ordered-combo"),
        })
        call(ordered.button, ui.Hook.ONCLICK)
        ordered:Select(2, true)
        ordered:Destroy()

        local changed = payload(weak, events, "text-change")
        local submitted = payload(weak, events, "text-submit")
        local field = TextField.new(parent, {
            onChange = function(input, reason, content)
                assert(input.root and content == (reason == ui.InputFieldActionResult.SUBMIT and "quest" or "q"))
                changed(input, reason, content)
            end,
            onSubmit = function(input, content)
                assert(input.root and content == "quest")
                submitted(input, content)
            end,
        })
        assert(call(field.root, ui.Hook.ONCONTENTCHANGED, ui.InputFieldActionResult.CONTENT_CHANGE, "q") == false)
        assert(call(field.root, ui.Hook.ONCONTENTCHANGED, ui.InputFieldActionResult.SUBMIT, "quest") == false)
        field:Destroy()

        local clicked = payload(weak, events, "sprite-click")
        local sprite = SpriteButton.new(parent, "INFO", function(button, enabled)
            assert(button.root and enabled == true)
            clicked(button, enabled)
        end)
        assert(call(sprite.root, ui.Hook.ONMOUSEOVER) == true)
        assert(call(sprite.root, ui.Hook.ONCLICK) == false)
        sprite:Destroy()

        local win = Window.new(parent, {
            title = "Retained title",
            onClose = payload(weak, events, "window-close"),
            onPositionChange = payload(weak, events, "window-position"),
        })
        assert(f.dispatch(win.titleDrag, ui.Hook.ONCLICK, "prettyui_control"))
        assert(f.dispatch(win.closeButton, ui.Hook.ONMOUSEOVER, "prettyui_control"))
        call(win.closeButton, ui.Hook.ONMOUSEOVER)
        call(win.closeButton, ui.Hook.ONMOUSELEAVE)
        call(win.titleDrag, ui.Hook.ONCLICK, 4, 5)
        assert(call(win.titleDrag, ui.Hook.ONHOLD, 4, 5) == false)
        f.pointer.x = f.pointer.x + 75
        assert(call(win.titleDrag, ui.Hook.ONHOLD, 79, 5) == false)
        call(win.titleDrag, ui.Hook.ONRELEASE)
        f.pointer.x = f.pointer.x - 75
        win:Hide()
        win:Show()
        assert(f.dispatch(win.closeButton, ui.Hook.ONCLICK, "prettyui_control"))
        win:Destroy()
    end
    exercise()
    assert(
        table.concat(events, ",")
            == "native-combo,ordered-combo,text-change,text-change,text-submit,sprite-click,window-position",
        "callback sequence: " .. table.concat(events, ",")
    )
end)

checked("ancestor ownership and live sibling", function(weak)
    local events = {}
    local ownerWeak = setmetatable({}, { __mode = "v" })
    local destroyed = {}
    local function exercise()
        local parent = f.root()
        local survivor = Window.new(parent, { title = "Survivor", resizable = true })
        local survivorField = controlled(survivor.content, weak, events, "survivor")
        local survivorButton = survivor:AddSimpleButton("Click", payload(weak, events, "survivor-click"))
        local survivorChart = BarChart.new(survivor.content, { data = { { id = "live", label = "Live", value = 2 } } })
        local owner = Window.new(parent, { title = "Owner", resizable = true })
        counted(owner:AddTextField({ onChange = payload(ownerWeak, events, "managed") }), destroyed, "managed")
        counted(controlled(owner.content, ownerWeak, events, "direct"), destroyed, "direct")
        local rawLayer = ui.Layer.new(owner.content)
        counted(controlled(rawLayer, ownerWeak, events, "raw-layer"), destroyed, "raw-layer")
        local nested = counted(SimpleView.new(owner.content, { width = 240, height = 100 }), destroyed, "view")
        counted(controlled(nested.content, ownerWeak, events, "nested"), destroyed, "nested")
        counted(
            require("src/panel").new(owner.content, {
                width = 230,
                height = 120,
                popout = true,
                poppedOut = true,
            }),
            destroyed,
            "panel"
        )
        local picker = counted(
            ColourPicker.new(owner.content, {
                onChange = payload(ownerWeak, events, "picker"),
            }),
            destroyed,
            "picker"
        )
        picker:Open()
        counted(
            KeybindField.new(owner.content, {
                onChange = payload(ownerWeak, events, "keybind"),
            }),
            destroyed,
            "keybind"
        )
        local oldChart = counted(
            BarChart.new(owner.content, {
                data = { { id = "old", label = "Old", value = 1 } },
            }),
            destroyed,
            "chart"
        )
        local oldPlot = oldChart.plot
        local oldTitle = owner.titleDrag
        local oldResize = owner.resize.handles.e
        call(oldTitle, ui.Hook.ONCLICK, 3, 3)
        call(oldTitle, ui.Hook.ONRELEASE)
        owner:Destroy()
        assert(not f.dispatch(oldTitle, ui.Hook.ONCLICK, "prettyui_control"))
        assert(not f.dispatch(oldResize, ui.Hook.ONCLICK, "prettyui_control"))
        assert(not f.dispatch(oldPlot, ui.Hook.ONMOUSEOVER, "prettyui_chart_hover"))
        for _, name in ipairs({
            "managed",
            "direct",
            "raw-layer",
            "view",
            "nested",
            "panel",
            "picker",
            "keybind",
            "chart",
        }) do
            assert(destroyed[name] == 1, name .. " must run exactly one widget destructor")
        end
        collect(ownerWeak, "destroyed ancestor while sibling remains alive")
        assert(f.eventCount() > 0, "survivor must keep its own chart and resize events")
        assert(survivorField.root ~= nil and survivorChart.root ~= nil)
        assert(
            call(survivorField.root, ui.Hook.ONCONTENTCHANGED, ui.InputFieldActionResult.CONTENT_CHANGE, "ok") == false
        )
        survivor:Hide()
        survivor:Show()
        assert(
            call(survivorField.root, ui.Hook.ONCONTENTCHANGED, ui.InputFieldActionResult.CONTENT_CHANGE, "again")
                == false
        )
        assert(call(survivorButton.root, ui.Hook.ONCLICK) == false)
        local oldWidth = survivor.root.width
        call(survivor.resize.handles.e, ui.Hook.ONCLICK, 2, 20)
        call(survivor.resize.handles.e, ui.Hook.ONHOLD, 32, 20)
        call(survivor.resize.handles.e, ui.Hook.ONRELEASE)
        assert(survivor.root.width > oldWidth, "surviving resize controller still changes geometry")
        survivorChart:SetData({ { id = "live", label = "Still live", value = 5 } })
        f.emit("Logic")
        assert(survivorChart:GetSnapshot().data[1].value == 5)
        assert(survivor.resize.handles.e.enabled)
        assert(f.dispatch(survivorChart.plot, ui.Hook.ONMOUSEOVER, "prettyui_chart_hover"))
        survivor:Destroy()
    end
    exercise()
    assert(table.concat(events, ",") == "survivor,survivor,survivor-click")
end)

checked("twelve independent view remounts", function(weak)
    local baseline = f.retained()
    local baselineEvents = f.eventCount()
    for iteration = 1, 12 do
        local iterationWeak = setmetatable({}, { __mode = "v" })
        local events = {}
        local function remount()
            local view = SimpleView.new(f.root(), { width = 280, height = 140 })
            if iteration % 2 == 0 then
                local quest = Components.new(ui.Layer, view.content)
                local field = controlled(quest, iterationWeak, events, "quest")
                assert(
                    call(field.root, ui.Hook.ONCONTENTCHANGED, ui.InputFieldActionResult.CONTENT_CHANGE, "search")
                        == false
                )
            else
                local field = controlled(view.content, iterationWeak, events, "empty-view")
                assert(
                    call(field.root, ui.Hook.ONCONTENTCHANGED, ui.InputFieldActionResult.CONTENT_CHANGE, "search")
                        == false
                )
                field:Destroy()
            end
            view:Destroy()
            view:Destroy()
        end
        remount()
        collect(iterationWeak, "view iteration " .. iteration)
        assert(#events == 1, "cycle must dispatch once before destruction")
        assert(f.retained() == baseline, "cycle must restore native callback baseline")
        assert(f.eventCount() == baselineEvents, "cycle must restore event baseline")
    end
    assert(weak.count == nil)
end)

checked("NIS content generations and cleanup failures", function(weak)
    local order, events = {}, {}
    local signal = f.event("ConsumerSignal")
    local function mount()
        local panel = NisPanel.new(f.root(), {
            x = 70,
            y = 70,
            width = 320,
            height = 210,
            buildContent = function(host)
                local child = controlled(host.content, weak, events, "nis-child")
                host:Subscribe(signal, payload(weak, events, "nis-event"))
                host:OnCleanup(function()
                    assert(child.root and not child.root.destroyed)
                    order[#order + 1] = "first"
                end)
                host:OnCleanup(function()
                    assert(child.root and not child.root.destroyed)
                    order[#order + 1] = "last"
                end)
                return function()
                    assert(child.root and not child.root.destroyed)
                    order[#order + 1] = "returned"
                end
            end,
        })
        local drag = panel.dragLayer
        assert(f.dispatch(drag, ui.Hook.ONCLICK, "prettyui_control"))
        panel:Hide()
        assert(table.concat(order, ",") == "returned,last,first")
        assert(f.dispatch(drag, ui.Hook.ONCLICK, "prettyui_control"))
        assert(f.eventCount() > 0)
        panel:Show()
        panel:Destroy()
        assert(table.concat(order, ",") == "returned,last,first,returned,last,first")
        assert(not f.dispatch(drag, ui.Hook.ONCLICK, "prettyui_control"))
        assert(f.eventCount() == 0)
    end
    mount()
    local function failing()
        local panel = NisPanel.new(f.root(), {
            x = 20,
            y = 20,
            buildContent = function(host)
                controlled(host.content, weak, events, "failed-content")
                host:OnCleanup(function() order[#order + 1] = "drained" end)
                host:OnCleanup(function() error("first cleanup failure") end)
                return function() error("returned cleanup failure") end
            end,
        })
        local ok, err = pcall(panel.Hide, panel)
        assert(not ok and err:find("returned cleanup failure", 1, true))
        assert(order[#order] == "drained")
        panel:Destroy()
    end
    failing()
    local function ancestorCleanup()
        local window = Window.new(f.root(), { title = "NIS owner" })
        local cleaned = false
        NisPanel.new(window.content, {
            buildContent = function(host)
                local child = controlled(host.content, weak, events, "ancestor-nis-child")
                return function()
                    assert(child.root and not child.root.destroyed, "ancestor cleanup must see live NIS children")
                    cleaned = true
                end
            end,
        })
        window:Destroy()
        assert(cleaned, "ancestor teardown runs mounted-generation cleanup")
    end
    ancestorCleanup()
    local function groupedInput()
        local source = NisPanel.new(f.root(), { x = 70, y = 70, width = 300, height = 220 })
        local target = NisPanel.new(f.root(), { x = 500, y = 70, width = 300, height = 220 })
        assert(source:DockTo(target))
        local view = source._nisTabs
        local tab
        for _, candidate in ipairs(view.tabs) do
            if candidate.member == source then
                tab = candidate
                break
            end
        end
        tab = assert(tab)
        local hit = assert(tab.hit)
        local oldVisual = tab.visual
        local click = assert(f.dispatch(hit, ui.Hook.ONCLICK, "prettyui_control"))
        view.pageDirty = true
        view:Refresh(source._nisGroup.members, source)
        assert(oldVisual.destroyed, "refresh must actually rebuild the artwork")
        assert(f.dispatch(hit, ui.Hook.ONCLICK, "prettyui_control") == click)
        local position = hit.xyGlobal
        f.pointer.x, f.pointer.y = position.x + 10, position.y + 10
        call(hit, ui.Hook.ONCLICK, 10, 10)
        assert(f.dispatch(hit, ui.Hook.ONRELEASE, "prettyui_control"), "pressed hit survives page selection")
        f.pointer.x = f.pointer.x + 8
        call(hit, ui.Hook.ONHOLD, 18, 10)
        assert(tab.retained and tab.dragOwner, "drag handoff retains the original input")
        assert(f.dispatch(hit, ui.Hook.ONRELEASE, "prettyui_control"))
        call(hit, ui.Hook.ONRELEASE, 18, 10)
        f.pointer.x, f.pointer.y = 300, 200
        source:Destroy()
        target:Destroy()
        assert(not f.dispatch(hit, ui.Hook.ONCLICK, "prettyui_control"))
    end
    groupedInput()
    assert(f.eventCount() == 0)
end)

checked("table eviction, rollback, and tooltip attachment", function(weak)
    local events = {}
    local function eviction()
        local renderedFields = {}
        local holder = Table.new(f.root(), {
            width = 260,
            height = 94,
            rowHeight = 32,
            overscan = 0,
            rows = { { value = "A" }, { value = "B" }, { value = "C" }, { value = "D" } },
            columns = {
                {
                    label = "Value",
                    key = "value",
                    width = 200,
                    render = function(cell, _, _, _, index)
                        renderedFields[index] = controlled(cell, weak, events, "row-" .. index)
                    end,
                },
            },
        })
        local first = renderedFields[1]
        assert(first and first.root)
        holder.scrollView:SetScrollPosition(90)
        assert(not first.root, "evicted non-returned direct widget destructor must run")
        holder:Destroy()
    end
    eviction()
    local function builderFailure()
        local ok, err = pcall(Table.new, f.root(), {
            width = 260,
            height = 90,
            rows = { { value = "A" } },
            columns = {
                {
                    label = "Fail",
                    key = "value",
                    render = function(cell)
                        controlled(cell, weak, events, "failed-row")
                        error("table builder original failure")
                    end,
                },
            },
        })
        assert(not ok and err:find("table builder original failure", 1, true))
    end
    builderFailure()
    local function batchFailure()
        local host = f.root()
        local ok, err = pcall(Components.withBatch, host, function()
            local native = Components.new(ui.Layer, host)
            Components.subscribe(native, ui.Hook.ONCLICK, "prettyui_control", payload(weak, events, "failed-batch"))
            controlled(native, weak, events, "failed-batch-child")
            error("batch original failure")
        end)
        assert(not ok and err:find("batch original failure", 1, true))
    end
    batchFailure()
    local function tooltipLifetime()
        local target = Components.new(ui.Layer, f.root())
        local attachment =
            Tooltip.attach(target, f.root(), "Quest hover", { onMouseOver = payload(weak, events, "hover") })
        assert(f.fire(target, ui.Hook.ONMOUSEOVER, "prettyui_tooltip", 1, 2) ~= nil)
        attachment:Show()
        local visual = attachment._parts.root
        attachment:Hide()
        assert(visual.destroyed, "lazy hide releases the native visual tree")
        assert(f.dispatch(target, ui.Hook.ONMOUSEOVER, "prettyui_tooltip"), "hide must retain target binding")
        Components.destroy(target)
        assert(not f.dispatch(target, ui.Hook.ONMOUSEOVER, "prettyui_tooltip"))
        local nativeText = Text.new(f.root(), {
            text = "Native text",
            tooltip = "Discarded attachment",
            _onScrollWheel = payload(weak, events, "native-text"),
        })
        f.fire(nativeText, ui.Hook.ONMOUSEOVER, "prettyui_tooltip", 1, 2)
        Components.destroy(nativeText)
        assert(not f.dispatch(nativeText, ui.Hook.ONMOUSEOVER, "prettyui_tooltip"))
        assert(not f.dispatch(nativeText, ui.Hook.ONSCROLLWHEEL, "prettyui_scroll_forward"))
    end
    tooltipLifetime()
end)

checked("keyed preview hook safety", function(weak)
    local events = {}
    local function exercise()
        local root = Components.new(ui.Layer, f.root())
        Components.subscribe(root, ui.Hook.ONMOUSEOVER, "unrelated", payload(weak, events, "unrelated"))
        Components.subscribe(root, ui.Hook.ONMOUSEOVER, "prettyui_control", payload(weak, events, "control"))
        Components.unsubscribe(root, ui.Hook.ONMOUSEOVER, "prettyui_control")
        Components.unsubscribe(root, ui.Hook.ONMOUSEOVER, "prettyui_control")
        Components.unsubscribe(root, ui.Hook.ONCLICK, "never-subscribed")
        assert(f.fire(root, ui.Hook.ONMOUSEOVER, "unrelated") == root)
        assert(not pcall(root.Unsubscribe, root, ui.Hook.ONMOUSEOVER))
        local original = payload(weak, events, "replaced")
        Components.subscribe(root, ui.Hook.ONCLICK, "replace", original)
        local oldDispatch = assert(f.dispatch(root, ui.Hook.ONCLICK, "replace"))
        local replacement = payload(weak, events, "replacement")
        Components.subscribe(root, ui.Hook.ONCLICK, "replace", function(...)
            replacement(...)
            return false, 42, "forwarded"
        end)
        assert(oldDispatch(root) == true, "replaced dispatch must be inert")
        local result, number, text = f.fire(root, ui.Hook.ONCLICK, "replace")
        assert(result == false and number == 42 and text == "forwarded", "dispatch preserves all return values")
        local picker = ColourPicker.new(f.root(), {})
        local newButton = SimpleButton.new
        SimpleButton.new = function(...)
            local button = newButton(...)
            Components.unsubscribe(button.root, ui.Hook.ONMOUSEOVER, "prettyui_control")
            Components.subscribe(
                button.root,
                ui.Hook.ONMOUSEOVER,
                "unrelated",
                payload(weak, events, "preview-unrelated")
            )
            return button
        end
        local opened, failure = pcall(picker.Open, picker)
        SimpleButton.new = newButton
        assert(opened, failure)
        local preview = picker.previewButton.root
        assert(not f.dispatch(preview, ui.Hook.ONCLICK, "prettyui_control"))
        assert(f.fire(preview, ui.Hook.ONMOUSEOVER, "unrelated") == preview)
        assert(f.fire(root, ui.Hook.ONMOUSEOVER, "unrelated") == root)
        picker:Destroy()
        Components.destroy(root)
    end
    exercise()
    assert(table.concat(events, ",") == "unrelated,replacement,preview-unrelated,unrelated")
end)

checked("fresh callback aliases preserve capture without native identity reads", function(weak)
    local events = {}
    local function exercise()
        local root = Components.new(ui.Layer, f.root())
        root:SetPos(10, 20)
        local scope = Lifetime.scope(root)
        local called = payload(weak, events, "hold")
        Components.subscribe(root, ui.Hook.ONHOLD, "capture", function(component, x, y, ...)
            called()
            local position = InterfaceMouse.GetPosition(component, x, y)
            assert(position.x == 113 and position.y == 224, "fresh aliases use the relocated component origin")
            assert(Lifetime.scope(component) == scope, "callback aliases resolve to the subscribed generation")
            return ...
        end)
        InterfaceMouse.BeginCapture(root)
        root:SetPos(110, 220)
        local meta = getmetatable(root)
        local nativeIndex = meta.__index
        local identityReads = 0
        meta.__index = function(component, key)
            if key == "interfaceID" or key == "staticID" or key == "categoryID" or key == "dynamicID" then
                identityReads = identityReads + 1
            end
            return nativeIndex(component, key)
        end
        local lastAlias
        local ok, failure = pcall(function()
            for _ = 1, 16 do
                lastAlias = f.alias(root)
                local result = table.pack(f.fire(lastAlias, ui.Hook.ONHOLD, "capture", 3, 4, nil, false, 42))
                assert(result.n == 3 and result[1] == nil and result[2] == false and result[3] == 42)
            end
        end)
        meta.__index = nativeIndex
        assert(ok, failure)
        assert(identityReads == 0, "fresh native callback aliases must not reread their known identity")
        InterfaceMouse.EndCapture(root)
        Components.destroy(root)
        local replacement = f.replace(root)
        Lifetime.register(replacement)
        Components.subscribe(replacement, ui.Hook.ONCLICK, "replacement", payload(weak, events, "replacement"))
        Components.destroy(lastAlias)
        assert(Lifetime.scope(lastAlias) == scope, "late callback aliases keep the original generation")
        assert(f.fire(replacement, ui.Hook.ONCLICK, "replacement") == replacement)
        Components.destroy(replacement)
    end
    exercise()
    assert(#events == 17 and events[17] == "replacement")
end)

checked("raw context aliases and replacement tokens", function(weak)
    local events = {}
    local function exercise()
        local parent = f.root()
        local raw = Components.new(ui.Layer, parent)
        local alias = f.alias(raw)
        local positionCalled = payload(weak, events, "raw-position")
        local context = Tooltip.registerContext(raw, parent, function(target)
            positionCalled(target)
            return 13, 27
        end)
        local child = controlled(raw, weak, events, "raw-child")
        child:Destroy()
        assert(Tooltip.getContext(alias) == context, "equivalent handles retain the raw positional context")
        local x, y = Tooltip.getContext(f.alias(raw)).position(alias)
        assert(x == 13 and y == 27)
        Components.destroy(raw)
        assert(not context.active and Tooltip.getContext(alias) == nil)
        local replacement = f.replace(raw)
        Lifetime.register(replacement)
        local newer = Tooltip.registerContext(replacement, parent, function() return 5, 6 end)
        Tooltip.unregisterContext(raw)
        assert(Tooltip.getContext(f.alias(replacement)) == newer, "late old-token release preserves replacement")
        Components.destroy(replacement)
        assert(not newer.active)
    end
    exercise()
    assert(table.concat(events, ",") == "raw-position")
end)

checked("optional resize visibility", function(weak)
    local events = {}
    local function exercise()
        local parent = f.root()
        local firstRoot = Components.new(ui.Layer, parent)
        firstRoot:SetPos(20, 20)
        firstRoot:SetSize(200, 120)
        local secondRoot = Components.new(ui.Layer, parent)
        secondRoot:SetPos(300, 20)
        secondRoot:SetSize(200, 120)
        local function controller(root, visible)
            return Resize.new(parent, root, {
                isVisible = visible,
                minWidth = 100,
                minHeight = 80,
                setRect = function(x, y, width, height)
                    root:SetPos(x, y)
                    root:SetSize(width, height)
                    events[#events + 1] = "resized"
                end,
            })
        end
        local first, second = controller(firstRoot), controller(secondRoot, function() return true end)
        assert(call(first.handles.e, ui.Hook.ONCLICK, 2, 20) == false)
        call(first.handles.e, ui.Hook.ONHOLD, 32, 20)
        call(first.handles.e, ui.Hook.ONRELEASE)
        assert(firstRoot.width > 200)
        second.isVisible = nil
        f.emit("Logic")
        assert(second.handles.e.enabled)
        second.isVisible = function() return false end
        f.emit("Logic")
        assert(not second.handles.e.enabled)
        assert(call(second.handles.e, ui.Hook.ONCLICK, 2, 20) == true)
        second.isVisible = nil
        f.emit("Logic")
        assert(second.handles.e.enabled)
        assert(call(second.handles.e, ui.Hook.ONCLICK, 2, 20) == false)
        call(second.handles.e, ui.Hook.ONHOLD, 22, 20)
        call(second.handles.e, ui.Hook.ONRELEASE)
        assert(secondRoot.width > 200, "second controller remains usable after shared Logic")
        first:Destroy()
        second:Destroy()
        Components.destroy(firstRoot)
        Components.destroy(secondRoot)
    end
    exercise()
    assert(#events > 0)
    assert(weak.count == nil)
end)

checked("mouse aliases and dialog parent identity", function(weak)
    local events = {}
    local function chromeCount(parent)
        local count = 0
        for _, layer in ipairs(parent.children) do
            for _, child in ipairs(layer.children) do
                if child.fill and type(child.colour) == "table" then count = count + 1 end
            end
        end
        return count
    end
    local function startCapture()
        local first = Components.new(ui.Layer, f.root())
        first:SetPos(110, 75)
        first:SetSize(240, 160)
        local second = ui.Interfaces:GetComponent(first.interfaceID, first.staticID, first.categoryID, first.dynamicID)
        local third = f.alias(first)
        assert(first == second and not rawequal(first, second))
        assert(first.parent == second.parent and not rawequal(first.parent, second.parent))
        f.pointer.x, f.pointer.y = 228, 166
        InterfaceMouse.BeginScreenCapture(first, 4, 8)
        game.options.InterfaceScale.setting = 150
        first:SetPos(0, 0)
        first:SetSize(600, 400)
        return second, third
    end
    local function exercise()
        local second, third = startCapture()
        collectgarbage("collect")
        local position = InterfaceMouse.GetPosition(second, 4, 8)
        assert(position.x == 114 and position.y == 83)
        InterfaceMouse.EndCapture(third)
        position = InterfaceMouse.GetPosition(second, 4, 8)
        assert(position.x == 4 and position.y == 8)
        game.options.InterfaceScale.setting = 100
        f.pointer.x, f.pointer.y = 300, 200
        local firstDialog = Dialog.new(f.alias(second), {
            title = "One",
            modal = true,
            actions = { { label = "Close", onClick = payload(weak, events, "dialog action") } },
        })
        assert(chromeCount(second) == 2, "one modal adds dim and blocker")
        local secondDialog = Dialog.new(third, { title = "Two", modal = true })
        assert(chromeCount(third) == 2, "alias-created modal reuses one dim and blocker")
        assert(Dialog.depth(second) == 2 and Dialog.depth(third) == 2)
        secondDialog:Destroy()
        assert(Dialog.depth(second) == 1)
        Dialog.dismissAll(third)
        assert(firstDialog.closed and firstDialog.window.root == nil)
        assert(Dialog.depth(second) == 0 and chromeCount(second) == 0)
        Components.destroy(third)
    end
    exercise()
end)

checked("reused widget IDs preserve replacement properties and hooks", function(weak)
    local function exercise()
        local events = {}
        local field = controlled(f.root(), weak, events, "stale-field")
        local oldRoot = field.root
        local dispatch = f.dispatch(oldRoot, ui.Hook.ONCONTENTCHANGED, "prettyui_control")
        local replacement = f.replace(oldRoot)
        replacement.clickthrough = true
        replacement:Subscribe(ui.Hook.ONMOUSEOVER, "prettyui_tooltip", function() return "replacement" end)

        Lifetime.register(replacement)

        assert(replacement.clickthrough, "old tooltip cleanup must preserve replacement clickthrough")
        assert(
            f.fire(replacement, ui.Hook.ONMOUSEOVER, "prettyui_tooltip") == "replacement",
            "old tooltip cleanup must preserve replacement hooks"
        )
        assert(field.root == nil and field.onChange == nil, "stale widget destructor must still complete")
        assert(dispatch(oldRoot) == true and #events == 0, "stale callbacks must be inert")
        Components.destroy(oldRoot)
        assert(not replacement.destroyed, "late stale destruction must preserve the replacement")
        replacement:Unsubscribe(ui.Hook.ONMOUSEOVER, "prettyui_tooltip")
        Components.destroy(replacement)
    end
    exercise()
end, "inert")

checked("reused parent IDs preserve replacement children", function(weak)
    local function exercise()
        local events = {}
        local root = Components.new(ui.Layer, f.root())
        local field = controlled(root, weak, events, "stale-child")
        local oldChild = field.root
        local categoryID, dynamicID = oldChild.categoryID, oldChild.dynamicID
        local dispatch = f.dispatch(oldChild, ui.Hook.ONCONTENTCHANGED, "prettyui_control")
        local replacement = f.replace(root)
        local child = ui.Layer.new(replacement, categoryID, dynamicID)
        child.clickthrough = true
        child:Subscribe(ui.Hook.ONCONTENTCHANGED, "prettyui_control", function() return "replacement" end)

        Lifetime.register(replacement)

        assert(not child.destroyed, "stale descendant cleanup must preserve replacement children")
        assert(child.clickthrough, "stale descendant cleanup must preserve replacement properties")
        assert(
            f.fire(child, ui.Hook.ONCONTENTCHANGED, "prettyui_control") == "replacement",
            "stale descendant cleanup must preserve replacement hooks"
        )
        assert(field.root == nil and field.onChange == nil, "stale descendant destructor must still complete")
        assert(dispatch(oldChild) == true and #events == 0, "stale descendant callbacks must be inert")
        Components.destroy(oldChild)
        Components.destroy(root)
        assert(not child.destroyed, "late stale destruction must preserve replacement children")
        child:Unsubscribe(ui.Hook.ONCONTENTCHANGED, "prettyui_control")
        Components.destroy(replacement)
    end
    exercise()
end, "inert")

checked("unload, reentrancy, and slot reuse", function(weak)
    local events = {}
    local function exercise()
        local parent = f.root()
        local child = Components.new(ui.Layer, parent)
        local old = f.alias(child)
        Lifetime.scope(old)
        Components.subscribe(child, ui.Hook.ONCLICK, "prettyui_control", payload(weak, events, "old-slot"))
        local retained = f.dispatch(child, ui.Hook.ONCLICK, "prettyui_control")
        InterfaceMouse.BeginCapture(child)
        local replacement = f.replace(child)
        Lifetime.register(replacement)
        Components.subscribe(replacement, ui.Hook.ONCLICK, "prettyui_control", payload(weak, events, "new-slot"))
        InterfaceMouse.BeginScreenCapture(replacement, 3, 4)
        local before = InterfaceMouse.GetPosition(replacement, 3, 4)
        replacement:SetPos(60, 40)
        Components.destroy(old)
        assert(f.fire(replacement, ui.Hook.ONCLICK, "prettyui_control") == replacement)
        assert(retained(old) == true, "retained old dispatch must be inert")
        InterfaceMouse.EndCapture(old)
        local captured = InterfaceMouse.GetPosition(replacement, 3, 4)
        assert(
            captured.x == before.x and captured.y == before.y,
            "late old capture cleanup cannot clear replacement screen capture"
        )
        InterfaceMouse.EndCapture(f.alias(replacement))
        local released = InterfaceMouse.GetPosition(replacement, 3, 4)
        assert(released.x == 63 and released.y == 44, "live alias ends the replacement capture")
        Components.destroy(replacement)
        Components.destroy(replacement)
        local window = Window.new(parent, { title = "Reentrant" })
        local field = controlled(window.content, weak, events, "reentrant-child")
        local originalDestroy = field.Destroy
        field.Destroy = function(self)
            self.Destroy = originalDestroy
            window:Destroy()
            return originalDestroy(self)
        end
        window:Destroy()
        window:Destroy()
        assert(field.root == nil, "reentrant descendant destruction must complete")
        local raw = Components.new(ui.Layer, parent)
        Components.subscribe(raw, ui.Hook.ONCLICK, "prettyui_control", payload(weak, events, "raw-destroy"))
        local rawDispatch = f.dispatch(raw, ui.Hook.ONCLICK, "prettyui_control")
        raw:Destroy()
        assert(f.dispatch(raw, ui.Hook.ONCLICK, "prettyui_control") == rawDispatch)
        Components.destroy(raw)
        assert(rawDispatch(raw) == true, "client-retained dispatch must be inert after raw native deletion")
        local unloadedField = controlled(parent, weak, events, "unloaded-field")
        local fieldRoot = unloadedField.root
        local fieldDispatch = f.dispatch(fieldRoot, ui.Hook.ONCONTENTCHANGED, "prettyui_control")
        local keybind = KeybindField.new(parent, { onChange = payload(weak, events, "unloaded-keybind") })
        local unloadedWindow = Window.new(parent, {
            title = "Unloaded owner",
            resizable = true,
            onClose = payload(weak, events, "unloaded-close"),
        })
        BarChart.new(unloadedWindow.content, { data = { { id = "unloaded", label = "Unloaded", value = 1 } } })
        assert(f.eventCount() > 0, "widgets must register Lua events before unload")
        local doomed = Components.new(ui.Layer, parent)
        Components.subscribe(doomed, ui.Hook.ONCLICK, "prettyui_control", payload(weak, events, "unloaded"))
        local dispatch = f.dispatch(doomed, ui.Hook.ONCLICK, "prettyui_control")
        local interfaceID = doomed.interfaceID
        f.unload(interfaceID)
        assert(not pcall(function() return doomed.interfaceID end), "unloaded proxies must reject all properties")
        unloadedField:Destroy()
        keybind:Destroy()
        unloadedWindow:Destroy()
        Components.destroy(doomed)
        Components.destroy(doomed)
        assert(fieldDispatch(fieldRoot, ui.InputFieldActionResult.CONTENT_CHANGE, "ignored") == true)
        assert(dispatch(doomed) == true)
        assert(f.eventCount() == 0, "unload must remove keybind's Lua event registry")
        assert(#events == 1, "only the live replacement callback ran")
    end
    exercise()
end, "inert")

print("reload_leak_test: ok")
