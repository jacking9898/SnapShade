#include "Editor.hpp"
#include <cstring>
#include <cmath>
#include <commctrl.h>
#include "Pixels.hpp"
#include "UiText.hpp"
#include <cstdlib>

namespace win {
namespace {
constexpr auto accent = RGB(105, 236, 188);
constexpr auto dark = RGB(20, 26, 35);
constexpr auto white = RGB(245, 248, 253);
constexpr auto red = RGB(191, 57, 52);

RECT edges(snap::Rect r) { return {r.x, r.y, r.x+r.w, r.y+r.h}; }
snap::Rect bounds(RECT r) { return {int(r.left), int(r.top), int(r.right-r.left), int(r.bottom-r.top)}; }

RECT dragged(POINT a, POINT b, RECT bounds) {
    RECT r{std::min(a.x,b.x), std::min(a.y,b.y), std::max(a.x,b.x)+1, std::max(a.y,b.y)+1};
    IntersectRect(&r, &r, &bounds);
    return r;
}

// Test pointer movement before clipping. A drag past the crop edge can
// legitimately leave a one-pixel mask.
RECT manualMask(POINT a, POINT b, RECT bounds, int threshold) {
    if (std::abs(b.x-a.x) < threshold && std::abs(b.y-a.y) < threshold) return {};
    return dragged(a, b, bounds);
}

void roundBox(HDC dc, RECT r, int d, COLORREF color) {
    auto brush = SelectObject(dc, GetStockObject(DC_BRUSH));
    auto pen = SelectObject(dc, GetStockObject(NULL_PEN));
    SetDCBrushColor(dc, color);
    RoundRect(dc, r.left, r.top, r.right+1, r.bottom+1, d, d);
    SelectObject(dc, brush);
    SelectObject(dc, pen);
}

void label(HDC dc, RECT r, const std::wstring& text, COLORREF color) {
    SetTextColor(dc, color);
    DrawTextW(dc, text.c_str(), -1, &r, DT_CENTER | DT_VCENTER | DT_SINGLELINE | DT_NOPREFIX);
}

void catMark(HDC dc, int x, int y, int side) {
    auto brush = SelectObject(dc, GetStockObject(DC_BRUSH));
    auto pen = SelectObject(dc, GetStockObject(NULL_PEN));
    auto p = [side](int n) { return (side*n + 10)/20; };
    POINT ears[] = {{x,y}, {x+p(7),y+p(4)}, {x+p(13),y+p(4)}, {x+side,y},
                    {x+p(18),y+p(12)}, {x+p(2),y+p(12)}};
    SetDCBrushColor(dc, dark);
    Polygon(dc, ears, 6);
    Ellipse(dc, x, y+p(3), x+side, y+side);
    for (int c : {6,14}) {
        SetDCBrushColor(dc, white);
        Ellipse(dc, x+p(c-4), y+p(7), x+p(c+4), y+p(15));
        SetDCBrushColor(dc, dark);
        Ellipse(dc, x+p(c-2), y+p(9), x+p(c+2), y+p(13));
    }
    SelectObject(dc, brush);
    SelectObject(dc, pen);
}

void outline(HDC dc, RECT r, int thickness, COLORREF color) {
    SetDCBrushColor(dc, color);
    for (int i=0; i<thickness; ++i) {
        FrameRect(dc, &r, static_cast<HBRUSH>(GetStockObject(DC_BRUSH)));
        InflateRect(&r, -1, -1);
    }
}
} // namespace

void Editor::start() {
    if (active()) return;
    MONITORINFO info{};
    info.cbSize = sizeof(info);
    POINT pt;
    if (!GetCursorPos(&pt) || !GetMonitorInfoW(MonitorFromPoint(pt, MONITOR_DEFAULTTOPRIMARY), &info))
        return;
    const auto& m = info.rcMonitor;
    screen = {0, 0, m.right-m.left, m.bottom-m.top};
    try {
        frame = freeze(m);
        detector.submit(frame);
        windows = windowFrames(m);
        dim = std::make_unique<Surface>(screen.right, screen.bottom);
        canvas = std::make_unique<Surface>(screen.right, screen.bottom);
        PatBlt(dim->dc, 0, 0, screen.right, screen.bottom, BLACKNESS);
        AlphaBlend(dim->dc, 0, 0, screen.right, screen.bottom, frame->image.dc, 0, 0,
                   screen.right, screen.bottom, {AC_SRC_OVER, 0, 115, 0});
    } catch (...) {
        stop();
        MessageBoxW(hwnd, ui::captureError(), L"SnapShade", MB_ICONWARNING);
        return;
    }
    mode = Mode::Aim;
    state = State::Scanning;
    selection = {};
    cursor = {pt.x-m.left, pt.y-m.top};
    alternate = false;
    SetWindowPos(hwnd, HWND_TOPMOST, m.left, m.top, screen.right, screen.bottom, SWP_SHOWWINDOW);
    dpi = int(GetDpiForWindow(hwnd));
    SetForegroundWindow(hwnd);
    SetFocus(hwnd);
    change();
}

void Editor::stop() {
    if (inDialog) return;
    closeRecording();
    closeScroll();
    review.reset();
    runs.clear();
    mode = Mode::Aim;
    if (GetCapture() == hwnd) ReleaseCapture();
    ShowWindow(hwnd, SW_HIDE);
    pending.reset();
    detector.submit(nullptr);
    windows.clear();
    endText(false);
    tool = snap::Mark::Mask;
    draft = {};
    marks.clear();
    masks.clear();
    undo.clear();
    canvas.reset();
    dim.reset();
    frame.reset();
}

void Editor::finishDetection() {
    auto done = detector.receive();
    if (!active() || done.frame != frame) return;
    runs = std::move(done.runs);
    if (done.ok) {
        for (auto r : done.boxes) {
            RECT box{r.x, r.y, r.x+r.w, r.y+r.h};
            box = displayRect(box);
            if (IntersectRect(&box, &box, &screen)) masks.push_back({box});
        }
    }
    state = done.ok ? State::Ready : State::Error;
    auto requested = std::exchange(pending, std::nullopt);
    change();
    if (done.ok && requested) exportSelection(*requested);
}

bool Editor::enabled(Tool action) const {
    if (action == Tool::Record) return !review && state == State::Ready;
    if (action == Tool::Extract) return state == State::Ready;
    if (review && (action == Tool::Scroll || action == Tool::Reselect)) return false;
    if (action == Tool::Undo) return !undo.empty() || input;
    if (action == Tool::Pin || action == Tool::Save || action == Tool::Copy) return state != State::Error;
    return action != Tool::None;
}

void Editor::undoLast() {
    if (undo.empty()) return;
    pending.reset();
    auto edit = undo.back();
    undo.pop_back();
    if (edit.annotation) marks.pop_back();
    else if (!IsRectEmpty(&edit.previousCrop)) {
        selection = edit.previousCrop;
        mode = Mode::Edit;
    } else if (edit.previous) masks[edit.index] = *edit.previous;
    else masks.erase(masks.begin()+edit.index);
    change();
}

Editor::Hit Editor::hit(POINT pt, bool exactMask) const {
    if (contains(strip.bar, pt.x, pt.y)) return {Part::Toolbar};
    if (review && !PtInRect(&viewport,pt)) return {Part::Toolbar};
    if (!review && contains(strip.meter, pt.x, pt.y)) return {Part::Crop};
    // Resolve the crop first when a sticker touches an outside edge.
    if (!review && !exactMask) {
        auto sides = handles(bounds(selection), pt.x, pt.y, px(5));
        if (sides) return {Part::Crop, sides};
    }
    if (!PtInRect(&selection, pt)) return {Part::Outside};
    if (tool != snap::Mark::Mask) return {Part::Blank};
    Hit fallback{Part::Blank};
    for (size_t i = masks.size(); i-- > 0;) {
        RECT r;
        if (!masks[i].enabled || !IntersectRect(&r, &selection, &masks[i].area)) continue;
        auto grip = gripRect(bounds(r), bounds(selection), px(8));
        auto sides = handles(grip, pt.x, pt.y, px(5));
        if (PtInRect(&r, pt)) return {Part::Mask, sides, i};
        if (!exactMask && sides && fallback.part == Part::Blank) fallback = {Part::Mask, sides, i};
    }
    return fallback;
}

RECT Editor::adjusted(POINT pt) const {
    int dx = pt.x-anchor.x, dy = pt.y-anchor.y;
    if (mode == Mode::Crop)
        return edges(adjustMask(original, bounds(screen), handle.x, handle.y, dx, dy, 3));
    // A click or a slight hand tremor must not uncover the mask.
    if (std::abs(dx) < px(3) && std::abs(dy) < px(3)) return edges(original);
    return edges(adjustMask(original, bounds(selection), handle.x, handle.y, dx, dy));
}

void Editor::change() {
    if (!IsRectEmpty(&selection))
        strip.place(screen.right, screen.bottom, dpi, bounds(selection), alternate);
    InvalidateRect(hwnd, nullptr, FALSE);
}

const wchar_t* Editor::cursorName(POINT pt) const {
    if (mode == Mode::Aim || mode == Mode::WindowPress || mode == Mode::Select || mode == Mode::Add)
        return IDC_CROSS;
    Edges sides = handle;
    if (mode == Mode::Edit) {
        auto target = hit(pt);
        if (target.part == Part::Toolbar) return enabled(strip.hit(pt.x, pt.y)) ? IDC_HAND : IDC_ARROW;
        if (target.part == Part::Blank || target.part == Part::Outside) return IDC_CROSS;
        sides = target.edges;
    }
    if (sides.x && sides.y) return sides.x == sides.y ? IDC_SIZENWSE : IDC_SIZENESW;
    if (sides.x) return IDC_SIZEWE;
    if (sides.y) return IDC_SIZENS;
    return IDC_SIZEALL;
}

void Editor::rightClick(POINT pt) {
    if (input) { endText(false); return; }
    if (tool != snap::Mark::Mask && mode == Mode::Edit) return;
    if (dragging()) return;
    if (mode == Mode::Edit) {
        auto target = hit(pt, true);
        if (target.part == Part::Mask) {
            pending.reset();
            // Keep indices stable for earlier edits. Only Undo can restore it.
            undo.push_back({target.index, masks[target.index]});
            masks[target.index].enabled = false;
            cursor = pt;
            change();
            return;
        }
        if (target.part == Part::Toolbar || target.part == Part::Crop) return;
    }
    stop();
}

snap::Point Editor::markPoint(POINT pt) const {
    return {double(std::clamp(pt.x,selection.left,selection.right-1)),
            double(std::clamp(pt.y,selection.top,selection.bottom-1))};
}

void Editor::commitMark() {
    if (draft.visible()) {
        undo.push_back({marks.size(), {}, {}, true});
        marks.push_back(std::move(draft));
    }
    draft = {};
}

namespace {
LRESULT CALLBACK textProc(HWND input, UINT msg, WPARAM wp, LPARAM lp, UINT_PTR, DWORD_PTR) {
    if (msg == WM_CHAR && (wp == VK_ESCAPE || wp == VK_RETURN)) {
        SendMessageW(GetParent(input), WM_KEYDOWN, wp, 0);
        return 0;
    }
    if (msg == WM_KEYDOWN && GetKeyState(VK_CONTROL) < 0) {
        if (wp == 'A') return SendMessageW(input, EM_SETSEL, 0, -1);
        if (wp == 'S' || wp == 'P') {
            SendMessageW(GetParent(input), WM_KEYDOWN, wp, 0);
            return 0;
        }
    }
    return DefSubclassProc(input, msg, wp, lp);
}
} // namespace

void Editor::beginText(POINT pt) {
    int x = std::min(pt.x, std::max(selection.left, selection.right-px(80)));
    int y = std::min(pt.y, std::max(selection.top, selection.bottom-px(30)));
    draft.points = {markPoint({x,y})};
    input = CreateWindowExW(0, L"EDIT", L"", WS_CHILD | WS_BORDER | ES_AUTOHSCROLL,
        x, y, selection.right-x, std::min<LONG>(px(28),selection.bottom-y),
        hwnd, nullptr, GetModuleHandleW(nullptr), nullptr);
    if (!input) {
        draft = {};
        return;
    }
    if (!SetWindowSubclass(input, textProc, 1, 0)) {
        endText(false);
        return;
    }
    textFont = CreateFontW(-int(draft.width*5),0,0,0,FW_BOLD,FALSE,FALSE,FALSE,DEFAULT_CHARSET,
                            0,0,ANTIALIASED_QUALITY,0,ui::font());
    SendMessageW(input,WM_SETFONT,reinterpret_cast<WPARAM>(textFont),TRUE);
    ShowWindow(input,SW_SHOW);
    SetFocus(input);
    change();
}

void Editor::endText(bool commit) {
    if (!input) return;
    if (commit) {
        std::wstring value(GetWindowTextLengthW(input)+1, L'\0');
        value.resize(GetWindowTextW(input, value.data(), int(value.size())));
        if (value.find_first_not_of(L" \t\r\n") != std::wstring::npos)
            draft.text.assign(value.begin(),value.end());
    }
    DestroyWindow(input);
    input = nullptr;
    DeleteObject(textFont);
    textFont = nullptr;
    commitMark();
    if (IsWindowVisible(hwnd)) SetFocus(hwnd);
    change();
}

void Editor::press(POINT pt) {
    if (dragging()) return;
    cursor = pt;
    auto target = mode == Mode::Edit ? hit(pt) : Hit{Part::Outside};
    if (input) {
        endText(true);
        if (target.part != Part::Toolbar) return;
    }
    if (target.part == Part::Toolbar) {
        auto action = strip.hit(pt.x, pt.y);
        if (!enabled(action)) return;
        if (action <= Tool::Text) {
            pending.reset();
            tool = static_cast<snap::Mark>(action);
            change();
            return;
        }
        switch (action) {
        case Tool::Scroll: beginScroll(); break;
        case Tool::Record: beginRecording(); break;
        case Tool::Extract: extractText(); break;
        case Tool::Pin: exportSelection(Export::Pin); break;
        case Tool::Undo: undoLast(); break;
        case Tool::Reselect: key('R'); break;
        case Tool::Cancel: stop(); break;
        case Tool::Copy: exportSelection(Export::Copy); break;
        case Tool::Save: exportSelection(Export::Save); break;
        default: break;
        }
        return;
    }
    if (target.part == Part::Outside) {
        original = bounds(selection);
        mode = mode == Mode::Aim && windowAt(windows, pt.x, pt.y) ? Mode::WindowPress : Mode::Select;
    } else if (target.part == Part::Crop) {
        original = bounds(selection);
        mode = Mode::Crop;
    } else if (target.part == Part::Mask) {
        editIndex = target.index;
        original = bounds(masks[editIndex].area);
        mode = Mode::Adjust;
    } else if (tool == snap::Mark::Mask) mode = Mode::Add;
    else {
        pending.reset();
        draft.kind = tool;
        draft.width = px(4);
        draft.points = {markPoint(pt)};
        if (tool == snap::Mark::Text) {
            beginText(pt);
            return;
        }
        mode = Mode::Add;
    }
    handle = target.edges;
    pending.reset();
    anchor = pt;
    SetCapture(hwnd);
    change();
}

// Once the pointer crosses the threshold, moving back over the anchor must
// never snap a freehand selection back to an entire window.
void Editor::updateSelection(POINT pt) {
    if (mode == Mode::WindowPress) {
        if (!startsDrag(pt.x-anchor.x, pt.y-anchor.y, px(4))) return;
        mode = Mode::Select;
    }
    selection = dragged(anchor, pt, screen);
}

void Editor::move(POINT pt) {
    if (mode == Mode::Aim) {
        auto previous = windowAt(windows, cursor.x, cursor.y);
        cursor = pt;
        if (previous != windowAt(windows, pt.x, pt.y)) change();
        return;
    }
    if (mode == Mode::Edit) {
        auto previous = hit(cursor), next = hit(pt);
        bool refresh = strip.hit(cursor.x,cursor.y) != strip.hit(pt.x,pt.y) ||
                       previous.part != next.part || previous.index != next.index ||
                       bool(previous.edges) != bool(next.edges);
        cursor = pt;
        if (refresh) change();
        return;
    }
    if (!dragging()) return;
    cursor = pt;
    if (mode == Mode::Select || mode == Mode::WindowPress) updateSelection(pt);
    else if (mode == Mode::Crop) selection = adjusted(cursor);
    else if (mode == Mode::Add && tool != snap::Mark::Mask) draft.extend(markPoint(cursor));
    change();
}

void Editor::leave() {
    if (mode == Mode::Aim || mode == Mode::Edit) move({-1, -1});
}

void Editor::cancelDrag() {
    if (!dragging()) return;
    draft = {};
    if (mode == Mode::Crop || mode == Mode::Select) selection = edges(original);
    mode = IsRectEmpty(&selection) ? Mode::Aim : Mode::Edit;
    change();
}

void Editor::release(POINT pt) {
    if (!dragging()) return;
    cursor = pt;
    if (mode == Mode::Select || mode == Mode::WindowPress) {
        updateSelection(pt);
        if (mode == Mode::WindowPress) {
            if (auto window = windowAt(windows, anchor.x, anchor.y)) selection = edges(*window);
            mode = Mode::Select;
        }
        if (selection.right-selection.left < 3 || selection.bottom-selection.top < 3) {
            selection = edges(original);
        }
    } else if (mode == Mode::Crop) selection = adjusted(pt);
    if (mode == Mode::Crop || mode == Mode::Select) {
        auto before = edges(original);
        if (!IsRectEmpty(&before) && !EqualRect(&selection, &before)) undo.push_back({0, {}, before});
        mode = IsRectEmpty(&selection) ? Mode::Aim : Mode::Edit;
    } else if (mode == Mode::Adjust) {
        RECT box = adjusted(pt), before = edges(original);
        if (!EqualRect(&box, &before)) {
            undo.push_back({editIndex, masks[editIndex]});
            masks[editIndex].area = box;
            masks[editIndex].manual = true;
        }
        mode = Mode::Edit;
    } else if (tool != snap::Mark::Mask) {
        draft.extend(markPoint(pt));
        commitMark();
        mode = Mode::Edit;
    } else {
        RECT box = manualMask(anchor, pt, selection, px(3));
        if (!IsRectEmpty(&box)) {
            undo.push_back({masks.size(), std::nullopt});
            masks.push_back({box, true, true});
        }
        mode = Mode::Edit;
    }
    ReleaseCapture();
    change();
}

void Editor::key(WPARAM vk) {
    if (input) {
        endText(vk != VK_ESCAPE);
        if (vk == VK_ESCAPE || vk == VK_RETURN) return;
    }
    bool ctrl = GetKeyState(VK_CONTROL) < 0;
    if (vk == VK_ESCAPE) { stop(); return; }
    if (dragging()) return;
    if (review && (vk == 'R' || (ctrl && vk == 'A'))) return;
    if (ctrl && (vk == 'A' || vk == 'Z')) pending.reset();
    if (ctrl && vk == 'Z') {
        undoLast();
    } else if (vk == 'R') {
        tool = snap::Mark::Mask;
        pending.reset();
        mode = Mode::Aim;
        if (!IsRectEmpty(&selection)) undo.push_back({0, {}, selection});
        selection = {};
        change();
    } else if (ctrl && vk == 'A') {
        if (!IsRectEmpty(&selection) && !EqualRect(&selection, &screen))
            undo.push_back({0, {}, selection});
        mode = Mode::Edit;
        selection = screen;
        change();
    } else if (mode == Mode::Edit) {
        if (vk == VK_TAB) { alternate = !alternate; change(); }
        if (vk == VK_RETURN || (ctrl && vk == 'C')) exportSelection(Export::Copy);
        if (ctrl && vk == 'T') extractText();
        if (ctrl && vk == 'P') exportSelection(Export::Pin);
        if (ctrl && vk == 'S') exportSelection(Export::Save);
    }
}

RECT Editor::displayRect(RECT box) const {
    if (!review) return box;
    const auto& img = frame->image;
    double x = double(viewport.right-viewport.left)/img.width;
    double y = double(viewport.bottom-viewport.top)/img.height;
    return {viewport.left+LONG(std::floor(box.left*x)), viewport.top+LONG(std::floor(box.top*y)),
            viewport.left+LONG(std::ceil(box.right*x)), viewport.top+LONG(std::ceil(box.bottom*y))};
}

RECT Editor::sourceRect(RECT box) const {
    if (!review) return box;
    const auto& img = frame->image;
    if (EqualRect(&box, &viewport)) return {0,0,img.width,img.height};
    double x = double(img.width)/(viewport.right-viewport.left);
    double y = double(img.height)/(viewport.bottom-viewport.top);
    return {LONG(std::floor((box.left-viewport.left)*x)), LONG(std::floor((box.top-viewport.top)*y)),
            LONG(std::ceil((box.right-viewport.left)*x)), LONG(std::ceil((box.bottom-viewport.top)*y))};
}

std::vector<Mask> Editor::sourceMasks() const {
    auto result = masks;
    for (auto& mask : result) mask.area = sourceRect(mask.area);
    return result;
}

void Editor::extractText() {
    if (state != State::Ready || inDialog || mode != Mode::Edit) return;
    pending.reset();
    std::vector<snap::Rect> hidden;
    for (const auto& mask : sourceMasks())
        if (mask.enabled) hidden.push_back(bounds(mask.area));
    auto text = snap::visibleText(runs,bounds(sourceRect(selection)),hidden);
    int count = MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,text.data(),int(text.size()),nullptr,0);
    inDialog = true;
    if (count <= 0) {
        MessageBoxW(hwnd,ui::textEmpty(),L"SnapShade",MB_OK | MB_ICONINFORMATION);
    } else {
        std::wstring value(count,L'\0');
        MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,text.data(),int(text.size()),value.data(),count);
        TASKDIALOGCONFIG dialog{};
        dialog.cbSize = sizeof(dialog);
        dialog.hwndParent = hwnd;
        dialog.dwFlags = TDF_ALLOW_DIALOG_CANCELLATION | TDF_POSITION_RELATIVE_TO_WINDOW;
        dialog.dwCommonButtons = TDCBF_OK_BUTTON | TDCBF_CANCEL_BUTTON;
        dialog.pszWindowTitle = L"SnapShade";
        dialog.pszMainInstruction = ui::textReview();
        dialog.pszContent = value.c_str();
        dialog.cxWidth = 330;
        int answer = 0;
        if (SUCCEEDED(TaskDialogIndirect(&dialog,&answer,nullptr,nullptr)) && answer == IDOK) {
            bool ok = false;
            size_t bytes = (value.size()+1)*sizeof(wchar_t);
            HGLOBAL block = GlobalAlloc(GMEM_MOVEABLE,bytes);
            if (auto dest = block ? GlobalLock(block) : nullptr) {
                std::memcpy(dest,value.c_str(),bytes);
                GlobalUnlock(block);
                if (OpenClipboard(hwnd)) {
                    ok = EmptyClipboard() && SetClipboardData(CF_UNICODETEXT,block);
                    CloseClipboard();
                }
            }
            if (!ok) {
                if (block) GlobalFree(block);
                MessageBoxW(hwnd,ui::exportError(),L"SnapShade",MB_ICONWARNING);
            } else {
                inDialog = false;
                stop();
                return;
            }
        }
    }
    inDialog = false;
    change();
}

