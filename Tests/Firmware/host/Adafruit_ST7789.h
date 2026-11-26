#pragma once
#include "Arduino.h"

struct SPIClass {
  explicit SPIClass(int) {}
  void begin(int, int, int, int) {}
};

// Record only the address window and pixels actually sent by the sketch.
struct Adafruit_ST7789 {
  int top = 0, height = 0, writes = 0;
  bool transaction = false;
  std::vector<uint16_t> glass;
  Adafruit_ST7789(SPIClass *, int, int, int) {}
  void init(int w, int h) {
    assert(w == 240 && h == 240);
    glass.assign(w * h, 0);
  }
  void invertDisplay(bool) {}
  void setRotation(int) {}
  void startWrite() {
    assert(!transaction);
    transaction = true;
  }
  void setAddrWindow(int x, int y, int w, int h) {
    assert(transaction && x == 0 && w == 240 && y >= 0 && h > 0 && y + h <= 240);
    top = y;
    height = h;
  }
  void writePixels(uint16_t *src, uint32_t n) {
    assert(transaction && n == static_cast<uint32_t>(height * 240));
    std::copy(src, src + n, glass.begin() + 240 * top);
    ++writes;
  }
  void endWrite() {
    assert(transaction);
    transaction = false;
  }
};
