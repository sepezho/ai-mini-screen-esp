---
name: ai-screen
description: Draw, update, inspect, or clear a scene on the connected AI Screen ESP display. Use when the user asks to put text, images, charts, or graphics on AI Canvas.
---

<!-- Managed by AI Screen -->

## Send a scene

1. Build the scene using the schema below. Call `show_canvas` with `{"scene": <scene>}` when MCP is available. Otherwise run the local command below with the scene on stdin.
2. Use `canvas_status` or `--canvas status` to confirm the saved scene. The LCD draws it when AI Screen is running, a display is connected, and **AI Canvas** is visible.
3. Use `clear_canvas` or `--canvas clear` when the user asks to remove the scene. Otherwise it stays on this Mac until replaced.

```sh
@@AI_SCREEN_APP@@ --canvas show <<'JSON'
{"background":"#101827","elements":[{"type":"text","x":80,"y":210,"width":840,"height":290,"text":"Build passed","size":110,"color":"#F1F5F9","bold":true,"align":"center"},{"type":"line","x":260,"y":650,"x2":740,"y2":650,"color":"#22C55E","stroke":18}]}
JSON
```

## Scene schema

Use up to 48 `elements` and an optional `background` color. Draw order follows array order. Coordinates run from 0 to 1000 with the origin at the top left. Box width and height run from 1 to 1000. Colors use `#RRGGBB`. A scene can occupy at most 768 KiB.

| `type` | Fields |
| --- | --- |
| `text` | `x`, `y`, `width`, `height`, `text` (1–4096 UTF-8 bytes), `size` (20–350 per 1000 units of the display's short side), `color`, `bold` (boolean), `align` (`left`, `center`, or `right`). Text wraps and clips to its box. |
| `rect` | `x`, `y`, `width`, `height`, `color`. |
| `line` | `x`, `y`, `x2`, `y2`, `color`, `stroke` (1–100). |
| `circle` | `x`, `y` (center), `radius` (1–500), `color`. |
| `image` | `x`, `y`, `width`, `height`, `data` (bare base64 from PNG or JPEG, up to 350 KiB and 1600 × 1600 pixels). The image fits inside its box. Limit it to 350 KiB and 1600 × 1600 pixels. |

Use short text, strong contrast, and generous margins for small LCDs. Keep image files small and compose text and simple graphics as vectors. The app renders the scene for the connected panel and redraws it when display settings or its carousel view change.

A schema error leaves the saved scene intact. Correct the rejected field or simplify the scene, then retry. If status confirms a scene and the LCD shows another view, select **AI Canvas** or include it in the carousel. If the command path is stale, reinstall the skill from the relocated app.
