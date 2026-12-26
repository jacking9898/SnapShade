#include "Sticker.hpp"
#include "PathFill.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <new>

namespace snap {
namespace {
using detail::PathFill;
constexpr uint32_t fur = 0x101115;
constexpr uint32_t snow = 0xfffefa;
constexpr uint32_t ear = 0xb7ebd6;
constexpr uint32_t seam = 0x55565e;
constexpr uint32_t print = 0x83d6be;
constexpr float lyingHeight = 87;

// Turn the paths themselves so a narrow upright strip gives the face the
// same space as a horizontal line. Never scale a previously rendered image.
struct Pose {
    PathFill& path;
    bool vertical = false;
    bool mirror = false;
    float length = 0;
    float along(float x) const { return mirror ? length-x : x; }
    float px(float x, float y) const { return vertical ? lyingHeight-y : along(x); }
    float py(float x, float y) const { return vertical ? along(x) : y; }
    void move(float x, float y) { path.move(px(x,y),py(x,y)); }
    void curve(float a, float b, float c, float d, float x, float y) {
        path.curve(px(a,b),py(a,b),px(c,d),py(c,d),px(x,y),py(x,y));
    }
    void oval(float x, float y, float rx, float ry, uint32_t rgb) {
        path.oval(px(x,y),py(x,y),vertical ? ry : rx,vertical ? rx : ry,rgb);
    }
    void fill(uint32_t rgb) { path.fill(rgb); }
};

// The face stays 110 by 82 design units in every pose. Its two ear tips,
// pupils and smile are drawn independently of the length of the body.
void face(Pose& p, float scale, bool lying) {
    p.move(12,43);
    p.curve(7,31, 4,4, 11,2);
    p.curve(17,-.5f, 35,8, 43,14);
    p.curve(51,12, 60,12, 68,14);
    p.curve(78,7, 94,0, 100,3);
    p.curve(106,6, 103,30, 97,43);
    p.curve(102,69, 84,81, 55,81);
    p.curve(26,81, 7,69, 12,43);
    p.fill(fur);

    p.move(13,5);
    p.curve(17,6, 24,15, 27,22);
    p.curve(21,26, 16,33, 13,39);
    p.curve(10,29, 9,9, 13,5);
    p.fill(ear);
    p.move(97,6);
    p.curve(92,8, 86,16, 83,22);
    p.curve(90,27, 95,33, 96,40);
    p.curve(100,29, 101,10, 97,6);
    p.fill(ear);

    if (scale >= .19f) {
        for (int side : {-1,1}) {
            uint32_t color = side > 0 && lying ? snow : fur;
            float s = float(side);
            p.move(55+40*s,54);
            p.curve(55+47*s,52,55+54*s,52,55+54*s,54);
            p.curve(55+54*s,56,55+50*s,54,55+40*s,56);
            p.fill(color);
            p.move(55+39*s,59);
            p.curve(55+45*s,58,55+53*s,61,55+51*s,63);
            p.curve(55+50*s,65,55+48*s,61,55+39*s,61);
            p.fill(color);
        }
    }
    for (int side : {-1,1}) {
        p.oval(55+side*20,48,17.5f,19.4f,snow);
        p.oval(55+side*15,48.6f,7.1f,8.6f,fur);
    }
    if (scale < .22f) return;
    p.move(49.4f,64);
    p.curve(49.4f,62.6f, 51.2f,62.6f, 51.2f,64);
    p.curve(51.2f,67.4f, 54,67.4f, 54,64);
    p.curve(54,62.6f, 56,62.6f, 56,64);
    p.curve(56,67.4f, 58.8f,67.4f, 58.8f,64);
    p.curve(58.8f,62.6f, 60.6f,62.6f, 60.6f,64);
    p.curve(60.6f,69, 56.6f,69.7f, 55,67);
    p.curve(53.4f,69.7f, 49.4f,69, 49.4f,64);
    p.fill(snow);
}

void toes(Pose& p, float x, float y) {
    for (float t : {x-3.8f,x+3.8f}) {
        p.move(t,y);
        p.curve(t-1.7f,y-1, t-1.1f,y-5, t+.6f,y-5.6f);
        p.curve(t,y-3, t+.3f,y-1, t+1,y);
        p.fill(seam);
    }
}

void sitting(Pose& p, float width, float scale) {
    // The hind paws stay planted. Only the curl opens when extra room appears.
    float t = width-1;
    p.move(68,113);
    p.curve(94,115, t-13,96, t-22,88);
    p.curve(t-38,87, t-35,65, t-18,69);
    p.curve(t+14,76, t+1,125, 69,124);
    p.fill(fur);

    p.move(35,70);
    p.curve(31,75, 31,83, 28,89);
    p.curve(18,94, 16,108, 23,116);
    p.curve(21,124, 28,127, 39,125);
    p.curve(41,128, 52,128, 55,125);
    p.curve(58,128, 69,128, 71,125);
    p.curve(82,127, 89,124, 87,116);
    p.curve(94,108, 92,94, 82,89);
    p.curve(79,83, 79,75, 75,70);
    p.fill(fur);

    if (scale >= .25f) {
        for (int s : {-1,1}) {
            p.move(55+19*s,90);
            p.curve(55+20*s,95, 55+19*s,106, 55+16*s,116);
            p.curve(55+20*s,118, 55+19*s,124, 55+16*s,125);
            p.curve(55+18*s,122, 55+17*s,118, 55+14*s,116);
            p.curve(55+17*s,109, 55+18*s,95, 55+19*s,90);
            p.fill(seam);
            toes(p,55+9*s,126);
        }
        p.move(55,125);
        p.curve(54,118, 55,108, 52,99);
        p.curve(54,101, 55,105, 55,108);
        p.curve(55,105, 56,101, 58,99);
        p.curve(55,108, 56,118, 55,125);
        p.fill(seam);
    }
    face(p,scale,false);
}

void lying(Pose& p, float width, float scale) {
    // As the user pulls to the right the back lengthens first, then the tail
    // unfurls. The end of the tail, paws and head retain their thickness.
    float hip = std::min(width-25, 141+.29f*(width-166));
    float tip = width-2;
    float reach = std::max(0.f, tip-hip-40);
    float drift = std::min(1.f, reach/70);
    p.move(hip-16,52);
    p.curve(hip-4+.32f*reach,42+12*drift, tip-28-.21f*reach,46-10*drift, tip-22,32);
    p.curve(tip-20,23, tip-25,19, tip-31,23);
    p.curve(tip-42,30, tip-52,18, tip-43,8);
    p.curve(tip-30,-6, tip,-1, tip,24);
    p.curve(tip,54, hip+4+.45f*reach,68+6*drift, hip-4,66);
    p.fill(fur);

    p.move(60,50);
    p.curve(94,42, hip-37,19, hip-8,45);
    p.curve(hip,52, hip+2,60, hip+3,65);
    p.curve(hip+25,65, hip+31,88, hip+5,85);
    p.curve(hip-7,84, hip-8,83, hip-12,83);
    p.curve(hip-25,86, hip-41,84, hip-51,83);
    p.curve(hip-69,85, 94,85, 58,81);
    p.fill(fur);
    face(p,scale,true);

    // Forepaws overlap the chin. Subtle graphite lines separate the legs.
    for (float x : {16.f,89.f}) {
        p.move(x-14,80);
        p.curve(x-13,68, x+12,65, x+14,77);
        p.curve(x+18,89, x-15,89, x-14,80);
        p.fill(fur);
        if (scale < .25f) continue;
        p.move(x-14,79);
        p.curve(x-13,70, x,66, x+11,71);
        p.curve(x+1,69, x-11,72, x-14,79);
        p.fill(seam);
        toes(p,x-3,85);
    }
    if (scale >= .25f) {
        p.move(hip-10,59);
        p.curve(hip-8,58, hip,62, hip+4,65);
        p.curve(hip,64, hip-6,60, hip-10,59);
        p.fill(seam);
        toes(p,hip+13,84);
    }
}

void paw(PathFill& p, float x, float y, float size) {
    p.transform(x,y,size);
    p.oval(-.36f,-.09f,.125f,.165f,print);
    p.oval(-.14f,-.32f,.125f,.165f,print);
    p.oval(.14f,-.32f,.125f,.165f,print);
    p.oval(.36f,-.09f,.125f,.165f,print);
    p.move(-.33f,.29f);
    p.curve(-.33f,.15f, -.14f,-.09f, 0,-.09f);
    p.curve(.14f,-.09f, .33f,.15f, .33f,.29f);
    p.curve(.33f,.51f, .12f,.37f, 0,.37f);
    p.curve(-.12f,.37f, -.33f,.51f, -.33f,.29f);
    p.fill(print);
}

void kitten(PathFill& p, float w, float h) {
    const float side = std::min(w,h);
    if (side < 6) return;
    if (w >= 1.48f*h || h >= 2.f*w) {
        bool vertical = h > w;
        float span = std::max(w,h);
        float inset = side*.016f;
        // Each cat gets about 3.2 short sides of space. Limit repetition on
        // extremely narrow strokes and keep the head and curl proportional.
        int count = std::clamp(int(span/(3.2f*side)+.5f),1,4);
        float gap = side*.42f;
        float cell = (span-2*inset-(count-1)*gap)/count;
        float scale = std::min(cell/166, (side-2*inset)/lyingHeight);
        constexpr float maxLength = 370.f;
        float length = std::min(cell/scale,maxLength);
        float extra = std::max(0.f,cell-maxLength*scale)*.5f;
        float cross = (side-lyingHeight*scale)*.5f;
        for (int i=0; i<count; ++i) {
            float pos = inset + i*(cell+gap);
            if (i && side >= 16) {
                float mid = pos-gap*.5f;
                paw(p, vertical ? side*.5f : mid, vertical ? mid : side*.5f, side*.32f);
            }
            float along = pos+extra;
            p.transform(vertical ? cross : along, vertical ? along : cross, scale);
            Pose pose{p,vertical,count==2 && i==0,length};
            lying(pose,length,scale);
        }
        return;
    }
    float room = std::min(16.f,side*.035f);
    float aw = w-2*room, ah = h-2*room;
    bool small = side < 19;
    float scale = small ? std::min(aw/106,ah/82) : std::min(aw/120,ah/129);
    float length = small ? 110 : std::min(aw/scale,151.f);
    float x = (w-length*scale)*.5f;
    float y = (h-(small ? 82 : 129)*scale)*.5f;
    p.transform(x,y,scale);
    Pose pose{p};
    if (small) face(pose,scale,false);
    else sitting(pose,length,scale);
}

struct Rim {
    int inset, feather;
    int extent() const { return inset + feather; }
};

Rim rim(Rect area) {
    const int side = std::min(area.w,area.h);
    return {std::clamp((side+3)/7,1,8), std::clamp((side+9)/15,2,4)};
}

void matte(uint8_t* bgra, int width, int height, int stride, Rect area) {
    const Rim edge = rim(area);
    const Rect outer = stickerBounds(area);
    const int left = std::max(0,outer.x), right = std::min(width,outer.x+outer.w);
    const int top = std::max(0,outer.y), bottom = std::min(height,outer.y+outer.h);
    // The opaque rounded rectangle contains even the four corners of area:
    // radius * (1 - 1/sqrt(2)) must be smaller than the added inset.
    const float radius = std::min(edge.inset*3.f, .5f*std::min(area.w,area.h)+edge.inset);
    const float corner = radius - edge.inset;
    for (int y=top; y<bottom; ++y) {
        auto row = bgra + size_t(y)*stride;
        const float dy = std::max(0.f, std::max(area.y-y, y+1-area.y-area.h) + corner-.5f);
        const int tint = 255*(y-outer.y)/outer.h;
        const uint8_t mint[] = {uint8_t(237-13*tint/255), uint8_t(251-9*tint/255),
                                uint8_t(213-26*tint/255), 255};
        auto blend = [&](int x) {
            auto dst = row + 4*x;
            const float dx = std::max(0.f, std::max(area.x-x, x+1-area.x-area.w) + corner-.5f);
            const float distance = std::sqrt(dx*dx+dy*dy) - radius;
            const float u = std::clamp(distance/edge.feather,0.f,1.f);
            const int keep = int(255*u*u*(3-2*u)+.5f);
            for (int i=0;i<3;++i)
                dst[i] = uint8_t((mint[i]*(255-keep) + dst[i]*keep + 127)/255);
            dst[3] = uint8_t(255-keep + (dst[3]*keep+127)/255);
        };
        if (y < area.y || y >= area.y+area.h) {
            for (int x=left; x<right; ++x) blend(x);
        } else {
            // Only the two fringes need blending. The interior is a solid
            // run of opaque pixels, even for a full-screen manual mask.
            for (int x=left; x<area.x; ++x) blend(x);
            for (int x=area.x; x<area.x+area.w; ++x)
                std::memcpy(row+4*x, mint, sizeof(mint));
            for (int x=area.x+area.w; x<right; ++x) blend(x);
        }
    }
}
} // namespace

Rect stickerBounds(Rect area) {
    if (area.w<=0 || area.h<=0) return area;
    const int pad = rim(area).extent();
    return {area.x-pad,area.y-pad,area.w+2*pad,area.h+2*pad};
}

void drawSticker(uint8_t* bgra, int width, int height, int stride, Rect area) {
    if (!bgra || width<=0 || height<=0 || width>stride/4 || area.w<=0 || area.h<=0) return;
    int x0 = std::max(0,area.x), y0 = std::max(0,area.y);
    int w = int(std::min<int64_t>(width,int64_t(area.x)+area.w))-x0;
    int h = int(std::min<int64_t>(height,int64_t(area.y)+area.h))-y0;
    if (w<=0 || h<=0) return;

    // Erase the original first. Even if path rasterization runs out of memory,
    // the exported pixels under every part of the cat are independent of it.
    matte(bgra,width,height,stride,{x0,y0,w,h});
    try {
        PathFill p(bgra+size_t(y0)*stride+4*x0,w,h,stride);
        kitten(p,float(w),float(h));
    } catch (const std::bad_alloc&) {
        matte(bgra,width,height,stride,{x0,y0,w,h});
    }
}
} // namespace snap
