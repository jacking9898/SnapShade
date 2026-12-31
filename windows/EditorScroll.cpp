#include "Editor.hpp"
#include "UiText.hpp"
#include <commctrl.h>
#include <cstring>
#include <stdexcept>

namespace win {
namespace {
LRESULT CALLBACK controlsProc(HWND bar, UINT msg, WPARAM wp, LPARAM lp, UINT_PTR, DWORD_PTR context) {
    if (msg == WM_CLOSE || (msg == WM_COMMAND && HIWORD(wp) == BN_CLICKED)) {
        PostMessageW(reinterpret_cast<HWND>(context), Editor::scrollEnd,
                     msg == WM_COMMAND && LOWORD(wp) == IDOK, 0);
        return 0;
    }
    return DefSubclassProc(bar,msg,wp,lp);
}
}

void Editor::openControls(bool video) {
    desktopCrop = selection;
    SetLastError(ERROR_SUCCESS);
    if (!MapWindowPoints(hwnd,nullptr,reinterpret_cast<POINT*>(&desktopCrop),2) && GetLastError())
        throw std::runtime_error("selection");
    RECT monitor;
    if (!GetWindowRect(hwnd,&monitor)) throw std::runtime_error("monitor");
    int width = std::min(px(410),int(monitor.right-monitor.left)-px(12));
    if (width < px(218)) throw std::runtime_error("controls");
    int x = (monitor.left+monitor.right-width)/2;
    int y = desktopCrop.top-monitor.top > px(60) ? desktopCrop.top-px(56) : monitor.top+px(8);
    if (video && y+px(44) > desktopCrop.top && desktopCrop.bottom+px(52) <= monitor.bottom)
        y = desktopCrop.bottom+px(8);
    // GetWindowDisplayAffinity can only verify layered windows under DWM.
    controls = CreateWindowExW(WS_EX_TOOLWINDOW | WS_EX_NOACTIVATE | WS_EX_TOPMOST | WS_EX_LAYERED,
        L"STATIC",L"",WS_POPUP | WS_BORDER,x,y,width,px(44),nullptr,nullptr,GetModuleHandleW(nullptr),nullptr);
    if (!controls || !SetWindowSubclass(controls,controlsProc,1,reinterpret_cast<DWORD_PTR>(hwnd)) ||
        !SetLayeredWindowAttributes(controls,0,255,LWA_ALPHA))
        throw std::runtime_error("controls");
    auto child = [&](const wchar_t* cls,const wchar_t* title,int x,int width,int id) {
        HWND item = CreateWindowExW(0,cls,title,WS_CHILD | WS_VISIBLE | (id ? BS_PUSHBUTTON : SS_CENTERIMAGE),
            x,px(5),width,px(32),controls,reinterpret_cast<HMENU>(INT_PTR(id)),
            GetModuleHandleW(nullptr),nullptr);
        if (!item) throw std::runtime_error("scroll button");
        SendMessageW(item,WM_SETFONT,reinterpret_cast<WPARAM>(GetStockObject(DEFAULT_GUI_FONT)),TRUE);
        return item;
    };
    progress = child(L"STATIC",video ? ui::recordLive() : ui::scrollStart(),px(10),width-px(170),0);
    child(L"BUTTON",ui::scrollCancel(),width-px(160),px(74),IDCANCEL);
    doneButton = child(L"BUTTON",ui::scrollDone(),width-px(83),px(74),IDOK);
    EnableWindow(doneButton,FALSE);
}

void Editor::closeControls() {
    if (controls) DestroyWindow(controls);
    controls = progress = doneButton = nullptr;
}

void Editor::closeScroll() {
    KillTimer(hwnd, scrollTimer);
    closeControls();
    stripImage.reset();
}

void Editor::beginScroll() {
    if (scrolling() || review || mode != Mode::Edit) return;
    if (!marks.empty() || std::any_of(undo.begin(),undo.end(),[](const Edit& e) {
            return IsRectEmpty(&e.previousCrop);
        })) {
        inDialog = true;
        MessageBoxW(hwnd,ui::scrollHint(),L"SnapShade",MB_ICONINFORMATION);
        inDialog = false;
        return;
    }
    snap::Rect crop{int(selection.left), int(selection.top),
                    int(selection.right-selection.left), int(selection.bottom-selection.top)};
    pending.reset();
    try {
        stripImage = std::make_unique<snap::ScrollCapture>(crop.w,crop.h);
        auto& img = frame->image;
        auto bytes = img.pixels + (size_t(crop.y)*img.width+crop.x)*4;
        if (stripImage->append(bytes,img.width*4) != snap::Join::First)
            throw std::runtime_error("scroll size");
        openControls(false);
        if (!SetTimer(hwnd,scrollTimer,200,nullptr)) throw std::runtime_error("timer");
        ShowWindow(hwnd,SW_HIDE);
        ShowWindow(controls,SW_SHOWNOACTIVATE);
    } catch (...) {
        closeScroll();
        inDialog = true;
        MessageBoxW(hwnd,ui::scrollFailed(),L"SnapShade",MB_ICONWARNING);
        inDialog = false;
    }
}

void Editor::tickScroll() {
    if (!scrolling()) return;
    try {
        int w = stripImage->width(), h = int(desktopCrop.bottom-desktopCrop.top);
        Surface tile(w,h);
        HDC dc = GetDC(nullptr);
        if (!dc) throw std::runtime_error("display");
        // Deliberately omit CAPTUREBLT: the layered controls must never be stitched.
        bool ok = BitBlt(tile.dc,0,0,w,h,dc,desktopCrop.left,desktopCrop.top,SRCCOPY) && GdiFlush();
        ReleaseDC(nullptr,dc);
        if (!ok) throw std::runtime_error("capture");
        switch (stripImage->append(tile.pixels,w*4)) {
        case snap::Join::Still:
        case snap::Join::Added: {
            if (!stripImage->added()) {
                SetWindowTextW(progress,ui::scrollStart());
                break;
            }
            EnableWindow(doneButton,TRUE);
            auto msg = std::to_wstring(stripImage->height()) + L" px · " + ui::scrollStart();
            SetWindowTextW(progress,msg.c_str());
            break;
        }
        case snap::Join::Mismatch:
            EnableWindow(doneButton,FALSE);
            SetWindowTextW(progress,ui::scrollMismatch());
            break;
        case snap::Join::Limit:
            EnableWindow(doneButton,stripImage->added() > 0);
            KillTimer(hwnd,scrollTimer);
            SetWindowTextW(progress,ui::scrollLimit());
            break;
        default: break;
        }
    } catch (...) {
        finishScroll(false);
        inDialog = true;
        MessageBoxW(hwnd,ui::scrollFailed(),L"SnapShade",MB_ICONWARNING);
        inDialog = false;
    }
}

void Editor::reviewStrip() {
    int w = stripImage->width(), h = stripImage->height();
    auto image = std::make_shared<Frame>(w,h);
    std::memcpy(image->image.pixels,stripImage->data(),size_t(w)*h*4);
    image->stitched = true;
    // Keep the editing surface on-screen. Export and OCR map masks back
    // outwards to the original resolution, even for a single-pixel stroke.
    double scale = std::min({1.,(screen.right-px(32))/double(w),(screen.bottom-px(130))/double(h)});
    auto target = std::make_unique<Surface>(screen.right,screen.bottom);
    int width = std::max(1,int(w*scale)), height = std::max(1,int(h*scale));
    int x = (screen.right-width)/2, y = (screen.bottom-height)/2;
    SetStretchBltMode(target->dc,HALFTONE);
    SetBrushOrgEx(target->dc,0,0,nullptr);
    if (!StretchBlt(target->dc,x,y,width,height,image->image.dc,0,0,w,h,SRCCOPY))
        throw std::runtime_error("preview");
    detector.submit(image);
    frame = std::move(image);
    review = std::move(target);
    viewport = selection = {x,y,x+width,y+height};
    masks.clear();
    runs.clear();
    undo.clear();
    windows.clear();
    alternate = false;
    tool = snap::Mark::Mask;
    state = State::Scanning;
    mode = Mode::Edit;
}

void Editor::finishScroll(bool accept) {
    if (!scrolling() || (accept && !IsWindowEnabled(doneButton))) return;
    bool failed = false;
    if (accept && stripImage->added()) {
        try { reviewStrip(); }
        catch (...) { failed = true; }
    }
    closeScroll();
    ShowWindow(hwnd,SW_SHOW);
    SetForegroundWindow(hwnd);
    SetFocus(hwnd);
    change();
    if (failed) {
        inDialog = true;
        MessageBoxW(hwnd,ui::scrollFailed(),L"SnapShade",MB_ICONWARNING);
        inDialog = false;
    }
}
} // namespace win
