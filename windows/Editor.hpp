#pragma once

#include "Detector.hpp"
#include "EditorLayout.hpp"
#include "ScrollCapture.hpp"
#include <algorithm>
#include <string>
#include <optional>

namespace win {
class Movie;
class Editor {
public:
    explicit Editor(HWND window) : hwnd(window), detector(window) {}
    bool active() const { return bool(frame); }
    bool busy() const { return inDialog || scrolling() || recording(); }
    bool recording() const { return bool(movie); }
    static constexpr UINT recordTimer = 732;
    void tickRecording();
    void finishRecording(bool accept);
    void start();
    static constexpr UINT scrollTimer = 731;
    static constexpr UINT scrollEnd = WM_APP + 18;
    bool scrolling() const { return bool(stripImage); }
    void tickScroll();
    void finishScroll(bool accept);
    void stop();
    void finishDetection();
    void press(POINT pt);
    void move(POINT pt);
    void leave();
    void release(POINT pt);
    void rightClick(POINT pt);
    void cancelDrag();
    void key(WPARAM vk);
    void paint(HDC target);
    const wchar_t* cursorName(POINT pt) const;

private:
    enum class Mode { Aim, WindowPress, Select, Edit, Add, Adjust, Crop };
    enum class State { Scanning, Ready, Error };
    enum class Part { Outside, Toolbar, Crop, Blank, Mask };
    struct Hit {
        Part part;
        Edges edges{};
        size_t index = 0;
    };

    HWND hwnd;
    Detector detector;
    std::shared_ptr<Frame> frame;
    std::unique_ptr<Surface> dim, canvas;
    std::vector<snap::Rect> windows;
    std::vector<Mask> masks;
    std::vector<snap::TextRun> runs;
    std::unique_ptr<snap::ScrollCapture> stripImage;
    std::unique_ptr<Surface> review;
    RECT viewport{}, desktopCrop{};
    HWND controls{}, progress{}, doneButton{};
    std::shared_ptr<Movie> movie;
    void beginRecording();
    void closeRecording();
    void openControls(bool video);
    void closeControls();
    void beginScroll();
    void closeScroll();
    void reviewStrip();
    RECT displayRect(RECT source) const;
    RECT sourceRect(RECT shown) const;
    std::vector<Mask> sourceMasks() const;
    void extractText();
    snap::Mark tool = snap::Mark::Mask;
    std::vector<snap::Annotation> marks;
    snap::Annotation draft;
    HWND input{};
    HFONT textFont{};
    snap::Point markPoint(POINT pt) const;
    void beginText(POINT pt);
    void endText(bool commit);
    void commitMark();
    struct Edit {
        size_t index;
        std::optional<Mask> previous;
        RECT previousCrop{};
        bool annotation = false;
    };
    std::vector<Edit> undo;
    size_t editIndex = 0;
    Edges handle;
    snap::Rect original{};
    ToolStrip strip;
    Mode mode = Mode::Aim;
    State state = State::Scanning;
    POINT anchor{}, cursor{};
    RECT screen{}, selection{};
    std::optional<Export> pending;
    bool alternate = false;
    bool inDialog = false;
    int dpi = 96;
    int px(int n) const { return MulDiv(n, dpi, 96); }
    bool dragging() const { return mode != Mode::Edit && mode != Mode::Aim; }
    bool enabled(Tool action) const;
    void undoLast();
    Hit hit(POINT pt, bool exactMask = false) const;
    RECT adjusted(POINT pt) const;
    void updateSelection(POINT pt);
    void change();
    void exportSelection(Export action);
    void drawToolbar(HDC dc) const;
};
} // namespace win
