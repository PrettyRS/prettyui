---
title: "NisPanel"
weight: 6
---

{{% doc-section %}}

## NisPanel {#nis-panel-api}

A draggable, resizable panel that follows the player's interface lock and
background transparency settings. Both interface modes support floating panels
and PrettyUI tab groups. Native-window docking is available only in Modern.

```lua
-- toggleButton is a plugin-owned RibbonButton; see the complete ContentLayer example below.
local panel = prettyui.NisPanel.new({
    id = "my-plugin:encounter",
    active = false,
    toggleButton = toggleButton,
    x = 80,
    y = 80,
    width = 300,
    height = 180,
    tabIcon = id.Sprite.CHILD_TAB_ICON_NOTES,
    tabText = "Encounter",
    buildContent = function(view)
        view:AddTitle("Encounter")
        view:AddText("No active encounter.")
    end,
})

-- During plugin shutdown:
panel:Destroy()
```

{{% api-grid compact="true" %}}

{{% api-card %}}

### Construction

{{< signature compact="true" >}}
NisPanel.new(options?)
NisPanel.new(parent, options?)
{{< /signature >}}

The default parent is `TOPLEVEL_V2__GAME_AREA`, which must be available before
construction. Pass an explicit parent for a custom mount.

`id`
: Stable, globally unique ID, such as **"my-plugin:encounter"**. Saves enabled
  state, bounds, tab membership, order, and selection across sessions. Omit for
  a transient panel. Duplicate live IDs are rejected.

`dockTo`
: Another panel's **id** as the initial docking target; it may be created later.
  Requires **id**. Saved layouts override initial position, size, anchors, and
  **dockTo**.

`active`
: Starts enabled by default. Set false when the plugin owns the opening control.
  Saved enabled state overrides this default.
`toggleButton`
: The plugin-owned **RibbonButton** that opens and closes this panel. Every
  NisPanel should have one. Use **SetToggleButton** when a native layer remount
  replaces the button.


