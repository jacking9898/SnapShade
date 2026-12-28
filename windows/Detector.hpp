#pragma once
#include "CaptureTools.hpp"

#include "Platform.hpp"
#include <condition_variable>
#include <filesystem>
#include <mutex>
#include <thread>
#include <utility>

namespace win {
// Keep ORT sessions hot on one queue. A newly requested capture supersedes
// unstarted work. A canceled capture can finish, but cannot update a later one.
class Detector {
public:
    struct Completion {
        std::shared_ptr<Frame> frame;
        std::vector<snap::Rect> boxes;
        std::vector<snap::TextRun> runs;
        bool ok = false;
    };

    explicit Detector(HWND owner) : thread([this, owner] { run(owner); }) {}
    Detector(const Detector&) = delete;
    Detector& operator=(const Detector&) = delete;

    ~Detector() {
        {
            std::lock_guard lock(mutex);
            stopping = true;
        }
        changed.notify_one();
        thread.join();
    }

    void submit(std::shared_ptr<Frame> frame) {
        {
            std::lock_guard lock(mutex);
            pending = std::move(frame);
        }
        changed.notify_one();
    }

    Completion receive() {
        std::lock_guard lock(mutex);
        return std::exchange(completion, {});
    }

private:
    std::mutex mutex;
    std::condition_variable changed;
    bool stopping = false;
    std::shared_ptr<Frame> pending;
    Completion completion;
    std::thread thread;

    void run(HWND owner) {
        bool initialized = false;
        try {
            wchar_t path[32768];
            DWORD length = GetModuleFileNameW(nullptr, path, ARRAYSIZE(path));
            if (length && length < ARRAYSIZE(path)) {
                auto models = std::filesystem::path(path).parent_path() / L"models";
                snap::warmup(models.u8string());
                initialized = true;
            }
        } catch (...) {
            // Do not publish model paths, OCR output or runtime errors.
        }

        for (;;) {
            Completion next;
            {
                std::unique_lock lock(mutex);
                changed.wait(lock, [&] { return stopping || pending; });
                if (stopping) return;
                next.frame = std::move(pending);
            }
            if (initialized) {
                const auto& img = next.frame->image;
                try {
                    auto result = snap::scanCapture(img.pixels, img.width, img.height, img.width*4,next.frame->stitched);
                    next.boxes = std::move(result.boxes);
                    next.runs = std::move(result.runs);
                    next.ok = true;
                } catch (...) {
                    next.ok = false;
                }
            }
            {
                std::lock_guard lock(mutex);
                if (stopping) return;
                completion = std::move(next);
            }
            PostMessageW(owner, recognitionFinished, 0, 0);
        }
    }
};
} // namespace win
