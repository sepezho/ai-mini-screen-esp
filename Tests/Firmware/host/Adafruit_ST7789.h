#pragma once
#include "Arduino.h"

struct SPIClass {
  explicit SPIClass(int) {}
  void begin(int, int, int, int) {}
};

// Record only the address window and pixels actually sent by the sketch.
struct Adafruit_ST7789 {
  int top = 0, height = 0, writes = 0;
  int panelWidth = 0, panelHeight = 0, logicalWidth = 0, logicalHeight = 0;
  int angle = 0;
  bool transaction = false;
  std::vector<uint16_t> glass;
  Adafruit_ST7789(SPIClass *, int, int, int) {}
  void init(int w, int h) {
    panelWidth = logicalWidth = w;
    panelHeight = logicalHeight = h;
    glass.assign(w * h, 0);
  }
  void invertDisplay(bool) {}
  void setRotation(int rotation) {
    angle = rotation;
    logicalWidth = rotation % 2 ? panelHeight : panelWidth;
    logicalHeight = rotation % 2 ? panelWidth : panelHeight;
  }
  void startWrite() {
    assert(!transaction);
    transaction = true;
  }
  void setAddrWindow(int x, int y, int w, int h) {
    assert(transaction && x == 0 && w == logicalWidth && y >= 0 && h > 0 && y + h <= logicalHeight);
    top = y;
    height = h;
  }
  void writePixels(uint16_t *src, uint32_t n) {
    assert(transaction && n == static_cast<uint32_t>(height * logicalWidth));
    std::copy(src, src + n, glass.begin() + logicalWidth * top);
    ++writes;
  }
  void endWrite() {
    assert(transaction);
    transaction = false;
  }
};
