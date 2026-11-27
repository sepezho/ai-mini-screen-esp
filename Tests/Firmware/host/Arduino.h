#pragma once
#include <algorithm>
#include <cassert>
#include <cmath>
#include <cstdint>
#include <cstdlib>
#include <cstring>
#include <deque>
#include <string>
#include <vector>

#define PROGMEM
using String = std::string;
using boolean = bool;
class __FlashStringHelper;
inline float radians(float degrees) { return degrees * 0.01745329252f; }

class Print {
public:
  virtual size_t write(uint8_t) = 0;
  size_t print(const char *s) {
    size_t n = 0;
    while (*s) n += write(static_cast<uint8_t>(*s++));
    return n;
  }
};

inline uint32_t testMillis = 0;
inline uint32_t millis() { return testMillis; }
inline void delay(int) {}
constexpr int OUTPUT = 1, HIGH = 1, FSPI = 0;
inline void pinMode(int, int) {}
inline void digitalWrite(int, int) {}
inline void analogWrite(int, int) {}

struct TestSerial {
  std::deque<char> bytes;
  std::string replies;
  size_t rxSize = 0;
  size_t setRxBufferSize(size_t size) {
    rxSize = size;
    return size;
  }
  void begin(int baud) { assert(baud == 115200 && rxSize >= 415); }
  void println(const char *s) {
    replies += s;
    replies += '\n';
  }
  size_t available() const { return bytes.size(); }
  int read() {
    char c = bytes.front();
    bytes.pop_front();
    return c;
  }
  void feed(const std::string &s) { bytes.insert(bytes.end(), s.begin(), s.end()); }
};
inline TestSerial Serial;
