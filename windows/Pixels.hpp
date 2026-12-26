#pragma once

#include "Sticker.hpp"
#include <algorithm>
#include <cstdint>
#include <cstring>
#include <vector>

namespace win {
// Both preview and export use crop-local coordinates. The preview can have
// a larger stride because its pixels live in the full-screen DIB.
struct StickerTarget {
    uint8_t* pixels;
    int width, height, stride;

    void draw(int left, int top, int right, int bottom) const {
        left = std::max(0, left);
        top = std::max(0, top);
        right = std::min(width, right);
        bottom = std::min(height, bottom);
        if (left >= right || top >= bottom) return;
        const snap::Rect area{left, top, right-left, bottom-top};
        // BitBlt can leave the fourth byte undefined. Normalize just the
        // sticker and its feathered border before blending into the DIB.
        const auto bounds = snap::stickerBounds(area);
        int x0 = std::max(0, bounds.x), x1 = std::min(width, bounds.x+bounds.w);
        int y0 = std::max(0, bounds.y), y1 = std::min(height, bounds.y+bounds.h);
        for (int y = y0; y < y1; ++y) {
            auto row = pixels+size_t(y)*stride;
            for (int x = x0; x < x1; ++x) row[4*x+3] = 255;
        }
        snap::drawSticker(pixels, width, height, stride, area);
    }
};

// Single-use export buffer: top-down BGRA for WIC, bottom-up DIB for Windows
// clipboard consumers. Never pass the source bitmap to either one.
struct Pixels {
    int width, height;
    std::vector<uint32_t> data;

    Pixels(const uint8_t* source, int sourceWidth, int left, int top, int w, int h)
        : width(w), height(h), data(size_t(width)*height) {
        for (int y = 0; y < height; ++y) {
            auto row = data.data()+size_t(y)*width;
            auto offset = size_t(y+top)*sourceWidth + left;
            std::memcpy(row, source+offset*4, size_t(width)*4);
            for (int x = 0; x < width; ++x) row[x] |= 0xff000000;
        }
    }

    void mask(int left, int top, int right, int bottom) {
        StickerTarget target{reinterpret_cast<uint8_t*>(data.data()), width, height, width*4};
        target.draw(left, top, right, bottom);
    }

    void bottomUp(uint8_t* destination) const {
        for (int y = 0; y < height; ++y) {
            std::memcpy(destination+size_t(height-y-1)*width*4,
                        data.data()+size_t(y)*width, size_t(width)*4);
        }
    }
};
} // namespace win
