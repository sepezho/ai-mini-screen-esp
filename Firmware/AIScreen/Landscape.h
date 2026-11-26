#pragma once
#include "Renderer.h"

namespace panel {
constexpr uint16_t rgb(unsigned r, unsigned g, unsigned b) {
  return ((r & 248) << 8) | ((g & 252) << 3) | (b >> 3);
}
constexpr uint16_t Ink = rgb(15, 20, 33), Paper = rgb(252, 241, 207);
constexpr uint16_t Muted = rgb(182, 194, 198), Rule = rgb(54, 68, 82);
struct Palette {
  uint16_t sky, distant, ridge, near, glow, wing, shadow;
};
const Palette &palette(View view);
int artHeight(View view);
void landscape(GFXcanvas16 &canvas, const Screen &screen, uint32_t frame);
} // namespace panel
