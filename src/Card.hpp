#pragma once
#include "SnapShade.hpp"

namespace snap {
// A view over the frozen BGRA frame. Strides may be negative after rotation.
struct Image { const uint8_t* pixels; int w, h, stride; int step = 4; };

struct OcrLine {
    Rect box;
    std::string text;
    // Character alignment estimates from CTC peaks, indexed by UTF-8 byte.
    std::vector<int> centers;
};

// All coordinates, including the short boxes skipped by the recognizer, are
// in the same upright view. Only add to the existing protected pixel set.
void protectCardFields(std::vector<Rect>& masks, const std::vector<OcrLine>& lines,
                       const std::vector<Rect>& regions, Image image);
} // namespace snap
