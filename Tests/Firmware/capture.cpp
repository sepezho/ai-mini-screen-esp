#include <fstream>
#include <iostream>
#include <stdexcept>
#include "AIScreen.ino"

namespace {
struct Fixture {
  const char *name;
  View view;
  const char *wire;
};
constexpr Fixture fixtures[] = {
    {"idle", View::Roster, "AI2|2|1|Agent roster|0 working  0 waiting|||0|0|1|1"},
    {"roster", View::Roster,
     "AI3|4|1|Agent roster|3 working  1 waiting|||3|2|1|2|2|1|1|C01:Reading files|O02:Running tests|"
     "C2048:Needs approval|O04:Reviewing changes"},
    {"working", View::Working, "AI1|4|1|Codex|Working|Processing request|1 working  0 waiting"},
    {"attention", View::Attention,
     "AI1|3|1|Claude|Approval needed|Open the agent's terminal to respond.|1 working  1 waiting"},
    {"completion", View::Complete,
     "AI1|4|1|Codex|Turn complete|Ready for the next task.|0 working  0 waiting"},
    {"counts", View::Counts,
     "AI2|2|1|Active agents|3 working||3 observed agents|1|2|1|1"},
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
  GFXcanvas16 reference(display.logicalWidth, display.logicalHeight);
  panel::render(reference, screen, frame);
  assert(std::equal(display.glass.begin(), display.glass.end(), reference.getBuffer()));
}
void raw(std::ofstream &out, const uint16_t *pixels, const uint16_t *end) {
  for (; pixels != end; ++pixels) {
    uint16_t c = *pixels;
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
    for (int x = 0; x < 240; ++x)
      if (x < 10 || x >= 230 || y < 9 || y >= 232) assert(display.glass[y * 240 + x] == background);
  }
}
std::string identity(unsigned turns) {
  const bool sideways = turns % 2;
  const int w = sideways ? board.height() : board.width();
  const int h = sideways ? board.width() : board.height();
  return std::string("ROLE=aiscreen3|") + board.id + "|" + std::to_string(w) + "|" +
         std::to_string(h) + "\nROTATION|" + std::to_string(turns * 90) + "\nCANVAS|1\n";
}

void rotateTests() {
  assert(normalCanvas.getBuffer() && normalCanvas.getBuffer() == sidewaysCanvas.getBuffer());
  assert(quarterTurns == 0 && orientationWrites == 0);
  send(std::string(fixtures[1].wire) + "\n", 0);
  assert(screen.view == View::Roster && screen.rowCount == 4);
  Serial.replies.clear();
  send("ROT", 1);
  assert(Serial.replies.empty());
  send("ATE|90\r\n", 2);
  assert(Serial.replies == identity(1) && quarterTurns == 1 && savedOrientation == 1);
  assert(display.angle == (board.rotation + 1) % 4 && orientationWrites == 1);
  assert(display.logicalWidth == board.height() && display.logicalHeight == board.width());
  assert(screen.view == View::Roster && screen.rowCount == 4 && display.height == canvas->height());
  checkPixels(0);

  Serial.replies.clear();
  int writes = display.writes;
  send("ROTATE|90\n", 3);
  assert(Serial.replies == identity(1) && orientationWrites == 1 && display.writes == writes);

  Serial.replies.clear();
  send("ROTATE|360\nROTATE|01\nROTATE|90|0\nROTATE|\nROTATE|9\r0\n", 4);
  send("ROTATE|90" + std::string(1, '\0') + "\n", 5);
  send("ROTATE|" + std::string(480, '0') + "\n", 6);
  assert(Serial.replies == std::string("ROTATION|ERR\nROTATION|ERR\nROTATION|ERR\nROTATION|ERR\n") +
                             "ROTATION|ERR\nROTATION|ERR\nROTATION|ERR\n");
  assert(quarterTurns == 1 && orientationWrites == 1 && display.writes == writes);
  Serial.replies.clear();
  send("ROTATE|180\n", 7);
  assert(Serial.replies == identity(2) && savedOrientation == 2 && orientationWrites == 2);
  assert(display.angle == (board.rotation + 2) % 4 && display.logicalWidth == board.width());
  checkPixels(0);

  Serial.replies.clear();
  preferenceWritesFail = true;
  send("ROTATE|270\n", 8);
  preferenceWritesFail = false;
  assert(Serial.replies == "ROTATION|ERR\n" && quarterTurns == 2 && orientationWrites == 2);

  Serial.replies.clear();
  send("ROTATE|270\n", 9);
  assert(Serial.replies == identity(3) && savedOrientation == 3 && orientationWrites == 3);
  assert(display.angle == (board.rotation + 3) % 4 && display.logicalWidth == board.height());
  checkPixels(0);

  Serial.replies.clear();
  screen = Screen{};
  settings.end();
  setup();
  send("WHOAMI\n", 10);
  assert(Serial.replies == identity(3) && savedOrientation == 3 && orientationWrites == 3);
  assert(canvas == &sidewaysCanvas);
  checkPixels(0);

  Serial.replies.clear();
  send("ROTATE|0\n", 11);
  assert(Serial.replies == identity(0) && savedOrientation == 0 && orientationWrites == 4);
  assert(canvas == &normalCanvas && display.angle == board.rotation);
  checkPixels(0);

  Serial.replies.clear();
  savedOrientation = 255;
  settings.end();
  setup();
  send("WHOAMI\n", 12);
  assert(Serial.replies == identity(0) && quarterTurns == 0 && orientationWrites == 4);

  Serial.replies.clear();
  settings.end();
  preferenceStorageAvailable = false;
  setup();
  send("ROTATE|90\nROTATE|0\n", 13);
  assert(Serial.replies == "ROTATION|ERR\n" + identity(0));
  assert(quarterTurns == 0 && canvas == &normalCanvas && orientationWrites == 4);
  preferenceStorageAvailable = true;
  savedOrientationExists = false;
  setup();
  Serial.replies.clear();
}

std::string canvasStart() {
  return "CANVAS|BEGIN|" + std::to_string(display.logicalWidth) + "|" +
         std::to_string(display.logicalHeight) + "\n";
}

std::string pixels(size_t count, unsigned color) {
  std::string line = "CANVAS|PIXELS|";
  while (count) {
    const auto n = std::min<size_t>(count, UINT16_MAX);
    char run[9];
    snprintf(run, sizeof(run), "%04x%04x", static_cast<unsigned>(n), color);
    line += run;
    count -= n;
  }
  return line + "\n";
}

void canvasTests() {
  const std::string fallback = std::string(fixtures[2].wire) + "\n";
  auto expect = [](const std::string &line, uint32_t now, const std::string &reply) {
    Serial.replies.clear();
    send(line, now);
    assert(Serial.replies == reply);
  };
  uint32_t t = 200;
  send(fallback, t);
  const auto priorGlass = display.glass;
  size_t capacity = display.glass.size();
  int writes = display.writes;

  expect(canvasStart(), ++t, "CANVAS|NEXT\n");
  assert(upload.active && !canvasVisible && display.writes == writes);
  std::string chunk = "CANVAS|PIXELS|";
  for (unsigned i = 0; i < 50; ++i) {
    char run[9];
    snprintf(run, sizeof(run), "0001%04x", i);
    chunk += run;
  }
  expect(chunk.substr(0, 160), ++t, "");
  expect(chunk.substr(160) + "\r\n", ++t, "CANVAS|NEXT\n");
  tick(t += 160);
  assert(upload.active && display.writes == writes && display.glass == priorGlass);
  expect(pixels(capacity - 50, 0xBEEF), ++t, "CANVAS|NEXT\n");
  assert(display.writes == writes);
  expect("CANVAS|END\n", ++t, "CANVAS|OK\n");
  assert(canvasVisible && !upload.active && display.writes == ++writes && display.top == 0 &&
         display.height == display.logicalHeight);
  for (size_t i = 0; i < capacity; ++i) assert(display.glass[i] == (i < 50 ? i : 0xBEEF));

  const auto acceptedGlass = display.glass;
  expect("CANVAS|KEEP\n", t += 3000, "");
  assert(lastEvent == t && display.writes == writes);
  expect(canvasStart(), ++t, "CANVAS|NEXT\n");
  expect("CANVAS|PIXELS|0001F800\n", ++t, "CANVAS|NEXT\n");
  expect("CANVAS|PIXELS|00000000\n", ++t, "CANVAS|ERR\n");
  assert(canvasVisible && !upload.active && display.writes == writes && display.glass == acceptedGlass);
  expect("CANVAS|KEEP\n", t += 5900, "");
  tick(t + StandbyMillis);
  assert(canvasVisible && display.writes == writes && display.glass == acceptedGlass);
  tick(t += StandbyMillis + 1);
  assert(!canvasVisible && display.writes == ++writes && screen.view == View::Standby);
  expect("CANVAS|KEEP\n", ++t, "CANVAS|ERR\n");

  auto reject = [&](const std::string &line) {
    expect(canvasStart(), ++t, "CANVAS|NEXT\n");
    expect(line, ++t, "CANVAS|ERR\n");
    assert(!upload.active && !canvasVisible);
  };
  reject("CANVAS|BEGIN|99|99\n");
  reject("CANVAS|END\n");
  reject("CANVAS|PIXELS|\n");
  reject("CANVAS|PIXELS|FFFF\n");
  reject("CANVAS|PIXELS|0001g000\n");
  reject("CANVAS|PIXELS|0000ABCD\n");
  reject("CANVAS|PIXELS|" + chunk.substr(14) + "0001ffff\n");
  reject("CANVAS|PIXELS|0001AB" + std::string(1, '\0') + "D\n");
  reject("CANVAS|PIXELS|" + std::string(480, '1') + "\n");
  reject(pixels(capacity + 1, 0x1234));
  expect("CANVAS|END\n", ++t, "CANVAS|ERR\n");
  expect("CANVAS|PIXELS|0001FFFF\n", ++t, "CANVAS|ERR\n");

  // A repeated structured frame repaints the glass when leaving Canvas.
  for (const auto *wire : {fixtures[2].wire, fixtures[0].wire, fixtures[1].wire}) {
    const std::string frame = std::string(wire) + "\n";
    send(frame, ++t);
    expect(canvasStart(), ++t, "CANVAS|NEXT\n");
    expect(pixels(capacity, 0x001F), ++t, "CANVAS|NEXT\n");
    expect("CANVAS|END\n", ++t, "CANVAS|OK\n");
    expect(frame, ++t, "");
    assert(!canvasVisible && !upload.active);
    checkPixels((t - sceneStart) / panel::FrameMillis);
    expect(canvasStart(), ++t, "CANVAS|NEXT\n");
    expect("CANVAS|PIXELS|0001FFFF\n", ++t, "CANVAS|NEXT\n");
    expect(frame, ++t, "");
    assert(!canvasVisible && !upload.active);
    checkPixels((t - sceneStart) / panel::FrameMillis);
  }

  // Absolute rotation changes geometry and cancels the pending raster.
  expect(canvasStart(), ++t, "CANVAS|NEXT\n");
  expect("ROTATE|0\n", ++t, identity(0));
  assert(upload.active);
  expect("ROTATE|90\n", ++t, "CANVAS|ERR\n" + identity(1));
  assert(!upload.active && !canvasVisible);
  expect(canvasStart(), ++t, "CANVAS|NEXT\n");
  expect(pixels(capacity, 0xF800), ++t, "CANVAS|NEXT\n");
  expect("CANVAS|END\n", ++t, "CANVAS|OK\n");
  assert(canvasVisible && display.height == board.width());
  expect("ROTATE|0\n", ++t, identity(0));
  assert(!canvasVisible && display.height == board.height());

  // Upload deadlines use unsigned elapsed time across millis() wraparound.
  t = UINT32_MAX - 4000;
  send(fallback, t);
  expect(canvasStart(), t, "CANVAS|NEXT\n");
  expect("CANVAS|PIXELS|0001FFFF\n", ++t, "CANVAS|NEXT\n");
  writes = display.writes;
  expect("CANVAS|PIXELS|000", t, "");
  tick(t + UploadIdleMillis - 1);
  assert(upload.active && display.writes == writes && Serial.replies.empty());
  tick(t += UploadIdleMillis);
  assert(!upload.active && !canvasVisible && Serial.replies == "CANVAS|ERR\n" &&
         screen.view == View::Standby);

  expect(canvasStart(), t, "CANVAS|NEXT\n");
  for (uint32_t elapsed = 7000; elapsed < UploadLimitMillis; elapsed += 7000)
    expect("CANVAS|PIXELS|00010000\n", t + elapsed, "CANVAS|NEXT\n");
  Serial.replies.clear();
  tick(t + UploadLimitMillis);
  assert(!upload.active && Serial.replies == "CANVAS|ERR\n");

  screen = Screen{};
  lastEvent = 0;
  sceneStart = 0;
  dirty = true;
  Serial.replies.clear();
}

void protocolTests() {
  tick(0);
  assert(screen.view == View::Standby && display.height == 240);
  send("WHO", 1);
  assert(Serial.replies.empty());
  send("AMI\r\n", 2);
  assert(Serial.replies == identity(0));
  std::string event = fixtures[2].wire;
  send(event.substr(0, 12), 100);
  assert(screen.view == View::Standby);
  send(event.substr(12) + "\n", 101);
  assert(screen.view == View::Working && display.height == 240);
  int writes = display.writes;
  send(event + "\n", 102);
  assert(display.writes == writes);
  send("AI1|7|1|A|B|C|D\nAI1|2|2|A|B|C|D\nAI1|2|1|A|B|C\nAI1|2|1|A|B|C|D|e\n", 103);
  send(event + std::string(480, 'x') + "\n", 104);
  send(event + std::string(1, '\0') + "x\n", 105);
  assert(display.writes == writes && lastEvent == 102);
  tick(181);
  assert(display.top == panel::ArtTop && display.height == 93);
  send("AI1|4|0|Codex|Working|Busy|1 working\n", 182);
  writes = display.writes;
  tick(2000);
  assert(display.writes == writes);
  tick(6182);
  assert(screen.view == View::Working);
  tick(6183);
  assert(screen.view == View::Standby && display.height == 240);
  send(std::string(fixtures[4].wire) + "\n", 6300);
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
  send(std::string(fixtures[2].wire) + "\n", UINT32_MAX - 40);
  tick(40);
  assert(screen.view == View::Working && display.top == panel::ArtTop);
  tick(6100);
  assert(screen.view == View::Standby);
  send(std::string(fixtures[1].wire) + "\n", 6200);
  assert(screen.view == View::Roster && screen.rowCount == 4 && screen.claudeTotal == 3 &&
         screen.codexTotal == 2 && screen.page == 1 && screen.pages == 2);
  assert(screen.showSubs && screen.claudeSubs == 2 && screen.codexSubs == 1);
  assert(screen.rows[2].provider == Provider::Claude && !strcmp(screen.rows[2].id, "2048"));
  assert(!strcmp(screen.rows[1].caption, "Running tests"));
  send("AI2|2|1|Agent roster|Idle|||3|2|0|1\n"
       "AI2|2|1|Agent roster|Idle|||3|2|2|1\n"
       "AI2|2|1|Agent roster|Idle|||4294967296|2|1|1\n"
       "AI2|2|1|Agent roster|Idle|||3|2|1|1|A01:Running\n"
       "AI2|2|1|Agent roster|Idle|||3|2|1|1|C01:Long twenty five caption!\n"
       "AI2|2|1|Agent roster|Idle|||3|2|1|1|C01:A|C02:B|C03:C|C04:D|C05:E\n"
       "AI3|2|1|Agent roster|Idle|||3|2|1|1|1|2|2\n"
       "AI3|2|1|Agent roster|Idle|||3|2|1|1|x|2|1\n"
       "AI3|2|1|Agent roster|Idle|||3|2|1|1|0|2\n", 6201);
  assert(lastEvent == 6200 && screen.rowCount == 4);
  send("AI2|2|1|Agent roster|Idle|||3|2|2|2|O55:Ready for input\n", 6202);
  assert(lastEvent == 6202 && screen.page == 2 && screen.rowCount == 1 &&
         screen.rows[0].provider == Provider::Codex && !screen.showSubs);

  send("AI3|4|1|Compact roster|Idle|||3|2|1|1|2|0|0|C01:Thinking\n", 6203);
  assert(lastEvent == 6203 && screen.view == View::Compact && !panel::animates(screen) && !screen.showSubs);
  send("AI3|2|1|Limits|Your plan|Codex 5h 80%~Claude 5h 20%||3|2|1|1|0|0|1\n", 6204);
  assert(screen.view == View::Limits && !strcmp(screen.detail, "Codex 5h 80%~Claude 5h 20%"));
  send("AI3|2|1|Token usage|Local usage|" + std::string(180, 'x') + "||3|2|1|1|0|0|1\n", 6205);
  assert(screen.view == View::Usage && strlen(screen.detail) == 180 && !panel::animates(screen));
}

void still(const char *name, const std::string &wire, const std::string &dir, uint32_t start) {
  send(wire + "\n", start);
  tick(start + 4 * panel::FrameMillis);
  checkLayout();
  checkPixels((testMillis - sceneStart) / panel::FrameMillis);
  std::ofstream file(dir + "/" + name + ".rgb", std::ios::binary);
  raw(file, display.glass.data(), display.glass.data() + display.glass.size());
}
constexpr char compactWire[] =
    "AI3|4|1|Compact roster|3 working  1 waiting|||3|2|1|2|2|1|1|C01:Reading files|O02:Running tests|"
    "C2048:Needs approval|O04:Reviewing changes";
constexpr char limitsWire[] =
    "AI3|2|0|Limits|Remaining by window|Claude 5h: 82% left~Claude week: 54% left~"
    "Fable week: 41% left~Codex 5h: 93% left~Codex week: 32% left|Local data|0|0|1|1|0|0|1";
constexpr char usageWire[] =
    "AI3|2|0|Token usage|Local usage|Recent tokens  48k~GPT-6.2 Astra  30k~"
    "Claude Fable 5.2  18k|Observed token counts|0|0|1|1|0|0|1";

void responsive(const std::string &dir) {
  std::vector<std::pair<int, int>> sizes;
  std::ofstream detected(dir + "/profiles.txt");
  for (const auto &profile : boardProfiles) {
    const std::pair dimensions{profile.width(), profile.height()};
    detected << profile.id << ' ' << dimensions.first << ' ' << dimensions.second << '\n';
    if (std::find(sizes.begin(), sizes.end(), dimensions) == sizes.end()) sizes.push_back(dimensions);
  }
  const auto defaultLayouts = sizes.size();
  for (size_t i = 0; i < defaultLayouts; ++i) {
    const std::pair dimensions{sizes[i].second, sizes[i].first};
    if (std::find(sizes.begin(), sizes.end(), dimensions) == sizes.end()) sizes.push_back(dimensions);
  }
  for (size_t i = 0; i < sizes.size(); ++i) {
    const auto [w, h] = sizes[i];
    GFXcanvas16 copy(w, h), fresh(w, h);
    for (const auto *wire : {fixtures[1].wire, compactWire, fixtures[5].wire, fixtures[6].wire,
                            fixtures[7].wire, limitsWire, usageWire}) {
      std::string mutableWire(wire);
      Screen state;
      assert(decodeScreen(mutableWire.data(), state));
      panel::render(copy, state, 0);
      if (panel::animates(state)) {
        const auto area = panel::motion(copy, state, 4);
        assert(area.top > 0 && area.height > 0 && area.top + area.height < h);
        panel::render(fresh, state, 4);
        assert(std::equal(copy.getBuffer(), copy.getBuffer() + w * h, fresh.getBuffer()));
      }
      auto *pixels = copy.getBuffer();
      const uint16_t bg = *pixels;
      for (int x = 0; x < w; ++x) {
        for (int y = 0; y < h; ++y) {
          if ((x < 9 || x >= w - 9 || y < 5 || y >= h - 5) && pixels[y * w + x] != bg) {
            std::cerr << "Layout crossed viewport margin: " << state.title << " "
                      << w << "x" << h << " at " << x << "," << y << '\n';
            std::abort();
          }
        }
      }
      if (i < defaultLayouts && (wire == fixtures[1].wire || wire == limitsWire || wire == usageWire)) {
        const auto name = wire == fixtures[1].wire ? "roster" : wire == limitsWire ? "limits" : "usage";
        std::ofstream file(dir + "/adaptive-" + name + "-" + std::to_string(w) + "x" +
                           std::to_string(h) + ".rgb", std::ios::binary);
        raw(file, pixels, pixels + w * h);
      }
    }
  }
}
void capture(const Fixture &fixture, const std::string &dir, uint32_t start) {
  // Enter through the real timeout/serial reader for each independent scene.
  send("AI1|2|0|Agent activity|Idle|Waiting for agents|USB\n", start - 6002);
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
    raw(file, display.glass.data(), display.glass.data() + display.glass.size());
  }
}
} // namespace

int main(int argc, char **argv) {
  if (argc != 2) return 2;
  setup();
  rotateTests();
  canvasTests();
  if (std::string(argv[1]) == "--rotation-only") {
    std::cout << "Rotation and Canvas passed for " << board.id << ".\n";
    return 0;
  }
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
  still("roster-page-two", "AI2|4|1|Agent roster|3 working  1 waiting|||3|2|2|2|C05:Thinking",
        dir, start + 6000);
  still("compact", compactWire, dir, start + 7000);
  still("limits", limitsWire, dir, start + 7500);
  still("usage", usageWire, dir, start + 8000);
  responsive(dir);
  std::cout << "AI1–AI3, Canvas, persisted rotation, standby, partial SPI and responsive layout checks passed.\n";
}
