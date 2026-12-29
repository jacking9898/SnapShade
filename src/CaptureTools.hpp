#pragma once
#include "SnapShade.hpp"
#include <algorithm>
#include <array>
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

// Consolidate near-identical masks from adjacent tiles. Use the full
// enclosing rectangle so even pixels seen on only one tile stay covered.
inline bool combineTileMasks(Rect& a, Rect b) {
    int w = std::min(a.x+a.w,b.x+b.w)-std::max(a.x,b.x);
    int h = std::min(a.y+a.h,b.y+b.h)-std::max(a.y,b.y);
    if (w <= 0 || h <= 0 || 3*w*h < 2*std::max(a.w*a.h,b.w*b.h)) return false;
    int x = std::min(a.x,b.x), y = std::min(a.y,b.y);
    a = {x,y,std::max(a.x+a.w,b.x+b.w)-x,std::max(a.y+a.h,b.y+b.h)-y};
    return true;
}

// Long crops must never be shrunk to one detector input. The overlap
// leaves room to put a common cut between lines instead of through text.
inline Result scanCapture(const uint8_t* pixels, int width, int height, int stride, bool stitched) {
    constexpr int tile = 1800, overlap = 360;
    if (!stitched || height <= tile) return detect(pixels,width,height,stride);
    Result result{};
    size_t previousRun = 0, previousBox = 0;
    for (int top = 0; top < height; top += tile-overlap) {
        int h = std::min(tile, height-top);
        auto part = detect(pixels + size_t(top)*stride,width,h,stride);
        result.milliseconds += part.milliseconds;
        for (auto& run : part.runs) run.box.y += top;
        if (top) {
            // A few pixels of detector jitter can put the same line on
            // opposite sides of a fixed midpoint in the two readings.
            std::array<bool,overlap> occupied{};
            auto markRows = [&](Rect r) {
                int a = std::clamp(r.y-top,0,overlap);
                int b = std::clamp(r.y+r.h-top,0,overlap);
                std::fill(occupied.begin()+a,occupied.begin()+b,true);
            };
            auto first = result.runs.begin()+previousRun;
            for (auto it = first; it != result.runs.end(); ++it) markRows(it->box);
            for (auto& run : part.runs) markRows(run.box);
            int cut = overlap/2;
            for (int y = 0; y < overlap; ++y)
                if (!occupied[y] && (occupied[cut] || std::abs(y-overlap/2) < std::abs(cut-overlap/2)))
                    cut = y;
            auto before = [=](const TextRun& run) { return run.box.y + run.box.h/2 < top+cut; };
            result.runs.erase(std::remove_if(first,result.runs.end(),
                [&](const TextRun& run) { return !before(run); }),result.runs.end());
            part.runs.erase(std::remove_if(part.runs.begin(),part.runs.end(),before),part.runs.end());
        }
        previousRun = result.runs.size();
        for (auto& run : part.runs) result.runs.push_back(std::move(run));

        // The text seam must never remove a mask.
        size_t priorEnd = result.boxes.size();
        for (auto b : part.boxes) {
            b.y += top;
            bool merged = false;
            if (top && b.y < top+overlap) {
                for (size_t i=previousBox; i<priorEnd; ++i) {
                    if (combineTileMasks(result.boxes[i],b)) {
                        merged = true;
                        break;
                    }
                }
            }
            if (!merged) result.boxes.push_back(b);
        }
        previousBox = priorEnd;
        if (top+h == height) break;
    }
    return result;
}
} // namespace snap
