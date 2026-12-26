#pragma once
#include "SnapShade.hpp"

namespace snap {
// Locate axis-aligned QR codes. Never decodes their contents.
std::vector<Rect> findQR(const uint8_t* bgra, int width, int height, int stride);
} // namespace snap
