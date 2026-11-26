#pragma once
#include "Screen.h"
#include <Adafruit_GFX.h>

namespace panel {
constexpr int Side = 240;
constexpr int ArtTop = 32;
constexpr uint32_t FrameMillis = 80;
struct Band {
  int top, height;
};

void render(GFXcanvas16 &canvas, const Screen &screen, uint32_t frame);
Band motion(GFXcanvas16 &canvas, const Screen &screen, uint32_t frame);
bool animates(const Screen &screen);
} // namespace panel
