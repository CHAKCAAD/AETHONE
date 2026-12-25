// S3.10 (item 5) — the app-icon PNG encoder: signature, chunk layout and
// CRCs, the stored zlib stream (Adler-32), multi-block images, bad sizes.
// Writes /tmp/icon_png_test.png for an independent decode (python zlib) in CI.
#include <cstdio>
#include <cstdlib>
#include <cstring>
#include <vector>

#include "icon_png.h"

using aethone::iconpng::Adler32;
using aethone::iconpng::Crc32;
using aethone::iconpng::EncodeRgba;

static int g_fail = 0;
#define CHECK(c)                                              \
  do {                                                        \
    if (!(c)) {                                               \
      std::fprintf(stderr, "FAIL %s:%d %s\n", __FILE__, __LINE__, #c); \
      ++g_fail;                                               \
    }                                                         \
  } while (0)

static uint32_t Be32(const uint8_t* p) {
  return (static_cast<uint32_t>(p[0]) << 24) | (static_cast<uint32_t>(p[1]) << 16) |
         (static_cast<uint32_t>(p[2]) << 8) | static_cast<uint32_t>(p[3]);
}

int main() {
  // known vectors
  const char* abc = "123456789";
  CHECK(Crc32(reinterpret_cast<const uint8_t*>(abc), 9) == 0xCBF43926u);
  CHECK(Adler32(reinterpret_cast<const uint8_t*>("Wikipedia"), 9) == 0x11E60398u);

  // bad sizes
  CHECK(EncodeRgba(0, 4, nullptr).empty());
  CHECK(EncodeRgba(4, -1, nullptr).empty());

  // a 200x200 image (> one 65535-byte stored block)
  const int w = 200, h = 200;
  std::vector<uint8_t> px(static_cast<size_t>(w) * h * 4);
  for (size_t i = 0; i < px.size(); ++i) px[i] = static_cast<uint8_t>(i * 7u);
  const std::vector<uint8_t> png = EncodeRgba(w, h, px.data());
  CHECK(png.size() > 8);
  static const uint8_t kSig[8] = {0x89, 'P', 'N', 'G', 0x0D, 0x0A, 0x1A, 0x0A};
  CHECK(std::memcmp(png.data(), kSig, 8) == 0);
  size_t pos = 8;
  int chunks = 0;
  bool sawEnd = false;
  while (pos + 12 <= png.size()) {
    const uint32_t len = Be32(&png[pos]);
    CHECK(pos + 12 + len <= png.size());
    const uint32_t crc = Be32(&png[pos + 8 + len]);
    CHECK(crc == Crc32(&png[pos + 4], len + 4));
    if (std::memcmp(&png[pos + 4], "IHDR", 4) == 0) {
      CHECK(Be32(&png[pos + 8]) == static_cast<uint32_t>(w));
      CHECK(Be32(&png[pos + 12]) == static_cast<uint32_t>(h));
      CHECK(png[pos + 16] == 8 && png[pos + 17] == 6);
    }
    if (std::memcmp(&png[pos + 4], "IEND", 4) == 0) sawEnd = true;
    pos += 12 + len;
    ++chunks;
  }
  CHECK(chunks == 3);
  CHECK(sawEnd);
  CHECK(pos == png.size());

  FILE* f = std::fopen("/tmp/icon_png_test.png", "wb");
  if (f != nullptr) {
    std::fwrite(png.data(), 1, png.size(), f);
    std::fclose(f);
  }
  if (g_fail == 0) std::printf("icon_png_test: OK (%zu bytes)\n", png.size());
  return g_fail == 0 ? 0 : 1;
}
