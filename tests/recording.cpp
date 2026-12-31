#include "Recording.hpp"
#include <cassert>
#include <climits>
#include <iostream>

using namespace snap;
namespace {
std::vector<Rect> found;
int scans = 0;
bool fail = false;
}
namespace snap {
// Detection is deliberately intermittent. All motion tests use actual pixels.
Result detect(const uint8_t* p, int, int, int) {
    ++scans;
    assert(p && p[3] == 0); // recognition sees original pixels
    if (fail) throw std::runtime_error("failed scan");
    return {found,0.0};
}
}

namespace {
constexpr int w=320, h=192, stride=4*w+13;
struct Image {
    std::vector<uint8_t> pixels = std::vector<uint8_t>(stride*h,0x6b);
    Image() {
        for (int y=0; y<h; ++y) for (int x=0; x<w; ++x) {
            auto p = at(x,y);
            p[0] = p[1] = p[2] = 246;
            p[3] = 0;
        }
    }
    uint8_t* at(int x,int y) { return pixels.data()+y*stride+4*x; }
    // A deterministic textured patch, including when partly off screen.
    void stamp(Rect a, int id=1) {
        uint32_t state = id;
        for (int y=0; y<a.h; ++y) for (int x=0; x<a.w; ++x) {
            state = state*1664525U+1013904223U;
            if (a.x+x<0 || a.y+y<0 || a.x+x>=w || a.y+y>=h) continue;
            auto p = at(a.x+x,a.y+y);
            p[0] = uint8_t(state>>24);
            p[1] = uint8_t(state>>16);
            p[2] = uint8_t(state>>8);
        }
    }
    void check(RecordingMasks& masks, const std::vector<Rect>& detected,
               const std::vector<Rect>& expected) {
        auto safe = pixels;
        for (int y=0; y<h; ++y) for (int x=0; x<w; ++x)
            safe[y*stride+x*4+3] = 255;
        for (Rect b : expected) drawSticker(safe.data(),w,h,stride,b);
        found = detected;
        int before = scans;
        masks.redact(pixels.data(),w,h,stride);
        assert(scans==before+1 && safe==pixels); // full raster, including stride padding
    }
};

void moving() {
    RecordingMasks masks;
    Rect a{15,8,66,18}, b{230,131,66,18}, c{145,85,66,18}, fresh{217,46,61,42};
    {
        Image seed;
        seed.stamp(a);
        masks.seed(seed.pixels.data(),w,h,stride,{a},{});
    } // the caller owns the input pixels
    Image jump;
    jump.stamp(b);
    jump.stamp(fresh,2);
    jump.check(masks,{fresh},{fresh,b}); // recognition missed the moved text
    Image scroll;
    scroll.stamp(c);
    scroll.stamp(fresh,2);
    scroll.check(masks,{c,fresh},{c,fresh});
    for (int i=0; i<12; ++i) {
        Image still;
        still.stamp(c);
        still.stamp(fresh,2);
        still.check(masks,{fresh},{fresh,c}); // no time limit on a confident match
    }
    for (int i=0; i<5; ++i) {
        Image gone;
        gone.check(masks,{},i<3 ? std::vector<Rect>{fresh,c} : std::vector<Rect>{});
    }
}

void manual() {
    RecordingMasks masks;
    Rect a{6,8,75,35}, b{160,145,75,35}, edge{-20,23,75,35};
    Image seed;
    seed.stamp(a);
    masks.seed(seed.pixels.data(),w,h,stride,{}, {a});
    Image moved;
    moved.stamp(b);
    moved.check(masks,{},{b});
    for (int i=0; i<6; ++i) {
        Image blocked;
        blocked.check(masks,{},{b}); // keep the last known location
    }
    Image cropped;
    cropped.stamp(edge);
    cropped.check(masks,{},{edge});
    Image returned;
    returned.stamp(a);
    returned.check(masks,{},{a});
}

void newAndClipped() {
    RecordingMasks masks;
    Rect clipped{-4,h-16,36,22}, invalid{INT_MAX,INT_MAX,34,9};
    Image seed;
    masks.seed(seed.pixels.data(),w,h,stride,{invalid},{{-5,6,2,7}});
    Image first;
    first.stamp(clipped);
    first.check(masks,{clipped,invalid},{clipped});
    Image next;
    next.stamp(clipped);
    next.check(masks,{clipped},{clipped});
    // Starting a new session discards old tracking state.
    masks.seed(seed.pixels.data(),w,h,stride,{},{});
    Image().check(masks,{},{});
}

void uniformAndJitter() {
    RecordingMasks masks;
    Rect a{16,37,136,25}, b{170,125,136,25};
    auto fill = [](Image& frame, Rect r) {
        for (int y=r.y; y<r.y+r.h; ++y) for (int x=r.x; x<r.x+r.w; ++x) {
            auto p = frame.at(x,y);
            p[0]=200; p[1]=17; p[2]=80;
        }
    };
    Image seed;
    fill(seed,a);
    masks.seed(seed.pixels.data(),w,h,stride,{a},{});
    Image moved;
    fill(moved,b);
    moved.check(masks,{},{b});
    for (int i=0; i<10; ++i) {
        Image jitter;
        fill(jitter,b);
        // The detector alternately misses a few pixels at either end.
        jitter.check(masks,{{b.x+(i%2)*11,b.y,b.w-11,b.h}}, {b});
    }
}

void movingInk() {
    RecordingMasks masks;
    auto ink = [](Image& frame, Rect b) {
        // High contrast vertical stems and short horizontal strokes. Most of
        // the mask is white space, so the background alone must not match.
        for (int y=6; y<21; ++y) for (int x=5; x<124; ++x) {
            if (x%11!=0 && (y!=6+x/11 || x%11>7)) continue;
            uint8_t* p = frame.at(b.x+x,b.y+y);
            p[0] = p[1] = p[2] = 26;
        }
    };
    Rect row{15,39,135,27}, moved{152,112,135,27};
    Image seed;
    ink(seed,row);
    masks.seed(seed.pixels.data(),w,h,stride,{}, {row});
    Image scroll;
    ink(scroll,moved);
    scroll.check(masks,{},{moved});
}

void nativeOutput() {
    // Non-integer scales on both axes, independent row padding. Each native
    // pixel has its own detail which cannot be reconstructed from the OCR input.
    constexpr int ow=853, oh=511, step=ow*4+17;
    std::vector<uint8_t> native(oh*step,0xa5);
    for (int y=0; y<oh; ++y) for (int x=0; x<ow; ++x) {
        auto p = native.data()+y*step+4*x;
        p[0] = uint8_t(x);
        p[1] = uint8_t(y);
        p[2] = (x+y)%2 ? 255 : 0;
        p[3] = 255;
    }
    RecordingMasks masks;
    Image seed;
    Rect word{160,145,75,35};
    seed.stamp(word);
    masks.seed(seed.pixels.data(),w,h,stride,{}, {word});
    found = {{179,65,52,27},{-8,-9,9,10},{319,191,1,1},{63,92,1,1}};
    auto check = [&](Rect moved, Rect protectedWord) {
        Image frame;
        frame.stamp(moved);
        auto original = frame.pixels;
        auto output = native, expected = native;
        for (Rect b : {Rect{477,172,139,73},Rect{0,0,3,3},Rect{850,508,3,3},
                       Rect{167,244,4,4},protectedWord}) {
            // The raw ink in output differs from expected all the way to the
            // four corners. Both must produce the exact same final pixels.
            for (int y=b.y; y<b.y+b.h; ++y) for (int x=b.x; x<b.x+b.w; ++x)
                output[y*step+4*x+2] ^= 0xff;
            drawSticker(expected.data(),ow,oh,step,b);
        }
        int before = scans;
        masks.redact(frame.pixels.data(),w,h,stride,output.data(),ow,oh,step);
        assert(scans==before+1 && original==frame.pixels);
        assert(output==expected);
    };
    check({-20,23,75,35},{0,61,147,94}); // tracking across the left edge
    check(word,{426,385,201,95});        // re-enters, still in OCR coordinates

    Image frame;
    masks.seed(frame.pixels.data(),w,h,stride,{},{});
    found.clear();
    auto unmasked = native;
    masks.redact(frame.pixels.data(),w,h,stride,unmasked.data(),ow,oh,step);
    assert(native==unmasked);

    // The separate and in-place paths agree when both rasters are identical.
    found = {word};
    Image direct, separate;
    direct.stamp(word);
    separate.stamp(word);
    masks.redact(direct.pixels.data(),w,h,stride);
    masks.seed(frame.pixels.data(),w,h,stride,{},{});
    masks.redact(frame.pixels.data(),w,h,stride,separate.pixels.data(),w,h,stride);
    assert(direct.pixels == separate.pixels);
}

template<class F> void rejects(F call) {
    try { call(); } catch (const std::exception&) { return; }
    assert(false);
}
void failures() {
    Image frame;
    auto p = frame.pixels.data();
    RecordingMasks masks;
    rejects([&] { masks.redact(p,w,h,stride); });
    rejects([&] { masks.seed(nullptr,w,h,stride,{},{}); });
    rejects([&] { masks.seed(p,INT_MAX,h,stride,{},{}); });
    rejects([&] { masks.seed(p,w,h,w*4-1,{},{}); });
    masks.seed(p,w,h,stride,{},{});
    rejects([&] { masks.redact(p,w-1,h,stride); });
    rejects([&] { masks.redact(p,w,h,INT_MAX); });
    Image output;
    auto dest = output.pixels.data();
    int before = scans;
    rejects([&] { masks.redact(p,w,h,stride,dest); });
    rejects([&] { masks.redact(p,w,h,stride,nullptr,w,h,stride); });
    rejects([&] { masks.redact(p,w,h,stride,p,w,h+1,stride); });
    rejects([&] { masks.redact(p,w,h,stride,dest,w,h,w*4-1); });
    rejects([&] { masks.redact(p,w,h,stride,dest,w,h,INT_MAX); });
    assert(scans==before);
    fail = true;
    rejects([&] { masks.redact(p,w,h,stride); });
    rejects([&] { masks.redact(p,w,h,stride,dest,w,h,stride); });
    assert(output.pixels==Image().pixels);
    fail = false;
    found.assign(513,{1,1,5,5});
    rejects([&] { masks.redact(p,w,h,stride); });
    assert(frame.pixels == Image().pixels);
}
}

int main() {
    moving();
    manual();
    newAndClipped();
    uniformAndJitter();
    movingInk();
    nativeOutput();
    failures();
    std::cout << "Recording: motion, fresh detection, dropout, native output, clipping, stride and failure checks passed\n";
}
