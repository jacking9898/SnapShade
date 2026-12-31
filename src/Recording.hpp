#pragma once
#include "Sticker.hpp"
#include <algorithm>
#include <array>
#include <cstdint>
#include <cstdlib>
#include <stdexcept>
#include <utility>
#include <vector>

namespace snap {
// Used only on the serial recognition queue. Tracking coordinates are pixels
// in the analysis image. The output may cover the same crop at higher resolution.
class RecordingMasks {
    struct Point {
        int x, y;
        uint8_t b, g, r;
        int key;
    };
    struct Track {
        Rect box;
        bool manual;
        int misses = 0;
        std::vector<Point> points;
    };
    int width = 0, height = 0;
    std::vector<Track> tracks;

    struct Frame {
        const uint8_t* pixels;
        int w, h, stride;
        explicit Frame(const uint8_t* p, int w, int h, int stride)
            : pixels(p), w(w), h(h), stride(stride) {
            validate(p,w,h,stride);
        }
        static void validate(const uint8_t* p, int w, int h, int stride) {
            if (!p || w < 1 || h < 1 || w > 32768 || h > 32768 ||
                stride < 4*w || int64_t(stride)*h > INT32_MAX)
                throw std::invalid_argument("invalid recording frame");
        }
        const uint8_t* at(int x, int y) const { return pixels + y*stride + 4*x; }
        Rect clip(Rect b) const {
            int x = std::clamp(b.x,0,w), y = std::clamp(b.y,0,h);
            return {x,y,int(std::clamp<int64_t>(int64_t(b.x)+b.w,x,w))-x,
                        int(std::clamp<int64_t>(int64_t(b.y)+b.h,y,h))-y};
        }
        Rect outputBox(Rect box, int outW, int outH) const {
            if (w == outW && h == outH) return box;
            // Tracks can extend off screen. Clip first so integer division
            // rounds the near edges down. Round the far edges up separately
            // to cover every native pixel touched by a single analysis pixel.
            Rect b = clip(box);
            if (!b.w || !b.h) return {};
            int x = int(int64_t(b.x)*outW / w);
            int y = int(int64_t(b.y)*outH / h);
            int right = int((int64_t(b.x+b.w)*outW + w-1) / w);
            int bottom = int((int64_t(b.y+b.h)*outH + h-1) / h);
            return {x,y,right-x,bottom-y};
        }
        static int gray(const uint8_t* p) { return (p[0]+2*p[1]+p[2])/4; }

        // Quantized color and four edge directions. A hit is only a candidate,
        // always verified against the original RGB samples over the whole box.
        int key(int x, int y) const {
            const auto* p = at(x,y);
            int c = gray(p);
            auto edge = [c](const uint8_t* q) {
                int d = gray(q)-c;
                return (d > 16) - (d < -16) + 1;
            };
            int k = (p[0]>>5)*64 + (p[1]>>5)*8 + (p[2]>>5);
            return k*81 + 27*edge(x ? p-4 : p) + 9*edge(x+1<w ? p+4 : p) +
                3*edge(y ? p-stride : p) + edge(y+1<h ? p+stride : p);
        }

        // Build this index lazily, once per frame, only if a mask moved.
        // A jump, e.g. a scroll, need not fit in a fixed local search window.
        struct Bucket { int head = -1, count = 0; };
        std::vector<Bucket> buckets;
        std::vector<int> links;
        void index() {
            if (!buckets.empty()) return;
            buckets.resize(512*81);
            links.resize(size_t(w)*h);
            for (int y=0; y<h; ++y) for (int x=0; x<w; ++x) {
                auto& b = buckets[key(x,y)];
                int offset = y*w+x;
                links[offset] = b.head;
                b.head = offset;
                ++b.count;
            }
        }

        // Keep only sparse samples from unmasked content, never a pointer into
        // a borrowed frame. Prefer ink/edges over the gaps between glyphs.
        Track sample(Rect b, bool manual) const {
            Track t{b,manual,0,{}};
            t.points.reserve(100);
            auto add = [&](int x,int y) {
                auto p = at(x,y);
                t.points.push_back({x-b.x,y-b.y,p[0],p[1],p[2],key(x,y)});
            };
            for (int x : {b.x,b.x+b.w-1})
                for (int y : {b.y,b.y+b.h-1}) add(x,y);
            int cols = std::min(12,b.w), rows = std::min(8,b.h);
            for (int j=0; j<rows; ++j) for (int i=0; i<cols; ++i) {
                int x0=b.x+i*b.w/cols, x1=b.x+(i+1)*b.w/cols;
                int y0=b.y+j*b.h/rows, y1=b.y+(j+1)*b.h/rows;
                int best=-1, px=x0, py=y0;
                for (int y=y0; y<y1; y+=1+(y1-y0)/6)
                    for (int x=x0; x<x1; x+=1+(x1-x0)/6) {
                        int v = gray(at(x,y));
                        int contrast = std::abs(v-gray(at(std::min(x+1,w-1),y))) +
                                       std::abs(v-gray(at(x,std::min(y+1,h-1))));
                        if (contrast > best) { px=x; py=y; best=contrast; }
                    }
                add(px,py);
            }
            return t;
        }

