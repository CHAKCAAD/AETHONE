// S3.10 (item 5) — a tiny, dependency-free PNG encoder for the app icons the
// Windows runner extracts (32-bit RGBA, straight alpha). The image data goes
// out in STORED deflate blocks (no compression): an icon is at most a few
// tens of KB, it is encoded once and cached by the Dart side, and the runner
// links no zlib. Portable (host-testable); no Windows API here.
#pragma once

#include <cstdint>
#include <vector>

namespace aethone {
namespace iconpng {

// `rgba` holds width*height*4 bytes, rows top to bottom. Empty on a bad size.
std::vector<uint8_t> EncodeRgba(int width, int height, const uint8_t* rgba);

// The PNG CRC-32 and the zlib Adler-32 (exposed for the host test).
uint32_t Crc32(const uint8_t* data, size_t n, uint32_t crc = 0);
uint32_t Adler32(const uint8_t* data, size_t n);

}  // namespace iconpng
}  // namespace aethone
