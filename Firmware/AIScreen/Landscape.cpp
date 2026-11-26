#include "Landscape.h"

namespace panel {
namespace {
// Each print uses seven inks, from the sky and three cut-paper ridge layers
// through to the lit and shaded sides of the moth's wings.
constexpr Palette night = {rgb(34, 40, 69),    rgb(72, 75, 112),   rgb(58, 74, 91), rgb(28, 46, 55),
                           rgb(174, 198, 216), rgb(149, 168, 190), rgb(83, 98, 137)};
constexpr Palette mint = {rgb(32, 48, 69),  rgb(67, 90, 110),   rgb(57, 111, 113),
                          rgb(25, 60, 66),  rgb(172, 232, 195), rgb(123, 213, 174),
                          rgb(59, 137, 141)};
constexpr Palette blue = {rgb(35, 47, 80),  rgb(72, 88, 132),   rgb(67, 116, 139),
                          rgb(29, 58, 78),  rgb(143, 226, 235), rgb(114, 204, 224),
                          rgb(54, 133, 173)};
constexpr Palette amber = {rgb(61, 40, 62),    rgb(112, 68, 85),  rgb(141, 85, 84), rgb(68, 49, 67),
                           rgb(255, 188, 117), rgb(246, 161, 99), rgb(181, 94, 90)};
constexpr Palette dawn = {rgb(49, 41, 75),  rgb(107, 77, 115),  rgb(128, 93, 129),
                          rgb(66, 54, 84),  rgb(255, 214, 139), rgb(240, 166, 187),
                          rgb(165, 94, 143)};
constexpr Palette violet = {rgb(44, 43, 77),   rgb(82, 82, 122),   rgb(91, 105, 136),
                            rgb(43, 56, 81),   rgb(212, 190, 249), rgb(179, 164, 223),
                            rgb(118, 103, 165)};

struct Print {
  GFXcanvas16 &g;
  int h; // height in 2 x 2 ink cells
  void run(int x, int y, int w, uint16_t c) {
    if (y >= 0 && y < h) g.fillRect(2 * x, ArtTop + 2 * y, 2 * w, 2, c);
  }
  void dot(int x, int y, uint16_t c) { run(x, y, 1, c); }
  void bar(int x, int y, int w, int height, uint16_t c) {
    for (int i = 0; i < height; ++i) run(x, y + i, w, c);
  }
};

int wave(int phase, int amplitude) {
  constexpr int8_t sine[] = {0,   3,   6,   9,   11,  13,  15,  16, 16, 16,  15,
                             13,  11,  9,   6,   3,   0,   -3,  -6, -9, -11, -13,
                             -15, -16, -16, -16, -15, -13, -11, -9, -6, -3};
  return sine[phase & 31] * amplitude / 16;
}

void spark(Print &p, int x, int y, int radius, uint16_t color) {
  p.run(x - radius, y, 2 * radius + 1, color);
  p.bar(x, y - radius, 1, 2 * radius + 1, color);
}

void moon(Print &p, int cx, int cy, const Palette &a) {
  // A screen-printed crescent. Offset circular cut and alternating edge dots.
  for (int y = -8; y <= 8; ++y) {
    for (int x = -8; x <= 8; ++x) {
      int outer = x * x + y * y, inner = (x - 4) * (x - 4) + (y + 3) * (y + 3);
      if (outer > 69 || inner < 49) continue;
      bool halftone = (outer > 54 || inner < 62) && ((x + y) & 1);
      p.dot(cx + x, cy + y, halftone ? a.distant : a.glow);
    }
  }
}

void planet(Print &p, int cx, int cy, const Palette &a) {
  for (int y = -5; y <= 5; ++y)
    for (int x = -5; x <= 5; ++x)
      if (x * x + y * y <= 28) p.dot(cx + x, cy + y, y < 0 ? a.glow : a.shadow);
  for (int x = -10; x <= 10; ++x) {
    int y = (10 - x) / 4 - 2;
    if (x < -5 || x > 5) p.dot(cx + x, cy + y - 1, a.distant);
    p.dot(cx + x, cy + y, Paper);
  }
}

void sun(Print &p, int cx, int cy, const Palette &a) {
  for (int y = -8; y <= 8; ++y)
    for (int x = -8; x <= 8; ++x) {
      if (x * x + y * y > 64 || (y > 1 && y % 3 == 0)) continue;
      p.dot(cx + x, cy + y, y < -2 ? Paper : a.glow);
    }
  p.run(cx - 14, cy - 4, 4, a.distant);
  p.run(cx + 11, cy + 1, 5, a.distant);
}

void beacon(Print &p, const Palette &a, uint32_t frame) {
  const int x = 18, y = p.h - 16;
  p.bar(x - 2, y - 12, 5, 13, a.shadow);
  p.bar(x - 1, y - 11, 2, 12, a.distant);
  p.bar(x - 3, y - 14, 7, 3, a.glow);
  p.run(x - 3, y - 15, 7, Ink);
  p.run(x - 2, y - 16, 5, Ink);
  p.dot(x, y - 17, Ink);
  p.bar(x - 4, y - 12, 9, 1, Ink);
  // A stepped beam sweeps over the ridge without obscuring the warning.
  int rise = wave(frame, 2);
  for (int j = 0; j < 6; ++j)
    p.run(x - 5 - j * 2, y - 15 + j * rise / 4, 2, j < 2 ? a.wing : a.distant);
}

constexpr int8_t farPeaks[] = {16, 14, 17, 13, 9,  5, 10, 12, 17, 12, 14, 11, 6,
                               11, 12, 16, 14, 12, 7, 3,  9,  8,  13, 16, 14, 11};
constexpr int8_t closePeaks[] = {16, 17, 15, 13, 12, 15, 16, 17, 15, 14, 12, 11, 10,
                                 12, 13, 15, 14, 12, 11, 8,  9,  7,  5,  8,  10, 9};
constexpr int8_t bank[] = {1,  1,  2,  4,  6, 8, 9, 9, 10, 11, 11, 12, 12,
                           12, 11, 11, 10, 9, 7, 6, 4, 2,  1,  0,  0,  1};

int ridgeAt(const int8_t *points, int x) {
  int i = x / 5, part = x % 5;
  return (points[i] * (5 - part) + points[i + 1] * part) / 5;
}

void pine(Print &p, int x, int floor, int h, uint16_t ink) {
  p.bar(x, floor - h, 1, h + 1, ink);
  for (int j = 2; j < h; ++j) {
    const int reach = (j + 1) / 3 - (j % 4 == 0 ? 1 : 0);
    if (reach > 0) p.run(x - reach, floor - h + j, reach * 2 + 1, ink);
  }
}

void scenery(Print &p, View view, const Palette &a, uint32_t frame) {
  p.g.fillRect(0, ArtTop, Side, 2 * p.h, a.sky);
  const int horizon = p.h - 14;
  const bool overlay = view == View::Clock || view == View::Counts;
  constexpr uint8_t stars[][2] = {{3, 4},   {14, 15},  {23, 4},  {32, 9}, {44, 3},
                                  {52, 11}, {61, 4},   {73, 11}, {83, 3}, {96, 8},
                                  {106, 4}, {116, 15}, {34, 20}, {75, 20}};
  for (unsigned i = 0; i < sizeof(stars) / sizeof(stars[0]); ++i) {
    int x = stars[i][0], y = stars[i][1];
    if (overlay && x < 82) continue;
    if (i == 4 || i == 8 || i == 11) {
      int radius = ((frame / 8 + i) & 3) == 0 ? 2 : 1;
      spark(p, x, y, radius, a.distant);
      p.dot(x, y, a.glow);
    } else
      p.dot(x, y, a.distant);
  }
  switch (view) {
  case View::Working:
    planet(p, 21, 12, a);
    break;
  case View::Complete:
    sun(p, 21, horizon - 5, a);
    break;
  case View::Attention:
    beacon(p, a, frame);
    break;
  case View::Clock:
    moon(p, 110, 11, a);
    break;
  case View::Counts:
    break;
  default:
    moon(p, 20, view == View::Message ? 6 : 12, a);
    break;
  }
  for (int x = 0; x < 120; ++x) {
    const int farY = horizon - 10 + ridgeAt(farPeaks, x);
    const int nearY = horizon - 4 + ridgeAt(closePeaks, x) / 2;
    const int bankY = p.h - 9 + ridgeAt(bank, x) / 2;
    for (int y = farY; y < p.h; ++y) {
      uint16_t c = y < nearY ? a.distant : y < bankY ? a.ridge : a.near;
      // Spaced diagonal hatching dissolves the first ridge into the valley.
      if (y < nearY && y > farY + 1 && (x + 2 * y) % 11 == 0) c = a.sky;
      p.dot(x, y, c);
    }
  }
  // Thin reflections in the valley lake and silhouettes at either shore.
  p.run(34, p.h - 6, 11, a.distant);
  p.run(48, p.h - 7, 5, a.distant);
  p.run(66, p.h - 6, 7, a.distant);
  p.run(56, p.h - 5, 4, a.ridge);
  pine(p, 4, p.h - 6, 12, a.near);
  pine(p, 10, p.h - 7, 8, a.near);
  pine(p, 112, p.h - 6, 15, a.near);
  pine(p, 118, p.h - 6, 10, a.near);
  p.run(16, p.h - 3, 3, a.ridge);
  p.dot(21, p.h - 2, a.ridge);
  p.run(94, p.h - 3, 4, a.ridge);
}

// Right upper and trailing wings. The second wing is mirrored about the thorax.
// '.' is air, 'x' the keyline, 's' shade, 'w' silk, 'g' reflected light,
// 'p' ivory and 'i' the dark pupil of each crescent-shaped eyespot.
// clang-format off
constexpr const char *wing[] = {
  "..................xx",
  "...............xxxgx",
  "............xxxgggpx",
  "..........xxggggppgx",
  "........xxgwwwggppgx",
  "......xxgwwwwwggggsx",
  "....xxgwwwsswwwgggsx",
  "..xxgwwwwsggswwwgsx.",
  ".xggwwwwsgppgswwgsx.",
  "xgwwwsssgpiipswgsx..",
  "xwsswwwsgpiipswgsx..",
  "xwwwwwwwsgppgswsx...",
  ".xwwsswwwsggswsx....",
  ".xsswwwwwsswwsx.....",
  "..xwwsswwwwssx......",
  "..xsswwsswsxx.......",
  "...xwwwwssx.........",
  "...xswwwsgx.........",
  "....xswsgx..........",
  ".....xsggx..........",
  "......xsgx..........",
  ".......xsx..........",
  "........xx.........."
};
constexpr const char *body[] = {
  ".....ggg.....", "....gpgpg....", "...xgggggx...", "..xgpppppgx..",
  ".xgpppppppgx.", ".xpppppppppx.", ".xpppppppppx.", "..xgpppppgx..",
  "...xgpgpgx...", "....xgggx....", "...xgpppgx...", "...xgpgpgx...",
  "....xgpgx....", "....xgggx....", ".....xgx.....", "......x......"
};

// clang-format on
uint16_t silk(char mark, const Palette &a) {
  switch (mark) {
  case 's':
    return a.shadow;
  case 'w':
    return a.wing;
  case 'g':
    return a.glow;
  case 'p':
    return Paper;
  default:
    return Ink;
  }
}

void moth(Print &p, int cx, int cy, View view, const Palette &a, uint32_t f) {
  const bool sleep = view == View::Standby, work = view == View::Working;
  const int flap = wave(f * (work ? 3 : 2), 4);
  const int fold = sleep ? 5 : 2 + (flap + 4) / 3;
  const int raised = sleep ? -5 : flap;
  const int bob = wave(f + (work ? 2 : 0), sleep ? 1 : 3);
  cy += bob;
  cx += work ? wave(f, 4) : wave(f / 2, 1);
  for (int row = 0; row < 23; ++row) {
    for (int col = 0; col < 20; ++col) {
      char mark = wing[row][col];
      if (mark == '.') continue;
      int dx = 2 + col - col * fold / 16;
      int dy = row - 9 - col * raised / 16;
      p.dot(cx + dx, cy + dy, silk(mark, a));
      p.dot(cx - dx, cy + dy, silk(mark, a));
    }
  }
  for (int row = 0; row < 16; ++row)
    for (int col = 0; col < 13; ++col) {
      const char mark = body[row][col];
      if (mark != '.') p.dot(cx - 6 + col, cy - 4 + row, silk(mark, a));
    }
  for (int side = -1; side <= 1; side += 2) {
    // Feathery antennae and warm cheek pixels.
    int tip = cy - 10 + (flap > 1);
    p.dot(cx + 2 * side, cy - 5, a.glow);
    p.dot(cx + 3 * side, cy - 6, a.glow);
    p.dot(cx + 4 * side, cy - 7, a.wing);
    p.dot(cx + 4 * side, cy - 8, a.glow);
    p.run(cx + (side < 0 ? -7 : 4), tip + 1, 4, a.wing);
    p.dot(cx + 6 * side, tip, Paper);
    p.dot(cx + 4 * side, cy + 2, rgb(244, 155, 146));
    int eyeX = cx + 2 * side;
    if (sleep || (f & 63) == 48 || (f & 63) == 49 || view == View::Complete) {
      p.run(eyeX - 1, cy + 2, 2, Ink);
      if (view == View::Complete) p.dot(eyeX, cy + 1, Ink);
    } else {
      p.bar(eyeX, cy + 1, 1, 2, Ink);
    }
  }
}

void envelope(Print &p, int x, int y, const Palette &a) {
  p.bar(x - 1, y - 1, 16, 11, Ink);
  p.bar(x, y, 14, 9, Paper);
  for (int i = 0; i < 7; ++i) {
    p.dot(x + i, y + 1 + i / 2, a.shadow);
    p.dot(x + 13 - i, y + 1 + i / 2, a.shadow);
  }
  p.bar(x + 6, y + 4, 3, 2, a.wing);
}

void flightMarks(Print &p, View view, const Palette &a, uint32_t f) {
  if (view == View::Complete) {
    constexpr uint8_t stars[][2] = {{32, 16}, {41, 5}, {76, 8}, {87, 19}, {75, 32}, {38, 29}};
    for (unsigned i = 0; i < 6; ++i) {
      int t = (f + 7 * i) & 31;
      if (t < 24)
        spark(p, stars[i][0], stars[i][1] - t / 9, t < 10 ? 1 : 2, i % 2 ? a.wing : a.glow);
    }
  } else if (view == View::Working) {
    for (int i = 0; i < 4; ++i) {
      int t = (f + i * 9) & 31, x = 39 - t / 2, y = 14 + i * 4;
      p.run(x, y, 2 + (31 - t) / 8, t < 20 ? a.glow : a.distant);
    }
  } else if (view == View::Attention) {
    int y = 5 + wave(f, 1);
    p.bar(81, y, 2, 6, a.glow);
    p.bar(81, y + 8, 2, 2, Paper);
    p.dot(78, y + 2, a.shadow);
    p.dot(85, y + 2, a.shadow);
  }
}
} // namespace

const Palette &palette(View v) {
  switch (v) {
  case View::Standby:
    return night;
  case View::Working:
  case View::Clock:
    return blue;
  case View::Attention:
    return amber;
  case View::Complete:
    return dawn;
  case View::Message:
    return violet;
  default:
    return mint;
  }
}

int artHeight(View v) { return v == View::Clock ? 126 : v == View::Message ? 62 : 98; }

void landscape(GFXcanvas16 &canvas, const Screen &s, uint32_t frame) {
  const Palette &a = palette(s.view);
  Print p{canvas, artHeight(s.view) / 2};
  scenery(p, s.view, a, frame);
  if (s.view == View::Clock) return;
  if (s.view == View::Message) {
    envelope(p, s.mascot ? 42 : 54, 9 + wave(frame, 2), a);
    if (s.mascot) moth(p, 77, 12, View::Idle, a, frame);
  } else if (s.view == View::Counts) {
    if (s.mascot) moth(p, 86, 23, View::Idle, a, frame);
  } else {
    flightMarks(p, s.view, a, frame);
    if (s.mascot) moth(p, 60, s.view == View::Standby ? 32 : 21, s.view, a, frame);
  }
}
} // namespace panel
