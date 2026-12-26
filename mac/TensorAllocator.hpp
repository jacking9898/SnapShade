#pragma once

#include <onnxruntime_cxx_api.h>
#include <array>
#include <cstdint>
#include <mutex>
#include <sys/mman.h>
#include <unistd.h>

namespace snap {
// ONNX shares this allocator across the text and face sessions. Only idle
// scratch blocks may be discarded. Weights and live outputs stay valid
// until ORT returns them, including on an exceptional exit.
class TensorAllocator final : public OrtAllocator {
    enum class State { active, available, reclaimable };
    struct Block {
        void* data = nullptr;
        size_t bytes = 0;
        State state = State::available;
    };

    // Bound both address space and bookkeeping across changing resolutions.
    // Larger requests and small allocations use the normal CPU allocator.
    static constexpr size_t budget = 384u << 20;
    const size_t page = size_t(getpagesize());
    std::array<Block, 96> blocks{};
    size_t mapped = 0;
    std::mutex mutex;
    Ort::MemoryInfo cpu = Ort::MemoryInfo::CreateCpu(OrtDeviceAllocator, OrtMemTypeDefault);
    // The default allocator is borrowed from ORT, including through its C++ wrapper.
    OrtAllocator* standard = Ort::AllocatorWithDefaultOptions{};

    void unmap(Block& block) {
        munmap(block.data, block.bytes);
        mapped -= block.bytes;
        block = {};
    }

    void* acquire(size_t bytes) {
        if (bytes < page || bytes > budget) return standard->Alloc(standard, bytes);
        std::lock_guard<std::mutex> guard(mutex);
        Block *best = nullptr, *empty = nullptr;
        for (auto& block : blocks) {
            if (!block.data) {
                empty = &block;
            } else if (block.state != State::active && block.bytes >= bytes &&
                       (!best || block.bytes < best->bytes)) {
                best = &block;
            }
        }
        if (best && best->state == State::reclaimable &&
            madvise(best->data, best->bytes, MADV_FREE_REUSE) != 0) {
            unmap(*best);
            empty = best;
            best = nullptr;
        }
        if (!best) {
            size_t length = (bytes + page - 1) / page * page;
            if (!empty || length > budget - mapped) return standard->Alloc(standard, bytes);
            void* data = mmap(nullptr, length, PROT_READ | PROT_WRITE, MAP_PRIVATE | MAP_ANON, -1, 0);
            if (data == MAP_FAILED) return standard->Alloc(standard, bytes);
            mapped += length;
            best = empty;
            *best = {data, length, State::active};
        }
        best->state = State::active;
        return best->data;
    }

    void release(void* data) {
        if (!data) return;
        if (reinterpret_cast<uintptr_t>(data) % page == 0) {
            std::lock_guard<std::mutex> guard(mutex);
            for (auto& block : blocks) {
                if (block.data == data) {
                    block.state = State::available;
                    return;
                }
            }
        }
        standard->Free(standard, data);
    }

public:
    Ort::MemoryAllocation buffer(size_t bytes) {
        return {this, acquire(bytes), bytes};
    }

    TensorAllocator() : OrtAllocator{} {
        version = ORT_API_VERSION;
        Alloc = [](OrtAllocator* self, size_t bytes) {
            return static_cast<TensorAllocator*>(self)->acquire(bytes);
        };
        Free = [](OrtAllocator* self, void* data) {
            static_cast<TensorAllocator*>(self)->release(data);
        };
        Info = [](const OrtAllocator* self) -> const OrtMemoryInfo* {
            return static_cast<const TensorAllocator*>(self)->cpu;
        };
    }

    ~TensorAllocator() {
        for (auto& block : blocks) if (block.data) unmap(block);
    }

    // Called once after the whole scan, never between OCR batches. The OS
    // can reclaim the pages immediately. The next run needs no old contents.
    void discardUnused() {
        std::lock_guard<std::mutex> guard(mutex);
        for (auto& block : blocks) {
            if (!block.data || block.state == State::active) continue;
            if (block.state == State::reclaimable ||
                madvise(block.data, block.bytes, MADV_FREE_REUSABLE) != 0) {
                // Drop obsolete shapes after one unused scan.
                unmap(block);
            } else {
                block.state = State::reclaimable;
            }
        }
    }
};
} // namespace snap
