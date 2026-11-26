# AI Screen

AI Screen puts Claude Code and Codex CLI activity on a small USB display. Hover over the display icon in the macOS menu bar for controls. Click to keep the panel open while you work. Move away to dismiss an unpinned panel, or press Escape to close it.

![Eight views rendered by the ESP32 firmware](Tests/Firmware/Goldens/overview.png)

[View the animated pixel scenes](Tests/Firmware/Goldens/motion.gif) · [USB connection diagram](docs/overview.svg)

## Install

1. On macOS 14 or later with Xcode or its Command Line Tools, run `./build.sh`. Move `dist/AI Screen.app` to Applications and launch it. The universal bundle is ad-hoc signed.
2. Connect a compatible ESP32 display using a USB-C data cable. Close serial monitors and other display daemons on that Mac before connecting. The app mirrors the selected view to all compatible displays.
3. In **Agent hooks**, install hooks for the tools you use. Restart the corresponding CLI. For Codex, open `/hooks` and review and trust the installed commands. Use a Codex version that supports lifecycle hooks.
4. Turn on **Open at login** in the menu bar panel if desired.

## Hardware

The target board is the [Waveshare ESP32-C6-LCD-1.3](https://docs.waveshare.com/ESP32-C6-LCD-1.3). It uses a single-core RISC-V ESP32-C6FH4 at up to 160 MHz, 4 MB flash, and a 240 × 240 ST7789V2 IPS screen.

Existing 240 × 240 DashUni firmware is compatible. AI Screen enumerates native Espressif USB serial ports and sends `WHOAMI` at 115200 baud. A board must answer the handshake before it receives any status data. AI Screen firmware answers `ROLE=aiscreen` and renders its own dashboard from compact state updates. Existing DashUni firmware answers `ROLE=uni` and receives compatible drawing commands. The app reconnects after unplugging.

For a new board, or to upgrade from DashUni to the native dashboard, install the firmware from the app:

1. Install Arduino CLI in `/opt/homebrew/bin` or `/usr/local/bin`. Install Espressif's Arduino ESP32 core 3.3.x and the Adafruit libraries:
   ```sh
   arduino-cli core update-index --additional-urls https://espressif.github.io/arduino-esp32/package_esp32_index.json
   arduino-cli core install esp32:esp32 --additional-urls https://espressif.github.io/arduino-esp32/package_esp32_index.json
   arduino-cli lib install "Adafruit GFX Library" "Adafruit ST7735 and ST7789 Library"
   ```
2. After connecting an unrecognized ESP, the menu bar panel offers to install firmware. You can also choose a USB port from the **Firmware** menu in the panel. Confirm the exact board model before proceeding. ESP USB identification does not include the LCD model. The app compiles and uploads the bundled sketch, then reconnects automatically.
3. Keep the board connected during installation. The new firmware displays a standby screen until the app reconnects.

### Manual firmware installation

1. Install Arduino IDE or Arduino CLI, Espressif's Arduino ESP32 core 3.3.x, and the Adafruit GFX and ST7735/ST7789 libraries.
2. Open `Firmware/AIScreen/AIScreen.ino`, select **ESP32C6 Dev Module**, enable **USB CDC On Boot**, and upload to the correct USB port. In Arduino CLI, the board identifier is `esp32:esp32:esp32c6:CDCOnBoot=cdc`. Uploading replaces the current firmware.
3. Close the uploader and reconnect the board. The firmware displays a standby screen until AI Screen sends a frame.

## Display

The ESP32 renders the pixel landscapes, mascot, and typography. Compact USB packets carry state and text, and the firmware updates only the animated region between state changes.

- **Activity** shows the most recent working agent and tool name when available. **Counts** breaks down recent hook activity by provider.
- **Clock** shows local time. **Message** shows text entered in AI Screen or passed from an agent's shell. The ESP font supports up to 104 ASCII characters per message. Other characters render as question marks.
- Attention and approval notices override the selected view until a later hook clears the state or it expires. A completed turn briefly animates the mascot. Approvals and answers remain in the agent's terminal.
- Counts include observed sessions and subagents with activity within a 15-minute window. They can lag actual processes when a CLI exits without delivering an end event.

Send text from a local agent or shell while the app is running:

```sh
'/Applications/AI Screen.app/Contents/MacOS/AIScreen' --message 'Build finished. Please review.'
```

## Integrations and data

Claude Code and Codex CLI notify the app via their local command hooks. The app has no network client or authentication flow. The hook reads the event from stdin and records a hash of the session identifier, provider, normalized status, tool name where available, and timestamp. Subagent IDs are hashed in the same way. Prompts, transcripts, paths, credentials and tool arguments are excluded. A local message is stored only when explicitly sent.

The private inbox lives in `~/Library/Application Support/AI Screen/Inbox` and is drained by the app. Session state and message text are held in memory after delivery. macOS preferences store only display choices. The repository uses an allowlist to exclude build products and local data. To disconnect a CLI, use **Remove** in the app and restart the CLI before uninstalling. For a CLI launched with `CLAUDE_CONFIG_DIR` or `CODEX_HOME`, launch the app executable from that same environment to configure that profile.

T3 Code sessions appear only if their underlying CLI runs these hooks with the configured profile. AI Screen does not read the T3 database or connect to a remote T3 instance. Supported events and trust options are documented by [Claude Code](https://code.claude.com/docs/en/hooks) and [Codex](https://developers.openai.com/codex/hooks).

## Verification

- `Tests/Mac/screenshot.sh` exercises menu bar launch, hover, click and dismissal, then captures native light and dark views in `dist/screenshots`. Run it from a logged-in macOS desktop.
- `Tests/Mac/integration.sh` checks hook setup, removal, event mapping and display messages with temporary profiles. Run with `--usb` to check an attached display using a synthetic frame. Quit the running panel before testing its serial port.
- `python3 Tests/Mac/harnesses.py` runs the installed Codex and Claude CLIs with temporary profiles and synthetic responses from a localhost fixture.

- `python3 Tests/Firmware/screenshots.py --gfx /path/to/Adafruit_GFX_Library` compares 15 screen captures and animated frame baselines. It runs the production sketch and Adafruit GFX on the host. Install Pillow and use Adafruit GFX 1.12.6 for matching baselines.

Visual references include [Adafruit’s 240×240 GIF examples](https://learn.adafruit.com/adafruit-clue/animated-gif-player), [Zeenaz’s pixel animation loops](https://zeenaz.itch.io/free-pixel-animation-cat-6-loops), and the [ASCII Art Archive’s cat collection](https://www.asciiart.eu/animals/cats).

Created by [sepezho.com](https://sepezho.com).
