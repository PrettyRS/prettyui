local Components = require("src/core/components")
local Wheel = {}

local HOOK_ID = "prettyui_scroll_forward"
local resolveScroll

function Wheel.setScrollResolver(resolver)
    resolveScroll = resolver
end

function Wheel.findScroll(component)
    if component == nil or resolveScroll == nil then return nil end
    return resolveScroll(component)
end

function Wheel.bind(component, options)
    if component == nil then return end
    local handler = options and options._onScrollWheel
    if handler == nil and resolveScroll ~= nil then
        local scroll = resolveScroll(component)
        handler = scroll and scroll._onScrollWheel or nil
    end
    if handler == nil then return end
    Components.subscribe(component, ui.Hook.ONSCROLLWHEEL, HOOK_ID, handler)
end

return Wheel
