// SPDX-License-Identifier: GPL-3.0-or-later
#pragma once

#include <cstdint>

namespace idroid::video {

struct Aperture {
  uint32_t top = 0, rows = 0;
};

inline bool black(const uint8_t* p) { return (p[0] | p[1] | p[2]) < 4; }

// The panel has a copy of the presentation layer, never the decoder's target.
// For a vertical clip the missing video plane can extend well beyond one
// screen width. Only a player tied to the foreground may use an unbounded
// region. A browser still needs visible content on both sides of the hole.
inline Aperture aperture(const uint8_t* rgba, uint32_t w, uint32_t h,
                         uint64_t source_w, uint64_t source_h, bool player) {
  if (!rgba || w < 128 || h < w || h > 8192 || !source_w || !source_h) return {};
  const uint32_t limit = player || source_h > source_w ? h : w;
  Aperture best;
  uint32_t start = 0;
  auto finish = [&](uint32_t end) {
    uint32_t rows = end - start;
    if ((player || (start && end < h)) && rows >= w / 3 && rows <= limit && rows > best.rows)
      best = {start, rows};
  };
  for (uint32_t y = 0; y < h; ++y) {
    const uint8_t* row = rgba + 4 * y * w;
    unsigned dark = 0;
    for (unsigned i = 0; i < 48; ++i) dark += black(row + 4 * ((2*i+1)*w/96));
    if (dark >= 28) continue;
    finish(y);
    start = y + 1;
  }
  finish(h);
  return best;
}

}  // namespace idroid::video
