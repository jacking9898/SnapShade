#pragma once
#include "SnapShade.hpp"
#include <algorithm>
#include <cmath>
#include <stdexcept>

namespace snap {
// Evaluate the current crop and masks at the time of the explicit copy action.
// OCR boxes can contain several words. Never guess which bytes are obscured.
inline std::string visibleText(const std::vector<TextRun>& runs, Rect crop,
                               const std::vector<Rect>& masks) {
    std::vector<const TextRun*> visible;
    for (const auto& run : runs) {
        auto b = run.box;
        if (run.text.empty() || b.w <= 0 || b.h <= 0 || b.x < crop.x || b.y < crop.y ||
            b.x+b.w > crop.x+crop.w || b.y+b.h > crop.y+crop.h) continue;
        auto overlaps = [b](Rect r) {
            return r.w > 0 && r.h > 0 && b.x < r.x+r.w && b.x+b.w > r.x &&
                   b.y < r.y+r.h && b.y+b.h > r.y;
        };
        if (std::none_of(masks.begin(),masks.end(),overlaps)) visible.push_back(&run);
    }
    // The reader batches by aspect ratio, not by reading order.
    auto center = [](const TextRun* line) { return 2*line->box.y + line->box.h; };
    std::sort(visible.begin(), visible.end(), [&](auto a, auto b) { return center(a) < center(b); });
    std::string text;
    for (auto row = visible.begin(); row != visible.end();) {
        auto end = row+1;
        while (end != visible.end() && center(*end)-center(*row) < std::min((*row)->box.h,(*end)->box.h)) ++end;
        std::sort(row,end,[](auto a, auto b) { return a->box.x < b->box.x; });
        if (!text.empty()) text += '\n';
        for (auto it = row; it != end; ++it) {
            if (it != row) text += ' ';
            text += (*it)->text;
        }
        row = end;
    }
    return text;
}

// Long crops must never be shrunk to a single detector input. Overlap the
// tiles and retain every mask on either side of a seam. Only text is deduped.
inline Result scanCapture(const uint8_t* pixels, int width, int height, int stride, bool stitched) {
    constexpr int tile = 1800, overlap = 360;
    if (!stitched || height <= tile) return detect(pixels,width,height,stride);
    Result result{};
    for (int top = 0; top < height; top += tile-overlap) {
        int h = std::min(tile, height-top);
        auto part = detect(pixels + size_t(top)*stride,width,h,stride);
        result.milliseconds += part.milliseconds;
        for (auto box : part.boxes) {
            box.y += top;
            result.boxes.push_back(box);
        }
        for (auto& run : part.runs) {
            int mid = run.box.y+run.box.h/2;
            if ((top && mid < overlap/2) || (top+h < height && mid >= h-overlap/2)) continue;
            run.box.y += top;
            result.runs.push_back(std::move(run));
        }
        if (top+h == height) break;
    }
    return result;
}
} // namespace snap
