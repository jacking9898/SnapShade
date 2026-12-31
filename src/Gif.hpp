#pragma once
#include <cstdint>
#include <iosfwd>
#include <vector>

namespace snap {
// Stream opaque, already-redacted top-down BGRA frames. The caller owns
// the output stream and must discard incomplete output on any exception.
class GifWriter {
public:
    GifWriter(std::ostream& out, int width, int height);
    GifWriter(const GifWriter&) = delete;
    GifWriter& operator=(const GifWriter&) = delete;
    void add(const uint8_t* bgra, int stride, int delayCentiseconds);
    void finish();

private:
    std::ostream& out;
    int width, height;
    bool finished = false;
    std::vector<uint8_t> previous;
};
} // namespace snap
