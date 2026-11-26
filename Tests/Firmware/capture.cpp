#include <fstream>
#include <iostream>
#include <stdexcept>
#include "AIScreen.ino"
#include "Landscape.h"

namespace {
struct Fixture {
  const char *name;
  View view;
  const char *wire;
};
constexpr Fixture fixtures[] = {
    {"idle", View::Idle, "AI1|2|1|Agent activity|Idle|Waiting for agents|0 working  0 waiting"},
    {"working", View::Working, "AI1|4|1|Codex|Working|Processing request|1 working  0 waiting"},
    {"attention", View::Attention,
     "AI1|3|1|Claude|Approval needed|Open the agent's terminal to respond.|1 working  1 waiting"},
    {"completion", View::Complete,
     "AI1|4|1|Codex|Turn complete|Ready for the next task.|0 working  0 waiting"},
    {"counts", View::Counts,
     "AI1|2|1|Active agents|3 working|Claude  1   Codex  2|4 recent sessions"},
    {"clock", View::Clock, "AI1|2|0|Local time|21:42|Thu, Nov 26|1 working  0 waiting"},
    {"message", View::Message,
     "AI1|2|1|Message|New message|The lanterns are ready for the night shift.|0 working  0 "
     "waiting"},
    {"standby", View::Standby, ""}};

void tick(uint32_t ms) {
  testMillis = ms;
  loop();
}
void send(const std::string &s, uint32_t ms) {
  Serial.feed(s);
  tick(ms);
}
void checkPixels(uint32_t frame) {
  GFXcanvas16 reference(panel::Side, panel::Side);
  panel::render(reference, screen, frame);
  assert(std::equal(display.glass.begin(), display.glass.end(), reference.getBuffer()));
}
void raw(std::ofstream &out) {
  for (uint16_t c : display.glass) {
    int r = c >> 11, g = c >> 5 & 63, b = c & 31;
    const char rgb[] = {char((r << 3) | (r >> 2)), char((g << 2) | (g >> 4)),
                        char((b << 3) | (b >> 2))};
    out.write(rgb, 3);
  }
  if (!out) throw std::runtime_error("Writing capture failed");
}
void checkLayout() {
  // Only the full-bleed illustrated strip may touch the glass edges.
  uint16_t background = display.glass[0];
  for (int y = 0; y < 240; ++y) {
    if (y >= panel::ArtTop && y < panel::ArtTop + panel::artHeight(screen.view)) continue;
    for (int x = 0; x < 240; ++x)
      if (x < 10 || x >= 230 || y < 9 || y >= 232) assert(display.glass[y * 240 + x] == background);
  }
}
void protocolTests() {
  tick(0);
  assert(screen.view == View::Standby && display.height == 240);
  send("WHO", 1);
  assert(Serial.replies.empty());
  send("AMI\r\n", 2);
  assert(Serial.replies == "ROLE=aiscreen\n");
  std::string event = fixtures[1].wire;
  send(event.substr(0, 12), 100);
  assert(screen.view == View::Standby);
  send(event.substr(12) + "\n", 101);
  assert(screen.view == View::Working && display.height == 240);
  int writes = display.writes;
  send(event + "\n", 102);
  assert(display.writes == writes);
  send("AI1|7|1|A|B|C|D\nAI1|2|2|A|B|C|D\nAI1|2|1|A|B|C\nAI1|2|1|A|B|C|D|e\n", 103);
  send(event + std::string(250, 'x') + "\n", 104);
  send(event + std::string(1, '\0') + "x\n", 105);
  assert(display.writes == writes && lastEvent == 102);
  tick(181);
  assert(display.top == panel::ArtTop && display.height == 98);
  send("AI1|4|0|Codex|Working|Busy|1 working\n", 182);
  writes = display.writes;
  tick(2000);
  assert(display.writes == writes);
  tick(6182);
  assert(screen.view == View::Working);
  tick(6183);
  assert(screen.view == View::Standby && display.height == 240);
  send(std::string(fixtures[3].wire) + "\n", 6300);
  writes = display.writes;
  send("AI1|2|1|Codex|Turn complete|Ready for the next task.|0 working  0 waiting\n", 6301);
  assert(screen.view == View::Complete && display.writes == writes && sceneStart == 6300);
  send("AI1|3|1|Local time|Custom prompt|Review in the terminal|1 waiting\n", 6320);
  assert(screen.view == View::Attention);
  send("AI1|2|1|Message|Ready|Send text from AI Screen or its command line.|USB display\n", 6330);
  assert(!strstr(screen.detail, "AI Screen"));
  std::string longText(104, 'W');
  send("AI1|2|1|" + std::string(24, 'W') + "|" + std::string(24, 'W') + "|" + longText + "|" +
           std::string(36, 'W') + "\n",
       6350);
  assert(screen.detail == longText);
  checkLayout();
  send("AI1|2|0|Message|New message|" + longText + "|USB\n", 6400);
  checkLayout();
  send(std::string(fixtures[1].wire) + "\n", UINT32_MAX - 40);
  tick(40);
  assert(screen.view == View::Working && display.top == panel::ArtTop);
  tick(6100);
  assert(screen.view == View::Standby);
}

void still(const char *name, const std::string &wire, const std::string &dir, uint32_t start) {
  send(wire + "\n", start);
  tick(start + 4 * panel::FrameMillis);
  checkLayout();
  checkPixels((testMillis - sceneStart) / panel::FrameMillis);
  std::ofstream file(dir + "/" + name + ".rgb", std::ios::binary);
  raw(file);
}
void capture(const Fixture &fixture, const std::string &dir, uint32_t start) {
  // Enter through the real timeout/serial reader for each independent scene.
  tick(start - 1);
  if (*fixture.wire)
    send(std::string(fixture.wire) + "\n", start);
  else {
    send(std::string(fixtures[0].wire) + "\n", start - 6001);
    tick(start);
  }
  assert(screen.view == fixture.view);
  std::ofstream file(dir + "/" + fixture.name + ".rgb", std::ios::binary);
  for (uint32_t i = 0; i < 64; ++i) {
    const int previous = display.writes;
    tick(start + i * panel::FrameMillis);
    assert(i == 0 || display.writes == previous + (panel::animates(screen) ? 1 : 0));
    if (i > 0 && panel::animates(screen))
      assert(display.top == panel::ArtTop && display.height < 240);
    checkPixels(i);
    checkLayout();
    raw(file);
  }
}
} // namespace

