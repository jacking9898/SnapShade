#include "CaptureTools.hpp"
#include "ScrollCapture.hpp"
#include <cassert>
#include <cstring>
#include <iostream>

using namespace snap;

static void text() {
    Rect crop{10,10,350,190};
    std::vector<TextRun> runs = {
        {{130,31,120,22},"你好"}, {{20,83,70,20},"line two"},
        {{21,32,60,20},"row"}, {{19,125,172,20},"masked"},
        {{3,24,13,22},"clipped"}, {{20,190,200,20},"outside"}
    };
    assert(visibleText(runs,crop,{{190,138,1,1}}) == "row 你好\nline two");
    assert(visibleText(runs,crop,{{10,10,350,190}}).empty());
    assert(visibleText(runs,crop,{}).find("masked") != std::string::npos);
    assert(visibleText(runs,{10,10,80,100},{{81,32,12,20}}) == "row\nline two");
    assert(visibleText(runs,{10,10,80,100},{{80,32,12,20}}) == "line two");
}

static int scans;
static const uint8_t* source;
namespace snap {
Result detect(const uint8_t* pixels,int w,int h,int stride) {
    int top = int((pixels-source)/stride);
    ++scans;
    Result page{};
    if (w == 80) {
        // Two detectors see the same row displaced by four pixels.
        // A fixed center cut loses one word and repeats another.
        int shift = top ? 2 : -2;
        page.runs = {{{4,1610-top+shift,22,20},"left"},
                     {{44,1610-top-shift,26,20},"right"},
                     {{5,1650-top,25,20},"private"}};
        page.boxes.push_back({5+shift,1648-top,26,24});
        if (top) page.boxes.push_back({54,1680-top,15,20});
        return page;
    }
    page.boxes.push_back({0,h-1,w,1});
    for (int y = 40; y < 4200; y += 100)
        if (top <= y && y < top+h) page.runs.push_back({{0,y-top,10,10},"line"});
    return page;
}
}

static void tiles() {
    std::vector<uint8_t> bgra(64*4200*4);
    source = bgra.data();
    auto result = scanCapture(source,64,4200,256,true);
    assert(scans >= 3 && int(result.boxes.size()) == scans);
    assert(result.boxes.back().y == 4199 && result.runs.size() == 42);
    for (int y = 0; y < 42; ++y) assert(result.runs[y].box.y == y*100+40);
    bgra.resize(80*2400*4);
    source = bgra.data();
    auto seam = scanCapture(source,80,2400,320,true);
    assert(visibleText(seam.runs,{0,0,80,2400},seam.boxes) == "left right");
    assert(seam.runs.size() == 3 && seam.boxes.size() == 2);
    // A single removable sticker must protect the union, including the
    // few extra pixels seen in just one tile.
    auto box = seam.boxes.front();
    assert(box.x == 3 && box.w == 30 && box.y == 1648 && box.h == 24);
    assert(seam.boxes.back().y == 1680);
    assert(visibleText(seam.runs,{0,0,80,2400},{}) == "left right\nprivate");
}

// A browser toolbar and a fixed navigation panel surround a document.
// The only content near some seams is a low-contrast card with soft edges.
static void splitPage() {
    constexpr int w = 624, h = 360, side = 108, top = 68, stride = w*4;
    std::vector<uint8_t> frame(h*stride,255);
    auto pixel = [](int x, int y) {
        if (y < top) return 32+(x*y+7)%137;
        if (x == side-1) return 65;
        if (x < side) return x>14 && x<84 && (y==178 || y==179 || y==180 || y==264) ? 220 : 26;
        int center = 70 + (y*11 + y/27)%300;
        if (x < 190 || x > 562) return 14;
        int edge = (y/83*29 + 53) % 91;
        return 72+std::min(50,std::abs((y%83)-38)) + (x<290+edge ? center%8 : 0);
    };
    auto page = [&](int offset, int tone) {
        for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
            int yy = y < top || x < side ? y : y+offset;
            int value = pixel(x,yy)+(x>=side ? tone : 0);
            if (x < 64 && y == 179 && offset) value = 160;
            std::memset(frame.data()+size_t(y)*stride+x*4,value,3);
        }
        return frame.data();
    };
    ScrollCapture image(w,h);
    assert(image.append(page(0,0),stride) == Join::First);
    for (int y : {18,96,216,322,370,505,640,800}) {
        assert(image.append(page(y,y%3),stride) == Join::Added);
        assert(image.added() == y);
    }
    // Moving to Finish changes the hovered row without scrolling the
    // document. Keep the exact last good image, including on the final read.
    auto complete = std::vector<uint8_t>(image.data(),image.data()+size_t(image.height())*stride);
    for (int hover : {68,112,160}) {
        page(800,800%3);
        for (int y = hover; y < hover+32; ++y)
            std::memset(frame.data()+y*stride+120*4,176,480*4);
        assert(image.append(frame.data(),stride) == Join::Still);
        assert(image.height() == h+800);
        assert(!std::memcmp(image.data(),complete.data(),complete.size()));
    }
    assert(image.append(page(2100,0),stride) == Join::Mismatch);
    assert(image.height() == h+800);
    assert(image.append(page(800,800%3),stride) == Join::Still);
    for (int y = 0; y < image.height(); ++y) {
        auto row = image.data()+size_t(y)*stride;
        for (int x = side; x < w; ++x)
            assert(std::abs(int(row[x*4])-pixel(x,y)) <= 2);
        for (int x = 0; x < side; ++x)
            assert(row[4*x] == pixel(x,y < 220 ? y : std::max(220,y-800)));
    }
}

