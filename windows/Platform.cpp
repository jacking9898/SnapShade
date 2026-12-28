#include "Platform.hpp"
#include "EditorLayout.hpp"
#include "Pixels.hpp"
#include "UiText.hpp"
#include <commdlg.h>
#include <dwmapi.h>
#include <wincodec.h>
#include <winreg.h>
#include <wrl/client.h>
#include <algorithm>
#include <cstring>
#include <stdexcept>

namespace win {
using Microsoft::WRL::ComPtr;

namespace ui {
static constexpr wchar_t settingsKey[] = L"Software\\SnapShade";
static constexpr wchar_t languageKey[] = L"UILanguage";

static Language readPreference() {
    DWORD value{}, size = sizeof(value);
    if (RegGetValueW(HKEY_CURRENT_USER, settingsKey, languageKey, RRF_RT_REG_DWORD,
                     nullptr, &value, &size) != ERROR_SUCCESS) return Language::System;
    return storedLanguage(value);
}

// Keep both values on the UI thread so drawing never reads the registry.
static Language selected = readPreference();
static Language current = languageFor(GetUserDefaultUILanguage(), selected);

Language languagePreference() { return selected; }
Language language() { return current; }

bool setLanguagePreference(Language choice) {
    if (choice == Language::System) {
        auto result = RegDeleteKeyValueW(HKEY_CURRENT_USER, settingsKey, languageKey);
        if (result != ERROR_SUCCESS && result != ERROR_FILE_NOT_FOUND && result != ERROR_PATH_NOT_FOUND)
            return false;
    } else {
        DWORD value = static_cast<DWORD>(choice);
        if (RegSetKeyValueW(HKEY_CURRENT_USER, settingsKey, languageKey, REG_DWORD,
                            &value, sizeof(value)) != ERROR_SUCCESS) return false;
    }
    selected = choice;
    current = languageFor(GetUserDefaultUILanguage(), selected);
    return true;
}
} // namespace ui

static BITMAPINFOHEADER header(int width, int height) {
    BITMAPINFOHEADER h{};
    h.biSize = sizeof(h);
    h.biWidth = width;
    h.biHeight = height;
    h.biPlanes = 1;
    h.biBitCount = 32;
    h.biCompression = BI_RGB;
    return h;
}

Surface::Surface(int w, int h) : dc(CreateCompatibleDC(nullptr)), width(w), height(h) {
    BITMAPINFO info{};
    info.bmiHeader = header(w, -h);
    void* data = nullptr;
    bitmap = CreateDIBSection(dc, &info, DIB_RGB_COLORS, &data, nullptr, 0);
    if (dc && bitmap && (original = SelectObject(dc, bitmap))) {
        pixels = static_cast<uint8_t*>(data);
        return;
    }
    if (bitmap) DeleteObject(bitmap);
    if (dc) DeleteDC(dc);
    throw std::runtime_error("surface");
}

Surface::~Surface() {
    SelectObject(dc, original);
    DeleteObject(bitmap);
    DeleteDC(dc);
}

std::shared_ptr<Frame> freeze(RECT monitor) {
    auto frame = std::make_shared<Frame>(monitor.right-monitor.left, monitor.bottom-monitor.top);
    auto& image = frame->image;
    HDC desktop = GetDC(nullptr);
    if (!desktop) throw std::runtime_error("desktop");
    bool ok = BitBlt(image.dc, 0, 0, image.width, image.height, desktop, monitor.left,
                     monitor.top, SRCCOPY | CAPTUREBLT) && GdiFlush();
    ReleaseDC(nullptr, desktop);
    if (!ok) throw std::runtime_error("capture");
    return frame;
}

namespace {
struct WindowList {
    snap::Rect monitor;
    std::vector<snap::Rect> frames;
};

BOOL CALLBACK collectWindow(HWND window, LPARAM context) {
    DWORD pid = 0;
    if (!IsWindowVisible(window) || IsIconic(window) || window == GetShellWindow() ||
        !GetWindowThreadProcessId(window, &pid) || pid == GetCurrentProcessId()) return TRUE;
    auto style = GetWindowLongPtrW(window, GWL_EXSTYLE);
    if (style & (WS_EX_TRANSPARENT | WS_EX_NOACTIVATE | WS_EX_TOOLWINDOW)) return TRUE;
    if (style & WS_EX_LAYERED) {
        BYTE alpha = 255;
        DWORD flags = 0;
        if (GetLayeredWindowAttributes(window, nullptr, &alpha, &flags) &&
            (flags & LWA_ALPHA) && !alpha) return TRUE;
    }
    wchar_t type[128]{};
    GetClassNameW(window, type, ARRAYSIZE(type));
    for (auto name : {L"Progman", L"WorkerW", L"Shell_TrayWnd", L"Shell_SecondaryTrayWnd",
                      L"#32768", L"tooltips_class32"})
        if (!lstrcmpiW(type, name)) return TRUE;
    DWORD cloaked = 0;
    if (SUCCEEDED(DwmGetWindowAttribute(window, DWMWA_CLOAKED, &cloaked, sizeof(cloaked))) && cloaked)
        return TRUE;

    // PerMonitorV2 keeps the fallback in the same units as BitBlt. Prefer
    // DWM's visible frame to avoid the invisible resize border of Win32 apps.
    RECT r{};
    if ((FAILED(DwmGetWindowAttribute(window, DWMWA_EXTENDED_FRAME_BOUNDS, &r, sizeof(r))) ||
         IsRectEmpty(&r)) && !GetWindowRect(window, &r)) return TRUE;
    auto& list = *reinterpret_cast<WindowList*>(context);
    auto frame = localWindow(list.monitor, r.left, r.top, r.right, r.bottom);
    if (frame.w) {
        // Exceptions must not cross the Win32 callback boundary.
        try { list.frames.push_back(frame); }
        catch (...) { return FALSE; }
    }
    return TRUE;
}
} // namespace

std::vector<snap::Rect> windowFrames(RECT monitor) {
    WindowList list{{int(monitor.left), int(monitor.top), int(monitor.right-monitor.left),
                     int(monitor.bottom-monitor.top)}, {}};
    // Preserve front-to-back order. Keep only rectangles, never titles or
    // handles. If enumeration fails the user can still drag a normal crop.
    if (!EnumWindows(collectWindow, reinterpret_cast<LPARAM>(&list))) return {};
    return std::move(list.frames);
}

namespace {
void drawAnnotation(HDC dc, const snap::Annotation& mark) {
    if (!mark.visible()) return;
    constexpr COLORREF red = RGB(255,79,79);
    auto point = [](snap::Point pt) { return POINT{std::lround(pt.x),std::lround(pt.y)}; };
    auto a = point(mark.points.front()), b = point(mark.points.back());
    const auto width = int(std::round(mark.width));
    if (mark.kind == snap::Mark::Text) {
        auto font = CreateFontW(-width*5,0,0,0,FW_BOLD,FALSE,FALSE,FALSE,DEFAULT_CHARSET,
                                0,0,ANTIALIASED_QUALITY,0,ui::font());
        auto previous = SelectObject(dc, font);
        SetTextColor(dc, red);
        SetBkMode(dc, TRANSPARENT);
        std::wstring text(mark.text.begin(), mark.text.end());
        TextOutW(dc, a.x, a.y, text.data(), int(text.size()));
        SelectObject(dc, previous);
        DeleteObject(font);
        return;
    }
    if (mark.kind == snap::Mark::Arrow) {
        auto arrow = mark.arrow();
        POINT polygon[7];
        std::transform(arrow.begin(), arrow.end(), polygon, point);
        SelectObject(dc, GetStockObject(NULL_PEN));
        SelectObject(dc, GetStockObject(DC_BRUSH));
        SetDCBrushColor(dc, red);
        Polygon(dc, polygon, ARRAYSIZE(polygon));
        return;
    }
    auto pen = CreatePen(PS_SOLID, width, red);
    auto previous = SelectObject(dc, pen);
    SelectObject(dc, GetStockObject(HOLLOW_BRUSH));
    if (mark.kind == snap::Mark::Pen) {
        MoveToEx(dc,a.x,a.y,nullptr);
        for (size_t i = 1; i < mark.points.size(); ++i) {
            auto next = point(mark.points[i]);
            LineTo(dc,next.x,next.y);
        }
    } else {
        auto shape = mark.kind == snap::Mark::Rectangle ? Rectangle : Ellipse;
        shape(dc,std::min(a.x,b.x),std::min(a.y,b.y),std::max(a.x,b.x),std::max(a.y,b.y));
    }
    SelectObject(dc, previous);
    DeleteObject(pen);
}

LRESULT CALLBACK pinProc(HWND hwnd, UINT msg, WPARAM wp, LPARAM lp) {
    auto pixels = reinterpret_cast<Pixels*>(GetWindowLongPtrW(hwnd, GWLP_USERDATA));
    switch (msg) {
    case WM_PAINT: {
        PAINTSTRUCT ps;
        HDC dc = BeginPaint(hwnd, &ps);
        if (pixels) {
            BITMAPINFO info{};
            info.bmiHeader = header(pixels->width, -pixels->height);
            SetDIBitsToDevice(dc,0,0,pixels->width,pixels->height,0,0,0,pixels->height,
                              pixels->data.data(),&info,DIB_RGB_COLORS);
        }
        EndPaint(hwnd, &ps);
        return 0;
    }
    case WM_LBUTTONDOWN: {
        POINT pt;
        GetCursorPos(&pt);
        SendMessageW(hwnd, WM_NCLBUTTONDOWN, HTCAPTION, MAKELPARAM(pt.x,pt.y));
        return 0;
    }
    case WM_KEYDOWN:
        if (wp != VK_ESCAPE) break;
        [[fallthrough]];
    case WM_LBUTTONDBLCLK:
    case WM_NCLBUTTONDBLCLK:
    case WM_RBUTTONUP:
        DestroyWindow(hwnd);
        return 0;
    case WM_NCDESTROY:
        delete pixels;
        break;
    }
    return DefWindowProcW(hwnd,msg,wp,lp);
}

bool pinImage(HWND owner, RECT crop, Pixels&& pixels) {
    WNDCLASSW cls{};
    cls.hInstance = GetModuleHandleW(nullptr);
    cls.lpfnWndProc = pinProc;
    cls.style = CS_DBLCLKS | CS_DROPSHADOW;
    cls.hCursor = LoadCursorW(nullptr, IDC_SIZEALL);
    cls.lpszClassName = L"SnapShade.Pin";
    if (!RegisterClassW(&cls) && GetLastError() != ERROR_CLASS_ALREADY_EXISTS) return false;

    // The capture window may live on a monitor left of or above the primary.
    POINT pt{crop.left,crop.top};
    if (!ClientToScreen(owner,&pt)) return false;
    auto image = std::make_unique<Pixels>(std::move(pixels));
    HWND pin = CreateWindowExW(WS_EX_TOPMOST | WS_EX_TOOLWINDOW, cls.lpszClassName, L"SnapShade",
        WS_POPUP, pt.x,pt.y,image->width,image->height,nullptr,nullptr,cls.hInstance,nullptr);
    if (!pin) return false;
    SetWindowLongPtrW(pin, GWLP_USERDATA, reinterpret_cast<LONG_PTR>(image.release()));
    ShowWindow(pin,SW_SHOWNOACTIVATE);
    return true;
}
} // namespace

void drawAnnotations(HDC dc, RECT crop, const std::vector<snap::Annotation>& marks,
                     const snap::Annotation* draft) {
    if (marks.empty() && !draft) return;
    int saved = SaveDC(dc);
    IntersectClipRect(dc, crop.left, crop.top, crop.right, crop.bottom);
    for (const auto& mark : marks) drawAnnotation(dc, mark);
    if (draft) drawAnnotation(dc, *draft);
    RestoreDC(dc,saved);
}

struct RedactedImage : Pixels {
    RedactedImage(const Surface& src, RECT area, const std::vector<Mask>& masks)
        : Pixels(src.pixels, src.width, area.left, area.top, area.right-area.left, area.bottom-area.top) {
        for (const auto& item : masks) {
            if (!item.enabled) continue;
            const auto r = item.area;
            mask(r.left-area.left, r.top-area.top, r.right-area.left, r.bottom-area.top);
        }
    }

