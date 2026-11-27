#include <Adafruit_ST7789.h>
#include <Preferences.h>
#include <SPI.h>
#include "BoardProfile.h"
#include "Renderer.h"
#include <algorithm>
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

struct CanvasUpload {
  bool active = false;
  size_t pixels = 0;
  uint32_t started = 0, lastProgress = 0;
};

CanvasUpload upload;
bool canvasVisible = false;
constexpr uint32_t StandbyMillis = 6000;
constexpr uint32_t UploadIdleMillis = 8000;
constexpr uint32_t UploadLimitMillis = 60000;
constexpr size_t MaxRuns = 50, RunLength = 8;

void writeBand(int top, int height) {
  const int width = canvas->width();
  display.startWrite();
  display.setAddrWindow(0, top, width, height);
  display.writePixels(canvas->getBuffer() + top * width, width * height);
  display.endWrite();
}

void rejectCanvas() {
  if (upload.active && !canvasVisible) dirty = true;
  upload.active = false;
  Serial.println("CANVAS|ERR");
}

void expireCanvas(uint32_t now) {
  if (upload.active &&
      (now - upload.lastProgress >= UploadIdleMillis || now - upload.started >= UploadLimitMillis)) {
    rejectCanvas();
    // A disconnected host may have left the decoder halfway through a line.
    inputLength = 0;
    overflow = false;
  }
}

bool hexWord(const char *digits, uint16_t &value) {
  value = 0;
  for (int i = 0; i < 4; ++i) {
    const char c = digits[i];
    uint8_t nibble;
    if (c >= '0' && c <= '9')
      nibble = c - '0';
    else if (c >= 'a' && c <= 'f')
      nibble = c - 'a' + 10;
    else if (c >= 'A' && c <= 'F')
      nibble = c - 'A' + 10;
    else
      return false;
    value = (value << 4) | nibble;
  }
  return true;
}

void acceptCanvas(uint32_t now) {
  const size_t capacity = size_t(canvas->width()) * canvas->height();
  if (!strncmp(input, "CANVAS|BEGIN|", 13)) {
    char expected[36];
    snprintf(expected, sizeof(expected), "CANVAS|BEGIN|%d|%d", canvas->width(), canvas->height());
    if (strcmp(input, expected) || !canvas->getBuffer()) {
      rejectCanvas();
      return;
    }
    upload = {true, 0, now, now};
    Serial.println("CANVAS|NEXT");
    return;
  }

  if (!strcmp(input, "CANVAS|KEEP") && canvasVisible) {
    lastEvent = now;
    return;
  }

  if (!upload.active) {
    rejectCanvas();
    return;
  }

  if (!strcmp(input, "CANVAS|END") && upload.pixels == capacity) {
    writeBand(0, canvas->height());
    upload.active = false;
    canvasVisible = true;
    lastEvent = now;
    Serial.println("CANVAS|OK");
    return;
  }

  if (strncmp(input, "CANVAS|PIXELS|", 14)) {
    rejectCanvas();
    return;
  }
  const char *runs = input + 14;
  const size_t length = strlen(runs);
  if (!length || length % RunLength || length > MaxRuns * RunLength) {
    rejectCanvas();
    return;
  }

  for (size_t i = 0; i < length; i += RunLength) {
    uint16_t count, rgb565;
    if (!hexWord(runs + i, count) || !hexWord(runs + i + 4, rgb565) || !count ||
        count > capacity - upload.pixels) {
      rejectCanvas();
      return;
    }
    std::fill_n(canvas->getBuffer() + upload.pixels, count, rgb565);
    upload.pixels += count;
  }
  upload.lastProgress = now;
  Serial.println("CANVAS|NEXT");
}

void setOrientation(uint8_t turns) {
  quarterTurns = turns;
  canvas = turns % 2 ? &sidewaysCanvas : &normalCanvas;
  display.setRotation((board.rotation + turns) % 4);
  canvasVisible = false;
  dirty = true;
}

void sendIdentity() {
  char reply[72];
  snprintf(reply, sizeof(reply), "ROLE=aiscreen3|%s|%d|%d", board.id, canvas->width(), canvas->height());
  Serial.println(reply);
  snprintf(reply, sizeof(reply), "ROTATION|%u", static_cast<unsigned>(quarterTurns) * 90);
  Serial.println(reply);
  Serial.println("CANVAS|1");
}

bool isRotationCommand() { return inputLength >= 6 && !strncmp(input, "ROTATE", 6); }
bool isCanvasCommand() { return inputLength >= 6 && !strncmp(input, "CANVAS", 6); }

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
    if (requested != quarterTurns) {
      if (upload.active) rejectCanvas();
      setOrientation(requested);
    }
    sendIdentity();
    return;
  }
  if (isCanvasCommand()) {
    acceptCanvas(now);
    return;
  }
  Screen next;
  if (!decodeScreen(input, next)) return;
  if (upload.active || canvasVisible) {
    upload.active = false;
    canvasVisible = false;
    dirty = true;
  }
  if (screen.view != next.view || screen.mascot != next.mascot ||
      featuredProvider(screen) != featuredProvider(next)) sceneStart = now;
  if (!sameScreen(screen, next)) {
    screen = next;
    dirty = true;
  }
  lastEvent = now;
}

void setup() {
  // The hardware CDC default is 256 bytes; an acknowledged PIXELS line can
  // be 415 bytes including LF. Size RX before enabling the USB interrupt.
  Serial.setRxBufferSize(2048);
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
  expireCanvas(millis());
  while (Serial.available()) {
    const char byte = Serial.read();
    if (byte == '\n') {
      const uint32_t now = millis();
      expireCanvas(now);
      if (!overflow) {
        if (inputLength && input[inputLength - 1] == '\r') --inputLength;
        input[inputLength] = 0;
        acceptLine(now);
      } else if (isRotationCommand()) {
        Serial.println("ROTATION|ERR");
      } else if (isCanvasCommand()) {
        rejectCanvas();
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
  expireCanvas(now);
  if (!upload.active && (canvasVisible || screen.view != View::Standby) &&
      now - lastEvent > StandbyMillis) {
    canvasVisible = false;
    screen = Screen{};
    sceneStart = now;
    dirty = true;
  }
  const uint32_t frame = (now - sceneStart) / panel::FrameMillis;
  if (!upload.active && !canvasVisible && canvas->getBuffer() &&
      (dirty || (panel::animates(screen) && frame != lastFrame))) {
    panel::Band band{0, canvas->height()};
    if (dirty)
      panel::render(*canvas, screen, frame);
    else
      band = panel::motion(*canvas, screen, frame);
    // One contiguous RGB565 transfer. Text, including the footer, stays on glass.
    writeBand(band.top, band.height);
    lastFrame = frame;
    dirty = false;
  }
  delay(2);
}
