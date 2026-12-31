#pragma once
#include "Platform.hpp"
#include "MovieGeometry.hpp"
#include <atomic>
#include <future>

namespace win {

// Only the worker touches frame data or codecs. Its lifetime ends before
// the editor releases the frozen source, or starts a new OCR request.
class Movie {
public:
    ~Movie();
    void start(HWND bar, const Surface& frozen, RECT area, RECT desktop, const std::vector<Mask>& masks);
    MovieSize sourceSize() const { return size; }
    void save(const std::wstring& target, int gifEdge);
    void stop(bool discard);
    bool ready() const;
    bool succeeded();
    bool truncated() const { return hadLimit; } // Only after succeeded() joins the worker.
    bool canceled() const { return discard; }
    bool saving = false;
    bool hasFrames() const { return count > 0; }
    unsigned elapsed() const;
    unsigned progress() const { return percent; }
    bool stopping() const { return end != 0; }

private:
    MovieSize size{};
    std::atomic<ULONGLONG> started{}, end{};
    std::atomic<unsigned> count{}, percent{};
    std::atomic<bool> discard{};
    std::future<void> task;
    HANDLE spool = INVALID_HANDLE_VALUE;
    struct Sample { DWORD bytes; unsigned time; };
    std::vector<Sample> samples;
    unsigned duration = 0;
    bool hadLimit = false;
    void encode(const std::wstring& target, int gifEdge);
};
} // namespace win
