#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <vector>

namespace snap {

// The browser's right edge can contain a scrollbar and a floating launcher.
// Only identify controls supported by two different scroll positions.
class ScrollEdge {
    struct Box { int x, y, w, h; };
    int w, h;
    int rail = 0, top = 0, bottom = 0;
    Box badge{};
    std::vector<uint8_t> track;

    static bool sameColor(const uint8_t* a, const uint8_t* b, int tolerance = 5) {
        for (int i = 0; i < 3; ++i)
            if (std::abs(int(a[i])-b[i]) > tolerance) return false;
        return true;
    }

    // A track has a persistent outer divider, a rail with a flat background
    // and a contrasting thumb that changes position inside that rail.
    void findTrack(const uint8_t* old, const uint8_t* page, int stride) {
        for (int width = std::min(48,w/12); width >= 6; --width) {
            // A web app may scroll only the pane between a toolbar and
            // a fixed footer. Keep the longest divider, not the last one.
            int x = w-width, edge = 0, start = 0, end = 0;
            int first = 0, last = -1, hits = 0;
            for (int y = 0; y < h; ++y) {
                auto p = page+size_t(y)*stride+x*4;
                if (sameColor(p,p-4,9)) continue;
                if (!hits || y-last > 6) {
                    first = y;
                    hits = 0;
                }
                last = y;
                if (++hits > edge) {
                    edge = hits;
                    start = first;
                    end = y+1;
                }
            }
            if (edge < h/2) continue;
            int inset = std::max(1,width/6);
            int railRows = 0, thumbRows = 0, motion = 0, steady = 0, plain = -1;
            for (int y = start; y < end; ++y) {
                auto line = page+size_t(y)*stride+4*x;
                auto center = line+4*(width/2);
                if (sameColor(center,line+4*inset) && sameColor(center,line+4*(width-inset-1))) {
                    ++railRows;
                    if (plain < 0 || y == h/2) plain = y;
                } else if (sameColor(line+4*inset,line+4*(width-inset-1))) {
                    ++thumbRows;
                }
                auto prior = old+(size_t(y)*w+x)*4;
                motion += !sameColor(center,prior+4*(width/2),12);
                steady += sameColor(line+4*inset,prior+4*inset) &&
                          sameColor(line+4*(width-inset-1),prior+4*(width-inset-1));
            }
            // A narrow inspector containing text or a heat map can also
            // have a vertical divider. Require the track's side colors to
            // remain stable while its center moves.
            if (railRows < h/8 || thumbRows < 8 || !motion ||
                (railRows+thumbRows)*10 < (end-start)*9 || steady*10 < (end-start)*9) continue;
            top = start;
            bottom = end;
            rail = width;
            auto source = page+size_t(plain)*stride+4*x;
            track.assign(source,source+4*rail);
            return;
        }
    }

    // Look for a compact, screen-anchored button surrounded by a solid
    // gutter. Never infer a button from similarly shaped scrolling content.
    void findBadge(const uint8_t* old, const uint8_t* page, int stride, int dy) {
        int end = w-rail;
        int span = std::min({w/6,h/6,224});
        int begin = end-span;
        if (span < 24) return;
        int first = -1, x0 = end, x1 = begin;
        for (int y = std::max(top,h/6); y < h-h/12; ++y) {
            auto row = old+size_t(y)*w*4;
            auto bg = row+4*(end-1);
            int l = begin, r = end;
            while (l < end && sameColor(bg,row+4*l,2)) ++l;
            if (l < end) {
                if (first < 0) { first = y; x0 = l; x1 = l+1; }
                while (r > l && sameColor(bg,row+4*(r-1),2)) --r;
                x0 = std::min(x0,l);
                x1 = std::max(x1,r);
                continue;
            }
            if (first < 0) continue;
            int width = x1-x0, height = y-first;
            int start = first;
            first = -1;
            if (width < 12 || width*3 < height*2 || height*3 < width*2 ||
                x0 < begin+3 || x1 > end-3 || end-x1 > width || start < 3) continue;
            int detail = 0, fixed = 0, exposed = 0;
            for (int i = start; i < y; ++i) {
                for (int x = x0; x < x1; ++x) {
                    auto p = old+4*(size_t(i)*w+x);
                    if (sameColor(p,bg,12)) continue;
                    ++detail;
                    fixed += sameColor(p,page+size_t(i)*stride+4*x);
                    if (i+dy < h && !sameColor(p,p+size_t(dy)*w*4,12)) ++exposed;
                }
            }
            if (detail >= 30 && fixed*10 >= detail*9 && exposed >= 12) {
                badge = {x0,start,width,height};
                return;
            }
        }
    }

public:
    ScrollEdge(int width,int height) : w(width), h(height) {}

    void inspect(const uint8_t* old, const uint8_t* page, int stride, int dy) {
        findTrack(old,page,stride);
        findBadge(old,page,stride,dy);
    }

    // Recover the covered document from the other aligned frame. When a
    // large jump leaves no second view, keep the actual captured pixels.
    void compose(uint8_t* output, const uint8_t* page, int stride, int dy, int seam) const {
        if (rail) {
            for (int y = top; y < bottom; ++y)
                std::memcpy(output+4*(size_t(y+dy)*w+w-rail),track.data(),4*rail);
            for (int y = top; y < top+dy; ++y)
                std::memcpy(output+4*(size_t(y)*w+w-rail),track.data(),4*rail);
        }
        if (!badge.w) return;
        for (int y = badge.y; y < badge.y+badge.h; ++y) {
            int src = y-dy;
            if (src >= top && src < seam && src < badge.y)
                std::memcpy(output+4*(size_t(y)*w+badge.x),page+size_t(src)*stride+badge.x*4,4*badge.w);
        }
    }

    // Keep the already aligned content under the stationary widget.
    void copyRow(uint8_t* dest, const uint8_t* src, int y, int dy, int left, int right) const {
        if (badge.w && y >= badge.y && y < badge.y+badge.h && y+dy < h) {
            std::memcpy(dest+4*left,src+4*left,4*(badge.x-left));
            left = badge.x+badge.w;
        }
        std::memcpy(dest+4*left,src+4*left,4*(w-left-right));
    }
};
} // namespace snap
