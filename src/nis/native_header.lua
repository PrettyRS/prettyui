-- Replaces a docked native window's non-slim header icon and title when a
-- PrettyUI NisPanel tab is active, without covering the native header artwork
-- or close button.
local Components = require("src/core/components")
local NativeInterfaceSettings = require("src/core/native_interface_settings")
local Sprites = require("src/core/sprites")
local Header = require("src/nis/header")

local NativeHeader = {}

local BACKGROUND_SPRITE_NAMES = {
    "RS3_CHILD_HEADER_CORNER_LEFT",
    "RS3_CHILD_HEADER_CORNER_RIGHT",
    "RS3_CHILD_HEADER_RIGHT_FLOURISH",
    "RS3_CHILD_TOP_TILE",
    "RS3_CHILD_HEADER_TILE",
    "RS3_CHILD_COMPACT_HEADER_CORNER_LEFT",
    "RS3_CHILD_COMPACT_TOP_TILE",
    "RS3_CHILD_COMPACT_HEADER_TILE",
    "RS3_CHILD_COMPACT_HEADER_CORNER_RIGHT",
    "RS3_CHILD_HEADER_GHOST_CORNER_LEFT",
    "RS3_CHILD_HEADER_GHOST_CORNER_RIGHT",
    "RS3_CHILD_HEADER_GHOST_RIGHT_FLOURISH",
    "RS3_CHILD_TOP_GHOST_TILE",
    "RS3_CHILD_HEADER_GHOST_TILE",
    "RS3_GHOST_COMPACT_HEADER_CORNER_LEFT",
    "RS3_GHOST_COMPACT_TOP_TILE",
    "RS3_GHOST_COMPACT_HEADER_TILE",
    "RS3_GHOST_COMPACT_HEADER_CORNER_RIGHT",
    "RS3_CHILD_CONTENT_HEADER_CORNER",
    "RS3_CHILD_CONTENT_HEADER_TILE",
    "RS3_CHILD_CONTENT_CORNER_FLOURISH",
    "RS3_CHILD_FRAME_SIDE",
    "RS3_CHILD_FRAME_BOTTOM_CORNER",
    "RS3_CHILD_FRAME_BOTTOM_TILE",
    "RS3_CHILD_CONTENT_TILE",
    "RS3_CHILD_CLOSE_BUTTON_BACKING",
    "RS3_CHILD_CLOSE_BUTTON",
    "RS3_CHILD_CLOSE_BUTTON_OVER",
    "RS3_CHILD_COMPACT_CLOSE_BUTTON",
    "RS3_CHILD_COMPACT_CLOSE_BUTTON_OVER",
    "RS3_CHILD_TAB_BUFFER_SIDE",
    "RS3_CHILD_TAB_BUFFER_TILE",
    "RS3_CHILD_TAB_BAR_CORNER",
    "RS3_CHILD_TAB_BAR_TILE",
    "RS3_LEGACY_CHILD_HEADER_CORNER_LEFT",
    "RS3_LEGACY_CHILD_HEADER_CORNER_RIGHT",
    "RS3_LEGACY_CHILD_HEADER_RIGHT_FLOURISH",
    "RS3_LEGACY_CHILD_TOP_TILE",
    "RS3_LEGACY_CHILD_HEADER_TILE",
    "RS3_LEGACY_CHILD_COMPACT_HEADER_CORNER_LEFT",
    "RS3_LEGACY_CHILD_COMPACT_TOP_TILE",
    "RS3_LEGACY_CHILD_COMPACT_HEADER_TILE",
    "RS3_LEGACY_CHILD_COMPACT_HEADER_CORNER_RIGHT",
    "RS3_LEGACY_CHILD_HEADER_GHOST_CORNER_LEFT",
    "RS3_LEGACY_CHILD_HEADER_GHOST_CORNER_RIGHT",
    "RS3_LEGACY_CHILD_HEADER_GHOST_RIGHT_FLOURISH",
    "RS3_LEGACY_CHILD_TOP_GHOST_TILE",
    "RS3_LEGACY_CHILD_HEADER_GHOST_TILE",
    "RS3_LEGACY_GHOST_COMPACT_HEADER_CORNER_LEFT",
    "RS3_LEGACY_GHOST_COMPACT_TOP_TILE",
    "RS3_LEGACY_GHOST_COMPACT_HEADER_TILE",
    "RS3_LEGACY_GHOST_COMPACT_HEADER_CORNER_RIGHT",
    "RS3_LEGACY_CHILD_CLOSE_BUTTON_BACKING",
}

