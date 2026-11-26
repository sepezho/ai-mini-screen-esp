#include "Screen.h"
#include <string.h>

namespace {
template <size_t N> void copyField(char (&out)[N], const char *value) {
  size_t n = 0;
  while (value[n] && n + 1 < N) {
    const unsigned char c = value[n];
    out[n++] = c >= 32 && c <= 126 ? char(c) : '?';
  }
  out[n] = 0;
}

View classify(char tone, const char *title, const char *status) {
  if (tone == '3') return View::Attention;
  if (!strcmp(status, "Turn complete")) return View::Complete;
  if (!strcmp(title, "Local time")) return View::Clock;
  if (!strcmp(title, "Active agents")) return View::Counts;
  if (!strcmp(title, "Message")) return View::Message;
  return tone == '4' ? View::Working : View::Idle;
}
} // namespace

bool decodeAI1(char *line, Screen &out) {
  if (strncmp(line, "AI1|", 4)) return false;
  char *fields[6] = {line + 4};
  for (int i = 1; i < 6; ++i) {
    char *split = strchr(fields[i - 1], '|');
    if (!split) return false;
    *split = 0;
    fields[i] = split + 1;
  }
  const char tone = fields[0][0];
  if (strchr(fields[5], '|') || strlen(fields[0]) != 1 || tone < '2' || tone > '4' ||
      (strcmp(fields[1], "0") && strcmp(fields[1], "1")))
    return false;
  out.view = classify(tone, fields[2], fields[3]);
  out.mascot = fields[1][0] == '1';
  copyField(out.title, fields[2]);
  copyField(out.status, fields[3]);
  copyField(out.detail, fields[4]);
  copyField(out.footer, fields[5]);
  if (out.view == View::Message &&
      !strcmp(out.detail, "Send text from AI Screen or its command line."))
    copyField(out.detail, "Send a message from your Mac.");
  return true;
}

bool sameScreen(const Screen &a, const Screen &b) {
  return a.view == b.view && a.mascot == b.mascot && !strcmp(a.title, b.title) &&
         !strcmp(a.status, b.status) && !strcmp(a.detail, b.detail) && !strcmp(a.footer, b.footer);
}
