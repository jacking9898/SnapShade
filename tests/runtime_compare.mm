// Synthetic fixtures only. Measure the full synchronous detect call, including
// temporary buffer cleanup, without timing PNG decoding or result formatting.
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#include "SnapShade.hpp"
#include <onnxruntime_c_api.h>
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <dlfcn.h>
#include <filesystem>
#include <fstream>
#include <numeric>
#include <sstream>
#include <stdexcept>

namespace fs = std::filesystem;
using Clock = std::chrono::steady_clock;
using Samples = std::vector<double>;

static double elapsed(Clock::time_point start) {
    return std::chrono::duration<double, std::milli>(Clock::now() - start).count();
}

struct Frame {
    int width, height;
    std::vector<uint8_t> pixels;
};

static Frame load(const char* path) {
    auto url = [NSURL fileURLWithPath:@(path)];
    auto source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, nullptr);
    if (!source) throw std::runtime_error("Cannot read fixture");
    auto image = CGImageSourceCreateImageAtIndex(source, 0, nullptr);
    CFRelease(source);
    if (!image) throw std::runtime_error("Cannot decode fixture");
    size_t w = CGImageGetWidth(image), h = CGImageGetHeight(image);
    if (!w || !h || w > 32768 || h > 32768 || w * h > INT32_MAX / 4) {
        CGImageRelease(image);
        throw std::runtime_error("Invalid fixture dimensions");
    }
    Frame frame{int(w), int(h), std::vector<uint8_t>(w * h * 4)};
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto ctx = CGBitmapContextCreate(frame.pixels.data(), w, h, 8, w * 4, space,
        uint32_t(kCGImageAlphaPremultipliedFirst) | kCGBitmapByteOrder32Little);
    CGColorSpaceRelease(space);
    if (ctx) {
        CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), image);
        CGContextRelease(ctx);
    }
    CGImageRelease(image);
    if (!ctx) throw std::runtime_error("Cannot render fixture");
    return frame;
}

static void report(const char* name, Samples& times) {
    std::sort(times.begin(), times.end());
    double mean = std::accumulate(times.begin(), times.end(), 0.) / times.size();
    auto percentile = [&](double p) { return times[size_t(std::ceil(times.size() * p)) - 1]; };
    printf("%-20s n=%3zu  mean=%8.2f  p50=%8.2f  p95=%8.2f ms\n",
           name, times.size(), mean, percentile(.5), percentile(.95));
}

int main(int argc, char** argv) {
    constexpr int firstFixture = 5;
    if (argc <= firstFixture) return 2;
    try {
        Dl_info info{};
        if (!dladdr(reinterpret_cast<const void*>(&OrtGetApiBase), &info) ||
            !fs::equivalent(info.dli_fname, argv[1]))
            throw std::runtime_error("Loaded ONNX Runtime does not match requested file");
        printf("Loaded ORT %s, %ju bytes, %s\n", OrtGetApiBase()->GetVersionString(),
               fs::file_size(argv[1]), fs::canonical(info.dli_fname).c_str());
        int rounds = std::stoi(argv[2]);
        if (rounds < 1 || rounds > 100) return 2;
        std::ofstream boxes, timings;
        boxes.exceptions(std::ios::failbit | std::ios::badbit);
        timings.exceptions(std::ios::failbit | std::ios::badbit);
        boxes.open(fs::path(argv[3]) / "boxes.txt");
        timings.open(fs::path(argv[3]) / "timings.tsv");
        timings << "fixture\tround\tms\n";
        printf("Models %s\n", fs::canonical(argv[4]).c_str());
        auto start = Clock::now();
        snap::warmup(argv[4]);
        printf("Model warmup %.2f ms\n", elapsed(start));
        const bool stepped = std::getenv("SNAPSHADE_STEP_WORKER") != nullptr;
        Samples all;
        size_t total = 0;
        for (int i = firstFixture; i < argc; ++i) @autoreleasepool {
            auto name = fs::path(argv[i]).filename().string();
            auto frame = load(argv[i]);
            auto scan = [&] {
                return snap::detect(frame.pixels.data(), frame.width, frame.height, frame.width * 4);
            };
            if (i == firstFixture) scan();  // One untimed real frame after model initialization.
            Samples times;
            std::string reference;
            for (int n = 1; n <= rounds; ++n) {
                if (stepped) {
                    puts("ready");
                    fflush(stdout);
                    if (getchar() != '\n') throw std::runtime_error("Stopped by controller");
                }
                auto begin = Clock::now();
                auto result = scan();
                double ms = elapsed(begin);
                times.push_back(ms);
                all.push_back(ms);
                timings << name << '\t' << n << '\t' << ms << '\n';
                // Preserve original order, including duplicate rectangles.
                std::ostringstream row;
                row << name << ' ' << frame.width << 'x' << frame.height << ' ' << result.boxes.size();
                for (auto b : result.boxes) row << ' ' << b.x << ',' << b.y << ',' << b.w << ',' << b.h;
                if (n == 1) {
                    reference = row.str();
                    boxes << reference << '\n';
                    total += result.boxes.size();
                } else if (row.str() != reference) {
                    throw std::runtime_error("Unstable box order or coordinates for " + name);
                }
            }
            if (name.rfind("sample-", 0) == 0) report(name.c_str(), times);
        }
        boxes.close();
        timings.close();
        report("All fixtures", all);
        printf("%d fixtures, %zu boxes per round\n", argc - firstFixture, total);
    } catch (const std::exception& ex) {
        fprintf(stderr, "Runtime comparison failed: %s\n", ex.what());
        return 1;
    }
}
