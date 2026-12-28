#pragma once

#define WIN32_LEAN_AND_MEAN
#define NOMINMAX
#include <windows.h>

#include <memory>
#include <vector>
#include "SnapShade.hpp"
#include "Annotation.hpp"

namespace win {
inline constexpr UINT recognitionFinished = WM_APP + 1;

// Physical, top-down BGRA pixels throughout the capture and editing pipeline.
class Surface {
public:
    HDC dc;
    int width, height;
    uint8_t* pixels{};
    Surface(int width, int height);
    ~Surface();
    Surface(const Surface&) = delete;
    Surface& operator=(const Surface&) = delete;
private:
    HBITMAP bitmap{};
    HGDIOBJ original{};
};

struct Mask {
    RECT area;
    bool enabled = true;
    bool manual = false;
};

struct Frame {
    bool stitched = false;
    Surface image;
    explicit Frame(int w, int h) : image(w, h) {}
};

std::shared_ptr<Frame> freeze(RECT monitor);
std::vector<snap::Rect> windowFrames(RECT monitor);
// The preview and export use the same physical coordinates and GDI renderer.
void drawAnnotations(HDC dc, RECT crop, const std::vector<snap::Annotation>& marks,
                     const snap::Annotation* draft = nullptr);
enum class Export { Copy, Save, Pin };
enum class Outcome { Done, Canceled, Failed };
Outcome exportRegion(HWND owner, Export action, const Surface& image,
                     RECT selection, const std::vector<Mask>& masks,
                     const std::vector<snap::Annotation>& marks);
} // namespace win
