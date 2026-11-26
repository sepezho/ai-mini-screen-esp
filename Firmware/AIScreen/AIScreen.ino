#include <Adafruit_ST7789.h>
#include <SPI.h>
#include "Renderer.h"
#include <string.h>

SPIClass lcdBus(FSPI);
Adafruit_ST7789 display(&lcdBus, 14, 15, 21);
GFXcanvas16 canvas(panel::Side, panel::Side);

Screen screen;
char input[224];
size_t inputLength = 0;
bool overflow = false, dirty = true;
uint32_t lastEvent = 0, sceneStart = 0, lastFrame = 0;

void acceptLine(uint32_t now) {
  if (!strcmp(input, "WHOAMI")) {
    Serial.println("ROLE=aiscreen");
    return;
  }
  Screen next;
  if (!decodeAI1(input, next)) return;
  if (screen.view != next.view || screen.mascot != next.mascot) sceneStart = now;
  if (!sameScreen(screen, next)) {
    screen = next;
    dirty = true;
  }
  lastEvent = now;
}

void setup() {
  Serial.begin(115200);
  pinMode(22, OUTPUT);
  digitalWrite(22, HIGH);
  lcdBus.begin(7, -1, 6, 14);
  display.init(panel::Side, panel::Side);
  display.invertDisplay(true);
  display.setRotation(2);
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
    panel::Band band{0, panel::Side};
    if (dirty)
      panel::render(canvas, screen, frame);
    else
      band = panel::motion(canvas, screen, frame);
    // One contiguous RGB565 transfer. Text, including the footer, stays on glass.
    display.startWrite();
    display.setAddrWindow(0, band.top, panel::Side, band.height);
    display.writePixels(canvas.getBuffer() + band.top * panel::Side, panel::Side * band.height);
    display.endWrite();
    lastFrame = frame;
    dirty = false;
  }
  delay(2);
}
