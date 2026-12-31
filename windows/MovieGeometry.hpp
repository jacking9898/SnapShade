#pragma once
#include "SnapShade.hpp"
#include <algorithm>
#include <cmath>
#include <cstdint>

namespace win {
constexpr int movieGifEdges[] = {960,1440,1920};
constexpr int movieGifDefault = 1440;

constexpr uint64_t movieReserve = 256ULL * 1024 * 1024;
constexpr bool fitsMovieCache(uint64_t limit, uint64_t used, uint64_t next, uint64_t freeSpace) {
    return next && used <= limit && next <= limit-used &&
           freeSpace >= movieReserve && next <= freeSpace-movieReserve;
}

struct MovieSize {
    int width, height;

    bool supported() const {
        return width > 0 && height > 0 && std::max(width,height) <= 8192 && width*height <= 8192*4320;
    }

    // Only the recognition surface uses the 0.1.17 sizing rule. Keep the
    // source pixels intact for redaction and both export paths.
    MovieSize recognition() const {
        if (width <= 0 || height <= 0) return {};
        double ratio = std::min({1., 1920. / std::max(width,height), std::sqrt(1920.*1080/width/height)});
        return {int(width * ratio) & ~1, int(height * ratio) & ~1};
    }

    MovieSize gif(int edge) const {
        int longest = std::max(width,height);
        if (longest <= edge) return *this;
        auto fit = [&](int n) { return std::max(1,int((int64_t(n)*edge + longest/2)/longest)); };
        return {fit(width),fit(height)};
    }

    MovieSize mp4() const {
        return {width+(width&1),height+(height&1)};
    }

    bool needsHevc() const {
        return std::max(width,height) > 4096 || width*height > 4096*2304;
    }

    uint64_t cacheLimit() const {
        // 512 MiB for 1080p, up to 2 GiB for UHD. Nothing is preallocated.
        constexpr uint64_t base = 512ULL*1024*1024;
        return std::clamp(base*width*height/(1920*1080),base,4*base);
    }

    snap::Rect map(snap::Rect crop, snap::Rect mask) const {
        const int x = std::max(crop.x,mask.x), y = std::max(crop.y,mask.y);
        const int r = std::min(crop.x+crop.w,mask.x+mask.w), b = std::min(crop.y+crop.h,mask.y+mask.h);
        if (r <= x || b <= y) return {};
        int left = (x-crop.x)*width/crop.w, top = (y-crop.y)*height/crop.h;
        return {left,top, ((r-crop.x)*width+crop.w-1)/crop.w-left,
                          ((b-crop.y)*height+crop.h-1)/crop.h-top};
    }
};

// BT.601 video range for the Windows video encoder. NV12 stores top-down
// luma, then interleaved U/V subsampled across each 2x2 pixel block. Only
// replicate the final row/column for odd sizes; never sample outside the crop.
inline void toNv12(const uint8_t* bgra, int w, int h, uint8_t* out) {
    auto [stride,rows] = MovieSize{w,h}.mp4();
    auto chroma = out + stride*rows;
    for (int y=0; y<h; y+=2) for (int x=0; x<w; x+=2) {
        int red=0,green=0,blue=0;
        for (int dy=0; dy<2; ++dy) for (int dx=0; dx<2; ++dx) {
            int i = (y+dy)*stride+x+dx;
            auto p = bgra + (std::min(y+dy,h-1)*w+std::min(x+dx,w-1))*4;
            int b=p[0],g=p[1],r=p[2];
            red+=r; green+=g; blue+=b;
            out[i] = uint8_t(16 + (66*r+129*g+25*b+128)/256);
        }
        *chroma++ = uint8_t((128*1024 - 38*red - 74*green + 112*blue + 512)/1024);
        *chroma++ = uint8_t((128*1024 + 112*red - 94*green - 18*blue + 512)/1024);
    }
}
} // namespace win
