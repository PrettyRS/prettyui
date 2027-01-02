local Components = require("src/core/components")
local Sprites = require("src/core/sprites")

local Header = {}

local BORDER = 4
local CORNER_WIDTH = 32
local MIN_WIDTH = CORNER_WIDTH * 2
local FLOURISH_MIN_WIDTH = CORNER_WIDTH * 3

Header.SLIM_HEIGHT = 12
Header.FULL_HEIGHT = 32
Header.MIN_WIDTH = MIN_WIDTH
Header.TITLE_FONT = id.Font.CINZEL_13PT_BOLD
Header.TITLE_COLOUR = 0xF0BE79FF

local SLIM_CLOSE_SIZE = 12
local FULL_CLOSE_BACKING_SIZE = 29
local FULL_CLOSE_SIZE = 19
local FULL_CLOSE_RIGHT = 27
local FULL_CLOSE_Y = 8
local ICON_SIZE = 24
local ICON_X = 6
local ICON_Y = 4
local TITLE_X = 37
local TITLE_Y = 3
local TITLE_HEIGHT = Header.FULL_HEIGHT - BORDER - 1
local TITLE_RIGHT_PADDING = 4
local FULL_CLOSE_TITLE_RESERVE = FULL_CLOSE_BACKING_SIZE + TITLE_RIGHT_PADDING
local LOCKED_TITLE_RESERVE = BORDER + TITLE_RIGHT_PADDING
local ELLIPSIS = "..."
local BACKGROUND_PARTS = { "headerLeft", "headerRight", "headerTop", "headerFill", "headerFlourish" }

Header.ICON_SIZE = ICON_SIZE
Header.ICON_X = ICON_X
Header.ICON_Y = ICON_Y
Header.TITLE_X = TITLE_X
Header.TITLE_Y = TITLE_Y
Header.TITLE_HEIGHT = TITLE_HEIGHT
Header.FULL_CLOSE_TITLE_RESERVE = FULL_CLOSE_TITLE_RESERVE
Header.LOCKED_TITLE_RESERVE = LOCKED_TITLE_RESERVE

local function makeSprite(parent, spriteID)
    local part = Components.new(ui.Sprite, parent)
    if spriteID ~= nil then part.spriteID = spriteID end
    part.clickthrough = true
    return part
end

local function fontConfig()
    if config.Font.FromID ~= nil then
        local ok, font = pcall(function() return config.Font.FromID(Header.TITLE_FONT) end)
        if ok and font ~= nil then return font end
    end
    return config.Font.CINZEL_13PT_BOLD
end

local function measureText(font, text)
    local ok, width = pcall(function() return font:GetStringWidth(text, false) end)
    if ok and type(width) == "number" then return width end
    return nil
end

