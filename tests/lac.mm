#import <Cocoa/Cocoa.h>
#include "CaptureTools.hpp"
#include "lac/Entities.hpp"
#include "lac/Lac.hpp"
#include <algorithm>
#include <cstdio>
#include <stdexcept>

namespace {
void check(const std::string& text, std::initializer_list<std::string> expected = {}) {
    auto spans = snap::sensitiveSpans(text);
    snap::lac::addEntities(text, spans);
    std::sort(spans.begin(), spans.end(), [](auto a, auto b) { return a.begin < b.begin; });
    if (spans.size() != expected.size()) throw std::runtime_error("Unexpected mask count: " + text);
    size_t index = 0;
    for (const auto& value : expected) {
        auto span = spans[index++];
        auto begin = text.find(value);
        if (begin == text.npos || span.begin != begin || span.end != begin + value.size())
            throw std::runtime_error("Unexpected mask extent: " + text);
    }
}

void checkSpans() {
    check("王小雨", {"王小雨"});
    check("李明", {"李明"});
    check("欧阳若晨", {"欧阳若晨"});
    check("邝颖", {"邝颖"});
    check("Thanks, 孙浩 已完成 code review。", {"孙浩"});
    check("王小雨 demo@example.org", {"王小雨", "demo@example.org"});
    check("昵称 王小雨（编辑）", {"王小雨（编辑）"});
    check("广东省深圳市南山区样例大道19号12栋805室|普通快递",
          {"广东省深圳市南山区样例大道19号12栋805室"});
    for (auto text : {"", "北京市", "扫一扫", "查看详情", "消息", "姓名仅用于身份验证"})
        check(text);
}

// Exercise the actual PaddleOCR -> rules + LAC -> mask and text-export path.
// Draw each field separately to check all glyphs, including the last digit.
void checkPage() {
    constexpr int w = 920, h = 500;
    struct Field { NSString* text; int x, y; bool sensitive; NSRect bounds{}; };
    Field fields[] = {
        {@"王小雨", 80, 45, true}, {@"查看详情", 600, 45, false},
        {@"浙江省杭州市西湖区虚构路18号A座601室", 80, 115, true},
        // Only the name gets a PER tag. The label must protect the extension too.
        {@"联系方式", 80, 185, false}, {@"王小雨分机1234", 270, 185, true},
        {@"出生日期", 80, 260, false}, {@"2000-02-29", 80, 312, true},
        {@"扫一扫", 80, 400, false}, {@"demo@example.org", 395, 400, true},
    };
    std::vector<uint8_t> pixels(w*h*4, 255);
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto ctx = CGBitmapContextCreate(pixels.data(), w, h, 8, w*4, space,
        uint32_t(kCGImageAlphaPremultipliedFirst) | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    if (!ctx) throw std::runtime_error("Cannot create test bitmap");
    [NSGraphicsContext saveGraphicsState];
    CGContextTranslateCTM(ctx, 0, h);
    CGContextScaleCTM(ctx, 1, -1);
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES];
    auto attr = @{NSFontAttributeName:[NSFont systemFontOfSize:24],
                  NSForegroundColorAttributeName:NSColor.blackColor};
    for (auto& f : fields) {
        NSPoint origin = NSMakePoint(f.x, f.y);
        [f.text drawAtPoint:origin withAttributes:attr];
        f.bounds = NSIntegralRect({origin, [f.text sizeWithAttributes:attr]});
    }
    [NSGraphicsContext restoreGraphicsState];
    CGContextRelease(ctx);
    auto result = snap::detect(pixels.data(), w, h, w*4);
    for (const auto& f : fields) {
        if (NSMaxX(f.bounds) > w || NSMaxY(f.bounds) > h) throw std::runtime_error("Field out of bounds");
        int ink = 0;
        for (int y = f.y; y < NSMaxY(f.bounds); ++y) for (int x = f.x; x < NSMaxX(f.bounds); ++x) {
            if (pixels[4*(y*w+x)] >= 210) continue;
            ++ink;
            bool covered = std::any_of(result.boxes.begin(), result.boxes.end(), [&](snap::Rect r) {
                return x >= r.x && x < r.x+r.w && y >= r.y && y < r.y+r.h;
            });
            if (covered != f.sensitive)
                throw std::runtime_error(std::string("Incorrect coverage: ") + f.text.UTF8String);
        }
        if (!ink) throw std::runtime_error("Empty field");
    }
    auto text = snap::visibleText(result.runs, {0,0,w,h}, result.boxes);
    if (text.find("查看详情") == text.npos || text.find("王小雨") != text.npos ||
        text.find("601") != text.npos || text.find("1234") != text.npos || text.find("@") != text.npos)
        throw std::runtime_error("Incorrect filtered OCR output");
}
} // namespace

int main(int argc, char** argv) {
    if (argc != 5) return 2;
    @autoreleasepool {
        try {
            snap::warmup(argv[1]);
            checkPage();
            checkSpans();
            for (auto dir : {argv[2], argv[3]}) {
                bool rejected = false;
                try { snap::lac::load(dir); }
                catch (const std::runtime_error&) { rejected = true; }
                if (!rejected) throw std::runtime_error("Accepted corrupt LAC assets");
                check("王小雨", {"王小雨"}); // Failed reloads must preserve the active model.
            }
            snap::lac::load(argv[4]);
            checkSpans();
            std::puts("PaddleOCR + LAC: mask coverage, text export, FP16/FP32 spans and corrupt assets passed");
        } catch (const std::exception& e) {
            std::fprintf(stderr, "LAC regression: %s\n", e.what());
            return 1;
        }
    }
}
