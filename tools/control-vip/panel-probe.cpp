// SPDX-License-Identifier: GPL-3.0-or-later
// Read the existing tools/panel.py protocol without sending input or saving pixels.
// Run as the panel application in files/dev, never as a system service.
#include <algorithm>
#include <array>
#include <cerrno>
#include <chrono>
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <sys/socket.h>
#include <sys/un.h>
#include <unistd.h>
#include <vector>
#include <cstdint>

using Clock = std::chrono::steady_clock;
static bool receive(int fd, void *dest, size_t len) {
  auto p = static_cast<unsigned char *>(dest);
  while (len) {
    ssize_t n = read(fd, p, len);
    if (n < 0 && errno == EINTR) continue;
    if (n <= 0) return false;
    p += n;
    len -= n;
  }
  return true;
}

int main(int argc, char **argv) {
  if (argc != 4) {
    fprintf(stderr, "usage: panel-probe duration-ms top-percent bottom-percent\n");
    return 2;
  }
  int ms = atoi(argv[1]), top = atoi(argv[2]), bottom = atoi(argv[3]);
  if (ms < 100 || ms > 15000 || top < 0 || top >= bottom || bottom > 100) return 2;
  sockaddr_un addr{};
  addr.sun_family = AF_UNIX;
  strcpy(addr.sun_path, "files/panel.sock");
  int fd = socket(AF_UNIX, SOCK_STREAM | SOCK_CLOEXEC, 0);
  if (fd < 0 || connect(fd, reinterpret_cast<sockaddr*>(&addr), sizeof(addr)) != 0) {
    perror("panel"); return 3;
  }
  timeval tv{ms/1000,(ms%1000)*1000};
  if (setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &tv, sizeof(tv)) != 0) return 4;
  std::vector<uint8_t> data;
  std::array<uint32_t,4> hdr{};
  const auto start = Clock::now();
  int frames = 0;
  puts("elapsed_ms,width,height,mean_luma,black_pct,white_pct,difference");
  std::array<int,64*40> previous{};
  while (Clock::now()-start < std::chrono::milliseconds(ms)) {
    if (!receive(fd, hdr.data(), 16)) break;
    if (hdr[0] != 0x42464449) {
      switch (hdr[0]) {
        case 0x57504449: case 0x52534449: case 0x4C4B4449: case 0x4C474449:
        case 0x56474449: case 0x43474449: case 0x45474449: continue;
        default: return 5;
      }
    }
    const unsigned w = hdr[1], h = hdr[2];
    if (w < 32 || h < 32 || uint64_t(w)*h > 16777216) return 6;
    data.resize(size_t(w)*h*4);
    if (!receive(fd, data.data(), data.size())) return 7;
    int white = 0, black = 0, total = 0, delta = 0;
    for (int j = 0; j < 40; ++j) {
      size_t y = h*(80*top+(2*j+1)*(bottom-top))/8000;
      for (int i = 0; i < 64; ++i) {
        size_t x = w*(32+2*i+1)/192;
        auto rgb = &data[4*(y*w+x)];
        int value = (54*rgb[0]+183*rgb[1]+19*rgb[2]) >> 8;
        white += value >= 249;
        black += value < 5;
        total += value;
        int &old = previous[j*64+i];
        delta += abs(value-old);
        old = value;
      }
    }
    const double time = std::chrono::duration<double,std::milli>(Clock::now()-start).count();
    printf("%.2f,%u,%u,%.2f,%.2f,%.2f,%.2f\n", time,w,h,total/2560.,black/25.6,white/25.6,frames ? delta/2560. : 0.);
    frames++;
  }
  close(fd);
  return frames ? 0 : 8;
}
