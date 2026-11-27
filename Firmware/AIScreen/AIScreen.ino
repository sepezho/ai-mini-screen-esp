#include <Adafruit_ST7789.h>
#include <Preferences.h>
#include <SPI.h>
#include "BoardProfile.h"
#include "Renderer.h"
#include <stdio.h>
#include <string.h>

SPIClass lcdBus(FSPI);
Adafruit_ST7789 display(&lcdBus, board.cs, board.dc, board.reset);
// Two row layouts share one physical pixel allocation. Adafruit_GFX's own
// canvas rotation changes pixel order, so the layout and LCD rotate separately.
class SharedCanvas : public GFXcanvas16 {
public:
  SharedCanvas(int width, int height, uint16_t *pixels) : GFXcanvas16(width, height, false) {
    buffer = pixels;
  }
};

GFXcanvas16 normalCanvas(board.width(), board.height());
SharedCanvas sidewaysCanvas(board.height(), board.width(), normalCanvas.getBuffer());
GFXcanvas16 *canvas = &normalCanvas;
Preferences settings;
bool settingsOpen = false;
uint8_t quarterTurns = 0;

Screen screen;
char input[480];
size_t inputLength = 0;
bool overflow = false, dirty = true;
uint32_t lastEvent = 0, sceneStart = 0, lastFrame = 0;

void setOrientation(uint8_t turns) {
  quarterTurns = turns;
  canvas = turns % 2 ? &sidewaysCanvas : &normalCanvas;
  display.setRotation((board.rotation + turns) % 4);
  dirty = true;
}

void sendIdentity() {
  char reply[72];
  snprintf(reply, sizeof(reply), "ROLE=aiscreen3|%s|%d|%d", board.id, canvas->width(), canvas->height());
  Serial.println(reply);
  snprintf(reply, sizeof(reply), "ROTATION|%u", static_cast<unsigned>(quarterTurns) * 90);
  Serial.println(reply);
}

bool isRotationCommand() { return inputLength >= 6 && !strncmp(input, "ROTATE", 6); }

void acceptLine(uint32_t now) {
  if (!strcmp(input, "WHOAMI")) {
    sendIdentity();
    return;
  }
  if (isRotationCommand()) {
    constexpr const char *commands[] = {"ROTATE|0", "ROTATE|90", "ROTATE|180", "ROTATE|270"};
    uint8_t requested = 0;
    while (requested < 4 && strcmp(input, commands[requested])) ++requested;
    if (requested == 4 || (requested != quarterTurns &&
                          (!settingsOpen || settings.putUChar("rotation", requested) != 1))) {
      Serial.println("ROTATION|ERR");
      return;
    }
    if (requested != quarterTurns) setOrientation(requested);
    sendIdentity();
    return;
  }
  Screen next;
  if (!decodeScreen(input, next)) return;
  if (screen.view != next.view || screen.mascot != next.mascot ||
      featuredProvider(screen) != featuredProvider(next)) sceneStart = now;
  if (!sameScreen(screen, next)) {
    screen = next;
    dirty = true;
  }
  lastEvent = now;
}

void setup() {
  Serial.begin(115200);
  // Isolate an onboard SD card where it shares the display SPI bus.
  if (board.otherChipSelect >= 0) {
    pinMode(board.otherChipSelect, OUTPUT);
    digitalWrite(board.otherChipSelect, HIGH);
  }
  lcdBus.begin(board.sck, -1, board.mosi, board.cs);
  display.init(board.panelWidth, board.panelHeight);
  display.invertDisplay(true);
  settingsOpen = settings.begin("ai-screen", false);
  const uint8_t saved = settingsOpen ? settings.getUChar("rotation", 0) : 0;
  setOrientation(saved < 4 ? saved : 0);
  pinMode(board.backlight, OUTPUT);
  if (board.backlightDuty == 255)
    digitalWrite(board.backlight, HIGH);
  else
    analogWrite(board.backlight, board.backlightDuty);
}

void loop() {
  while (Serial.available()) {
    const char byte = Serial.read();
    if (byte == '\n') {
      if (!overflow) {
        if (inputLength && input[inputLength - 1] == '\r') --inputLength;
        input[inputLength] = 0;
        acceptLine(millis());
      } else if (isRotationCommand()) {
        Serial.println("ROTATION|ERR");
      }
      inputLength = 0;
      overflow = false;
    } else if (byte == 0)
      overflow = true;
    else if (inputLength < sizeof(input) - 1)
      input[inputLength++] = byte;
    else
      overflow = true;
  }
  const uint32_t now = millis();
  if (screen.view != View::Standby && now - lastEvent > 6000) {
    screen = Screen{};
    sceneStart = now;
    dirty = true;
  }
  const uint32_t frame = (now - sceneStart) / panel::FrameMillis;
  if (canvas->getBuffer() && (dirty || (panel::animates(screen) && frame != lastFrame))) {
    panel::Band band{0, canvas->height()};
    if (dirty)
      panel::render(*canvas, screen, frame);
    else
      band = panel::motion(*canvas, screen, frame);
    // One contiguous RGB565 transfer. Text, including the footer, stays on glass.
    display.startWrite();
    display.setAddrWindow(0, band.top, canvas->width(), band.height);
    display.writePixels(canvas->getBuffer() + band.top * canvas->width(), canvas->width() * band.height);
    display.endWrite();
    lastFrame = frame;
    dirty = false;
  }
  delay(2);
}
