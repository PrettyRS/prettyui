local Window = require("src/window")
local Components = require("src/core/components")
local DragFeedback = require("src/core/drag_feedback")

local Frame = {}
local borderSequence = 0

local DECORATION_FIELDS = {
    "background",
    "leftBorder",
    "rightBorder",
    "bottomBorder",
    "bottomLeft",
    "bottomRight",
    "titleLeft",
    "titleCentreLeft",
    "titleCentre",
    "titleCentreRight",
    "titleRight",
    "topBorder",
    "topLeft",
    "topRight",
}

function Frame.new(parent, options)
    options = options or {}
    local frameOptions = {}
    for key, value in pairs(options) do
        frameOptions[key] = value
    end
    if frameOptions.hideCloseButton == nil then frameOptions.hideCloseButton = true end
    if frameOptions.hideTitle == true and frameOptions.title == nil then frameOptions.title = "" end

    local frame = Window.new(parent, frameOptions)
    frame.isFrame = true

    if options.hideTitle == true then
        if frame.titleText then Components.setHidden(frame.titleText, true) end
        frame.title = nil
    end

    for _, key in ipairs(DECORATION_FIELDS) do
        if frame[key] then Components.setHidden(frame[key], true) end
    end

    if frame.titleDrag then
        local dragWidth = frame.hideCloseButton and frame.root.width or frame.root.width - 34
        frame.titleDrag:SetSize(dragWidth, 32)
    end

    frame.contentWidth = frame.root.width
    local top = frame.title and 32 or 0
    frame._scroll.root:SetPos(0, top)
    frame._scroll.root:SetSize(0, -top, 1.0, 1.0)
    frame._scroll:Refresh()

    if frame.title and frame.titleDrag then
        frame.dragAreaIndicator = Components.new(ui.Rectangle, frame.parent)
        frame.dragAreaIndicator.fill = true
        frame.dragAreaIndicator.outlineThickness = 1
        frame.dragAreaIndicator.rgba = options.dragAreaRgba or 0xC0C0C040
        frame.dragAreaIndicator.clickthrough = true
        frame.dragAreaIndicator:SetPos(frame.root.x, frame.root.y)
        frame.dragAreaIndicator:SetSize(frame.hideCloseButton and frame.root.width or frame.root.width - 34, 32)
    end

    if options.resizable == true then
        frame.resizeOutline = DragFeedback.newPosition(frame.parent, frame.root)
    end

    if frame.resizeOutline or frame.dragAreaIndicator then
        borderSequence = borderSequence + 1
        local eventID = "prettyui_frame_indicators_" .. borderSequence
        local function updateBorder()
            local hidden = frame.locked or frame.root.hidden == true
            if frame.resizeOutline then
                frame.resizeOutline:Update()
                Components.setHidden(frame.resizeOutline.active, hidden)
            end
            if frame.dragAreaIndicator then
                local x, y = frame.root.x, frame.root.y
                if frame.dragAreaIndicator.x ~= x or frame.dragAreaIndicator.y ~= y then
                    frame.dragAreaIndicator:SetPos(x, y)
                end
                local width = frame.hideCloseButton and frame.root.width or frame.root.width - 34
                if frame.dragAreaIndicator.width ~= width or frame.dragAreaIndicator.height ~= 32 then
                    frame.dragAreaIndicator:SetSize(width, 32)
                end
                Components.setHidden(frame.dragAreaIndicator, hidden)
            end
        end
        Event.Logic.Subscribe(eventID, updateBorder)
        frame.indicatorEventID = eventID

        local destroy = frame.Destroy
        function frame:Destroy()
            if self.indicatorEventID then
                Event.Logic.Unsubscribe(self.indicatorEventID)
                self.indicatorEventID = nil
            end
            if self.resizeOutline then
                self.resizeOutline:Destroy()
                self.resizeOutline = nil
            end
            if self.dragAreaIndicator then
                if ui.Interfaces:GetInterface(self.dragAreaIndicator.interfaceID) ~= nil then
                    self.dragAreaIndicator:Destroy()
                end
                self.dragAreaIndicator = nil
            end
            return destroy(self)
        end

        updateBorder()
    end

    return frame
end

return Frame
