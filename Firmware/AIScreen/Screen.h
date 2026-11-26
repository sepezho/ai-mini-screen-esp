#pragma once

#include <stddef.h>
#include <stdint.h>

enum class View { Standby, Idle, Working, Attention, Complete, Counts, Clock, Message, Roster, Compact, Limits, Usage };
enum class Provider : uint8_t { None, Claude, Codex };

struct AgentRow {
  Provider provider = Provider::None;
  char id[5] = {};
  char caption[25] = {};
};

struct Screen {
  static constexpr int MaxRows = 4;
  View view = View::Standby;
  bool mascot = true;
  uint8_t tone = 2;
  char title[25] = "Standby";
  char status[25] = "Waiting for USB";
  char detail[181] = "Connect your Mac to wake the display.";
  char footer[37] = "ESP32  /  USB DISPLAY";
  bool hasTotals = false;
  uint32_t claudeTotal = 0, codexTotal = 0;
  uint32_t page = 1, pages = 1;
  uint32_t claudeSubs = 0, codexSubs = 0;
  bool showSubs = false;
  int rowCount = 0;
  AgentRow rows[MaxRows];
};

bool decodeScreen(char *line, Screen &out);
bool sameScreen(const Screen &a, const Screen &b);
Provider featuredProvider(const Screen &screen);
