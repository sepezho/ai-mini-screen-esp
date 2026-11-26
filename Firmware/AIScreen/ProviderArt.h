#pragma once
#include "Renderer.h"

namespace panel {
constexpr uint16_t rgb(uint8_t r, uint8_t g, uint8_t b) {
  return (uint16_t(r & 0xf8) << 8) | (uint16_t(g & 0xfc) << 3) | (b >> 3);
}
constexpr uint16_t Ink = rgb(11, 18, 29);
constexpr uint16_t Paper = rgb(250, 242, 226);
constexpr uint16_t Muted = rgb(169, 192, 213);
constexpr uint16_t Rule = rgb(41, 61, 79);
constexpr uint16_t Surface = rgb(20, 33, 48);

uint16_t providerColor(Provider provider);
void providerArt(GFXcanvas16 &g, Provider provider, int x, int y, int scale, uint32_t frame,
                 bool moving);
} // namespace panel
