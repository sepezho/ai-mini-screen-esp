# AI Screen

AI Screen puts Claude Code, OpenAI Codex, and supported local T3 Code activity on a small USB display. Hover over the display icon in the macOS menu bar for controls. Click to keep the panel open while you work. Move away to dismiss an unpinned panel, or press Escape to close it.

![Agent roster and other views rendered by the ESP32 firmware](Tests/Firmware/Goldens/overview.png)

[View Claude Code and Codex animations](Tests/Firmware/Goldens/motion.gif) · [USB connection diagram](docs/overview.svg)

[AI.txt](AI.txt) is the operator and maintainer guide. It covers setup, display presets, AI Canvas, local activity and usage inputs, firmware and USB contracts, hardware profiles, and how to extend and test the project.

## Install

1. On macOS 14 or later with Xcode or its Command Line Tools, run `./build.sh`. Move `dist/AI Screen.app` to Applications and launch it. The universal bundle is ad-hoc signed.
2. Connect a compatible ESP32 display using a USB-C data cable. Close serial monitors and other display daemons on that Mac before connecting. The app mirrors the selected view to all compatible displays.
3. In **Agent hooks**, install hooks for the tools you use. Restart the corresponding CLI. For Codex, open `/hooks` and review and trust the installed commands. Use a Codex version that supports lifecycle hooks.
4. Turn on **Open at login** in the menu bar panel if desired.

## Screen orientation

Click **Rotate 90° clockwise** in the menu bar panel. The entire display turns one quarter turn and saves the angle on the board. Rectangular layouts reflow to the new dimensions. Update older firmware once to enable the control.

## Supported hardware

The original target is the Waveshare ESP32-C6-LCD-1.3, an ESP32-C6FH4 board with an integrated 1.3-inch 240 × 240 IPS panel, ST7789V2 controller, and 4 MB flash. Use a USB data cable and the board's native ESP USB port.