void Editor::exportSelection(Export action) {
    if (state == State::Error || inDialog || mode != Mode::Edit) return;
    if (state == State::Scanning) {
        pending = action;
        change();
        return;
    }
    inDialog = true;
    Outcome result = Outcome::Failed;
    try {
        if (!review) result = exportRegion(hwnd, action, frame->image, selection, masks, marks);
        else {
            auto originalMarks = marks;
            const auto& img = frame->image;
            double x = double(img.width)/(viewport.right-viewport.left);
            double y = double(img.height)/(viewport.bottom-viewport.top);
            for (auto& mark : originalMarks) {
                mark.width *= y;
                for (auto& p : mark.points) {
                    p.x = (p.x-viewport.left)*x;
                    p.y = (p.y-viewport.top)*y;
                }
            }
            result = exportRegion(hwnd,action,img,sourceRect(selection),sourceMasks(),originalMarks);
        }
    } catch (...) {}
    if (result == Outcome::Failed)
        MessageBoxW(hwnd, ui::exportError(), L"SnapShade", MB_ICONWARNING);
    inDialog = false;
    if (result == Outcome::Done) stop();
}

void Editor::drawToolbar(HDC dc) const {
    auto sp = [&](int n) { return strip.px(n); };
    auto bar = edges(strip.bar), rim = bar;
    InflateRect(&rim, 1, 1);
    roundBox(dc, rim, sp(20), RGB(205, 214, 216));
    roundBox(dc, bar, sp(18), RGB(255, 255, 255));
    RECT line{bar.left+sp(strip.hint.w ? 280 : 146), bar.top+sp(13), bar.left+sp(strip.hint.w ? 280 : 146)+1, bar.bottom-sp(13)};
    SetDCBrushColor(dc, RGB(221, 227, 229));
    FillRect(dc, &line, static_cast<HBRUSH>(GetStockObject(DC_BRUSH)));

    int automatic = 0, manual = 0;
    RECT visible;
    for (const auto& mask : masks) {
        if (!mask.enabled || !IntersectRect(&visible, &mask.area, &selection)) continue;
        if (mask.manual) ++manual;
        else ++automatic;
    }
    std::wstring status = ui::autoCount() + std::to_wstring(automatic) + ui::addedCount() + std::to_wstring(manual);
    if (state == State::Scanning)
        status = !pending ? ui::scanning() : *pending == Export::Copy ? ui::copyPending() :
                 *pending == Export::Pin ? ui::pinPending() : ui::savePending();
    else if (state == State::Error) status = ui::scanError();
    catMark(dc, bar.left+sp(10), bar.top+sp(13), sp(18));
    label(dc, edges(strip.status), status, state == State::Error ? red : RGB(82, 98, 106));

    auto target = hit(cursor);
    const wchar_t* hint = ui::addMask();
    if (target.part == Part::Mask)
        hint = target.edges ? ui::resizeMask() : ui::moveMask();
    else if (target.part == Part::Outside) hint = ui::reselect();
    else if (target.part == Part::Crop) hint = target.edges ? ui::resizeCrop() : ui::moveCrop();
    if (tool != snap::Mark::Mask && target.part == Part::Blank)
        hint = tool == snap::Mark::Text ? ui::textHint() : ui::markHint();
    static_assert(ARRAYSIZE(ui::buttons) == static_cast<size_t>(Tool::None));
    const auto hovered = strip.hit(cursor.x, cursor.y);
    if (hovered != Tool::None) {
        hint = ui::buttons[static_cast<size_t>(hovered)]();
        if (hovered == Tool::Scroll) hint = ui::scrollName();
        if (hovered == Tool::Record) hint = ui::recordName();
        if (hovered == Tool::Extract) hint = ui::ocrHint();
        if (hovered == Tool::Pin) hint = ui::pinHint();
    }
    if (strip.hint.w) label(dc, edges(strip.hint), hint, RGB(0, 115, 72));
    else if (hovered != Tool::None) {
        // The compact toolbar has no hint column.
        auto r = strip.buttons[static_cast<size_t>(hovered)];
        SIZE size{};
        GetTextExtentPoint32W(dc,hint,int(wcslen(hint)),&size);
        int width = std::min(int(screen.right),int(size.cx)+px(18));
        int x = std::clamp(r.x+(r.w-width)/2,0,int(screen.right)-width);
        int y = bar.top >= px(38) ? bar.top-px(36) : bar.bottom+px(6);
        RECT caption{x,y,x+width,y+px(30)};
        roundBox(dc, caption, px(14), dark);
        label(dc, caption, hint, white);
    }
    for (size_t i = 0; i < strip.buttons.size(); ++i) {
        auto button = static_cast<Tool>(i);
        auto r = edges(strip.buttons[i]);
        auto hover = hovered == button && enabled(button);
        COLORREF text = enabled(button) ? dark : RGB(168, 176, 181);
        if (button == static_cast<Tool>(tool)) {
            roundBox(dc, r, sp(12), RGB(255,230,230));
            text = RGB(195,40,40);
        } else if (button == Tool::Copy) {
            auto fill = !enabled(button) ? RGB(211, 218, 222) :
                        hover ? RGB(0, 122, 78) : RGB(0, 139, 87);
            roundBox(dc, r, sp(12), fill);
            HPEN pen = CreatePen(PS_SOLID, std::max(1, sp(2)), white);
            auto old = SelectObject(dc, pen);
            POINT tick[] = {{r.left+sp(11),r.top+sp(16)}, {r.left+sp(16),r.top+sp(21)},
                            {r.left+sp(25),r.top+sp(11)}};
            Polyline(dc, tick, 3);
            SelectObject(dc, old);
            DeleteObject(pen);
            r.left += sp(22);
            text = white;
        } else if (hover) roundBox(dc, r, sp(12), RGB(240, 244, 245));
        label(dc, r, ui::buttons[i](), text);
    }
}

