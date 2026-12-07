local Fixture = require("tests/nis_fixture")

Fixture.run("RibbonButton preserves icons, input state and safe teardown", function(f)
    config.Cursor.CURSOR_OPEN = { id = 7 }
    local RibbonButton = require("src/ribbon_button")
    local clicks, callbackStates = 0, {}
    local resource = Plugin.resources.image
    local button = RibbonButton.new(f.parent, resource, function(owner)
        clicks = clicks + 1
        callbackStates[#callbackStates + 1] = owner.active
    end, { tooltip = "Open panel" })
    f.expect(button.icon.runtimeSprite.resource, resource, "resource icon is retained")
    f.fire(button.root, ui.Hook.ONCLICK)
    f.expect(clicks, 1, "enabled button invokes callback")
    f.expect(button.active, true, "first click activates button")
    f.fire(button.root, ui.Hook.ONCLICK)
    f.expect(clicks, 2, "second click invokes callback")
    f.expect(button.active, false, "second click deactivates button")
    f.expect(callbackStates[1], true, "first callback observes active state")
    f.expect(callbackStates[2], false, "second callback observes inactive state")
    button:SetIcon(9001)
    f.expect(button.icon.spriteID, 9001, "numeric icon setter is retained")
    assert(button.tooltip, "tooltip is attached")
    local root = button.root
    button:Destroy()
    f.expect(root.destroyed, true, "destroy removes loaded button components")
    f.expect(button.tooltip, nil, "destroy releases tooltip attachment")
    button:Destroy()

    local disabledCalls = 0
    local disabled = RibbonButton.new(f.parent, 9002, function() disabledCalls = disabledCalls + 1 end, {
        disabled = true,
        tooltip = "Unavailable",
    })
    f.expect(disabled.root.enabled, false, "disabled button rejects input")
    f.expect(disabled.root.subscriptions[ui.Hook.ONCLICK], nil, "disabled button owns no click callback")
    f.expect(disabledCalls, 0, "disabled button never invokes its action")
    local interfaceID = disabled.interfaceID
    f.Interfaces.unload(interfaceID)
    disabled:Destroy()
    f.expect(disabled.root, nil, "destroy after interface unload clears retained handles")
end)

print("ribbon_button_test: icons, input and teardown passed")
