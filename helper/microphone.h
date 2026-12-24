// The sound of a small camera microphone: one channel, no deep bass, little treble, loud parts squashed, some hiss.
#pragma once
#include <cmath>
#include <cstdint>

class CameraMicrophone {
  struct Filter {
    double b0, b1, b2, a1, a2, x1 = 0, x2 = 0, y1 = 0, y2 = 0;
    Filter(bool high, double hz, double q) {
      const double w = 6.283185307 * hz / 48000, c = cos(w), a = sin(w) / (2 * q), a0 = 1 + a;
      b0 = (high ? 1 + c : 1 - c) / 2 / a0; b1 = (high ? -(1 + c) : 1 - c) / a0; b2 = b0;
      a1 = -2 * c / a0; a2 = (1 - a) / a0;
    }
    double operator()(double x) {
      const double y = b0 * x + b1 * x1 + b2 * x2 - a1 * y1 - a2 * y2;
      x2 = x1; x1 = x; y2 = y1; y1 = y;
      return y;
    }
  };
  Filter low{false, 5200, 0.7}, low2{false, 6500, 0.9}, high{true, 170, 0.8};
  double level = 0.05; uint32_t noise = 1;
public:
  void process(int16_t* s, int frames) {
    for (int i = 0; i < frames; i++) {
      double x = high((s[i * 2] + s[i * 2 + 1]) / 65536.0);
      const double loud = fabs(x);
      level += (loud - level) * (loud > level ? 0.002 : 0.00002);  // automatic level: quick down, slow up
      x *= 0.22 / (level + 0.06);
      x = tanh(x * 1.6);
      noise = noise * 1664525u + 1013904223u;
      x += (double(noise) / 4294967296.0 - 0.5) * 0.012;
      x = low2(low(x));
      s[i * 2] = s[i * 2 + 1] = int16_t(fmax(-1, fmin(1, x)) * 32767);
    }
  }
};