    bool copy(HWND owner) const {
        auto info = header(width, height);
        auto buffer = GlobalAlloc(GMEM_MOVEABLE, sizeof(info)+data.size()*4);
        if (!buffer) return false;
        auto bytes = static_cast<BYTE*>(GlobalLock(buffer));
        if (!bytes) { GlobalFree(buffer); return false; }
        std::memcpy(bytes, &info, sizeof(info));
        bottomUp(bytes+sizeof(info));
        GlobalUnlock(buffer);
        bool ok = false;
        if (OpenClipboard(owner)) {
            ok = EmptyClipboard() && SetClipboardData(CF_DIB, buffer);
            CloseClipboard();
        }
        if (!ok) GlobalFree(buffer);
        return ok;
    }

    bool png(const wchar_t* file) {
        ComPtr<IWICImagingFactory> factory;
        ComPtr<IWICStream> stream;
        ComPtr<IWICBitmapEncoder> encoder;
        ComPtr<IWICBitmapFrameEncode> frame;
        auto format = GUID_WICPixelFormat32bppBGRA;
        return SUCCEEDED(CoCreateInstance(CLSID_WICImagingFactory, nullptr, CLSCTX_INPROC_SERVER,
                                          IID_PPV_ARGS(factory.GetAddressOf()))) &&
            SUCCEEDED(factory->CreateEncoder(GUID_ContainerFormatPng, nullptr, &encoder)) &&
            SUCCEEDED(factory->CreateStream(&stream)) &&
            SUCCEEDED(stream->InitializeFromFilename(file, GENERIC_WRITE)) &&
            SUCCEEDED(encoder->Initialize(stream.Get(), WICBitmapEncoderNoCache)) &&
            SUCCEEDED(encoder->CreateNewFrame(&frame, nullptr)) &&
            SUCCEEDED(frame->Initialize(nullptr)) &&
            SUCCEEDED(frame->SetSize(width, height)) &&
            SUCCEEDED(frame->SetPixelFormat(&format)) && format == GUID_WICPixelFormat32bppBGRA &&
            SUCCEEDED(frame->WritePixels(height, width*4, UINT(data.size()*4),
                                         reinterpret_cast<BYTE*>(data.data()))) &&
            SUCCEEDED(frame->Commit()) && SUCCEEDED(encoder->Commit());
    }
};

Outcome exportRegion(HWND owner, Export action, const Surface& image,
                     RECT selection, const std::vector<Mask>& masks,
                     const std::vector<snap::Annotation>& marks) {
    RedactedImage out(image, selection, masks);
    if (!marks.empty()) {
        Surface result(out.width, out.height);
        std::memcpy(result.pixels, out.data.data(), out.data.size()*4);
        SetViewportOrgEx(result.dc, -selection.left, -selection.top, nullptr);
        drawAnnotations(result.dc, selection, marks);
        GdiFlush();
        std::memcpy(out.data.data(), result.pixels, out.data.size()*4);
        // GDI may clear alpha. WIC and the clipboard must receive opaque pixels.
        for (auto& pixel : out.data) pixel |= 0xff000000;
    }
    if (action == Export::Pin)
        return pinImage(owner, selection, std::move(out)) ? Outcome::Done : Outcome::Failed;
    if (action == Export::Copy) return out.copy(owner) ? Outcome::Done : Outcome::Failed;

    wchar_t file[32768];
    SYSTEMTIME t;
    GetLocalTime(&t);
    swprintf_s(file, L"SnapShade-%04d%02d%02d-%02d%02d%02d.png", t.wYear, t.wMonth,
               t.wDay, t.wHour, t.wMinute, t.wSecond);
    OPENFILENAMEW dialog{};
    dialog.lStructSize = sizeof(dialog);
    dialog.hwndOwner = owner;
    dialog.lpstrFile = file;
    dialog.nMaxFile = ARRAYSIZE(file);
    dialog.lpstrFilter = ui::pngFilter();
    dialog.lpstrDefExt = L"png";
    dialog.Flags = OFN_OVERWRITEPROMPT | OFN_PATHMUSTEXIST | OFN_NOCHANGEDIR | OFN_HIDEREADONLY;
    if (!GetSaveFileNameW(&dialog))
        return CommDlgExtendedError() ? Outcome::Failed : Outcome::Canceled;
    return out.png(file) ? Outcome::Done : Outcome::Failed;
}
} // namespace win
