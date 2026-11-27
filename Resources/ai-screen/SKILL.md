---
name: ai-screen
description: Publish local task progress or draw a custom scene on the AI Screen ESP display. Use on task start, meaningful milestones, blockers or approval waits, and completion when the always-on AI Screen profile is installed. Also use for explicit AI Canvas requests.
---

<!-- Managed by AI Screen -->

## Task updates

Send a brief status when work starts, changes meaningfully, awaits approval or input, becomes blocked, or finishes. A routine scene has a short heading and one helpful line. Use the fixed lightweight JSON below and change the copy locally. Keep updates event-driven and local. Avoid raw prompts, credentials, private paths, and logs. The task coordinator owns the shared display. Any delegated layout worker returns scene JSON to the coordinator.

For a requested complex design, choose the cheapest available subagent or model only when this harness exposes explicit model selection and the current request authorizes the delegation. Pass only the scene requirements. If that path is unavailable, compose the layout locally. Use the same local path for simple updates, without delegation.

Use `show_canvas` with `{"scene": <scene>}` when a local MCP connection is already available. Otherwise send one scene object on stdin to the bundled executable. Continue the user's work if the local display is unreachable.

```sh
@@AI_SCREEN_APP@@ --canvas show <<'JSON'
{"background":"#101827","elements":[{"type":"text","x":70,"y":120,"width":860,"height":310,"text":"Started","size":120,"color":"#F1F5F9","bold":true},{"type":"text","x":70,"y":470,"width":860,"height":350,"text":"Checking the display app","size":75,"color":"#BFD1EC"}]}
JSON
```

Use `canvas_status` or `--canvas status` to check the saved scene when needed. It appears when the app and display are connected and **AI Canvas** is visible. The scene stays on this Mac until replaced or cleared. Use `clear_canvas` or `--canvas clear` when the user asks to remove it.

## Custom scene schema

Use up to 48 `elements` and an optional `background` color. Draw order follows array order. Coordinates run from 0 to 1000 with the origin at the top left. Box width and height run from 1 to 1000. Colors use `#RRGGBB`. A scene can occupy at most 768 KiB.

| `type` | Fields |
| --- | --- |
| `text` | `x`, `y`, `width`, `height`, `text` (1–4096 UTF-8 bytes), `size` (20–350 per 1000 units of the display's short side), `color`, `bold` (boolean), `align` (`left`, `center`, or `right`). Text wraps and clips to its box. |
| `rect` | `x`, `y`, `width`, `height`, `color`. |
| `line` | `x`, `y`, `x2`, `y2`, `color`, `stroke` (1–100). |
| `circle` | `x`, `y` (center), `radius` (1–500), `color`. |
| `image` | `x`, `y`, `width`, `height`, `data` (bare base64 from a local PNG or JPEG, up to 350 KiB and 1600 × 1600 pixels). The image fits inside its box. |

Keep text short and margins generous for small LCDs. A schema error leaves the saved scene intact. Correct the rejected field or simplify the scene before retrying. If the executable moved, reinstall the skill using the app's new install prompt.