// An independently moving scrollbar, a fixed launcher and real content
// sharing its x coordinates. Check both short and large scroll steps.
static void pageEdges() {
    constexpr int w = 640, h = 320, stride = w*4, track = w-12;
    std::vector<uint8_t> frame(h*stride,255);
    auto render = [&](int offset, bool pinned) {
        for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
            int row = y < 40 ? y : y+offset;
            int value = x < w-75 ? 43+((row*39+((row+11)*x)%157)%193) : 16;
            if (x>=track && y>=40) value = x==track ? 60 : 40;
            if (x>=track+3 && x<track+9 && y>=48+offset/3 && y<135+offset/3)
                value=152;
            if (x>=w-62 && x<w-34 && y>=127 && y<155 && pinned) value=197;
            if (x>=w-62 && x<w-34 && row>=321 && row<349) value=220;
            std::memset(frame.data()+size_t(y)*stride+x*4,value,3);
        }
        return frame.data();
    };
    ScrollCapture strip(w,h);
    for (int step : {0,12,65,116,181,255,345}) {
        assert(strip.append(render(step,true),stride) == (step ? Join::Added : Join::First));
        assert(strip.added() == step);
    }
    for (int y = 0; y < strip.height(); ++y) {
        auto row = strip.data()+size_t(y)*stride;
        assert(row[4*240] == 43+((y*39+((y+11)*240)%157)%193));
        if (y>=40) {
            assert(row[4*(w-6)]==40);
            assert(row[4*(w-46)] == (y>=321 && y<349 ? 220 : 16));
        }
    }
    // An inner scrolling panel ends above a fixed compose bar. The
    // scrollbar must stop there, even if the divider is missing below it.
    ScrollCapture inner(w,h);
    constexpr int footer = 34;
    for (int step : {0,34,78,144,170}) {
        auto screenshot = render(step,false);
        for (int y=h-footer; y<h; ++y)
            std::memset(frame.data()+size_t(y)*stride, 80+(y-h+footer)*2, stride);
        assert(inner.append(screenshot,stride) == (step ? Join::Added : Join::First));
    }
    assert(inner.added() == 170);
    for (int y=40; y<inner.height(); ++y) {
        auto line = inner.data()+size_t(y)*stride;
        if (y < inner.height()-footer) {
            assert(line[4*(w-6)] == 40);
            assert(line[4*240] == 43+((y*39+((y+11)*240)%157)%193));
        } else {
            assert(line[4*(w-6)] == 80+2*(y-inner.height()+footer));
        }
    }
    ScrollCapture plain(w,h);
    assert(plain.append(render(0,false),stride)==Join::First);
    assert(plain.append(render(65,false),stride)==Join::Added);
    assert(plain.data()[321*stride+(w-46)*4]==220);
}

