#include "Landscape.h"
#include <Fonts/FreeSans9pt7b.h>
#include <Fonts/FreeSansBold9pt7b.h>
#include <Fonts/FreeSansBold12pt7b.h>
#include <ctype.h>
#include <stdio.h>
#include <string.h>

namespace panel {
namespace {
constexpr int Margin = 12, Width = Side - 2 * Margin;
constexpr auto Small = &FreeSans9pt7b, Bold = &FreeSansBold9pt7b, Large = &FreeSansBold12pt7b;

void style(GFXcanvas16 &g, const GFXfont *font, uint16_t color) {
  g.setFont(font);
  g.setTextSize(1);
  g.setTextWrap(false);
  g.setTextColor(color);
}
int width(GFXcanvas16 &g, const char *s) {
  int16_t x, y;
  uint16_t w, h;
  g.getTextBounds(s, 0, 0, &x, &y, &w, &h);
  return w ? w + (x > 0 ? x : 0) : 0;
}
void label(GFXcanvas16 &g, int x, int y, const char *s) {
  g.setCursor(x, y);
  g.print(s);
}
void caps(GFXcanvas16 &g, int x, int y, const char *s, uint16_t color, int track = 1) {
  style(g, nullptr, color);
  for (; *s; ++s, x += 6 + track) {
    g.setCursor(x, y);
    g.write(uint8_t(toupper(static_cast<unsigned char>(*s))));
  }
}
// The classic 5 x 7 face needs a middle size between GFX's integer scales.
// Rasterize the library's glyph into an eight-byte stencil and stretch its
// strokes to seven pixels wide by eleven high. Transparent ink works over the sky.
constexpr int TypeAdvance = 8;
void medium(GFXcanvas16 &g, int x, int y, const char *s, int n, uint16_t color,
            bool upper = false) {
  static GFXcanvas1 cell(6, 8);
  if (!cell.getBuffer()) {
    style(g, nullptr, color);
    g.setCursor(x, y);
    for (int i = 0; i < n; ++i) g.write(s[i]);
    return;
  }
  for (int i = 0; i < n; ++i, x += TypeAdvance) {
    uint8_t ch = static_cast<uint8_t>(s[i]);
    cell.drawChar(0, 0, upper ? toupper(ch) : ch, 1, 0, 1);
    for (int row = 0; row < 11; ++row) {
      uint8_t bits = cell.getBuffer()[row * 8 / 11];
      for (int col = 0; col < 7; ++col)
        if (bits & (0x80 >> (col * 5 / 7))) g.drawPixel(x + col, y + row, color);
    }
  }
}
void heading(GFXcanvas16 &g, int x, int baseline, int maxWidth, const char *s) {
  style(g, Large, Paper);
  if (width(g, s) > maxWidth) style(g, Bold, Paper);
  if (width(g, s) > maxWidth) {
    medium(g, x, baseline - 10, s, strlen(s), Paper);
    return;
  }
  label(g, x, baseline, s);
}

struct Line {
  uint8_t start, length;
};
int wrap(GFXcanvas16 &g, const char *text, Line *lines, int limit, bool words, int advance = 0) {
  int count = 0, start = 0;
  while (text[start]) {
    while (text[start] == ' ') ++start;
    if (!text[start]) break;
    if (count == limit) return limit + 1;
    char part[105];
    int n = 0, space = 0;
    while (text[start + n]) {
      part[n] = text[start + n];
      part[n + 1] = 0;
      if ((advance ? (n + 1) * advance : width(g, part)) > Width) break;
      if (part[n] == ' ') space = n;
      ++n;
    }
    if (text[start + n] && text[start + n] != ' ' && words && space) n = space;
    lines[count++] = {uint8_t(start), uint8_t(n)};
    start += n;
  }
  return count;
}
void paragraph(GFXcanvas16 &g, const char *text, int top, int bottom) {
  style(g, Small, Muted);
  Line lines[10];
  const int largeLimit = (bottom - top + 1) / 17;
  int count = wrap(g, text, lines, largeLimit, true);
  int step = 17, offset = 12;
  if (count > largeLimit) {
    const int mediumLimit = (bottom - top + 1) / 13;
    count = wrap(g, text, lines, mediumLimit, true, TypeAdvance);
    if (count > mediumLimit) count = wrap(g, text, lines, mediumLimit, false, TypeAdvance);
    if (count <= mediumLimit) {
      for (int i = 0; i < count; ++i)
        medium(g, Margin, top + 13 * i, text + lines[i].start, lines[i].length, Muted);
      return;
    }
    style(g, nullptr, Muted);
    step = 10;
    offset = 0;
    int limit = (bottom - top + 1) / step;
    count = wrap(g, text, lines, limit, true);
    if (count > limit) count = wrap(g, text, lines, limit, false);
  }
  for (int i = 0; i < count; ++i) {
    g.setCursor(Margin, top + offset + step * i);
    for (int j = 0; j < lines[i].length; ++j) g.write(uint8_t(text[lines[i].start + j]));
  }
}

void header(GFXcanvas16 &g, const Screen &s, uint16_t accent) {
  // A little punched registration diamond doubles as the state colour swatch.
  g.fillRect(Margin + 2, 12, 5, 9, accent);
  g.fillRect(Margin, 14, 9, 5, accent);
  g.fillRect(Margin + 3, 15, 3, 3, Ink);
  size_t length = strlen(s.title);
  if (length <= 19)
    medium(g, Margin + 16, 11, s.title, length, Paper, true);
  else
    caps(g, Margin + 16, 13, s.title, Paper, length > 22 ? 0 : 1);
  bool connected = s.view != View::Standby;
  int x = connected ? 192 : 173;
  caps(g, x, 13, connected ? "USB" : "OFFLINE", Muted, 0);
  // The small connector has two exposed pins at its right edge.
  g.drawRect(216, 13, 9, 7, connected ? accent : Muted);
  g.drawFastHLine(213, 16, 3, Muted);
  g.drawFastHLine(225, 14, 3, Muted);
  g.drawFastHLine(225, 18, 3, Muted);
}
void footer(GFXcanvas16 &g, const char *s, uint16_t accent) {
  g.drawFastHLine(Margin, 211, Width, Rule);
  g.drawFastHLine(Margin, 211, 22, accent);
  size_t length = strlen(s);
  if (length * TypeAdvance <= Width)
    medium(g, Margin, 220, s, length, Muted);
  else {
    style(g, nullptr, Muted);
    label(g, Margin, 223, s);
  }
}

constexpr const char *numerals[] = {
    "01110110111101111011110111101101110", "00100011000010000100001000010001110",
    "01110110110001100110011001100011111", "11110000110001101110000110001111110",
    "00011001110111111011111110001100011", "11111110001111000011000111101101110",
    "00110011001100011110110111101101110", "11111000110011000110011000110001100",
    "01110110111101101110110111101101110", "01110110111101101111000110011001100"};
int numberWidth(const char *s, int scale) {
  int n = 0;
  for (; *s; ++s) n += (*s == ':' ? 2 : 6) * scale;
  return n ? n - scale : 0;
}
void number(GFXcanvas16 &g, int x, int y, const char *s, int scale, uint16_t c) {
  for (; *s; ++s) {
    if (*s == ':') {
      g.fillRect(x, y + 2 * scale, scale, scale, c);
      g.fillRect(x, y + 5 * scale, scale, scale, c);
      x += 2 * scale;
    } else if (*s >= '0' && *s <= '9') {
      const char *bits = numerals[*s - '0'];
      for (int row = 0; row < 7; ++row)
        for (int col = 0; col < 5; ++col)
          if (bits[5 * row + col] == '1')
            g.fillRect(x + col * scale, y + row * scale, scale, scale, c);
      x += 6 * scale;
    }
  }
}

struct Time {
  char digits[6] = {};
  char suffix[3] = {};
};
bool parseTime(const char *s, Time &t) {
  // Locale short times can have a narrow no-break space, sanitized to '?' by AI1.
  while (*s == ' ') ++s;
  int n = 0;
  while (isdigit(static_cast<unsigned char>(*s)) && n < 2) t.digits[n++] = *s++;
  if (!n || (*s != ':' && *s != '.')) return false;
  ++s;
  t.digits[n++] = ':';
  for (int i = 0; i < 2; ++i) {
    if (!isdigit(static_cast<unsigned char>(*s))) return false;
    t.digits[n++] = *s++;
  }
  while (*s == ' ' || *s == '?') ++s;
  if (!*s) return true;
  if (strlen(s) != 2 || (toupper(s[0]) != 'A' && toupper(s[0]) != 'P') || toupper(s[1]) != 'M')
    return false;
  t.suffix[0] = toupper(s[0]);
  t.suffix[1] = 'M';
  return true;
}

void clockFace(GFXcanvas16 &g, const Screen &s) {
  Time t;
  if (!parseTime(s.status, t)) {
    heading(g, Margin, 88, Width, s.status);
    return;
  }
  constexpr int scale = 7;
  int x = Margin + 2, y = 53;
  number(g, x + 2, y + 2, t.digits, scale, Ink);
  number(g, x, y, t.digits, scale, Paper);
  caps(g, x + numberWidth(t.digits, scale) + 8, y + 7 * scale - 8, t.suffix, Paper);
}

bool digits(const char *&s, char *out, int size) {
  while (*s == ' ') ++s;
  int n = 0;
  while (isdigit(static_cast<unsigned char>(*s)) && n < size - 1) out[n++] = *s++;
  out[n] = 0;
  return n && !isdigit(static_cast<unsigned char>(*s));
}
void countHero(GFXcanvas16 &g, const Screen &s) {
  const char *suffix = s.status;
  char value[25];
  if (!digits(suffix, value, sizeof(value)) || (*suffix && *suffix != ' ')) {
    heading(g, Margin, 86, Width, s.status);
    return;
  }
  while (*suffix == ' ') ++suffix;
  int scale = 7;
  while (scale > 1 && numberWidth(value, scale) > 128) --scale;
  if (numberWidth(value, scale) > 128) {
    heading(g, Margin, 86, Width, s.status);
    return;
  }
  number(g, Margin + 2, 45, value, scale, Paper);
  caps(g, Margin + 2, 103, suffix, Paper, strlen(suffix) > 18 ? 0 : 1);
}

bool providerCounts(const char *s, char *claude, char *codex) {
  if (strncmp(s, "Claude ", 7)) return false;
  s += 7;
  if (!digits(s, claude, 8)) return false;
  while (*s == ' ') ++s;
  if (*s == '?') {
    ++s;
    while (*s == ' ') ++s;
  } // AI1's ASCII middle dot
  if (strncmp(s, "Codex ", 6)) return false;
  s += 6;
  if (!digits(s, codex, 8)) return false;
  while (*s == ' ') ++s;
  return !*s;
}
void countsBody(GFXcanvas16 &g, const Screen &s) {
  char values[2][8];
  if (!providerCounts(s.detail, values[0], values[1])) {
    paragraph(g, s.detail, 148, 207);
    return;
  }
  const char *names[] = {"Claude", "Codex"};
  g.drawFastVLine(120, 149, 45, Rule);
  for (int i = 0; i < 2; ++i) {
    int x = i == 0 ? Margin : 134;
    caps(g, x, 149, names[i], Muted);
    heading(g, x, 189, 92, values[i]);
  }
}
} // namespace

bool animates(const Screen &s) { return s.view != View::Clock && s.mascot; }

Band motion(GFXcanvas16 &g, const Screen &s, uint32_t frame) {
  landscape(g, s, animates(s) ? frame : 0);
  if (s.view == View::Clock) clockFace(g, s);
  if (s.view == View::Counts) countHero(g, s);
  return {ArtTop, artHeight(s.view)};
}

void render(GFXcanvas16 &g, const Screen &s, uint32_t frame) {
  const auto accent = palette(s.view).glow;
  g.fillScreen(Ink);
  header(g, s, accent);
  motion(g, s, frame);
  if (s.view == View::Counts)
    countsBody(g, s);
  else if (s.view == View::Clock) {
    style(g, Large, Paper);
    if (width(g, s.detail) > Width - 30) style(g, Bold, Paper);
    if (width(g, s.detail) <= Width - 30) {
      g.drawRect(Margin, 175, 17, 16, accent);
      g.drawFastHLine(Margin, 179, 17, accent);
      g.fillRect(Margin + 3, 173, 2, 4, accent);
      g.fillRect(Margin + 12, 173, 2, 4, accent);
      g.fillRect(Margin + 4, 183, 3, 3, accent);
      label(g, Margin + 29, 192, s.detail);
    } else
      paragraph(g, s.detail, 166, 207);
  } else {
    bool message = s.view == View::Message;
    heading(g, Margin, message ? 120 : 158, Width, s.status);
    paragraph(g, s.detail, message ? 131 : 168, 208);
  }
  footer(g, s.footer, accent);
}
} // namespace panel