local BACKGROUND_SPRITES = {}
for _, name in ipairs(BACKGROUND_SPRITE_NAMES) do
    local ok, value = pcall(function() return id.Sprite[name] end)
    if ok and type(value) == "number" then BACKGROUND_SPRITES[value] = true end
end

local function isLabel(child)
    if ui.ComponentType and ui.ComponentType.LABEL ~= nil then
        return child.type == ui.ComponentType.LABEL
    end
    return child.kind == "text" or type(child.content) == "string" and child.font ~= nil
end

local function isLayer(child)
    if ui.ComponentType and ui.ComponentType.LAYER ~= nil then
        return child.type == ui.ComponentType.LAYER
    end
    return child.kind == "layer"
end

local function isHeaderIcon(Host, child, frameWidth)
    local sid = Host.spriteID(child)
    if sid == nil or BACKGROUND_SPRITES[sid] or child.isTiling == true then return false end
    local x, y = child.x or 0, child.y or 0
    local w, h = child.width or 0, child.height or 0
    return x >= -8
        and x < math.min(40, math.max(0, frameWidth - 36))
        and y >= -8
        and y < Header.FULL_HEIGHT
        and w > 0
        and w <= 36
        and h > 0
        and h <= 36
end

local function isHeaderTitle(child)
    if not isLabel(child) then return false end
    local y = child.y or 0
    return y >= -8 and y < Header.FULL_HEIGHT
end

local function collectContainer(Host, container, frameWidth, found, recurse)
    if not container or not container.IterateDynamicComponents then return end
    container:IterateDynamicComponents(function(child)
        if not Host.same(child.parent, container) then return false end
        -- Client-hidden components stay untouched, while components hidden by Lua
        -- also report visible == false and must remain matched so they stay hidden.
        if child.visible == false and child.hidden ~= true then return false end
        if isHeaderTitle(child) or isHeaderIcon(Host, child, frameWidth) then
            local key = Host.identity(child)
            if key then found[key] = child end
        elseif recurse and isLayer(child) and (child.y or 0) < Header.FULL_HEIGHT then
            collectContainer(Host, child, frameWidth, found, false)
        end
        return false
    end)
end

local function scanNativeHeader(Host, host)
    local found = {}
    local width = host.frame and host.frame.width or 0
    collectContainer(Host, host.border, width, found, true)
    collectContainer(Host, host.background, width, found, true)
    collectContainer(Host, host.frame, width, found, false)
    return found
end

local function headerState(Host, group, host)
    local panel = group.active
    if not panel then return nil end
    if NativeInterfaceSettings.isSlimHeaders() then return nil end
    local locked = NativeInterfaceSettings.isNativeEditingLocked()
    if locked and NativeInterfaceSettings.isHideTitleOnLock() then return nil end
    local band = Host.tabBand(host)
    if not band or (band.y or 0) < Header.FULL_HEIGHT then return nil end
    return panel, locked, band.y
end

local function ensureOverlay(host)
    if host.headerIcon then return end
    local icon = Components.new(ui.Sprite, host.chrome, { _categoryPolicy = "auto" })
    icon:SetPos(Header.ICON_X, Header.ICON_Y)
    icon:SetSize(Header.ICON_SIZE, Header.ICON_SIZE)
    icon.clickthrough = true
    Components.setHidden(icon, true)
    host.headerIcon = icon

    local title = Components.new(ui.Text, host.chrome, { _categoryPolicy = "auto" })
    title:SetPos(Header.TITLE_X, Header.TITLE_Y)
    title:SetSize(0, Header.TITLE_HEIGHT)
    title.clickthrough = true
    title.font = Header.TITLE_FONT
    title.rgba = Header.TITLE_COLOUR
    title.isShadowed = true
    title.alignHorizontal = ui.AlignMode.TOPLEFT
    title.alignVertical = ui.AlignMode.CENTRE
    title.maxLines = 1
    title.content = ""
    Components.setHidden(title, true)
    host.headerTitle = title
end

local function hideOverlay(host)
    if host.headerIcon then Components.setHidden(host.headerIcon, true) end
    if host.headerTitle then Components.setHidden(host.headerTitle, true) end
    host.nativeHeaderState = nil
end

function NativeHeader.restore(Host, group, host)
    local hidden = host.headerHidden
    if hidden then
        for key, saved in pairs(hidden) do
            if saved.changed and Host.live(group) and Host.identity(saved.component) == key then
                Components.setHidden(saved.component, false)
            end
            hidden[key] = nil
        end
    end
    hideOverlay(host)
end

