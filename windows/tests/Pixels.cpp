#include "../Pixels.hpp"
#include "../MovieGeometry.hpp"
#include <cassert>

namespace {
constexpr uint32_t black = 0xff000000;
constexpr uint32_t white = 0xffffffff;

void testMovieGeometry() {
    const win::MovieSize uhd{3840,2160};
    constexpr uint64_t mib = 1024*1024;
    auto limit = uhd.cacheLimit();
    assert(limit == 2048*mib);
    assert((win::MovieSize{640,360}.cacheLimit() == 512*mib));
    assert((win::MovieSize{5120,2880}.cacheLimit() == 2048*mib));
    assert(win::fitsMovieCache(limit,limit-8,8,win::movieReserve+8));
    assert(!win::fitsMovieCache(limit,limit-8,9,UINT64_MAX));
    assert(!win::fitsMovieCache(limit,limit,1,UINT64_MAX));
    assert(!win::fitsMovieCache(limit,UINT64_MAX,1,UINT64_MAX));
    assert(!win::fitsMovieCache(limit,1,UINT64_MAX,UINT64_MAX));
    assert(!win::fitsMovieCache(limit,0,8,win::movieReserve+7));
    assert(!win::fitsMovieCache(limit,0,8,0));
    static_assert(win::movieGifDefault == 1440);
    static_assert(win::movieGifEdges[0] == 960 && win::movieGifEdges[1] == 1440 && win::movieGifEdges[2] == 1920);
    assert(uhd.mp4().width == 3840 && uhd.mp4().height == 2160);
    assert(uhd.supported() && !uhd.mp4().needsHevc());
    assert((!win::MovieSize{4095,2303}.mp4().needsHevc()));
    assert((win::MovieSize{4097,2160}.mp4().needsHevc()));
    assert((win::MovieSize{4096,2305}.mp4().needsHevc()));
    assert((win::MovieSize{8192,4320}.supported()));
    assert((!win::MovieSize{8193,4320}.supported()));
    assert((!win::MovieSize{8192,4321}.supported()));
    assert(uhd.gif(win::movieGifDefault).width == 1440 && uhd.gif(win::movieGifDefault).height == 810);
    win::MovieSize square{3072,3072};
    assert(square.gif(1920).width == 1920 && square.gif(1920).height == 1920);
    for (int w : {17,320,1440,1920,3456,4096,7680}) {
        for (int h : {133,900,1080,1440,2016,2160,4320}) {
            win::MovieSize source{w,h};
            auto mp4 = source.mp4();
            assert(mp4.width == w + w%2 && mp4.height == h + h%2);
            auto frame = source.recognition();
            assert(frame.width <= w && frame.height <= h);
            assert(frame.width % 2 == 0 && frame.height % 2 == 0);
            assert(frame.width <= 1920 && frame.height <= 1920);
            assert(frame.width * frame.height <= 1920 * 1080);
            for (int edge : win::movieGifEdges) {
                auto gif = source.gif(edge);
                assert(std::max(gif.width,gif.height) == std::min(edge,std::max(w,h)));
                assert(gif.width <= w && gif.height <= h);
                assert(std::abs(gif.width*h - gif.height*w) <= std::max(w,h)/2);
            }
            snap::Rect crop{70,130,w,h};
            auto clipped = frame.map(crop,{0,0,w+80,h+240});
            assert(clipped.x == 0 && clipped.y == 0 && clipped.w == frame.width && clipped.h == frame.height);
            auto corner = frame.map(crop,{70+w-1,130+h-1,10,10});
            assert(corner.x == frame.width-1 && corner.y == frame.height-1);
            assert(corner.w == 1 && corner.h == 1);
            assert(!frame.map(crop,{70+w,130,10,10}).w);
        }
    }
    auto full = uhd.recognition();
    assert(full.width == 1920 && full.height == 1080);
    auto b = full.map({3,7,3840,2160},{4,8,14,8});
    assert(b.x == 0 && b.y == 0 && b.w == 8 && b.h == 5);
}

void testMovieColor() {
    // Black and white on top, red and blue on the bottom, opaque or not.
    const uint32_t red=0x00ff0000, blue=0xff0000ff;
    const uint32_t colors[16] = {black,black,white,white, black,black,white,white,
                                 red,red,blue,blue, red,red,blue,blue};
    std::vector<uint8_t> bytes(24);
    win::toNv12(reinterpret_cast<const uint8_t*>(colors),4,4,bytes.data());
    const std::vector<uint8_t> expected = {16,16,235,235,16,16,235,235,82,82,41,41,82,82,41,41,
                                           128,128,128,128,90,240,240,110};
    assert(bytes == expected);
    // The final row/column must be replicated, with neither out-of-bounds
    // reads nor any resampling of the rest of the native selection.
    for (int w : {3,4}) for (int h : {3,4}) {
        std::vector<uint32_t> odd;
        for (int y = 0; y < h; ++y)
            for (int x = 0; x < w; ++x) odd.push_back(colors[y*4+x]);
        std::vector<uint8_t> result(24);
        win::toNv12(reinterpret_cast<const uint8_t*>(odd.data()),w,h,result.data());
        assert(result == expected);
    }
}

void testCropAndClipboard() {
    const uint32_t source[] = {
        1, 2, 3, 4, 5,
        6, 7, 8, 9, 10,
        11, 12, 13, 14, 15,
        16, 17, 18, 19, 20,
    };
    win::Pixels crop(reinterpret_cast<const uint8_t*>(source), 5, 1, 1, 3, 2);
    const std::vector<uint32_t> expected{black+7,black+8,black+9,black+12,black+13,black+14};
    assert(crop.data == expected);
    crop.mask(-5,0,-1,1);
    crop.mask(4,1,5,2);
    crop.mask(1,-3,2,-1);
    crop.mask(1,1,1,2);
    assert(crop.data == expected);
    crop.mask(-5,-1,2,1);
    crop.mask(2,1,5,3);
    for (auto color : crop.data) assert((color >> 24) == 255);
    uint32_t clipboard[6]{};
    crop.bottomUp(reinterpret_cast<uint8_t*>(clipboard));
    for (int i = 0; i < 6; ++i) assert(clipboard[i] == crop.data[(i+3)%6]);
    assert(source[6] == 7 && source[13] == 14);
}

void testSticker(int left, int top, int right, int bottom, bool expectFeather = false) {
    constexpr int w = 192, h = 96, stride = 221, margin = 8;
    std::vector<uint32_t> dark(stride*(h+2*margin), black);
    std::vector<uint32_t> light(dark.size(), white);
    win::Pixels a(reinterpret_cast<const uint8_t*>(dark.data()), stride, margin, margin, w, h);
    win::Pixels b(reinterpret_cast<const uint8_t*>(light.data()), stride, margin, margin, w, h);
    a.mask(left, top, right, bottom);
    b.mask(left, top, right, bottom);

    // Simulate an offset DIB with zero alpha from a desktop BitBlt. The
    // original box is opaque; only its outer feather may depend on the image.
    int x0 = std::max(0,left), y0 = std::max(0,top);
    auto bounds = snap::stickerBounds({x0, y0, std::min(w,right)-x0, std::min(h,bottom)-y0});
    bool hasFeather = false;
    int darkest = 255, brightest = 0;
    constexpr uint32_t dibWhite = 0x00ffffff;
    std::vector<uint32_t> preview(light.size(), dibWhite);
    auto origin = preview.data()+margin*stride+margin;
    win::StickerTarget target{reinterpret_cast<uint8_t*>(origin), w, h, stride*4};
    target.draw(left, top, right, bottom);
    for (int y = -margin; y < h+margin; ++y) {
        for (int x = -margin; x < stride-margin; ++x) {
            if (x < 0 || x >= w || y < 0 || y >= h) {
                assert(origin[y*stride+x] == dibWhite);
                continue;
            }
            int i = y*w+x;
            bool inBounds = x >= bounds.x && x < bounds.x+bounds.w &&
                            y >= bounds.y && y < bounds.y+bounds.h;
            assert((a.data[i] >> 24) == 255 && (b.data[i] >> 24) == 255);
            if (x >= left && x < right && y >= top && y < bottom) {
                assert(inBounds && a.data[i] == b.data[i]);
                auto rgb = a.data[i];
                int luma = ((rgb & 255) + 2 * ((rgb >> 8) & 255) + ((rgb >> 16) & 255)) / 4;
                darkest = std::min(darkest, luma);
                brightest = std::max(brightest, luma);
            } else if (!inBounds) {
                assert(a.data[i] == black && b.data[i] == white);
            } else if (a.data[i] != black && b.data[i] != white && a.data[i] != b.data[i]) {
                hasFeather = true;
            }
            assert(origin[y*stride+x] == (inBounds ? b.data[i] : dibWhite));
        }
    }
    if (expectFeather) assert(hasFeather);
    // A solid backing alone must not pass for a rendered cat. Avoid relying
    // on any particular pose, face position, or anti-aliased contour pixel.
    if (std::min(w,right)-x0 >= 24 && std::min(h,bottom)-y0 >= 24)
        assert(darkest < 95 && brightest > 200);
}

// At fixed height, adding width should extend the back and the tail. A
// stretched sprite would distort the eyes, a centered sprite would move them.
void testProportions() {
    constexpr int narrow = 205, wide = 341, h = 100;
    std::vector<uint32_t> a(narrow*h), b(wide*h);
    snap::drawSticker(reinterpret_cast<uint8_t*>(a.data()), narrow, h, narrow*4, {0,0,narrow,h});
    snap::drawSticker(reinterpret_cast<uint8_t*>(b.data()), wide, h, wide*4, {0,0,wide,h});
    int darkTip = 0, whites = 0;
    for (int y = 0; y < h; ++y) {
        // The outline under the chin belongs to the changing belly.
        if (y < 80) {
            for (int x = 0; x < 90; ++x) {
                assert(a[y*narrow+x] == b[y*wide+x]);
                if ((b[y*wide+x] & 0xffffff) == 0xfffefa) ++whites;
            }
        }
        for (int x = wide-30; x < wide; ++x)
            if ((b[y*wide+x] & 255) < 60) ++darkTip;
    }
    assert(whites > 500 && darkTip > 100);
}

void testStripCoverage() {
    // A tiny sitting cat surrounded by paw prints leaves most of a tall
    // label empty. Count rows or columns occupied by the dark silhouette,
    // excluding the mint backing and paw prints in either orientation.
    for (int side : {20, 48, 96}) for (int ratio : {4, 5, 8, 10}) {
        int span = side*ratio;
        for (bool vertical : {false, true}) {
            int w = vertical ? side : span, h = vertical ? span : side;
            std::vector<uint32_t> data(w*h);
            snap::drawSticker(reinterpret_cast<uint8_t*>(data.data()), w, h, w*4, {0,0,w,h});
            int occupied = 0, eyes = 0;
            for (int i = 0; i < span; ++i) {
                bool hasFur = false;
                for (int j = 0; j < side; ++j) {
                    uint32_t pixel = data[vertical ? i*w+j : j*w+i];
                    assert((pixel >> 24) == 255);
                    if (((pixel >> 8) & 255) < 100) hasFur = true;
                    if (pixel == 0xfffffefa) ++eyes;
                }
                if (hasFur) ++occupied;
            }
            assert(occupied*5 >= span*4);
            assert(eyes > w*h/100);
        }
    }
}

void testDragFrames() {
    constexpr int w = 467, h = 281, pitch = 513, left = 17, top = 9;
    std::vector<uint32_t> source(pitch * (h + top + 7));
    for (size_t i = 0; i < source.size(); ++i) source[i] = uint32_t(i * 2654435761u);
    auto src = reinterpret_cast<const uint8_t*>(source.data());
    // Simulate a moving edge that stretches, shrinks, turns and crosses
    // the crop. Every paint starts from the frozen source, like Editor::paint.
    const snap::Rect frames[] = {
        {26, 28, 4, 1}, {26, 28, 63, 24}, {26, 28, 417, 24}, {26, 28, 511, 24},
        {26, 28, 84, 80}, {26, 28, 22, 240}, {26, 28, 19, 310}, {24, 22, 3, 7},
        {-55, 11, 82, 18}, {-11, -13, 38, 42}, {0, 0, 1, 1}
    };
    for (auto r : frames) {
        auto preview = source;
        auto origin = preview.data() + top*pitch + left;
        win::StickerTarget target{reinterpret_cast<uint8_t*>(origin), w, h, pitch*4};
        win::Pixels png(src, pitch, left, top, w, h);
        // Existing automatic mask, followed by the current drag.
        target.draw(-10, 39, 75, 63);
        png.mask(-10, 39, 75, 63);
        target.draw(r.x, r.y, r.x+r.w, r.y+r.h);
        png.mask(r.x, r.y, r.x+r.w, r.y+r.h);
        std::vector<uint32_t> dib(png.data.size());
        png.bottomUp(reinterpret_cast<uint8_t*>(dib.data()));
        for (size_t i = 0; i < preview.size(); ++i) {
            int x = int(i % pitch) - left, y = int(i / pitch) - top;
            if (x < 0 || x >= w || y < 0 || y >= h) {
                assert(preview[i] == source[i]);
                continue;
            }
            // DIB alpha is undefined outside the sticker until export.
            assert((preview[i] | black) == png.data[y*w+x]);
            assert(dib[(h-y-1)*w+x] == png.data[y*w+x]);
        }
    }
}
} // namespace

int main() {
    testMovieGeometry();
    testMovieColor();
    testCropAndClipboard();
    testProportions();
    testStripCoverage();
    testDragFrames();
    testSticker(4, 10, 177, 50, true);
    testSticker(70, 10, 125, 80, true);
    testSticker(9, 43, 182, 44);
    testSticker(190, 0, 191, 96);
    testSticker(85, 45, 88, 49);
    testSticker(91, -80, 98, 168);
    testSticker(-75, 15, 252, 31);
    testSticker(-20, -5, 32, 80);
    testSticker(163, 66, 218, 113);
    testSticker(191, 95, 192, 96);
    testSticker(0, 0, 192, 96);
}
