local TextField = require("src/text_field")
local KeybindField = require("src/keybind_field")
local BuffBar = require("src/buff_bar")
local TimeGraph = require("src/time_graph")
local BarChart = require("src/bar_chart")
local Histogram = require("src/histogram")
local Dialog = require("src/dialog")
local Confirm = require("src/confirm")
local SelectionButtons = require("src/selection_button")
local PrettyMiniMenu = require("src/minimenu")
local OverheadBar = require("src/overhead_bar")
local CategoryGroups = require("src/core/category_groups")
local Components = require("src/core/components")
local NisNative = require("src/nis/native")
local WorldMap = require("src/core/world_map")
local NativeInterfaceSettings = require("src/core/native_interface_settings")
local Settings = require("src/settings")
local ClassicLock = require("src/nis/classic_lock")

local resources = Plugin.resources
TextField.SetDefaultSprite(resources and (resources.input_default or resources["input_default.png"]))

local PrettyUI = {
    AchievementPopup = require("src/achievement_popup"),
    AnchoredTooltip = require("src/anchored_tooltip"),
    BarChart = BarChart,
    BuildCategoryGroup = CategoryGroups.build,
    NewComponent = Components.new,
    RefreshComponentIDs = Components.refresh,
    WithCategoryBatch = CategoryGroups.withBatch,
    BigSpinner = require("src/big_spinner"),
    CheckboxButton = SelectionButtons.CheckboxButton,
    ColourPicker = require("src/colour_picker"),
    ComboBox = require("src/combo_box"),
    CollapseButton = require("src/collapse_button"),
    Confirm = Confirm,
    Dialog = Dialog,
    Divider = require("src/divider"),
    FancyButton = require("src/fancy_button"),
    Histogram = Histogram,
    TimeGraph = TimeGraph,
    ItemSlot = require("src/item_slot"),
    IsClassicUI = NativeInterfaceSettings.isClassicUI,
    ItemGrid = require("src/item_grid"),
    KeybindField = KeybindField,
    List = require("src/list"),
    MiniMenu = PrettyMiniMenu,
    NisPanel = require("src/nis_panel"),
    Panel = require("src/panel"),
    OverheadBar = OverheadBar,
    Sprites = require("src/core/sprites"),
    RibbonButton = require("src/ribbon_button"),
    RadioButton = SelectionButtons.RadioButton,
    SimpleButton = require("src/simple_button"),
    Slider = require("src/slider"),
    Sprite = require("src/sprite"),
    SpriteButton = require("src/sprite_button"),
    Spinner = require("src/spinner"),
    Tabs = require("src/tabs"),
    Table = require("src/table"),
    Text = require("src/text"),
    TextField = TextField,
    Tooltip = require("src/tooltip"),
    Window = require("src/window"),
    SimpleView = require("src/simple_view"),
    BuffBar = BuffBar,
}

PrettyUI.version = "1.4.0"

PrettyMiniMenu.Start()
Settings.load()
Event.SettingsLayerReady.Subscribe("prettyui_settings", Settings.mount)
WorldMap.start(true)
ClassicLock.start()

function PluginShutdown()
    Event.SettingsLayerReady.Unsubscribe("prettyui_settings")
    Settings.unmount()
    ClassicLock.shutdown()
    NisNative.shutdown()
    KeybindField.Shutdown()
    PrettyMiniMenu.Shutdown()
    Dialog.Shutdown()
    BuffBar.Shutdown()
    TimeGraph.Shutdown()
    BarChart.Shutdown()
    Histogram.Shutdown()
    OverheadBar.Shutdown()
    WorldMap.shutdown()
end

return PrettyUI
