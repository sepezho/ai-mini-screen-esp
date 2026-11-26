#include "ProviderArt.h"

namespace panel {
namespace {
// Source references: Anthropic Claude Code's Clawd and OpenAI's built-in Codex
// companion. The laptop, strokes and frame timing are drawn for this display.
constexpr auto Coral = rgb(237, 143, 108), Peach = rgb(255, 191, 153);
constexpr auto Blue = rgb(102, 149, 249), Sky = rgb(159, 201, 255);
constexpr auto CoralShadow = rgb(173, 76, 61), BlueShadow = rgb(59, 78, 183);
constexpr auto Deck = rgb(85, 110, 140), ScreenGlow = rgb(128, 225, 199);

struct PixelArt {
  GFXcanvas16 &g;
  int x, y, scale;
  void rect(int dx, int dy, int w, int h, uint16_t c) {
    g.fillRect(x + dx * scale, y + dy * scale, w * scale, h * scale, c);
  }
};

void clawd(PixelArt &p, uint32_t frame, bool moving) {
  const bool blink = moving && frame % 47 >= 44;
  const int leftHand = moving && frame % 4 < 2 ? 1 : 0;
  const int rightHand = moving && (frame + 3) % 5 < 2 ? 1 : 0;
  p.rect(3, 12, 16, 2, CoralShadow);
  p.rect(3, 13, 2, 2, Coral);
  p.rect(7, 13, 2, 2, Coral);
  p.rect(14, 13, 2, 2, Coral);
  p.rect(17, 13, 2, 2, Coral);
  p.rect(5, 3, 12, 8, Coral);
  p.rect(6, 2, 10, 1, Peach);
  p.rect(6, 4, 10, 2, Peach);
  p.rect(3, 5, 2, 5, Coral);
  p.rect(17, 5, 2, 5, Coral);
  p.rect(7, 6, 1, blink ? 1 : 2, Ink);
  p.rect(14, 6, 1, blink ? 1 : 2, Ink);
  p.rect(1, 7 + leftHand, 2, 4, CoralShadow);
  p.rect(19, 7 + rightHand, 2, 4, CoralShadow);
  p.rect(2, 9 + leftHand, 4, 2, Coral);
  p.rect(16, 9 + rightHand, 4, 2, Coral);
  p.rect(6, 9, 10, 6, Deck);
  p.rect(7, 10, 8, 4, Ink);
  p.rect(9, 11, 1, 1, ScreenGlow);
  p.rect(10, 12, 1, 1, ScreenGlow);
  if (!moving || frame % 8 < 5) p.rect(12, 12, 2, 1, ScreenGlow);
  p.rect(4, 15, 14, 1, Muted);
}

void codex(PixelArt &p, uint32_t frame, bool moving) {
  const int leftHand = moving && frame % 6 < 3 ? 1 : 0;
  const int rightHand = moving && (frame + 3) % 6 < 3 ? 1 : 0;
  const bool blink = moving && frame % 43 >= 40;
  constexpr auto Visor = rgb(29, 36, 84);
  constexpr auto Cursor = rgb(160, 244, 255);
  p.rect(6, 15, 3, 2, BlueShadow);
  p.rect(12, 15, 4, 2, BlueShadow);
  p.rect(6, 11, 10, 4, Blue);
  p.rect(5, 12 + leftHand, 3, 3, BlueShadow);
  p.rect(13, 12 + rightHand, 4, 2, Sky);
  p.rect(5, 10, 13, 2, BlueShadow);
  p.rect(4, 4, 15, 6, Blue);
  p.rect(5, 3, 13, 1, Blue);
  p.rect(7, 2, 9, 1, Sky);
  p.rect(3, 5, 2, 4, Blue);
  p.rect(18, 5, 2, 4, Blue);
  p.rect(6, 5, 11, 5, Visor);
  if (blink) {
    p.rect(8, 7, 2, 1, Cursor);
    p.rect(12, 7, 2, 1, Cursor);
  } else {
    p.rect(8, 6, 1, 1, Cursor);
    p.rect(9, 7, 1, 1, Cursor);
    p.rect(8, 8, 1, 1, Cursor);
    if (!moving || frame % 12 < 8) p.rect(12, 8, 3, 1, Cursor);
  }
  p.rect(15, 12, 8, 4, BlueShadow);
  p.rect(16, 11, 7, 1, Deck);
  p.rect(17, 12, 5, 3, Visor);
  if (!moving || frame % 6 < 4) p.rect(18, 13, 2, 1, Cursor);
  p.rect(12, 16, 11, 1, Deck);
}
} // namespace

uint16_t providerColor(Provider provider) {
  if (provider == Provider::Claude) return Coral;
  if (provider == Provider::Codex) return Blue;
  return ScreenGlow;
}

void providerArt(GFXcanvas16 &g, Provider provider, int x, int y, int scale, uint32_t frame,
                 bool moving) {
  PixelArt p{g, x, y, scale};
  if (provider == Provider::Claude) clawd(p, frame, moving);
  if (provider == Provider::Codex) codex(p, frame, moving);
}
} // namespace panel
