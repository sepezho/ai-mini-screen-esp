#include "ProviderArt.h"
#include <Fonts/FreeSans9pt7b.h>
#include <Fonts/FreeSansBold9pt7b.h>
#include <Fonts/FreeSansBold12pt7b.h>
#include <algorithm>
#include <ctype.h>
#include <stdio.h>
#include <string.h>

namespace panel {
namespace {
constexpr int Margin = 12;

int contentWidth(GFXcanvas16 &g) { return g.width() - 2 * Margin; }
bool shortDisplay(GFXcanvas16 &g) { return g.height() < 200; }
int topOfArt(GFXcanvas16 &g) { return shortDisplay(g) ? 23 : ArtTop; }
int footerLine(GFXcanvas16 &g) { return g.height() - (shortDisplay(g) ? 18 : 29); }
int cardHeight(GFXcanvas16 &g) { return shortDisplay(g) ? 28 : 58 + (g.height() - Side) / 4; }
int portraitHeight(GFXcanvas16 &g) { return shortDisplay(g) ? 44 : 93 + (g.height() - Side) / 2; }
bool isRoster(const Screen &s) { return s.view == View::Roster || s.view == View::Compact; }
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
// strokes to seven pixels wide by eleven high. Transparent ink works over the canvas.
constexpr int TypeAdvance = 8;
void medium(GFXcanvas16 &g, int x, int y, const char *s, int n, uint16_t color,
            bool upper = false, int advance = TypeAdvance) {
  static GFXcanvas1 cell(6, 8);
  if (!cell.getBuffer()) {
    style(g, nullptr, color);
    g.setCursor(x, y);
    for (int i = 0; i < n; ++i) g.write(s[i]);
    return;
  }
  for (int i = 0; i < n; ++i, x += advance) {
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
    const int maxCharacters = maxWidth / TypeAdvance;
    const int length = strlen(s);
    medium(g, x, baseline - 10, s, length < maxCharacters ? length : maxCharacters, Paper);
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
    char part[181];
    int n = 0, space = 0;
    while (text[start + n]) {
      part[n] = text[start + n];
      part[n + 1] = 0;
      if ((advance ? (n + 1) * advance : width(g, part)) > contentWidth(g)) break;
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
  if (bottom < top + 8) return;
  style(g, Small, Muted);
  Line lines[10];
  const int largeLimit = std::min(10, (bottom - top + 1) / 17);
  int count = wrap(g, text, lines, largeLimit, true);
  int step = 17, offset = 12;
  if (count > largeLimit) {
    const int mediumLimit = std::min(10, (bottom - top + 1) / 13);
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
    int limit = std::min(10, (bottom - top + 1) / step);
    count = wrap(g, text, lines, limit, true);
    if (count > limit) count = wrap(g, text, lines, limit, false);
    if (count > limit) count = limit;
  }
  for (int i = 0; i < count; ++i) {
    g.setCursor(Margin, top + offset + step * i);
    for (int j = 0; j < lines[i].length; ++j) g.write(uint8_t(text[lines[i].start + j]));
  }
}

void header(GFXcanvas16 &g, const Screen &s, uint16_t accent) {
  const bool connected = s.view != View::Standby;
  const int y = shortDisplay(g) ? 8 : 13;
  const int plug = g.width() - 24;
  const int status = plug - (connected ? 24 : 43);
  const int textX = Margin + 16;
  const int available = status - textX - 7;
  const int length = strlen(s.title);
  g.fillRect(Margin + 2, y - 1, 5, 9, accent);
  g.fillRect(Margin, y + 1, 9, 5, accent);
  g.fillRect(Margin + 3, y + 2, 3, 3, Ink);
  if (length * TypeAdvance <= available && !shortDisplay(g)) {
    medium(g, textX, y - 2, s.title, length, Paper, true);
  } else {
    char title[25];
    const int fit = std::min(length, available / 6);
    memcpy(title, s.title, fit);
    title[fit] = 0;
    caps(g, textX, y, title, Paper, 0);
  }
  caps(g, status, y, connected ? "USB" : "OFFLINE", Muted, 0);
  g.drawRect(plug, y, 9, 7, connected ? accent : Muted);
  g.drawFastHLine(plug - 3, y + 3, 3, Muted);
  g.drawFastHLine(plug + 9, y + 1, 3, Muted);
  g.drawFastHLine(plug + 9, y + 5, 3, Muted);
}

void footer(GFXcanvas16 &g, const char *s, uint16_t accent, int reserve = 0) {
  const int y = footerLine(g);
  const int available = contentWidth(g) - reserve;
  g.drawFastHLine(Margin, y, contentWidth(g), Rule);
  g.drawFastHLine(Margin, y, 22, accent);
  int length = strlen(s);
  if (length * TypeAdvance <= available && !shortDisplay(g))
    medium(g, Margin, y + 9, s, length, Muted);
  else {
    const int fit = std::min(length, available / 6);
    style(g, nullptr, Muted);
    g.setCursor(Margin, y + (shortDisplay(g) ? 5 : 12));
    for (int i = 0; i < fit; ++i) g.write(uint8_t(s[i]));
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
    heading(g, Margin + 2, topOfArt(g) + portraitHeight(g) / 2 + 6, contentWidth(g) - 4, s.status);
    return;
  }
  int scale = shortDisplay(g) ? 4 : 7;
  while (scale > 1 && numberWidth(t.digits, scale) + 24 > contentWidth(g)) --scale;
  const int x = Margin + 2, y = topOfArt(g) + (portraitHeight(g) - 7 * scale) / 2;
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
    heading(g, Margin, topOfArt(g) + portraitHeight(g) / 2 + 8, contentWidth(g), s.status);
    return;
  }
  while (*suffix == ' ') ++suffix;
  const int limit = std::min(128, contentWidth(g));
  int scale = shortDisplay(g) ? 3 : 7;
  while (scale > 1 && numberWidth(value, scale) > limit) --scale;
  if (numberWidth(value, scale) > limit) {
    heading(g, Margin, topOfArt(g) + portraitHeight(g) / 2 + 8, contentWidth(g), s.status);
    return;
  }
  number(g, Margin + 2, topOfArt(g) + (shortDisplay(g) ? 6 : 13), value, scale, Paper);
  const int fit = contentWidth(g) / 6;
  char labelText[25];
  snprintf(labelText, sizeof(labelText), "%.*s", fit, suffix);
  caps(g, Margin + 2, topOfArt(g) + portraitHeight(g) - (shortDisplay(g) ? 10 : 22),
       labelText, Paper, 0);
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
  const int top = topOfArt(g) + portraitHeight(g) + (shortDisplay(g) ? 8 : 24);
  char values[2][8];
  if (!providerCounts(s.detail, values[0], values[1])) {
    paragraph(g, s.detail, top, footerLine(g) - 4);
    return;
  }
  const char *names[] = {"Claude", "Codex"};
  const int center = g.width() / 2;
  g.drawFastVLine(center, top, std::min(45, footerLine(g) - top - 4), Rule);
  for (int i = 0; i < 2; ++i) {
    const int x = i == 0 ? Margin : center + Margin;
    caps(g, x, top, names[i], Muted);
    heading(g, x, std::min(top + 40, footerLine(g) - 5), center - 2 * Margin, values[i]);
  }
}
bool showCards(const Screen &s) {
  return s.hasTotals && (isRoster(s) || s.view == View::Counts);
}

void integerLabel(char *buffer, size_t length, uint32_t value) {
  snprintf(buffer, length, "%lu", static_cast<unsigned long>(value));
}

void providerCards(GFXcanvas16 &g, const Screen &s, uint32_t frame) {
  const bool showArt = s.mascot && s.view != View::Compact;
  const bool animated = showArt && s.tone != 2;
  const int w = (contentWidth(g) - 4) / 2, h = cardHeight(g), y = topOfArt(g);
  const bool concise = w < 94;
  for (int i = 0; i < 2; ++i) {
    const int x = Margin + (w + 4) * i;
    const auto provider = i == 0 ? Provider::Claude : Provider::Codex;
    const auto total = i == 0 ? s.claudeTotal : s.codexTotal;
    const auto subs = i == 0 ? s.claudeSubs : s.codexSubs;
    const auto color = providerColor(provider);
    const int scale = shortDisplay(g) || concise ? 1 : 2;
    g.fillRoundRect(x, y, w, h, 6, Surface);
    caps(g, x + 8, y + (shortDisplay(g) ? 4 : 8),
         i == 0 ? (concise ? "Claude" : "Claude Code") : (concise ? "Codex" : "OpenAI Codex"),
         color, 0);
    if (showArt)
      providerArt(g, provider, x + 7, y + h - 19 * scale,
                  scale, frame, animated && total != 0);

    char count[12], badge[17];
    integerLabel(count, sizeof(count), total);
    snprintf(badge, sizeof(badge), "%lu sub", static_cast<unsigned long>(subs));
    int badgeWidth = 6 * strlen(badge);
    if (badgeWidth > w - 14) {
      // Keep unusually large counts on screen; a separate badge label can take
      // up more space than its number on the narrowest card.
      integerLabel(badge, sizeof(badge), subs);
      badgeWidth = 6 * strlen(badge);
    }

    int available = showArt ? w - 14 - 24 * scale : w - 14;
    if (shortDisplay(g)) {
      // The landscape strip uses a single baseline for mascot, badge and total.
      if (s.showSubs) available -= badgeWidth + 5;
      style(g, nullptr, Paper);
      int right = x + w - 8;
      if (width(g, count) > available && s.showSubs) {
        // Large counters use the whole row and keep the badge visibly below
        // the provider label, even when both values are at their maximum.
        caps(g, x + 35, y + h - 10, badge, Muted, 0);
        style(g, nullptr, Paper);
      } else if (s.showSubs) {
        caps(g, right - badgeWidth, y + h - 10, badge, Muted, 0);
        right -= badgeWidth + 5;
        style(g, nullptr, Paper);
      }
      label(g, right - width(g, count), y + h - 10, count);
      continue;
    }

    style(g, Large, Paper);
    if (width(g, count) > available) style(g, Bold, Paper);
    int countBaseline = y + h - (s.showSubs ? 19 : 11);
    if (width(g, count) > available) {
      style(g, nullptr, Paper);
      countBaseline -= 8;
    }
    label(g, x + w - 9 - width(g, count), countBaseline, count);
    if (s.showSubs)
      caps(g, x + w - 8 - badgeWidth, y + h - 13, badge, Muted, 0);
  }
}

void compact(GFXcanvas16 &g, int x, int baseline, int available, const char *value) {
  style(g, Small, Paper);
  if (width(g, value) <= available) {
    label(g, x, baseline, value);
    return;
  }
  char shortened[31];
  unsigned length = strlen(value);
  if (int(length) * 7 <= available) {
    medium(g, x, baseline - 10, value, length, Paper, false, 7);
    return;
  }
  memcpy(shortened, value, length + 1);
  style(g, nullptr, Paper);
  int capacity = available / 6;
  if (int(length) > capacity) {
    shortened[capacity - 2] = '.';
    shortened[capacity - 1] = '.';
    shortened[capacity] = 0;
  }
  label(g, x, baseline - 9, shortened);
}

void roster(GFXcanvas16 &g, const Screen &s) {
  const int top = topOfArt(g) + cardHeight(g) + (shortDisplay(g) ? 5 : 12);
  const int step = (footerLine(g) - top) / Screen::MaxRows;
  const bool concise = g.width() < 210;
  const int captionInset = concise ? 42 : 83;
  for (int i = 0; i < s.rowCount; ++i) {
    const AgentRow &row = s.rows[i];
    const int y = top + i * step, rowHeight = step - (shortDisplay(g) ? 2 : 3);
    const auto color = providerColor(row.provider);
    g.fillRoundRect(Margin, y, contentWidth(g), rowHeight, 4, Surface);
    g.fillRect(Margin + 1, y + (shortDisplay(g) ? 3 : 6), 2,
               rowHeight - (shortDisplay(g) ? 6 : 12), color);
    char labelText[13];
    snprintf(labelText, sizeof(labelText), "%s%s",
             row.provider == Provider::Claude ? (concise ? "C" : "Claude ")
                                               : (concise ? "O" : "Codex "),
             row.id);
    caps(g, Margin + 8, y + (rowHeight - 7) / 2, labelText, color, 0);
    const int available = contentWidth(g) - captionInset - 6;
    if (shortDisplay(g)) {
      const int length = strlen(row.caption);
      if (length * TypeAdvance <= available) {
        medium(g, Margin + captionInset, y + (rowHeight - 11) / 2, row.caption, length, Paper);
      } else {
        char shortened[25];
        snprintf(shortened, sizeof(shortened), "%s", row.caption);
        const int fit = available / 6;
        if (length > fit) {
          shortened[fit - 2] = '.';
          shortened[fit - 1] = '.';
          shortened[fit] = 0;
        }
        style(g, nullptr, Paper);
        label(g, Margin + captionInset, y + (rowHeight - 7) / 2, shortened);
      }
    } else {
      compact(g, Margin + captionInset, y + rowHeight / 2 + 4, available, row.caption);
    }
  }
  if (!s.rowCount) {
    heading(g, Margin, top + 32, contentWidth(g), "No active agents");
    paragraph(g, "Start Claude Code or Codex.", top + 49, footerLine(g) - 7);
  }
  char pagination[25] = {};
  if (s.pages > 1) {
    snprintf(pagination, sizeof(pagination), "%lu/%lu", static_cast<unsigned long>(s.page),
             static_cast<unsigned long>(s.pages));
  }
  const int paginationWidth = 6 * strlen(pagination);
  footer(g, s.status, s.tone == 3 ? rgb(249, 183, 102) : providerColor(Provider::None),
         paginationWidth ? paginationWidth + 6 : 0);
  if (paginationWidth)
    caps(g, g.width() - Margin - paginationWidth, footerLine(g) + (shortDisplay(g) ? 5 : 10),
         pagination, Muted, 0);
}

void countSummary(GFXcanvas16 &g, const Screen &s) {
  char total[12];
  uint64_t count = uint64_t(s.claudeTotal) + s.codexTotal;
  snprintf(total, sizeof(total), "%llu", static_cast<unsigned long long>(count));
  const int top = topOfArt(g) + cardHeight(g) + (shortDisplay(g) ? 12 : 33);
  caps(g, Margin, top, "Active agents", Muted, 1);
  int scale = shortDisplay(g) ? 4 : 6;
  for (; scale > 1 && numberWidth(total, scale) > contentWidth(g); --scale) {}
  number(g, Margin, top + 21, total, scale, Paper);
}

void metrics(GFXcanvas16 &g, const Screen &s, uint16_t accent) {
  const bool shallow = shortDisplay(g);
  const int top = topOfArt(g);
  const int rowHeight = shallow ? 13 : 23;
  const int firstRow = top + (shallow ? 13 : 27);
  const int footerY = footerLine(g);
  if (shallow)
    caps(g, Margin + 2, top + 1, s.status, accent, 0);
  else
    heading(g, Margin, top + 16, contentWidth(g), s.status);

  const char *part = s.detail;
  if (!*part) {
    paragraph(g, "No data yet", firstRow + 6, footerY - 3);
  }
  for (int i = 0; i < 6 && *part; ++i) {
    const int y = firstRow + i * rowHeight;
    if (y + rowHeight > footerY) break;
    const char *end = strchr(part, '~');
    const int length = std::min(30, int(end ? end - part : strlen(part)));
    char line[31];
    memcpy(line, part, length);
    line[length] = 0;
    if (length) {
      g.fillRoundRect(Margin, y, contentWidth(g), rowHeight - 2, shallow ? 3 : 5, Surface);
      g.fillRect(Margin + 1, y + 2, 2, rowHeight - 6, accent);
      if (shallow)
        caps(g, Margin + 7, y + 2, line, Paper, 0);
      else
        compact(g, Margin + 8, y + 15, contentWidth(g) - 16, line);
    }
    if (!end) break;
    part = end + 1;
  }
  footer(g, s.footer, accent);
}

void portrait(GFXcanvas16 &g, const Screen &s, uint32_t frame) {
  const int top = topOfArt(g), h = portraitHeight(g);
  g.fillRoundRect(Margin, top, contentWidth(g), h, 8, Surface);
  const auto provider = featuredProvider(s);
  if (s.mascot && provider != Provider::None) {
    const int scale = shortDisplay(g) ? 2 : 4;
    providerArt(g, provider, (g.width() - 24 * scale) / 2, top + (h - 18 * scale) / 2, scale, frame,
                s.view == View::Working || s.view == View::Complete);
  } else {
    style(g, Bold, providerColor(provider));
    label(g, Margin + 12, top + h / 2 + 2,
          s.view == View::Standby ? "USB display" : s.view == View::Message ? "Message" : "Agent activity");
  }
}
} // namespace

bool animates(const Screen &s) {
  if (!s.mascot || s.view == View::Compact) return false;
  if (showCards(s)) return s.tone != 2 && (s.claudeTotal || s.codexTotal);
  return featuredProvider(s) != Provider::None &&
         (s.view == View::Working || s.view == View::Complete);
}

Band motion(GFXcanvas16 &g, const Screen &s, uint32_t frame) {
  const int top = topOfArt(g), h = portraitHeight(g);
  if (showCards(s)) {
    providerCards(g, s, frame);
    return {top, cardHeight(g)};
  }
  if (s.view == View::Clock) {
    g.fillRoundRect(Margin, top, contentWidth(g), h, 8, Surface);
    clockFace(g, s);
  } else if (s.view == View::Counts) {
    g.fillRoundRect(Margin, top, contentWidth(g), h, 8, Surface);
    countHero(g, s);
  } else if (s.view != View::Message && s.view != View::Limits && s.view != View::Usage) {
    portrait(g, s, frame);
  }
  return {top, h};
}

void render(GFXcanvas16 &g, const Screen &s, uint32_t frame) {
  const auto accent = s.tone == 3 ? rgb(249, 183, 102) : providerColor(featuredProvider(s));
  const bool shallow = shortDisplay(g);
  const int detailsTop = topOfArt(g) + portraitHeight(g);
  const int footerY = footerLine(g);
  g.fillScreen(Ink);
  header(g, s, accent);
  if (s.view == View::Limits || s.view == View::Usage) {
    metrics(g, s, accent);
    return;
  }
  motion(g, s, frame);
  if (isRoster(s)) {
    roster(g, s);
    return;
  }
  if (s.view == View::Counts) {
    if (s.hasTotals) countSummary(g, s); else countsBody(g, s);
  } else if (s.view == View::Clock) {
    const int y = shallow ? footerY - 29 : footerY - 36;
    style(g, Large, Paper);
    if (width(g, s.detail) > contentWidth(g) - 30) style(g, Bold, Paper);
    if (width(g, s.detail) <= contentWidth(g) - 30) {
      g.drawRect(Margin, y, 17, 16, accent);
      g.drawFastHLine(Margin, y + 4, 17, accent);
      g.fillRect(Margin + 3, y - 2, 2, 4, accent);
      g.fillRect(Margin + 12, y - 2, 2, 4, accent);
      g.fillRect(Margin + 4, y + 8, 3, 3, accent);
      label(g, Margin + 29, y + 17, s.detail);
    } else
      paragraph(g, s.detail, detailsTop + 9, footerY - 4);
  } else {
    const bool message = s.view == View::Message;
    const int headingY = message ? (shallow ? 47 : 76) : detailsTop + (shallow ? 21 : 33);
    heading(g, Margin, headingY, contentWidth(g), s.status);
    paragraph(g, s.detail, headingY + (shallow ? 6 : 12), footerY - 3);
  }
  footer(g, s.footer, accent);
}
} // namespace panel
