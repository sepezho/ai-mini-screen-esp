#pragma once

#include <stdint.h>

// ST7789 native panel size and orientation are deliberately separate from the
// framebuffer size. The Adafruit driver applies the panel's RAM offsets.
struct BoardProfile {
  const char *id;
  uint16_t panelWidth, panelHeight;
  uint8_t rotation;
  int8_t sck, mosi, cs, dc, reset, backlight;
  uint8_t backlightDuty = 255;
  int8_t otherChipSelect = -1;

  constexpr int width() const { return rotation % 2 ? panelHeight : panelWidth; }
  constexpr int height() const { return rotation % 2 ? panelWidth : panelHeight; }
};

// Array indices match -DAI_SCREEN_BOARD in Firmware/boards.json.
constexpr BoardProfile boardProfiles[] = {
    {"waveshare-esp32-c6-lcd-1-3", 240, 240, 2, 7, 6, 14, 15, 21, 22},
    {"waveshare-esp32-c6-lcd-1-47", 172, 320, 2, 7, 6, 14, 15, 21, 22, 127, 4},
    {"waveshare-esp32-c6-lcd-1-54", 240, 240, 2, 1, 2, 11, 3, 4, 6, 255, 17},
    {"waveshare-esp32-c6-touch-lcd-1-54", 240, 240, 2, 1, 2, 11, 3, 4, 6, 255, 17},
    {"waveshare-esp32-s3-lcd-1-47", 172, 320, 2, 40, 45, 42, 41, 39, 48},
    {"waveshare-esp32-s3-lcd-1-47b", 172, 320, 2, 40, 45, 42, 41, 39, 46},
    {"waveshare-esp32-s3-lcd-1-69-v1", 240, 280, 2, 6, 7, 5, 4, 8, 15},
    {"waveshare-esp32-s3-touch-lcd-1-69", 240, 280, 2, 6, 7, 5, 4, 8, 15},
    {"esp32-s3-devkitc-waveshare-1-14", 135, 240, 1, 6, 7, 5, 4, 8, 15},
    {"esp32-s3-devkitc-waveshare-2-0", 240, 320, 1, 6, 7, 5, 4, 8, 15},
};

#ifndef AI_SCREEN_BOARD
#define AI_SCREEN_BOARD 0
#endif

static_assert(AI_SCREEN_BOARD >= 0 && AI_SCREEN_BOARD < sizeof(boardProfiles) / sizeof(*boardProfiles),
              "Unknown AI Screen board profile");
constexpr BoardProfile board = boardProfiles[AI_SCREEN_BOARD];
