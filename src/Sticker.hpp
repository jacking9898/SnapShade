#pragma once
#include "SnapShade.hpp"

namespace snap {
// The decoration extends past the sensitive rectangle. Clip these bounds
// against the selection, never shrink the original protected rectangle.
Rect stickerBounds(Rect area);

// Premultiplied BGRA. Replace all pixels of area unconditionally. Only the
// added rounded edge outside it may blend with the destination.
void drawSticker(uint8_t* bgra, int width, int height, int stride, Rect area);
} // namespace snap