| Board and display | ESP chip | LCD controller | Layout pixels |
| --- | --- | --- | ---: |
| [Waveshare ESP32-C6-LCD-1.3](https://docs.waveshare.com/ESP32-C6-LCD-1.3) | ESP32-C6FH4 | ST7789 | 240 × 240 |
| [Waveshare ESP32-C6-LCD-1.47](https://docs.waveshare.com/ESP32-C6-LCD-1.47) | ESP32-C6FH4 | ST7789 | 172 × 320 |
| [Waveshare ESP32-C6-LCD-1.54](https://docs.waveshare.com/ESP32-C6-Touch-LCD-1.54) | ESP32-C6 | ST7789 | 240 × 240 |
| [Waveshare ESP32-C6-Touch-LCD-1.54](https://docs.waveshare.com/ESP32-C6-Touch-LCD-1.54) | ESP32-C6 | ST7789 | 240 × 240 |
| [Waveshare ESP32-S3-LCD-1.47](https://www.waveshare.com/wiki/ESP32-S3-LCD-1.47) | ESP32-S3R8 | ST7789 | 172 × 320 |
| [Waveshare ESP32-S3-LCD-1.47B](https://docs.waveshare.com/ESP32-S3-LCD-1.47B) | ESP32-S3R8 | ST7789 | 172 × 320 |
| [Waveshare ESP32-S3-LCD-1.69 V1](https://docs.waveshare.com/ESP32-S3-LCD-1.69) | ESP32-S3R8 | ST7789V2 | 240 × 280 |
| [Waveshare ESP32-S3-Touch-LCD-1.69](https://docs.waveshare.com/ESP32-S3-Touch-LCD-1.69) | ESP32-S3R8 | ST7789V2 | 240 × 280 |
| [ESP32-S3-DevKitC-1 + Waveshare 1.14-inch LCD Module](https://www.waveshare.com/wiki/1.14inch_LCD_Module) | ESP32-S3 | ST7789VW | 240 × 135 |
| [ESP32-S3-DevKitC-1 + Waveshare 2-inch LCD Module](https://www.waveshare.com/wiki/2inch_LCD_Module) | ESP32-S3 | ST7789VW | 320 × 240 |

All ten profiles passed compilation and renderer tests across five display geometries. Physical USB testing covers the original Waveshare ESP32-C6-LCD-1.3. Use the S3-LCD-1.69 profile on the non-touch **V1** revision. Touch boards use the Mac menu for controls. The two external modules use landscape layouts.

### External LCD wiring

The final two profiles pair an Espressif ESP32-S3-DevKitC-1 with the exact Waveshare SPI LCD module in the table. Connect the Mac to the DevKit's native ESP32-S3 USB port. Wire the LCD as shown below. [Espressif DevKitC-1 hardware guide](https://docs.espressif.com/projects/esp-dev-kits/en/latest/esp32s3/esp32-s3-devkitc-1/)

| LCD signal | ESP32-S3-DevKitC-1 |
| --- | --- |
| VCC | 3V3 |
| GND | GND |
| CLK / SCLK | GPIO6 |
| DIN / MOSI | GPIO7 |
| CS | GPIO5 |
| DC | GPIO4 |
| RST | GPIO8 |
| BL | GPIO15 |

### Identification and installation

AI Screen probes native Espressif USB serial at 115200 baud. Current firmware identifies the board profile and its screen dimensions at connection, and adapts the layout to the panel. Compatible screens mirror the selected content, each at its own display size. Earlier AI Screen firmware and 240 × 240 DashUni firmware receive compatible legacy packets. The per-provider subagent indicators require current firmware.

For a first install, choose the exact model printed on the board or its packaging. USB enumeration identifies the Espressif serial interface. The installed firmware supplies the panel model and dimensions.

1. Install Arduino CLI in `/opt/homebrew/bin` or `/usr/local/bin`, Espressif's Arduino ESP32 core 3.3.x, Adafruit GFX 1.12.6 or later, and the Adafruit ST7735 and ST7789 library.

   ```sh
   arduino-cli core update-index --additional-urls https://espressif.github.io/arduino-esp32/package_esp32_index.json
   arduino-cli core install esp32:esp32 --additional-urls https://espressif.github.io/arduino-esp32/package_esp32_index.json
   arduino-cli lib install "Adafruit GFX Library" "Adafruit ST7735 and ST7789 Library"
   ```

2. Connect the board and close any serial monitor. In the menu bar panel, choose the port under **Firmware** and select its board model. Confirm that the label matches. Uploading overwrites the firmware on that device.
3. Keep the board connected until it reboots. Firmware shows its standby view until it receives the first update from the app.

For a command-line installation, compile and upload `Firmware/AIScreen` using the exact FQBN and build flags in [the board manifest](Firmware/boards.json). See **Firmware build and upload** in [AI.txt](AI.txt) for the commands.

## Display

- **Activity** lists observed Claude Code and OpenAI Codex sessions with short English captions. **Compact** is a text-first roster. **Counts** shows provider totals without the roster. Turn on **Subagent counts** for the smaller gray number for each provider. The subtotals count live child sessions within the provider totals.
- **Limits** shows the remaining percentages for observed provider quota windows. **Token usage** summarizes recent local token records by model. **Clock** shows local time. **Message** shows a note of up to 104 ASCII characters.
- Open **Screen setup** to check the views you want. Pick a fixed view, or turn on **Carousel** and choose **All screens** for every view or **Selected** for the checked views. Set the time per view from 3 to 300 seconds. **Animation** controls the provider artwork.
- Waiting and working agents appear first in the roster. Attention and completion can take over a fixed clock or message view. The carousel keeps its timing. Approvals and answers stay in the agent's terminal.
- Hooks provide the session counts. End events remove sessions immediately, and sessions with no hook activity for 15 minutes expire.

Use this command to send text from a local agent or shell while the app is running.

```sh
'/Applications/AI Screen.app/Contents/MacOS/AIScreen' --message 'Build finished. Please review.'
```

## AI Canvas

AI Canvas lets a local agent put text, shapes, or images on the ESP display. Select **AI Canvas** under **Display mode**. To include it in a **Selected** carousel, enable it in **Screen setup**. Use canvas-capable firmware. Scenes persist on this Mac until replaced or cleared. The app redraws a stored scene for the current screen geometry and rotation.

Click **Copy Skill Install Prompt** and paste it into Claude Code or Codex. The agent runs the bundled installer for its own profile, then verifies the skill and the managed profile instructions. The installer also configures local activity hooks. Start a new session and review the Codex hooks in `/hooks` if prompted. The profile tells new sessions to use [`ai-screen`](Resources/ai-screen/SKILL.md) on task start, milestones, approval waits or blockers, and completion. Copy a fresh prompt after moving the app. Existing custom skills and unmarked instructions are preserved. [Claude Code user instructions](https://code.claude.com/docs/en/memory), [Codex user instructions](https://developers.openai.com/codex/guides/agents-md).

When AI Canvas is visible, observed local hook or T3 Code activity can draw a simple status card without a model call. A scene sent during the active turn takes priority. When the automatic card ends, the most recently saved scene resumes. Agent-authored updates require an agent that can load the profile or explicitly invoke the local CLI or MCP tool.

A terminal can send a scene directly.

```sh
app='/Applications/AI Screen.app/Contents/MacOS/AIScreen'
"$app" --canvas show <<'JSON'
{"background":"#101827","elements":[{"type":"text","x":80,"y":90,"width":840,"height":280,"text":"Build passed","size":110,"color":"#F1F5F9","bold":true,"align":"center"}]}
JSON
"$app" --canvas status
```

To expose AI Canvas as a local stdio MCP server, register the installed app with the CLI you use. Adjust the executable path if needed. [Claude Code MCP](https://code.claude.com/docs/en/mcp), [Codex MCP](https://developers.openai.com/codex/mcp).

```sh
claude mcp add --transport stdio --scope user ai-screen -- "$app" --mcp
codex mcp add ai-screen -- "$app" --mcp
```

See **AI Canvas** in [AI.txt](AI.txt) for the scene fields and tool arguments.

## Integrations and data

Claude Code and Codex CLI notify the app via their local command hooks. The app has no network client or authentication flow. The hook reads the event from stdin and records a hash of the session identifier, provider, timestamp, and a fixed English activity caption derived locally from the hook event. Subagent IDs are hashed in the same way. Prompts, transcripts, paths, credentials and tool arguments are excluded. A local message is stored only when explicitly sent.

The private inbox lives in `~/Library/Application Support/AI Screen/Inbox` and is drained by the app. Session state and message text are held in memory after delivery. macOS preferences store only display choices. The repository uses an allowlist to exclude build products and local data. To disconnect a CLI, use **Remove** in the app and restart the CLI before uninstalling. For a CLI launched with `CLAUDE_CONFIG_DIR` or `CODEX_HOME`, launch the app executable from that same environment to configure that profile.

AI Screen detects supported local T3 Code activity through read-only runtime records and attributes each run to its provider. Other local tools can submit normalized JSON through `--agent-event`. Limits and token totals use local provider records and quota feeds. See [Claude usage limits](https://support.claude.com/en/articles/11647753-how-do-usage-and-length-limits-work) and [Codex usage allowances](https://help.openai.com/en/articles/20001516-managing-usage-with-gpt-6-astra-in-work-and-codex) for plan details. Supported hook events and trust options are documented by [Claude Code](https://code.claude.com/docs/en/hooks) and [Codex](https://developers.openai.com/codex/hooks).

## Verification

- `Tests/Mac/canvas.sh` checks Canvas rendering, scene validation, and CLI and MCP round trips in an isolated store.
- `Tests/Mac/screenshot.sh` exercises menu bar launch, hover, click and dismissal, then captures native light and dark views in `dist/screenshots`. Run it from a logged-in macOS desktop.
- `Tests/Mac/integration.sh` checks hook setup, event mapping, carousel timing, and local runtime inputs with temporary profiles. Run with `--usb` to check an attached display using a synthetic frame. Quit the running panel before testing its serial port.
- `python3 Tests/Mac/harnesses.py` runs the installed Codex and Claude CLIs against a localhost fixture. `Tests/Mac/t3-status.sh` exercises the T3 SQLite adapter with synthetic local state.
- `python3 Tests/Firmware/compile_profiles.py --output-dir /tmp/ai-screen-builds` builds the hardware profiles. `python3 Tests/Firmware/screenshots.py --gfx /path/to/Adafruit_GFX_Library` compares screen captures and animation baselines. It runs the production sketch and Adafruit GFX on the host. Install Pillow and use Adafruit GFX 1.12.6 for matching baselines.

The pixel animations are drawn in firmware and reference the [Claude Code terminal mascot](https://github.com/anthropics/claude-code) and the [built-in OpenAI Codex companion](https://github.com/openai/codex/blob/main/codex-rs/tui/src/pets/catalog.rs).

Created by [sepezho.com](https://sepezho.com).
