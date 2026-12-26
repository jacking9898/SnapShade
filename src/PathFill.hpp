#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <vector>

namespace snap::detail {

// A small path rasterizer shared by AppKit and Win32. The destination is an
// already opaque BGRA rectangle. Its stride may include unrelated pixels.
class PathFill {
    struct Point { float x, y; };
    struct Edge { Point top; float bottom, slope; };
    uint8_t *pixels;
    int width, height, stride;
    float x0 = 0, y0 = 0, scale = 1;
    Point first{}, last{};
    std::vector<Edge> edges;
    std::vector<float> crossings;
    std::vector<int> delta;

    Point map(float x, float y) const { return {x0 + x*scale, y0 + y*scale}; }
    static Point mid(Point a, Point b) { return {(a.x+b.x)*.5f, (a.y+b.y)*.5f}; }

    void edge(Point a, Point b) {
        if (a.y == b.y) return;
        if (a.y > b.y) std::swap(a,b);
        edges.push_back({a,b.y,(b.x-a.x)/(b.y-a.y)});
    }

    // Subdivide in physical pixels so a large mask never shows polygonal eyes.
    void bezier(Point a, Point b, Point c, Point d, int depth) {
        const float dx = std::max(std::abs(a.x-2*b.x+c.x),std::abs(b.x-2*c.x+d.x));
        const float dy = std::max(std::abs(a.y-2*b.y+c.y),std::abs(b.y-2*c.y+d.y));
        if (depth == 0 || std::max(dx,dy) < .32f) {
            edge(a,d);
            return;
        }
        auto ab = mid(a,b), bc = mid(b,c), cd = mid(c,d);
        auto abc = mid(ab,bc), bcd = mid(bc,cd), center = mid(abc,bcd);
        bezier(a,ab,abc,center,depth-1);
        bezier(center,bcd,cd,d,depth-1);
    }

public:
    PathFill(uint8_t *data, int w, int h, int pitch)
        : pixels(data), width(w), height(h), stride(pitch), delta(w+2) {
        edges.reserve(64);
        crossings.reserve(8);
    }

    // All parts of the face share one uniform scale.
    void transform(float x, float y, float unit) {
        x0 = x;
        y0 = y;
        scale = unit;
    }

    void move(float x, float y) {
        edges.clear();
        first = last = map(x,y);
    }

    void curve(float bx, float by, float cx, float cy, float x, float y) {
        auto end = map(x,y);
        bezier(last,map(bx,by),map(cx,cy),end,11);
        last = end;
    }

    void fill(uint32_t rgb) {
        edge(last,first);
        float top = height, bottom = 0;
        for (const auto& e : edges) {
            top = std::min(top,e.top.y);
            bottom = std::max(bottom,e.bottom);
        }
        // Sum fractional horizontal spans at vertical subpixel positions.
        // A difference array keeps memory linear in width, independent of area.
        const int samples = bottom-top < 100 ? 8 : 4;
        const int full = 256*samples;
        const int b = rgb&255, g = (rgb>>8)&255, r = (rgb>>16)&255;
        for (int y=std::max(0,int(top)); y<std::min(height,int(std::ceil(bottom))); ++y) {
            int begin = width, end = -1;
            for (int sub=0; sub<samples; ++sub) {
                float sy = y+(sub+.5f)/samples;
                crossings.clear();
                for (const auto& e : edges) {
                    if (sy >= e.top.y && sy < e.bottom)
                        crossings.push_back(e.top.x + (sy-e.top.y)*e.slope);
                }
                std::sort(crossings.begin(),crossings.end());
                int sign = 1;
                for (float x : crossings) {
                    int fixed = int(std::clamp(x,0.f,float(width))*256+.5f);
                    int i = fixed/256, frac = fixed%256;
                    delta[i] += sign*(256-frac);
                    delta[i+1] += sign*frac;
                    begin = std::min(begin,i);
                    end = std::max(end,i+1);
                    sign = -sign;
                }
            }
            int coverage = 0;
            auto dst = pixels + size_t(y)*stride + begin*4;
            for (int i=begin; i<=end; ++i) {
                coverage += delta[i];
                delta[i] = 0;
                if (i >= width) continue;
                if (coverage == full) {
                    dst[0] = uint8_t(b); dst[1] = uint8_t(g); dst[2] = uint8_t(r);
                } else if (coverage) {
                    int keep = full-coverage;
                    dst[0] = uint8_t((b*coverage + dst[0]*keep + full/2)/full);
                    dst[1] = uint8_t((g*coverage + dst[1]*keep + full/2)/full);
                    dst[2] = uint8_t((r*coverage + dst[2]*keep + full/2)/full);
                }
                dst += 4;
            }
        }
    }

    void oval(float x, float y, float rx, float ry, uint32_t rgb) {
        const float u = .552285f*rx, v = .552285f*ry;
        move(x+rx,y);
        curve(x+rx,y+v, x+u,y+ry, x,y+ry);
        curve(x-u,y+ry, x-rx,y+v, x-rx,y);
        curve(x-rx,y-v, x-u,y-ry, x,y-ry);
        curve(x+u,y-ry, x+rx,y-v, x+rx,y);
        fill(rgb);
    }
};
} // namespace snap::detail
