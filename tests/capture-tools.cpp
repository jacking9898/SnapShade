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
}

static void scroll() {
    constexpr int w = 120, h = 240, stride = w*4+12;
    std::vector<uint8_t> section(h*stride);
    auto page = [&](int offset) {
        for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
            int row = y < 20 || y >= h-18 ? y+3000 : y+offset;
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
    std::cout << "OCR crop, mask and reading order, overlapping scans and scroll stitching passed\n";
}
