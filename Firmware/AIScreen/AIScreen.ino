#include <Adafruit_ST7789.h>
#include <SPI.h>
#include "BoardProfile.h"
#include "Renderer.h"
#include <stdio.h>
#include <string.h>

SPIClass lcdBus(FSPI);
Adafruit_ST7789 display(&lcdBus, board.cs, board.dc, board.reset);
GFXcanvas16 canvas(board.width(), board.height());

Screen screen;
char input[480];
size_t inputLength = 0;
bool overflow = false, dirty = true;
uint32_t lastEvent = 0, sceneStart = 0, lastFrame = 0;

void acceptLine(uint32_t now) {
  if (!strcmp(input, "WHOAMI")) {
    char reply[72];
    snprintf(reply, sizeof(reply), "ROLE=aiscreen3|%s|%d|%d", board.id, board.width(), board.height());
    Serial.println(reply);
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
  display.setRotation(board.rotation);
  pinMode(board.backlight, OUTPUT);
  if (board.backlightDuty == 255)
    digitalWrite(board.backlight, HIGH);
  else
    analogWrite(board.backlight, board.backlightDuty);
}

void loop() {
  while (Serial.available()) {
    const char byte = Serial.read();
    if (byte == '\r') continue;
    if (byte == '\n') {
      if (!overflow) {
        input[inputLength] = 0;
        acceptLine(millis());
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
  if (canvas.getBuffer() && (dirty || (panel::animates(screen) && frame != lastFrame))) {
    panel::Band band{0, board.height()};
    if (dirty)
      panel::render(canvas, screen, frame);
    else
      band = panel::motion(canvas, screen, frame);
    // One contiguous RGB565 transfer. Text, including the footer, stays on glass.
    display.startWrite();
    display.setAddrWindow(0, band.top, board.width(), band.height);
    display.writePixels(canvas.getBuffer() + band.top * board.width(), board.width() * band.height);
    display.endWrite();
    lastFrame = frame;
    dirty = false;
  }
  delay(2);
}