function NativeHeader.destroy(Host, group, host)
    NativeHeader.restore(Host, group, host)
    if host.headerIcon then
        Components.destroy(host.headerIcon, host.chromeInterfaceID)
        host.headerIcon = nil
    end
    if host.headerTitle then
        Components.destroy(host.headerTitle, host.chromeInterfaceID)
        host.headerTitle = nil
    end
    host.headerIconSource = nil
    host.headerTitleRaw = nil
    host.headerTitleWidth = nil
    host.headerTitleFitted = nil
    host.headerHidden = nil
end

local function syncConcealed(Host, group, host)
    local current = scanNativeHeader(Host, host)
    local hidden = host.headerHidden or {}
    host.headerHidden = hidden
    for key, saved in pairs(hidden) do
        if current[key] == nil then
            if saved.changed and Host.live(group) and Host.identity(saved.component) == key then
                Components.setHidden(saved.component, false)
            end
            hidden[key] = nil
        end
    end
    for key, child in pairs(current) do
        local saved = hidden[key]
        if saved then
            saved.component = child
            if not child.hidden then Components.setHidden(child, true) end
        elseif not child.hidden then
            hidden[key] = { component = child, key = key, changed = true }
            Components.setHidden(child, true)
        end
    end
end

local function syncOverlay(host, panel, locked)
    ensureOverlay(host)
    local icon = panel.tabIcon or Sprites.NIS_PANEL.defaultIcon
    if host.headerIconSource ~= icon then
        host.headerIcon.sprite = icon
        host.headerIconSource = icon
    end
    if host.headerIcon.alpha ~= 1 then host.headerIcon.alpha = 1 end
    local iconWasHidden = host.headerIcon.hidden == true
    if iconWasHidden then Components.setHidden(host.headerIcon, false) end

    local rightReserve = locked and Header.LOCKED_TITLE_RESERVE or Header.FULL_CLOSE_TITLE_RESERVE
    local titleWidth = math.max(0, (host.frame.width or 0) - Header.TITLE_X - rightReserve)
    local rawTitle = panel.title or panel.tabText or "Panel"
    if host.headerTitleRaw ~= rawTitle or host.headerTitleWidth ~= titleWidth then
        host.headerTitleRaw = rawTitle
        host.headerTitleWidth = titleWidth
        host.headerTitleFitted = Header.fitTitle(rawTitle, titleWidth)
        if titleWidth > 0 then host.headerTitle:SetSize(titleWidth, Header.TITLE_HEIGHT) end
    end
    local fitted = host.headerTitleFitted or ""
    local showTitle = fitted ~= ""
    local titleWasHidden = host.headerTitle.hidden == true
    if titleWasHidden == showTitle then Components.setHidden(host.headerTitle, not showTitle) end
    if showTitle then
        if host.headerTitle.content ~= fitted then host.headerTitle.content = fitted end
        if host.headerTitle.rgba ~= Header.TITLE_COLOUR then host.headerTitle.rgba = Header.TITLE_COLOUR end
    end
    if iconWasHidden then host.headerIcon:MoveToFront() end
    if showTitle and titleWasHidden then host.headerTitle:MoveToFront() end
end

function NativeHeader.align(Host, group, host, show)
    if not show then
        NativeHeader.restore(Host, group, host)
        return
    end
    local panel, locked, bandY = headerState(Host, group, host)
    if not panel then
        NativeHeader.restore(Host, group, host)
        return
    end
    syncConcealed(Host, group, host)
    syncOverlay(host, panel, locked)
    local state = host.nativeHeaderState or {}
    state.panel = panel
    state.locked = locked
    state.bandY = bandY
    state.width = host.frame.width
    state.icon = panel.tabIcon or Sprites.NIS_PANEL.defaultIcon
    state.title = panel.title or panel.tabText or "Panel"
    host.nativeHeaderState = state
end

function NativeHeader.changed(Host, group, host)
    local panel, locked, bandY = headerState(Host, group, host)
    local state = host.nativeHeaderState
    if not panel then return state ~= nil end
    if
        not state
        or state.panel ~= panel
        or state.locked ~= locked
        or state.bandY ~= bandY
        or state.width ~= host.frame.width
        or state.icon ~= (panel.tabIcon or Sprites.NIS_PANEL.defaultIcon)
        or state.title ~= (panel.title or panel.tabText or "Panel")
    then
        return true
    end
    if host.headerHidden then
        for _, saved in pairs(host.headerHidden) do
            if not saved.component.hidden then return true end
        end
    end
    return false
end

return NativeHeader
