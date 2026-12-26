#include "Card.hpp"
#include <algorithm>
#include <cmath>
#include <string_view>
#include <utility>

namespace snap {
namespace {
using Boxes = std::vector<Rect>;

float cy(Rect r) { return r.y + .5f*r.h; }

struct Layout {
    float x = 0, top = 0, pitch = 0;
    float score = 0;
};

// The left column contains name, sex, birth and address in order. Fit its
// row spacing from detected boxes, including single characters. Values can
// be too short or low-contrast for the recognizer to read in a rotated view.
Layout fit(Rect id, const Boxes& regions) {
    Boxes heads;
    for (auto r : regions) {
        if (std::abs(r.x-id.x) > .78f*id.h || r.h < .35f*id.h || r.h > 1.6f*id.h) continue;
        float distance = cy(id)-cy(r);
        if (distance > 1.5f*id.h && distance < 21*id.h) heads.push_back(r);
    }
    if (heads.size() < 3 || heads.size() > 32) return {};
    Layout best;
    // Fit the first and last visible anchors. A single missing row is
    // acceptable, but a lone ID label cannot trigger a template.
    for (auto a : heads) for (auto b : heads) {
        if (cy(a) >= cy(b)) continue;
        for (auto pair : {std::pair{0,3}, std::pair{0,2}, std::pair{1,3}}) {
            const float step = (cy(b)-cy(a))/(pair.second-pair.first);
            if (step < 1.09f*id.h || step > 3.25f*id.h) continue;
            const float top = cy(a)-pair.first*step;
            const float gap = (cy(id)-top)/step-3;
            if (gap < 1.45f || gap > 3.16f) continue;
            float score = 0, x = 0;
            int matches = 0;
            for (int j=0; j<4; ++j) {
                float error = .24f;
                int left = 0;
                for (auto r : heads) {
                    float d = std::abs(cy(r)-(top+j*step))/step;
                    if (d < error) { error = d; left = r.x; }
                }
                if (error >= .24f) continue;
                ++matches;
                x += left;
                score += 1-error;
            }
            // For three equally spaced rows use the ID baseline to
            // disambiguate a missing name row from a missing address.
            score -= .16f*std::abs(gap-2.55f);
            if (matches >= 3 && score > best.score)
                best = {x/matches,top,step,score};
        }
    }
    return best;
}

// On small photos the detector often drops the separated blue characters
// before recognition. Examine only the narrow label column above an ID title
// at source resolution. Never use colour alone to identify an ID card.
Layout printedLabels(Rect id, Image image) {
    if (id.w < 2.6f*id.h || id.w > 7.5f*id.h) return {};
    const int x0 = std::max(0,id.x-id.w/20);
    const int x1 = std::min(image.w,id.x+id.w/2);
    const int y0 = std::max(0,id.y-id.w*5/2);
    const int y1 = id.y-id.w/4;
    Boxes rows;
    int start = -1, end = -1, left = x1;
    const int gap = std::max(1,id.w/38);
    for (int y=y0; y<=y1+gap; ++y) {
        int count = 0, first = x1;
        if (y < y1) {
            const auto* row = image.pixels + y*image.stride;
            for (int x=x0; x<x1; ++x) {
                const auto* p = row + x*image.step;
                if (p[0]-p[2] > 26 && p[0]-p[1] > 3 && p[1] > p[2]) {
                    first = std::min(first,x);
                    ++count;
                }
            }
        }
        if (count >= std::max(2,id.w/15)) {
            if (start < 0) start = y;
            end = y+1;
            left = std::min(left,first);
        } else if (start >= 0 && y-end >= gap) {
            if (end-start >= id.w/20 && end-start <= id.w/4)
                rows.push_back({left,start,x1-left,end-start});
            start = -1;
            left = x1;
        }
    }
    // Detector padding can be larger than the ink at low resolution.
    int height = std::min(id.h,id.w/5);
    return fit({id.x,id.y+(id.h-height)/2,id.w,height},rows);
}

bool hasCardContext(Layout grid, Rect id, const std::vector<OcrLine>& lines, const Boxes& regions) {
    // Require another label in its expected row or the long number beside
    // the ID title. This rules out a generic table with evenly spaced rows.
    const std::string_view labels[] = {"姓名","性别","出生","住址"};
    for (const auto& line : lines) {
        auto r = line.box;
        float column = (r.x-grid.x)/grid.pitch;
        if (column > 1.7f && column < 5.2f &&
            std::abs(cy(r)-grid.top-grid.pitch) < .4f*grid.pitch &&
            line.text.find("民族") != std::string::npos) return true;
        if (std::abs(r.x-grid.x) > grid.pitch) continue;
        for (int j=0; j<4; ++j) {
            if (std::abs(cy(r)-grid.top-j*grid.pitch) < .4f*grid.pitch &&
                line.text.find(labels[j]) != std::string::npos) return true;
        }
    }
    for (auto r : regions) {
        float x = (r.x-grid.x)/grid.pitch;
        if (x > 1.9f && x < 4.6f && std::abs(cy(r)-cy(id)) < .4f*grid.pitch &&
            r.w > 4*grid.pitch) return true;
    }
    return false;
}

// Combine the old and new masks without ever discarding exposed pixels.
// This yields one adjustable handle set even for a three-line address.
void protect(Boxes& masks, Rect box) {
    if (box.w <= 0 || box.h <= 0) return;
    for (auto it = masks.begin(); it != masks.end();) {
        Rect r = *it;
        int w = std::min(r.x+r.w,box.x+box.w)-std::max(r.x,box.x);
        int h = std::min(r.y+r.h,box.y+box.h)-std::max(r.y,box.y);
        if (w*2 < r.w || h*2 < r.h) { ++it; continue; }
        int right = std::max(box.x+box.w,r.x+r.w), bottom = std::max(box.y+box.h,r.y+r.h);
        box.x = std::min(box.x,r.x);
        box.y = std::min(box.y,r.y);
        box.w = right-box.x;
        box.h = bottom-box.y;
        it = masks.erase(it);
    }
    masks.push_back(box);
}
} // namespace

void protectCardFields(Boxes& masks, const std::vector<OcrLine>& lines,
                       const Boxes& regions, Image image) {
    for (const auto& line : lines) {
        if (line.text.size() < 12) continue;
        auto text = line.text;
        text.erase(std::remove(text.begin(),text.end(),' '),text.end());
        bool title = text.find("公民身份") != std::string::npos ||
                     text.find("身份号码") != std::string::npos;
        if (!title) {
            // Allow a spurious OCR glyph or a missing last character only
            // with independent evidence of all four printed label rows.
            size_t pos = 0;
            int hits = 0;
            for (auto token : {"公","民","身","份","号","码"}) {
                auto at = text.find(token,pos);
                if (at != std::string::npos) { ++hits; pos = at+3; }
            }
            if (hits < 5) continue;
        }
        Rect id = line.box;
        auto grid = printedLabels(id,image);
        if (grid.score < 3.2f) {
            if (!title) continue;
            grid = fit(id,regions);
            if (!grid.pitch || !hasCardContext(grid,id,lines,regions)) continue;
        }
        // Row pitch scales with the photographed card, independently of
        // screen DPI. Cover the field gutter through the last possible
        // continuation line, stopping before the next row or the portrait.
        const float s = grid.pitch, y = grid.top, bottom = cy(id);
        auto field = [&](float left, float top, float right, float end) {
            int x0 = std::max(0,int(std::floor(grid.x+left*s)));
            int y0 = std::max(0,int(std::floor(top)));
            int x1 = std::min(image.w,int(std::ceil(grid.x+right*s)));
            int y1 = std::min(image.h,int(std::ceil(end)));
            protect(masks, {x0,y0,x1-x0,y1-y0});
        };
        field(1.34f, y-.40f*s, 4.35f, y+.40f*s);
        field(1.34f, y+1.60f*s, 6.76f, y+2.40f*s);
        field(1.34f, y+2.60f*s, 7.22f, bottom-.62f*s);
        float start = std::clamp((id.x+id.w-grid.x)/s,2.05f,3.04f);
        field(start, bottom-.43f*s, 10.98f, bottom+.43f*s);
    }
}
} // namespace snap