int main(int argc, char **argv) {
  if (argc != 2) return 2;
  setup();
  protocolTests();
  uint32_t start = 20000;
  for (auto &fixture : fixtures) {
    capture(fixture, argv[1], start);
    start += 16000;
  }
  const std::string dir = argv[1];
  still("message-limit", "AI1|2|1|Message|New message|" + std::string(104, 'W') + "|USB display",
        dir, start);
  still("mascot-off", "AI1|4|0|Codex|Working|Processing request|1 working  0 waiting", dir,
        start + 1000);
  still("clock-24h", "AI1|2|1|Local time|23.59|November 26, 2026|0 working  0 waiting", dir,
        start + 2000);
  still("clock-12h", "AI1|2|0|Local time|9:07?AM|Nov 26, 2026|0 working  0 waiting", dir,
        start + 2500);
  still("clock-locale", "AI1|2|1|Local time|noon|Thursday, November 26|0 working  0 waiting", dir,
        start + 3000);
  still("counts-wide",
        "AI1|2|0|Active agents|1234 working|Claude  789   Codex  445|1234 recent sessions", dir,
        start + 4000);
  still("field-limits",
        "AI1|2|0|" + std::string(24, 'M') + "|" + std::string(24, 'W') + "|" +
            std::string(104, 'W') + "|" + std::string(36, 'W'),
        dir, start + 5000);
  std::cout << "AI1, rollover, bounds, partial SPI and 519 full-render comparisons passed.\n";
}