static void scroll() {
    constexpr int w = 120, h = 240, stride = w*4+12;
    std::vector<uint8_t> section(h*stride);
    auto page = [&](int offset, int scale = 1) {
        for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
            int row = y < 20 || y >= h-18 ? y+3000 : y+offset;
            row /= scale;
            int value = (row*37 + ((row+17)*(x+1))%173) & 255;
            auto pixel = section.data()+y*stride+4*x;
            std::memset(pixel,value,3);
            pixel[3] = uint8_t(offset);
        }
        return section.data();
    };
    ScrollCapture image(w,h);
    assert(image.append(page(0),stride) == Join::First);
    assert(image.append(page(0),stride) == Join::Still);
    for (int y : {39,100,189}) assert(image.append(page(y),stride) == Join::Added);
    assert(image.height() == h+189);
    assert(image.append(page(155),stride) == Join::Mismatch);
    assert(image.append(page(1200),stride) == Join::Mismatch);
    assert(image.height() == h+189);
    assert(image.append(page(220),stride) == Join::Added);
    // Fixed header/footer appear once. Check every row across all seams.
    for (int y = 0; y < h+220; ++y) {
        int row = y < 20 ? y+3000 : y >= h+220-18 ? y+3000-220 : y;
        int value = (row*37 + ((row+17)*61)%173) & 255;
        assert(image.data()[(size_t(y)*w+60)*4] == value);
    }
    // Retina content can repeat every scan line twice. A pattern that
    // repeats in separate places still must not determine the shift.
    ScrollCapture retina(w,h);
    assert(retina.append(page(0,2),stride) == Join::First);
    assert(retina.append(page(40,2),stride) == Join::Added);
    assert(retina.append(page(83,2),stride) == Join::Added);
    assert(retina.height() == h+83);
    // Fixed sidebar at left, toolbar above the document, animated
    // scrollbar on the right. Slight brightness variation breaks row hashes.
    ScrollCapture document(w,h);
    auto article = [&](int offset, int tone) {
        for (int y = 0; y < h; ++y) {
            for (int x = 0; x < w; ++x) {
                int line = (y+offset)/2;
                int color = 248;
                if (y < 26) color = 90;
                else if (x < 33) color = 80+(y*13)%129;
                else if (x > w-5) color = 128+(y+offset)%92;
                else if (line%15 < 10 && (x < 39+(line*17)%42 ||
                         (x >= 85 && x < 89+(line*11)%15))) color = 24;
                std::memset(section.data()+y*stride+x*4,color+tone,3);
            }
        }
        return section.data();
    };
    assert(document.append(article(0,0),stride) == Join::First);
    assert(document.append(article(0,2),stride) == Join::Still);
    assert(document.append(article(56,3),stride) == Join::Added);
    assert(document.append(article(89,1),stride) == Join::Added);
    assert(document.height() == h+89);
    assert(document.append(article(55,2),stride) == Join::Mismatch);
    assert(document.append(article(89,1),stride) == Join::Still);
    assert(document.append(article(184,3),stride) == Join::Added);
    assert(document.height() == h+184);
    auto reference = article(0,0);
    for (int y = 0; y < h+184; ++y) {
        if (y == h) reference = article(h-26,0);
        int line = y < h ? y : y-h+26;
        for (int x = 36; x < w-6; ++x)
            assert(std::abs(int(document.data()[(size_t(y)*w+x)*4])-reference[line*stride+x*4]) <= 3);
    }
    // A displacement equal to a multiple of the text line spacing can
    // generate strong but incomplete exact-row votes for the wrong offset.
    ScrollCapture listing(w,h);
    assert(listing.append(article(0,0),stride) == Join::First);
    assert(listing.append(article(60,0),stride) == Join::Added);
    assert(listing.append(article(120,0),stride) == Join::Added);
    assert(listing.height() == h+120);
    ScrollCapture repeated(w,h);
    auto pattern = [&](int offset) {
        std::fill(section.begin(),section.end(),255);
        for (int y = 0; y < h; ++y)
            std::memset(section.data()+y*stride, 0, ((y+offset)%12+3)*16);
        return section.data();
    };
    assert(repeated.append(pattern(0),stride) == Join::First);
    assert(repeated.append(pattern(4),stride) == Join::Mismatch);
    assert(!repeated.added());
    ScrollCapture blank(w,h);
    std::fill(section.begin(),section.end(),255);
    assert(blank.append(section.data(),stride) == Join::First);
    assert(blank.append(section.data(),stride) == Join::Still);
    assert(blank.append(page(0),stride) == Join::Mismatch);
    assert(!blank.added());
    ScrollCapture tiny(20,50);
    assert(tiny.append(section.data(),stride) == Join::Mismatch);
}

int main() {
    text();
    tiles();
    scroll();
    splitPage();
    pageEdges();
    std::cout << "OCR crop, mask and reading order, overlapping scans and scroll stitching passed\n";
}
