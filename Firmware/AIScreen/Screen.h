#pragma once

#include <stddef.h>
#include <stdint.h>

// AI1 has no view identifier. Translate its legacy view titles and completion
// sentinel once, on receipt. Rendering and animation only consume this enum.
enum class View { Standby, Idle, Working, Attention, Complete, Counts, Clock, Message };

struct Screen {
  View view = View::Standby;
  bool mascot = true;
  char title[25] = "Standby";
  char status[25] = "Waiting for USB";
  char detail[105] = "Connect your Mac to wake the display.";
  char footer[37] = "ESP32-C6  /  USB DISPLAY";
};

bool decodeAI1(char *line, Screen &out);
bool sameScreen(const Screen &a, const Screen &b);
