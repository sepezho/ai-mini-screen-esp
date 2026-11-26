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
  if (!strcmp(title, "Agent roster")) return View::Roster;
  if (!strcmp(title, "Compact roster")) return View::Compact;
  if (!strcmp(title, "Limits")) return View::Limits;
  if (!strcmp(title, "Token usage")) return View::Usage;
  if (tone == '3') return View::Attention;
  if (!strcmp(status, "Turn complete")) return View::Complete;
  if (!strcmp(title, "Local time")) return View::Clock;
  if (!strcmp(title, "Active agents")) return View::Counts;
  if (!strcmp(title, "Message")) return View::Message;
  return tone == '4' ? View::Working : View::Idle;
}

bool decimal(const char *s, uint32_t &out) {
  if (!*s) return false;
  out = 0;
  for (; *s; ++s) {
    if (*s < '0' || *s > '9' || out > (UINT32_MAX - (*s - '0')) / 10) return false;
    out = out * 10 + *s - '0';
  }
  return true;
}

bool parseRow(char *field, AgentRow &row) {
  if (*field != 'C' && *field != 'O') return false;
  row.provider = *field++ == 'C' ? Provider::Claude : Provider::Codex;
  char *separator = strchr(field, ':');
  if (!separator || separator - field < 2 || separator - field > 4) return false;
  *separator = 0;
  uint32_t id;
  if (!decimal(field, id) || id == 0 || !separator[1] || strlen(separator + 1) > 24) return false;
  copyField(row.id, field);
  copyField(row.caption, separator + 1);
  return true;
}
} // namespace

bool decodeScreen(char *line, Screen &out) {
  const bool current = !strncmp(line, "AI3|", 4);
  const bool roster = current || !strncmp(line, "AI2|", 4);
  if (!roster && strncmp(line, "AI1|", 4)) return false;
  constexpr int LegacyFields = 6, AI2Fields = 10, AI3Fields = 13;
  constexpr int MaxFields = AI3Fields + Screen::MaxRows;
  const int detailFields = current ? AI3Fields : AI2Fields;
  char *fields[MaxFields] = {line + 4};
  int count = 1;
  char *split;
  while ((split = strchr(fields[count - 1], '|'))) {
    if (count == MaxFields) return false;
    *split = 0;
    fields[count++] = split + 1;
  }
  if (roster ? (count < detailFields || count > detailFields + Screen::MaxRows) : count != LegacyFields)
    return false;
  const char tone = fields[0][0];
  if (strlen(fields[0]) != 1 || tone < '2' || tone > '4' ||
      (strcmp(fields[1], "0") && strcmp(fields[1], "1")))
    return false;
  out.view = classify(tone, fields[2], fields[3]);
  out.mascot = fields[1][0] == '1';
  out.tone = tone - '0';
  copyField(out.title, fields[2]);
  copyField(out.status, fields[3]);
  copyField(out.detail, fields[4]);
  if (!current) out.detail[104] = 0;
  copyField(out.footer, fields[5]);
  if (out.view == View::Message &&
      !strcmp(out.detail, "Send text from AI Screen or its command line."))
    copyField(out.detail, "Send a message from your Mac.");
  if (!roster) return true;
  if (!decimal(fields[6], out.claudeTotal) || !decimal(fields[7], out.codexTotal) ||
      !decimal(fields[8], out.page) || !decimal(fields[9], out.pages) || out.page == 0 ||
      out.page > out.pages)
    return false;
  if (current) {
    if (!decimal(fields[10], out.claudeSubs) || !decimal(fields[11], out.codexSubs) ||
        (strcmp(fields[12], "0") && strcmp(fields[12], "1")))
      return false;
    out.showSubs = fields[12][0] == '1';
  }
  out.hasTotals = true;
  out.rowCount = count - detailFields;
  for (int i = 0; i < out.rowCount; ++i)
    if (!parseRow(fields[detailFields + i], out.rows[i])) return false;
  return true;
}

Provider featuredProvider(const Screen &s) {
  if (!strcmp(s.title, "Claude") || !strcmp(s.title, "Claude Code")) return Provider::Claude;
  if (!strcmp(s.title, "Codex") || !strcmp(s.title, "OpenAI") || !strcmp(s.title, "OpenAI Codex"))
    return Provider::Codex;
  return Provider::None;
}

bool sameScreen(const Screen &a, const Screen &b) {
  if (a.view != b.view || a.mascot != b.mascot || a.hasTotals != b.hasTotals ||
      ((a.view == View::Roster || a.view == View::Compact || a.view == View::Counts) &&
       a.tone != b.tone) || strcmp(a.title, b.title) ||
      strcmp(a.status, b.status) || strcmp(a.detail, b.detail) || strcmp(a.footer, b.footer) ||
      a.claudeTotal != b.claudeTotal || a.codexTotal != b.codexTotal || a.page != b.page ||
      a.pages != b.pages || a.rowCount != b.rowCount || a.showSubs != b.showSubs ||
      (a.showSubs && (a.claudeSubs != b.claudeSubs || a.codexSubs != b.codexSubs)))
    return false;
  for (int i = 0; i < a.rowCount; ++i)
    if (a.rows[i].provider != b.rows[i].provider || strcmp(a.rows[i].id, b.rows[i].id) ||
        strcmp(a.rows[i].caption, b.rows[i].caption))
      return false;
  return true;
}