        bool locate(Track& t) {
            const auto& points = t.points;
            // Out-of-frame points are allowed near an edge but a single pixel
            // must never cause a manual mask to jump to unrelated content.
            Rect best = t.box;
            int score = 25;
            auto test = [&](int x,int y) {
                int cost = 0, visible = 0;
                for (const Point& p : points) {
                    int px = x+p.x, py = y+p.y;
                    if (px<0 || px>=w || py<0 || py>=h) continue;
                    auto a = at(px,py);
                    cost += std::min(180, std::abs(a[0]-p.b)+std::abs(a[1]-p.g)+std::abs(a[2]-p.r));
                    if (cost >= score*int(points.size())) return;
                    ++visible;
                }
                if (visible*3 < int(points.size())) return;
                int error = cost/visible + (int(points.size())-visible)*8/int(points.size());
                if (error < score) {
                    score = error;
                    best.x = x; best.y = y;
                }
            };
            test(t.box.x,t.box.y);
            if (score <= 2) return true;
            index();
            // The rarest anchors reject repetitive lettering and solid fills.
            // Bound the work per mask, including when content has disappeared.
            std::array<int,4> used{};
            int n=0;
            while (n<4 && score>0) {
                const Point* anchor = nullptr;
                int fewest = 513;
                for (const auto& p : points) {
                    int count = buckets[p.key].count;
                    if (count && count<fewest &&
                        std::find(used.begin(),used.begin()+n,p.key) == used.begin()+n) {
                        anchor = &p;
                        fewest = count;
                    }
                }
                if (!anchor) break;
                used[n++] = anchor->key;
                for (int pos=buckets[anchor->key].head; pos>=0 && score>0; pos=links[pos])
                    test(pos%w-anchor->x,pos/w-anchor->y);
            }
            t.box = best;
            return score < 25;
        }
    };

    static void add(std::vector<Track>& list, Track t) {
        // Bound history even if recognition returns a different set of boxes
        // on every frame. Abort rather than silently leave a region exposed.
        if (list.size() >= 512) throw std::length_error("too many recording masks");
        list.push_back(std::move(t));
    }

    static bool refreshed(const Frame& frame, Rect a, std::vector<Track>& current, size_t count) {
        a = frame.clip(a);
        for (size_t i=0; i<count; ++i) {
            Rect b = current[i].box;
            int w = std::min(a.x+a.w,b.x+b.w)-std::max(a.x,b.x);
            int h = std::min(a.y+a.h,b.y+b.h)-std::max(a.y,b.y);
            if (w<=0 || h<=0) continue;
            if (w==a.w && h==a.h) return true;
            // Never shrink away pixels at the ends of a word just because
            // the next recognition box is a few pixels narrower.
            if (int64_t(w)*h*10 >= int64_t(a.w)*a.h*9) {
                int x=std::min(a.x,b.x), y=std::min(a.y,b.y);
                current[i] = frame.sample({x,y,std::max(a.x+a.w,b.x+b.w)-x,
                                               std::max(a.y+a.h,b.y+b.h)-y},false);
                return true;
            }
        }
        return false;
    }

public:
    void seed(const uint8_t* bgra, int w, int h, int stride,
              const std::vector<Rect>& automatic, const std::vector<Rect>& manual) {
        Frame frame(bgra,w,h,stride);
        std::vector<Track> initial;
        for (auto boxes : {&automatic,&manual}) for (Rect b : *boxes) {
            b = frame.clip(b);
            if (b.w && b.h) add(initial,frame.sample(b,boxes==&manual));
        }
        tracks.swap(initial);
        width = w; height = h;
    }

    // On any exception the caller must discard this frame and stop recording.
    // Recognition, tracking and sampling all finish before the first sticker.
    // Pass a separate native raster to avoid resampling the source artwork.
    // It must represent the same instant and crop as the analysis raster.
    void redact(uint8_t* bgra, int w, int h, int stride,
                uint8_t* output=nullptr, int outW=0, int outH=0, int outStride=0) {
        Frame frame(bgra,w,h,stride);
        if (width != w || height != h) throw std::invalid_argument("recording size changed");
        if (!output && !outW && !outH && !outStride) {
            output = bgra; outW = w; outH = h; outStride = stride;
        } else {
            Frame::validate(output,outW,outH,outStride);
            if (output == bgra && (outW != w || outH != h || outStride != stride))
                throw std::invalid_argument("inconsistent recording buffer");
        }
        auto boxes = detect(bgra,w,h,stride).boxes;
        std::vector<Track> next;
        for (Rect b : boxes) {
            b = frame.clip(b);
            if (b.w && b.h) add(next,frame.sample(b,false));
        }
        size_t detected = next.size();
        for (auto t : tracks) {
            bool matched = frame.locate(t);
            if (!t.manual && refreshed(frame,t.box,next,detected)) continue;
            if (matched) t.misses = 0;
            else if (!t.manual && ++t.misses > 3) continue;
            // A lost manual mask keeps its last known safe position until the
            // original texture reappears. Never learn an occluder's pixels.
            add(next,std::move(t));
        }
        tracks.swap(next);
        // Screen DIBs can leave the fourth byte undefined. Make every pixel
        // opaque before applying the antialiased outer rim of each sticker.
        for (int y=0; y<outH; ++y) {
            auto row = output + y*outStride;
            for (int x=0; x<outW; ++x) row[x*4+3] = 255;
        }
        for (const auto& t : tracks)
            drawSticker(output,outW,outH,outStride,frame.outputBox(t.box,outW,outH));
    }
};
} // namespace snap
