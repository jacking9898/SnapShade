#include "Platform.hpp"
#include "Pixels.hpp"
#include "UiText.hpp"
#include <commdlg.h>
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
                     RECT selection, const std::vector<Mask>& masks) {
    RedactedImage out(image, selection, masks);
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
