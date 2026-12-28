#pragma once
#include <cstdint>
#include <string>
#include <vector>

namespace snap {
struct Rect { int x, y, w, h; };
struct TextRun {
    Rect box;
    std::string text;
};

struct Result {
    std::vector<Rect> boxes;
    double milliseconds;
    // Session-only OCR regions. Only visibleText may feed the clipboard.
    std::vector<TextRun> runs{};
};

// Call on the recognition queue. No capture or network I/O is performed.
// The buffer is borrowed only during detect. Both it and the returned
// rectangles use physical pixels with origin at the top left.
void warmup(const std::string& modelDirectory);
Result detect(const uint8_t* bgra, int width, int height, int stride);
} // namespace snap