`categoryID`
: Defaults to **"auto"**. See [Component IDs](#component-ids).

`x`, `y`, `xAnchor`, `yAnchor`
: Initial parent-relative position and optional proportional anchors.
  Each omitted axis starts at 80 units, clamped to the available parent space,
  when the panel is first shown. Saved Classic and Modern positions are independent.
`width`, `height`
: Optional dimensions in interface units. Defaults to **300 × 400**.

`minWidth`, `minHeight`, `maxWidth`, `maxHeight`
: Limits for resizing and **SetSize**. Minimums default to **64 × 21**;
  maximums are optional.

`tabIcon`
: A loaded **Plugin.resources** image or a built-in
  **id.Sprite** ID such as **id.Sprite.CHILD_TAB_ICON_NOTES**. This describes panel tabs only.
`tabText`
: Hover text for panel tabs. Defaults to **"Panel"**.

`buildContent(panel)`
: Builds content when the page becomes selected. Use **panel:Add…** helpers or
  **panel.content**. May return a cleanup function; see Content lifecycle below.

`onBoundsChange(panel, x, y, width, height)`
: Called after committed bounds changes, in parent-relative interface units.
  Identified panels save placement automatically.

`onClose(panel)`
: Called by **Close()** after deactivation, before optional destruction.

`destroyOnClose`
: Destroy instead of hide when true. Defaults to false.

{{% /api-card %}}

{{% api-card %}}

### Content lifecycle

Create controls inside **buildContent**, not after construction. Switching tabs
or hiding the panel releases its content. Selecting it again calls
**buildContent** and restores its scroll position. Resizing, locking, and UI-mode
changes do not rebuild content.

Keep persistent values in plugin state: control handles are invalid after
cleanup. The returned cleanup function runs first, then **OnCleanup** callbacks
and managed unsubscriptions in reverse registration order, before controls are
destroyed. Cleanup also runs on **Destroy()** or a failed build.

`Subscribe(event, callback)`
: Subscribes to a native event, such as **Event.Logic**, while content is mounted.
  Automatically unsubscribes on cleanup; no key is needed. Use plugin-owned
  subscriptions for updates that must continue while the panel is closed.

`OnCleanup(callback)`
: Registers mount-scoped cleanup. Call this and **Subscribe** only inside
  **buildContent** or while content is mounted.

`AddText`, `AddTitle`, `Add…`
: Shared [layout and flow helpers](#layout-and-scale).

`content`, `viewport`
: Content parent and clipped viewport; nil while unmounted. Use **content** as
  the parent for custom controls, including in Classic Interface.

`scrollable`, `scrollStep`, `contentHeight`
: Shared [scrolling options](#scrolling-api). Scrolling defaults to true with
  a step of **32**; managed content is measured automatically.

`SetScrollable(value)`, `SetScrollPosition(y)`, `ScrollBy(delta)`,
`ScrollToChild(child, topOffset)`, `SetContentHeight(height)`
: Shared [scrolling methods](#scrolling-api).

`scrollbarVisible`, `scrollY`, `contentHeight`, `contentWidth`
: Scrollbar visibility, current scroll position, and measured content dimensions.

`layout`, `textLayout`
: Shared flow configuration; **textLayout** is an alias for **layout**.

`rowBackgroundColours`, `rowBackgroundColors`, `rowBackgroundEdgeToEdge`
: Shared [row background options](#row-backgrounds).

`RefreshRowBackgrounds()`
: Rebuilds row backgrounds after content or layout changes.

`tooltip`, `SetTooltip(value)`
: Set or replace the panel's [tooltip](#tooltip-api). Pass nil to remove it.

{{% /api-card %}}

{{% api-card %}}

### Docking and visibility

While unlocked, drag panels together to group them, drag tabs to reorder, or
drag a tab out to detach it. In Modern, native docking requires a direct mount
on `TOPLEVEL_V2__GAME_AREA` and a compatible native tab band or window header.
Classic uses floating panels and PrettyUI-only groups. Switching to Classic
temporarily detaches native-docked panels; returning to Modern restores their
compatible saved native membership. Only the selected page builds content.

If when enabled a standalone panel is covering more than half of another `NisPanel`, it will dock to it.

Saved Modern native membership restores when its compatible host becomes available;
until then, the panel remains standalone. Docked content can draw above
overlapping native windows rather than following native window occlusion.

`DockTo(target)`
: Joins and selects a panel group. Both panels must be visible, unlocked, on the
  same parent, with target dimensions satisfying every member's size limits.
  Group minimum height is **49**.
  For existing groups, pass their active panels to merge them. In Modern, also
  accepts a compatible native frame component or packed frame component ID.
  Returns false when docking or native layout editing is unavailable. Use **dockTo** for startup defaults.

`Undock()`
: Detaches and saves the panel as standalone. Native docking restores its
  previous standalone bounds; PrettyUI groups retain their current bounds.

`SelectTab()`
: Selects this panel's PrettyUI or native tab.

`SetSize(width, height)`
: Resizes the floating panel or its PrettyUI group within configured limits.
  Native-docked dimensions remain owned by the native host.

`SetActive(active)`, `IsActive()`
: Sets or reads enabled state, independently of tab selection. Disabling
  releases content and removes the tab but remembers placement. Enabling
  restores placement and selects the panel, including while locked.

`Show()`
: Enables, selects, and raises the panel.

`Hide()`
: Equivalent to **SetActive(false)**; does not call **onClose**.

`Close()`
: Deactivates, calls **onClose**, then optionally destroys the panel.
  Also used by the floating close button while unlocked.

`Destroy()`
: Cleans up content and removes the panel without forgetting saved state. Call
  during plugin shutdown. **Hide()** and **Close()** preserve a reusable shell
  unless **destroyOnClose** is true. There is no automatic reopening button.

`SetToggleButton(button)`
: Associates a live **RibbonButton**, keeps its active artwork synchronized with
  **Show**, **Hide**, and **Close**, and replaces any prior association.

{{% /api-card %}}

{{% /api-grid %}}

### Plugin-owned reopening controls {#panel-reopening}

In Classic Interface, one 18-unit lock control directly below the native
world-map control toggles the same global movement lock as PrettyUI's SettingsLayer
checkbox. It affects all PrettyUI windows and panels without changing the
client's native lock. The global control remains reachable while locked; locked
NisPanels hide their headers in both interface modes. The control is hidden in Modern.

Plugins own panel visibility controls. A native ContentLayer is one suitable
location. Enable it in `plugin.json`:

```json
{
  "hasRibbonIcon": true
}
```

Mount and remount only the plugin-owned view. Construct the panel lazily after
`GAME_AREA` exists. Associate its launcher during construction, then re-associate
the replacement button whenever the native layer remounts:

```lua
local contentView
local panel
local toggleButton

local function ensurePanel()
    if panel then return panel, false end
    local gameArea = ui.Interfaces:GetComponent(id.Component.TOPLEVEL_V2__GAME_AREA)
    if not gameArea then return nil, false end
    panel = prettyui.NisPanel.new(gameArea, {
        id = "my-plugin:encounter",
        active = false,
        destroyOnClose = false,
        toggleButton = toggleButton,
        tabIcon = id.Sprite.CHILD_TAB_ICON_NOTES,
        tabText = "Encounter",
        buildContent = function(view)
            view:AddTitle("Encounter")
        end,
    })
    return panel, true
end

local function togglePanel()
    local current, created = ensurePanel()
    if not current then
        toggleButton:SetActive(false)
    elseif created or not current:IsActive() then
        current:Show()
    else
        current:Hide()
    end
end

Event.ContentLayerReady.Subscribe("my-plugin-content", function(event)
    if contentView then contentView:Destroy() end
    contentView = prettyui.SimpleView.new(event.component, {
        width = 0,
        height = 0,
        widthAnchor = 1,
        heightAnchor = 1,
    })
    toggleButton = contentView:AddRibbonButton(
        id.Sprite.CHILD_TAB_ICON_NOTES,
        togglePanel,
        { tooltip = "Toggle encounter panel" }
    )
    if panel then panel:SetToggleButton(toggleButton) end
end)

function PluginShutdown()
    Event.ContentLayerReady.Unsubscribe("my-plugin-content")
    if contentView then
        contentView:Destroy()
        contentView = nil
        toggleButton = nil
    end
    if panel then
        panel:Destroy()
        panel = nil
    end
end
```

`SettingsLayerReady` with `hasSettingsIcon` is the equivalent native mounting
alternative when a consumer wants its visibility controls in its own settings
page. It is not another shared PrettyUI surface. Do not show or toggle a panel
merely because its native layer was presented, and do not install a permanent
shortcut or global key listener on a consumer's behalf.

{{% /doc-section %}}