local function utf8Ends(text)
    local ends = {}
    local index, length = 1, #text
    while index <= length do
        local byte = text:byte(index)
        local step = 1
        if byte >= 0xF0 then
            step = 4
        elseif byte >= 0xE0 then
            step = 3
        elseif byte >= 0xC0 then
            step = 2
        end
        index = math.min(length + 1, index + step)
        ends[#ends + 1] = index - 1
    end
    return ends
end

local function fitTitle(text, maxWidth)
    local trimmed = tostring(text or ""):gsub("^%s+", ""):gsub("%s+$", "")
    if maxWidth <= 0 or trimmed == "" then return "" end
    local font = fontConfig()
    if font == nil then return trimmed end
    local fullWidth = measureText(font, trimmed)
    if fullWidth == nil or fullWidth <= maxWidth then return trimmed end
    local ellipsisWidth = measureText(font, ELLIPSIS)
    if ellipsisWidth == nil or ellipsisWidth > maxWidth then return "" end

    local ends = utf8Ends(trimmed)
    local lo, hi, best = 1, #ends, 0
    while lo <= hi do
        local mid = (lo + hi) // 2
        local prefix = trimmed:sub(1, ends[mid]):gsub("%s+$", "")
        local width = measureText(font, prefix .. ELLIPSIS)
        if prefix ~= "" and width ~= nil and width <= maxWidth then
            best, lo = mid, mid + 1
        else
            hi = mid - 1
        end
    end
    if best == 0 then return "" end
    return trimmed:sub(1, ends[best]):gsub("%s+$", "") .. ELLIPSIS
end

Header.fitTitle = fitTitle

local function headerSprites(slim, ghost)
    local art = Sprites.NIS_PANEL
    if slim then
        if ghost then
            return art.ghostHeaderLeft, art.ghostHeaderTop, art.ghostHeaderFill, art.ghostHeaderRight, nil
        end
        return art.headerLeft, art.headerTop, art.headerFill, art.headerRight, nil
    end
    if ghost then
        return art.fullGhostHeaderLeft,
            art.fullGhostHeaderTop,
            art.fullGhostHeaderFill,
            art.fullGhostHeaderRight,
            art.fullGhostHeaderFlourish
    end
    return art.fullHeaderLeft, art.fullHeaderTop, art.fullHeaderFill, art.fullHeaderRight, art.fullHeaderFlourish
end

local function syncCloseSprite(panel)
    local art = Sprites.NIS_PANEL
    local slim = panel:_IsSlimHeader()
    local hovered = panel._closeHovered == true
    if slim then
        panel.closeSprite.spriteID = hovered and art.closeOver or art.close
    else
        panel.closeSprite.spriteID = hovered and art.fullCloseOver or art.fullClose
    end
end

function Header.height(panel)
    if not panel:_IsHeaderVisible() then return 0 end
    return panel:_IsSlimHeader() and Header.SLIM_HEIGHT or Header.FULL_HEIGHT
end

function Header.dragWidth(panel)
    local closeReserve = panel:_IsSlimHeader() and SLIM_CLOSE_SIZE or FULL_CLOSE_BACKING_SIZE
    return math.max(0, panel.root.width - closeReserve)
end

function Header.build(panel)
    local art = Sprites.NIS_PANEL
    local root = panel.root

    panel.headerLeft = makeSprite(root, art.headerLeft)
    panel.headerLeft:SetSize(CORNER_WIDTH, Header.SLIM_HEIGHT)
    panel.headerRight = makeSprite(root, art.headerRight)
    panel.headerRight:SetPos(-CORNER_WIDTH, 0, 1.0)
    panel.headerRight:SetSize(CORNER_WIDTH, Header.SLIM_HEIGHT)
    panel.headerTop = makeSprite(root, art.headerTop)
    panel.headerTop:SetPos(CORNER_WIDTH, 0)
    panel.headerTop:SetSize(-MIN_WIDTH, BORDER, 1.0)
    panel.headerTop.isTiling = true
    panel.headerFill = makeSprite(root, art.headerFill)
    panel.headerFill:SetPos(CORNER_WIDTH, BORDER)
    panel.headerFill:SetSize(-MIN_WIDTH, Header.SLIM_HEIGHT - BORDER, 1.0)
    panel.headerFill.isTiling = true
    panel.headerFlourish = makeSprite(root, art.fullHeaderFlourish)
    panel.headerFlourish:SetPos(-CORNER_WIDTH * 2, BORDER, 1.0)
    panel.headerFlourish:SetSize(CORNER_WIDTH, Header.FULL_HEIGHT - BORDER)
    Components.setHidden(panel.headerFlourish, true)

    panel.headerIcon = Components.new(ui.Sprite, root)
    panel.headerIcon:SetPos(ICON_X, ICON_Y)
    panel.headerIcon:SetSize(ICON_SIZE, ICON_SIZE)
    panel.headerIcon.clickthrough = true
    panel.headerIcon.sprite = panel.tabIcon or art.defaultIcon
    panel._headerIconSource = panel.tabIcon or art.defaultIcon
    Components.setHidden(panel.headerIcon, true)

    panel.headerTitle = Components.new(ui.Text, root)
    panel.headerTitle:SetPos(TITLE_X, TITLE_Y)
    panel.headerTitle:SetSize(0, TITLE_HEIGHT)
    panel.headerTitle.clickthrough = true
    panel.headerTitle.font = Header.TITLE_FONT
    panel.headerTitle.rgba = Header.TITLE_COLOUR
    panel.headerTitle.isShadowed = true
    panel.headerTitle.alignHorizontal = ui.AlignMode.TOPLEFT
    panel.headerTitle.alignVertical = ui.AlignMode.CENTRE
    panel.headerTitle.maxLines = 1
    panel.headerTitle.content = ""
    Components.setHidden(panel.headerTitle, true)

    panel.closeBacking = makeSprite(root, art.closeBacking)
    panel.closeBacking:SetPos(-FULL_CLOSE_BACKING_SIZE, 0, 1.0)
    panel.closeBacking:SetSize(FULL_CLOSE_BACKING_SIZE, FULL_CLOSE_BACKING_SIZE)
    Components.setHidden(panel.closeBacking, true)

    panel.closeButton = Components.new(ui.Layer, root)
    panel.closeButton:SetPos(-SLIM_CLOSE_SIZE, 0, 1.0)
    panel.closeButton:SetSize(SLIM_CLOSE_SIZE, SLIM_CLOSE_SIZE)
    panel.closeButton.clickthrough = false
    panel.closeSprite = makeSprite(panel.closeButton, art.close)
    panel.closeSprite:SetSize(SLIM_CLOSE_SIZE, SLIM_CLOSE_SIZE)
    panel._closeHovered = false

    Components.subscribe(panel.closeButton, ui.Hook.ONMOUSEOVER, "prettyui_control", function()
        panel._closeHovered = true
        syncCloseSprite(panel)
    end)
    Components.subscribe(panel.closeButton, ui.Hook.ONMOUSELEAVE, "prettyui_control", function()
        panel._closeHovered = false
        syncCloseSprite(panel)
    end)
    Components.subscribe(panel.closeButton, ui.Hook.ONCLICK, "prettyui_control", function()
        panel:Close()
        return false
    end)
    panel.closeButton:MoveToFront()
end

function Header.setAlpha(panel, alpha)
    for _, key in ipairs(BACKGROUND_PARTS) do
        panel[key].alpha = alpha
    end
    panel.closeBacking.alpha = alpha
end

local function hideAll(panel)
    panel._closeHovered = false
    for _, key in ipairs(BACKGROUND_PARTS) do
        Components.setHidden(panel[key], true)
    end
    Components.setHidden(panel.headerIcon, true)
    Components.setHidden(panel.headerTitle, true)
    Components.setHidden(panel.closeBacking, true)
    Components.setHidden(panel.closeButton, true)
    panel.closeButton.enabled = false
end

local function syncBackground(panel, slim, ghost, width, grouped)
    local left, top, fill, right, flourish = headerSprites(slim, ghost)
    local height = slim and Header.SLIM_HEIGHT or Header.FULL_HEIGHT
    local showFlourish = not slim and width >= FLOURISH_MIN_WIDTH
    local fillInset = showFlourish and FLOURISH_MIN_WIDTH or MIN_WIDTH
    local showTop = width > MIN_WIDTH
    local showFill = width > fillInset

    panel.headerLeft.spriteID = left
    panel.headerTop.spriteID = top
    panel.headerFill.spriteID = fill
    panel.headerRight.spriteID = right
    if flourish ~= nil then panel.headerFlourish.spriteID = flourish end

    if panel._headerHeightApplied ~= height or panel._headerFillInsetApplied ~= fillInset then
        panel._headerHeightApplied = height
        panel._headerFillInsetApplied = fillInset
        panel.headerLeft:SetSize(CORNER_WIDTH, height)
        panel.headerRight:SetSize(CORNER_WIDTH, height)
        panel.headerFill:SetSize(-fillInset, height - BORDER, 1.0)
    end

    for _, key in ipairs(BACKGROUND_PARTS) do
        panel[key].clickthrough = not grouped
    end

    Components.setHidden(panel.headerLeft, false)
    Components.setHidden(panel.headerRight, false)
    Components.setHidden(panel.headerTop, not showTop)
    Components.setHidden(panel.headerFill, not showFill)
    Components.setHidden(panel.headerFlourish, not showFlourish)
    return showTop, showFill, showFlourish
end

local function syncFullContent(panel, slim, closeVisible, width)
    if slim then
        Components.setHidden(panel.headerIcon, true)
        Components.setHidden(panel.headerTitle, true)
        return false
    end

    local icon = panel.tabIcon or Sprites.NIS_PANEL.defaultIcon
    if panel._headerIconSource ~= icon then
        panel.headerIcon.sprite = icon
        panel._headerIconSource = icon
    end
    panel.headerIcon.alpha = 1
    Components.setHidden(panel.headerIcon, false)

    local rightReserve = closeVisible and FULL_CLOSE_TITLE_RESERVE or LOCKED_TITLE_RESERVE
    local titleWidth = math.max(0, width - TITLE_X - rightReserve)
    local rawTitle = panel.title or panel.tabText or "Panel"
    if panel._headerTitleRaw ~= rawTitle or panel._headerTitleWidth ~= titleWidth then
        panel._headerTitleRaw = rawTitle
        panel._headerTitleWidth = titleWidth
        panel._headerTitleFitted = fitTitle(rawTitle, titleWidth)
        if titleWidth > 0 then panel.headerTitle:SetSize(titleWidth, TITLE_HEIGHT) end
    end
    local fitted = panel._headerTitleFitted or ""
    local showTitle = fitted ~= ""
    Components.setHidden(panel.headerTitle, not showTitle)
    if showTitle then
        panel.headerTitle.content = fitted
        panel.headerTitle.rgba = Header.TITLE_COLOUR
    end
    return showTitle
end

local function syncClose(panel, slim, closeVisible)
    if not closeVisible then
        panel._closeHovered = false
        Components.setHidden(panel.closeBacking, true)
        Components.setHidden(panel.closeButton, true)
        panel.closeButton.enabled = false
        return false
    end
    local showBacking = not slim
    Components.setHidden(panel.closeBacking, not showBacking)
    Components.setHidden(panel.closeButton, false)
    panel.closeButton.enabled = true
    if panel._closeSlimApplied ~= slim then
        panel._closeSlimApplied = slim
        if slim then
            panel.closeButton:SetPos(-SLIM_CLOSE_SIZE, 0, 1.0)
            panel.closeButton:SetSize(SLIM_CLOSE_SIZE, SLIM_CLOSE_SIZE)
            panel.closeSprite:SetSize(SLIM_CLOSE_SIZE, SLIM_CLOSE_SIZE)
        else
            panel.closeButton:SetPos(-FULL_CLOSE_RIGHT, FULL_CLOSE_Y, 1.0)
            panel.closeButton:SetSize(FULL_CLOSE_SIZE, FULL_CLOSE_SIZE)
            panel.closeSprite:SetSize(FULL_CLOSE_SIZE, FULL_CLOSE_SIZE)
        end
    end
    syncCloseSprite(panel)
    return showBacking
end

function Header.sync(panel)
    local visible = panel:_IsHeaderVisible() and panel.root.hidden ~= true
    if not visible then
        hideAll(panel)
        return
    end
    local slim = panel:_IsSlimHeader()
    local ghost = panel:_IsGhostHeader()
    local closeVisible = not panel.locked
    local width = panel.root.width
    local showTop, showFill, showFlourish = syncBackground(panel, slim, ghost, width, panel._nisGroup ~= nil)
    local showTitle = syncFullContent(panel, slim, closeVisible, width)
    local showBacking = syncClose(panel, slim, closeVisible)

    if showTop then panel.headerTop:MoveToFront() end
    if showFill then panel.headerFill:MoveToFront() end
    if showFlourish then panel.headerFlourish:MoveToFront() end
    panel.headerLeft:MoveToFront()
    panel.headerRight:MoveToFront()
    if not slim then panel.headerIcon:MoveToFront() end
    if showTitle then panel.headerTitle:MoveToFront() end
    if showBacking then panel.closeBacking:MoveToFront() end
    if closeVisible then panel.closeButton:MoveToFront() end
end

return Header