void Editor::paint(HDC target) {
    HDC dc = canvas->dc;
    BitBlt(dc, 0, 0, screen.right, screen.bottom, dim->dc, 0, 0, SRCCOPY);
    const auto fontSize = mode == Mode::Edit ? strip.px(13) : px(14);
    HFONT font = CreateFontW(-fontSize, 0, 0, 0, FW_MEDIUM, FALSE, FALSE, FALSE, DEFAULT_CHARSET,
                             0, 0, CLEARTYPE_QUALITY, 0, ui::font());
    auto old = SelectObject(dc, font);
    SetBkMode(dc, TRANSPARENT);
    const bool aiming = mode == Mode::Aim || mode == Mode::WindowPress;
    auto p = mode == Mode::Aim ? cursor : anchor;
    auto window = aiming ? windowAt(windows, p.x, p.y) : nullptr;
    // Preview the same mask pixels as an actual crop, without enabling export.
    auto crop = window ? edges(*window) : selection;
    if (!IsRectEmpty(&crop)) {
        auto w = crop.right-crop.left, h = crop.bottom-crop.top;
        BitBlt(dc, crop.left, crop.top, w, h, review ? review->dc : frame->image.dc, crop.left, crop.top, SRCCOPY);
        // Complete GDI blits before touching the back buffer. Keep GDI
        // annotations in a second pass, outside the exported pixels.
        GdiFlush();
        int stride = canvas->width*4;
        auto origin = canvas->pixels + size_t(crop.top)*stride + crop.left*4;
        StickerTarget stickers{origin, int(w), int(h), stride};
        auto draw = [&](RECT r) {
            stickers.draw(r.left-crop.left, r.top-crop.top, r.right-crop.left, r.bottom-crop.top);
        };
        for (size_t i = 0; i < masks.size(); ++i) {
            if (!masks[i].enabled) continue;
            draw(mode == Mode::Adjust && editIndex == i ? adjusted(cursor) : masks[i].area);
        }
        drawAnnotations(dc, crop, marks, mode == Mode::Add ? &draft : nullptr);
        if (mode == Mode::Add && tool == snap::Mark::Mask) {
            const RECT manual = manualMask(anchor, cursor, crop, px(3));
            if (!IsRectEmpty(&manual)) draw(manual);
        }
        if (mode == Mode::Edit || mode == Mode::Adjust) {
            auto hover = mode == Mode::Adjust ? Hit{Part::Mask, handle, editIndex} : hit(cursor);
            if (hover.part == Part::Mask) {
                RECT r = mode == Mode::Adjust ? adjusted(cursor) : masks[hover.index].area;
                IntersectRect(&r, &selection, &r);
                r = edges(gripRect(bounds(r), bounds(selection), px(8)));
                outline(dc, r, 1, RGB(0, 151, 97));
                const int radius = px(3);
                for (auto x : {r.left, r.right-1}) {
                    for (auto y : {r.top, r.bottom-1}) {
                        RECT handle{x-radius, y-radius, x+radius+1, y+radius+1};
                        roundBox(dc, handle, radius*2, RGB(0, 151, 97));
                        InflateRect(&handle, -1, -1);
                        roundBox(dc, handle, radius*2, white);
                    }
                }
            }
        }
        auto rim = crop;
        if (!aiming) InflateRect(&rim, px(2), px(2));
        outline(dc, rim, px(2), accent);
        if (!review && (mode == Mode::Edit || mode == Mode::Crop)) {
            int radius = px(4);
            for (int i : {0,1,2}) for (int j : {0,1,2}) {
                if ((i == 1 && j == 1) || (i == 1 && w < px(30)) || (j == 1 && h < px(30))) continue;
                auto x = crop.left + (w-1)*i/2, y = crop.top + (h-1)*j/2;
                RECT grip{x-radius,y-radius,x+radius+1,y+radius+1};
                roundBox(dc, grip, radius, RGB(0, 151, 97));
                InflateRect(&grip, -1, -1);
                roundBox(dc, grip, radius, white);
            }
        }
        if (mode == Mode::Select || mode == Mode::Crop || mode == Mode::Edit) {
            RECT meter = edges(strip.meter);
            roundBox(dc, meter, strip.px(12), dark);
            for (int i : {0,1}) for (int j : {0,1,2}) {
                auto x = meter.left+strip.px(10+5*i), y = meter.top+strip.px(8+5*j);
                RECT dot{x,y,x+strip.px(2),y+strip.px(2)};
                roundBox(dc, dot, 2, accent);
            }
            meter.left += strip.px(16);
            if (review) { w = frame->image.width; h = frame->image.height; }
            label(dc, meter, std::to_wstring(w)+L" × "+std::to_wstring(h), white);
        }
    }

    if (aiming) {
        std::wstring text = windows.empty() ? ui::aim() : ui::aimWindow();
        if (window) text = std::to_wstring(window->w) + L" × " + std::to_wstring(window->h) + L"   ·   " + text;
        SIZE measure{};
        GetTextExtentPoint32W(dc, text.c_str(), int(text.size()), &measure);
        const int w = std::min(int(screen.right), int(measure.cx)+px(32)), h = px(32);
        int x = (screen.right-w)/2, y = px(18);
        if (window) {
            x = std::clamp(window->x+(window->w-w)/2, 0, int(screen.right)-w);
            if (crop.top >= h+px(16)) y = crop.top-h-px(8);
            else if (crop.bottom+h+px(16) <= screen.bottom) y = crop.bottom+px(8);
        }
        RECT hint{x,y,x+w,y+h};
        roundBox(dc, hint, px(16), dark);
        label(dc, hint, text, white);
    } else if (mode == Mode::Edit) drawToolbar(dc);
    SelectObject(dc, old);
    DeleteObject(font);
    // The inline EDIT owns its client pixels even when hovering changes the toolbar.
    if (input) {
        RECT box;
        GetWindowRect(input, &box);
        MapWindowPoints(nullptr, hwnd, reinterpret_cast<POINT*>(&box), 2);
        ExcludeClipRect(target, box.left, box.top, box.right, box.bottom);
    }
    BitBlt(target, 0, 0, screen.right, screen.bottom, dc, 0, 0, SRCCOPY);
}
} // namespace win
