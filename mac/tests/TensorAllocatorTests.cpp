#include "../TensorAllocator.hpp"
#include "SnapShade.hpp"
#include <algorithm>
#include <atomic>
#include <cassert>
#include <cstddef>
#include <cstdint>
#include <stdexcept>
#include <thread>
#include <vector>

namespace {
const size_t page = getpagesize();

uint8_t* allocate(snap::TensorAllocator& pool, size_t bytes, uint8_t tag) {
    auto* data = static_cast<uint8_t*>(pool.Alloc(&pool, bytes));
    size_t alignment = bytes < page ? alignof(std::max_align_t) : page;
    assert(data && reinterpret_cast<uintptr_t>(data) % alignment == 0);
    std::fill_n(data, bytes, tag);
    return data;
}

void check(const uint8_t* data, size_t bytes, uint8_t tag) {
    assert(std::all_of(data, data + bytes, [tag](uint8_t v) { return v == tag; }));
}

void reuse(snap::TensorAllocator& pool) {
    auto* small = allocate(pool, 37, 1);
    auto* scratch = allocate(pool, 3 * page, 2);
    auto* live = allocate(pool, page + 17, 3);
    pool.Free(&pool, scratch);
    pool.discardUnused();
    check(small, 37, 1);
    pool.Free(&pool, small);
    for (uint8_t tag = 4; tag < 20; ++tag) {
        // Reclaimed pages have no promised contents until rewritten.
        auto* next = allocate(pool, 3 * page, tag);
        check(live, page + 17, 3);
        check(next, 3 * page, tag);
        pool.Free(&pool, next);
        pool.discardUnused();
    }
    pool.discardUnused();
    check(live, page + 17, 3);
    pool.Free(&pool, live);
    pool.discardUnused();
}

void concurrent(snap::TensorAllocator& pool) {
    constexpr int count = 4;
    std::atomic<int> ready{0};
    std::thread workers[count];
    for (int i = 0; i < count; ++i) {
        workers[i] = std::thread([&, i] {
            for (int n = 0; n < 32; ++n) {
                size_t bytes = (1 + n % 5) * page + i;
                uint8_t tag = 1 + i + n * count;
                auto* data = allocate(pool, bytes, tag);
                if (n == 0) {
                    ++ready;
                    while (ready < count) std::this_thread::yield();
                }
                pool.discardUnused();
                check(data, bytes, tag);
                pool.Free(&pool, data);
            }
        });
    }
    for (auto& thread : workers) thread.join();
}

void lifecycle() {
    std::vector<uint8_t> white(320 * 240 * 4, 255);
    auto scan = [&] { return snap::detect(white.data(), 320, 240, 320 * 4); };
    try {
        scan();
        assert(false && "detect before warmup must fail");
    } catch (const std::invalid_argument&) {}
    for (int i = 0; i < 2; ++i) {
        snap::warmup("models");
        auto result = scan();
        assert(result.boxes.empty());
    }
}
} // namespace

int main() {
    lifecycle();
    snap::TensorAllocator pool;
    reuse(pool);
    concurrent(pool);
    // Return normally to exercise session and allocator destruction at exit.
}
