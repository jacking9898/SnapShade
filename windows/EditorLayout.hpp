#pragma once
#include "SnapShade.hpp"
#include <algorithm>
#include <array>
#include <cstddef>
#include <cstdlib>

namespace win {
enum class Tool { Mask, Rectangle, Ellipse, Arrow, Pen, Text, Undo, Scroll, Record, Extract, Pin, Reselect, Save, Cancel, Copy, None };

inline bool contains(snap::Rect r, int x, int y) {
    return x >= r.x && x < r.x+r.w && y >= r.y && y < r.y+r.h;
}

// Both monitor and window coordinates are physical desktop pixels. A window
// can straddle displays, including monitors to the left of the primary one.
inline snap::Rect localWindow(snap::Rect monitor, int left, int top, int right, int bottom) {
    left = std::max(left, monitor.x);
    top = std::max(top, monitor.y);
    right = std::min(right, monitor.x+monitor.w);
    bottom = std::min(bottom, monitor.y+monitor.h);
    if (right-left < 3 || bottom-top < 3) return {};
    return {left-monitor.x, top-monitor.y, right-left, bottom-top};
}

inline const snap::Rect* windowAt(const std::vector<snap::Rect>& windows, int x, int y) {
    for (const auto& window : windows)
        if (contains(window, x, y)) return &window;
    return nullptr;
}

inline bool startsDrag(int dx, int dy, int threshold) {
    return std::abs(dx) >= threshold || std::abs(dy) >= threshold;
}

struct ToolStrip {
    snap::Rect bar{}, status{}, hint{}, meter{};
    std::array<snap::Rect, static_cast<std::size_t>(Tool::None)> buttons{};
    int scale = 96;
    int px(int n) const { return (n * scale + 48) / 96; }

    void place(int screenWidth, int screenHeight, int dpi, snap::Rect crop, bool alternate) {
        // Scale all coordinates, text and hit targets together on narrow displays.
        bool compact = screenWidth*96 < dpi*992;
        int compactHint = compact ? 134 : 0;
        scale = std::max(1, std::min({dpi, screenWidth*96/(992-compactHint), screenHeight*96/60}));
        const int gap = px(8), w = px(976-compactHint), h = px(44);
        int x = std::clamp(crop.x+crop.w-w, gap, std::max(gap, screenWidth-gap-w));
        int below = crop.y+crop.h+gap, above = crop.y-gap-h;
        bool useBottom = below+h+gap <= screenHeight || above < gap;
        int y = std::clamp(useBottom != alternate ? below : above, gap, std::max(gap, screenHeight-gap-h));
        bar = {x,y,w,h};
        auto slot = [&](int a, int b) {
            return snap::Rect{x+px(a),y+px(6),px(b)-px(a),h-2*px(6)};
        };
        auto button = [&](int a, int b) { return slot(a-compactHint,b-compactHint); };
        buttons = {button(284,324), button(324,366), button(366,408), button(408,448),
                   button(448,488), button(488,528), button(532,575), button(575,619), button(619,667),
                   button(667,703), button(703,743), button(743,801), button(801,841),
                   button(841,892), button(898,970)};
        status = slot(30,146);
        hint = slot(146,280-compactHint);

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
