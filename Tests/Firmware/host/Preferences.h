#pragma once

#include "Arduino.h"

inline bool preferenceStorageAvailable = true;
inline bool preferenceWritesFail = false;
inline bool savedOrientationExists = false;
inline uint8_t savedOrientation = 0;
inline unsigned orientationWrites = 0;

class Preferences {
public:
  bool begin(const char *space, bool readOnly) {
    assert(!open && !strcmp(space, "ai-screen") && !readOnly);
    open = preferenceStorageAvailable;
    return open;
  }
  void end() { open = false; }
  uint8_t getUChar(const char *key, uint8_t defaultValue) {
    assert(open && !strcmp(key, "rotation"));
    return savedOrientationExists ? savedOrientation : defaultValue;
  }
  size_t putUChar(const char *key, uint8_t value) {
    assert(open && !strcmp(key, "rotation"));
    if (preferenceWritesFail) return 0;
    savedOrientation = value;
    savedOrientationExists = true;
    ++orientationWrites;
    return 1;
  }

private:
  bool open = false;
};
