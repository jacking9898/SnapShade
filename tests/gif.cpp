// Decode synthetic recordings with the system GIF reader; no real capture.
#include "Gif.hpp"
#include <CoreFoundation/CoreFoundation.h>
#include <CoreGraphics/CoreGraphics.h>
#include <ImageIO/ImageIO.h>
#include <cassert>
#include <cmath>
#include <iostream>
#include <sstream>
#include <vector>

namespace {
using Frame = std::vector<uint8_t>;

double property(CFDictionaryRef dict, CFStringRef name) {
    auto fields = static_cast<CFDictionaryRef>(CFDictionaryGetValue(dict,kCGImagePropertyGIFDictionary));
    assert(fields);
    auto value = static_cast<CFNumberRef>(CFDictionaryGetValue(fields,name));
    double result = 0;
    assert(value && CFNumberGetValue(value,kCFNumberDoubleType,&result));
    return result;
}

void roundTrip(int w, int h, const std::vector<Frame>& frames, const std::vector<int>& delays,
               double maxError = 0) {
    int stride = 4*w+12;
    std::ostringstream bytes;
    snap::GifWriter writer(bytes,w,h);
    for (size_t i = 0; i < frames.size(); ++i) writer.add(frames[i].data(),stride,delays[i]);
    writer.finish();
    auto file = bytes.str();
    assert(file.substr(0,6) == "GIF89a" && file.back() == ';');
    CFDataRef data = CFDataCreate(nullptr,reinterpret_cast<const uint8_t*>(file.data()),file.size());
    auto source = CGImageSourceCreateWithData(data,nullptr);
    assert(source && CGImageSourceGetCount(source) == frames.size());
    auto properties = CGImageSourceCopyProperties(source,nullptr);
    assert(property(properties,kCGImagePropertyGIFLoopCount) == 0);
    CFRelease(properties);
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    for (size_t i = 0; i < frames.size(); ++i) {
        auto info = CGImageSourceCopyPropertiesAtIndex(source,i,nullptr);
        double delay = property(info,kCGImagePropertyGIFUnclampedDelayTime);
        assert(std::abs(delay*100-delays[i]) < 0.001);
        CFRelease(info);
        auto image = CGImageSourceCreateImageAtIndex(source,i,nullptr);
        assert(image && CGImageGetWidth(image) == size_t(w) && CGImageGetHeight(image) == size_t(h));
        Frame pixels(h*stride);
        auto ctx = CGBitmapContextCreate(pixels.data(),w,h,8,stride,space,
            kCGBitmapByteOrder32Little | uint32_t(kCGImageAlphaPremultipliedFirst));
        assert(ctx);
        CGContextDrawImage(ctx,CGRectMake(0,0,w,h),image);
        CGContextRelease(ctx);
        CGImageRelease(image);
        double error = 0;
        for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
            int p = y*stride+x*4;
            assert(pixels[p+3] == 255);
            for (int c = 0; c < 3; ++c) error += std::abs(int(pixels[p+c])-frames[i][p+c]);
        }
        assert(error / (w*h*3) <= maxError);
    }
    CGColorSpaceRelease(space);
    CFRelease(source);
    CFRelease(data);
}

Frame noise(int w, int h, unsigned colors) {
    uint32_t seed = 0;
    int stride = w*4+12;
    Frame frame(stride*h,255);
    for (int y = 0; y < h; ++y) for (int x = 0; x < w; ++x) {
        int p = y*stride+x*4;
        int value = (seed >> 8) % colors;
        frame[p] = uint8_t(value);
        frame[p+1] = uint8_t(value*23);
        frame[p+2] = uint8_t(value*7);
        seed = seed*1664525u+1013904223u;
    }
    return frame;
}

template<typename Work>
void rejects(Work work) {
    try { work(); } catch (const std::exception&) { return; }
    assert(false);
}
} // namespace

int main() {
    std::ostringstream out;
    rejects([&]{ snap::GifWriter bad(out,0,10); });
    rejects([&]{ snap::GifWriter bad(out,65536,10); });
    snap::GifWriter writer(out,1,1);
    uint8_t pixel[] = {20,150,220,255};
    rejects([&]{ writer.finish(); });
    rejects([&]{ writer.add(nullptr,4,50); });
    rejects([&]{ writer.add(pixel,3,50); });
    rejects([&]{ writer.add(pixel,4,0); });
    rejects([&]{ writer.add(pixel,4,65536); });
    writer.add(pixel,4,50);
    writer.finish();
    rejects([&]{ writer.add(pixel,4,50); });
    out.setstate(std::ios::badbit);
    rejects([&]{ snap::GifWriter failed(out,1,1); failed.add(pixel,4,50); });

    roundTrip(1,1,{noise(1,1,1)},{12});
    for (int n : {2,3,4,5,7,9,33,128,255,256})
        roundTrip(769,285,{noise(769,285,n)},{9});

    // Same frame, then two disjoint edits, then an entirely different palette.
    constexpr int w = 373, h = 197;
    Frame base = noise(w,h,256), edit = base;
    edit[4*12+3*(w*4+12)] ^= 93;
    edit[4*31+45*(w*4+12)+2] ^= 9;
    roundTrip(w,h,{base,base,edit,noise(w,h,3)},{7,14,29,11});
    constexpr int wide = 1920, high = 1080, stride = 4*wide+12;
    Frame gradient(stride*high,255);
    for (int y = 0; y < high; ++y) for (int x = 0; x < wide; ++x) {
        int i = y*stride+x*4;
        gradient[i] = uint8_t(255*x/(wide-1));
        gradient[i+1] = uint8_t(255*y/(high-1));
        gradient[i+2] = uint8_t((x+2*y)/127*7);
    }
    roundTrip(wide,high,{gradient},{10},6);
    std::cout << "GIF decode, looping, timing, LZW resets, delta frames and adaptive colors passed\n";
}
