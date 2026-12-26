#pragma once
#include "SnapShade.hpp"
#include <algorithm>
#include <array>
#include <cstddef>

namespace win {
enum class Tool { Undo, Reselect, Save, Cancel, Copy, None };

inline bool contains(snap::Rect r, int x, int y) {
    return x >= r.x && x < r.x+r.w && y >= r.y && y < r.y+r.h;
}

struct ToolStrip {
    snap::Rect bar{}, status{}, hint{}, meter{};
    std::array<snap::Rect, static_cast<std::size_t>(Tool::None)> buttons{};
    int scale = 96;
    int px(int n) const { return (n * scale + 48) / 96; }

    void place(int screenWidth, int screenHeight, int dpi, snap::Rect crop, bool alternate) {
        // Scale all coordinates, text and hit targets together on narrow displays.
        scale = std::max(1, std::min({dpi, screenWidth*96/576, screenHeight*96/60}));
        const int gap = px(8), w = px(560), h = px(44);
        int x = std::clamp(crop.x+crop.w-w, gap, std::max(gap, screenWidth-gap-w));
        int below = crop.y+crop.h+gap, above = crop.y-gap-h;
        bool useBottom = below+h+gap <= screenHeight || above < gap;
        int y = std::clamp(useBottom != alternate ? below : above, gap, std::max(gap, screenHeight-gap-h));
        bar = {x,y,w,h};
        auto slot = [&](int a, int b) {
            return snap::Rect{x+px(a),y+px(6),px(b)-px(a),h-2*px(6)};
        };
        buttons = {slot(284,327), slot(327,385), slot(385,425), slot(425,476), slot(482,554)};
        status = slot(30,146);
        hint = slot(146,280);

        // Keep the size handle above the crop if possible. Tab moves both
        // controls out of the way when they have to overlap a full-screen crop.
        const int mw = px(144), mh = px(28);
        int mx = std::clamp(crop.x, gap, std::max(gap, screenWidth-gap-mw));
        auto fits = [&](int left, int my) {
            return my >= gap && my+mh+gap <= screenHeight &&
                   (my+mh <= y || my >= y+h || left+mw <= x || left >= x+w);
        };
        int my = crop.y-gap-mh;
        if (!fits(mx, my)) {
            // Prefer a free side to covering an editable mask near the top.
            int side = crop.x+crop.w+gap;
            if (side+mw+gap > screenWidth) side = crop.x-gap-mw;
            int sideY = std::clamp(crop.y, gap, std::max(gap, screenHeight-gap-mh));
            if (side >= gap && fits(side, sideY)) {
                meter = {side,sideY,mw,mh};
                return;
            }
            int belowCrop = crop.y+crop.h+gap;
            if (fits(mx, belowCrop)) my = belowCrop;
            else {
                mx = std::clamp(crop.x+gap, gap, std::max(gap, screenWidth-gap-mw));
                int inside = y < screenHeight/2 ? crop.y+crop.h-gap-mh : crop.y+gap;
                if (crop.w >= mw+2*gap && crop.h >= mh+2*gap && fits(mx, inside)) my = inside;
                else my = y < screenHeight/2 ? screenHeight-gap-mh : gap;
            }
        }
        meter = {mx,my,mw,mh};
    }

    Tool hit(int x, int y) const {
        for (std::size_t i = 0; i < buttons.size(); ++i) {
            auto b = buttons[i];
            if (contains(b, x, y)) return static_cast<Tool>(i);
        }
        return Tool::None;
    }
};

// Each axis can move as a whole or resize from its low/high edge.
// Reserve a centre even in thin masks, with the handle extending outside.
inline int edgeAt(int pos, int size, int radius) {
    int inset = std::min(radius, size/3);
    return pos < inset ? -1 : pos >= size-inset ? 1 : 0;
}

struct Edges {
    int x = 0, y = 0;
    explicit operator bool() const { return x || y; }
};

inline Edges handles(snap::Rect r, int x, int y, int radius) {
    if (x < r.x-radius || x >= r.x+r.w+radius || y < r.y-radius || y >= r.y+r.h+radius)
        return {};
    return {edgeAt(x-r.x, r.w, radius), edgeAt(y-r.y, r.h, radius)};
}

// Inset a mask's handles when it shares an edge with the crop. The outer
// handles still resize the crop, the inner ones resize only the sticker.
inline snap::Rect gripRect(snap::Rect r, snap::Rect crop, int gap) {
    int x = std::max(r.x, crop.x+gap), y = std::max(r.y, crop.y+gap);
    int right = std::min(r.x+r.w, crop.x+crop.w-gap);
    int bottom = std::min(r.y+r.h, crop.y+crop.h-gap);
    if (right-x < gap*3/2 || bottom-y < gap*3/2) return r;
    return {x,y,right-x,bottom-y};
}

inline void adjustAxis(int& origin, int& size, int edge, int delta, int low, int high, int minimum) {
    if (!delta) return;
    const int end = origin+size;
    // A detected mask may extend beyond the crop. Keep the hidden area
    // intact on the opposite side and avoid snapping a clipped mask on click.
    if (edge < 0) {
        if (delta < 0 && origin < low) return;
        origin = std::clamp(std::max(origin, low)+delta, low, std::min(end, high)-minimum);
        size = end-origin;
    } else if (edge > 0) {
        if (delta > 0 && end > high) return;
        size = std::clamp(std::min(end, high)+delta, std::max(origin, low)+minimum, high)-origin;
    } else {
        origin += std::clamp(delta, low-std::max(origin, low), high-std::min(end, high));
    }
}

inline snap::Rect adjustMask(snap::Rect r, snap::Rect crop, int edgeX, int edgeY, int dx, int dy,
                             int minimum = 1) {
    // A side handle changes only that side, even when the mouse drifts diagonally.
    if (edgeX || !edgeY) adjustAxis(r.x, r.w, edgeX, dx, crop.x, crop.x+crop.w, minimum);
    if (edgeY || !edgeX) adjustAxis(r.y, r.h, edgeY, dy, crop.y, crop.y+crop.h, minimum);
    return r;
}
} // namespace win
