// Picture handling without any Windows parts, so that it can be tested anywhere.
#pragma once
#include <cstdint>
#include <cstring>

constexpr int SLOTS = 4;  // textures the game takes turns with

enum State : uint32_t { Idle = 0, Recording = 1, Saving = 2, Saved = 3, Failed = 4 };
enum Mode : uint32_t { Off = 0, Live = 1, Stepped = 2 };

// Shared with ZCCamcorder.lua: same fields in the same order there.
struct Control {
  uint32_t gameBeat, helperBeat;
  uint32_t mode;       // set by the game: what to record now
  uint32_t hold;       // 1 while nothing should be written, in Live
  uint32_t microphone; // 1 for the sound of an old camera
  uint32_t width, height, fps;
  uint32_t texture[SLOTS];
  uint32_t published;  // pictures the game has finished; number n is in slot (n - 1) % SLOTS
  uint32_t taken;      // the last of them written to the file (Stepped waits for this)
  uint32_t state;
  uint32_t frames;     // written to the file
  uint32_t late;       // times in Live where a picture had to be shown twice
  uint32_t error;
  float peak;          // loudness of the game's sound
  float slowest;       // longest time spent on one picture, in ms
  char step[64];       // what was being done, for errors
  char file[520];      // UTF-8
};

// RGBA to NV12, BT.709 with video levels. Size has to be even.
inline void toNV12(const uint8_t* rgba, int rowBytes, int width, int height, uint8_t* out) {
  uint8_t* uv = out + width * height;
  for (int y = 0; y < height; y++) {
    const uint8_t* p = rgba + size_t(y) * rowBytes;
    uint8_t* line = out + size_t(y) * width;
    for (int x = 0; x < width; x++)
      line[x] = uint8_t((11966 * p[x * 4] + 40254 * p[x * 4 + 1] + 4064 * p[x * 4 + 2] + (16 << 16) + 32768) >> 16);
  }
  for (int y = 0; y < height; y += 2) {
    const uint8_t* a = rgba + size_t(y) * rowBytes;
    const uint8_t* b = a + rowBytes;
    uint8_t* line = uv + size_t(y / 2) * width;
    for (int x = 0; x < width / 2; x++) {
      const int i = x * 8;
      const int r = a[i] + a[i + 4] + b[i] + b[i + 4], g = a[i + 1] + a[i + 5] + b[i + 1] + b[i + 5], bl = a[i + 2] + a[i + 6] + b[i + 2] + b[i + 6];
      line[x * 2] = uint8_t((-6596 * r - 22189 * g + 28785 * bl + (128 << 18) + 131072) >> 18);
      line[x * 2 + 1] = uint8_t((28785 * r - 26145 * g - 2640 * bl + (128 << 18) + 131072) >> 18);
    }
  }
}
