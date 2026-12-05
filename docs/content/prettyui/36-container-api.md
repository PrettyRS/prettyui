---
title: "Container"
weight: 36
---

{{% doc-section %}}

## Container {#container-api}

An invisible host that groups components and lays them out top to bottom or left to right. It draws nothing itself.

{{< signature >}}
Container.new(parent, options)
{{< /signature >}}

```lua
local row = page:AddContainer({ direction = "row", grow = 1 })

local left = row:AddContainer({ width = 250 })
left:AddList({ grow = 1, entries = presets })
left:AddTextField({ placeholder = "Search items..." })
left:AddSimpleButton("Add", add)

local right = row:AddContainer({ grow = 1 })
right:AddTable({ grow = 1, fillWidth = true, columns = columns, rows = rows })

page:AddSimpleButton("Load", load)
page:AddText("Ready")
```

{{% api-grid compact="true" %}}

{{% api-card %}}

### Options

`direction`
: **"column"** stacks children top to bottom, like a window or a tab page does.
  **"row"** lays them out left to right. Defaults to **"column"**.

`gap`
: Space between children. Defaults to **8**. Text keeps its own spacing.

`width`, `height`
: A fixed size, or the minimum size when `grow` is set. Without `width` a container
  fills the width of its host. Without `height` it is as tall as its content.

`grow`
: Takes a share of the host's spare space. See [shared options](#shared-options).

Flow options
: `marginTop`, `marginBottom`, `x`, `y` and the other [shared options](#shared-options)
  place the container like any other component.

{{% /api-card %}}

{{% api-card %}}

### Content and control

`Add…` methods
: A container accepts every **Add…** method a window has, including **AddContainer**.

`SetHidden(hidden)`
: Hides or shows the container and everything in it. A hidden container keeps its space.

`RefreshLayout()`
: Lays the container's content out again.

`Destroy()`
: Destroys the container and every component added to it.

{{% /api-card %}}

{{% /api-grid %}}

### Rows

In a container with `direction = "row"`:

- Each child gets its own `width` first.
- The width left over is shared by weight between children with `grow` and children
  that fill the width by default, such as lists, text fields, tabs and containers.
- When the children do not fit, nothing shrinks below its own width.
- The row is as tall as its tallest child, unless the row has `grow` or a larger `height`.
- Lists, tables, tabs and containers in the row are stretched to the row's height, so
  a component with `grow` inside them can fill it.

### Nesting

Containers are normal hosts, so they nest. A column inside a row inside a page is the
usual way to build a side-by-side layout. They are also useful with no layout change,
to hide or destroy a group of components together.

### Overflow

A container never scrolls. When its content needs more room it gets taller, and the
window, panel, view or tab page it sits in scrolls instead.

{{% note %}}

Use the host's **AddContainer** helper so the container is bound to its content
layout. A directly constructed **Container.new** without a flow owner does not take
part in its parent's layout.

{{% /note %}}

{{% /doc-section %}}
