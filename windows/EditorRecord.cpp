#include "Editor.hpp"
#include "Movie.hpp"
#include "UiText.hpp"
#include <commctrl.h>
#include <shobjidl.h>
#include <wrl/client.h>
#include <dwmapi.h>
#include <filesystem>
#include <stdexcept>

namespace win {
namespace {
bool confirmRecord(HWND owner) {
    TASKDIALOG_BUTTON buttons[] = {{IDOK,ui::recordStart()}, {IDCANCEL,ui::scrollCancel()}};
    TASKDIALOGCONFIG dlg{};
    dlg.cbSize = sizeof(dlg);
    dlg.hwndParent = owner;
    dlg.dwFlags = TDF_ALLOW_DIALOG_CANCELLATION | TDF_POSITION_RELATIVE_TO_WINDOW;
    dlg.pszWindowTitle = L"SnapShade";
    dlg.pszMainInstruction = ui::recordTitle();
    dlg.pszContent = ui::recordDetails();
    dlg.cButtons = ARRAYSIZE(buttons);
    dlg.pButtons = buttons;
    dlg.nDefaultButton = IDCANCEL;
    int result = IDCANCEL;
    return SUCCEEDED(TaskDialogIndirect(&dlg,&result,nullptr,nullptr)) && result == IDOK;
}

int chooseGifEdge(HWND owner, MovieSize source) {
    TASKDIALOG_BUTTON buttons[] = {{IDOK,ui::saveGif()}, {IDCANCEL,ui::scrollCancel()}};
    TASKDIALOG_BUTTON sizes[ARRAYSIZE(movieGifEdges)]{};
    wchar_t labels[ARRAYSIZE(movieGifEdges)][64];
    for (size_t i = 0; i < ARRAYSIZE(movieGifEdges); ++i) {
        int edge = movieGifEdges[i];
        auto actual = source.gif(edge);
        swprintf_s(labels[i],L"%d px     →     %d × %d",edge,actual.width,actual.height);
        sizes[i] = {edge,labels[i]};
    }
    TASKDIALOGCONFIG dlg{};
    dlg.cbSize = sizeof(dlg);
    dlg.hwndParent = owner;
    dlg.dwFlags = TDF_ALLOW_DIALOG_CANCELLATION | TDF_POSITION_RELATIVE_TO_WINDOW;
    dlg.pszWindowTitle = L"SnapShade";
    dlg.pszMainInstruction = ui::gifSize();
    dlg.pszContent = ui::gifSizeDetails();
    dlg.cButtons = ARRAYSIZE(buttons);
    dlg.pButtons = buttons;
    dlg.nDefaultButton = IDOK;
    dlg.cRadioButtons = ARRAYSIZE(sizes);
    dlg.pRadioButtons = sizes;
    dlg.nDefaultRadioButton = movieGifDefault;
    int result = IDCANCEL, edge = 0;
    if (FAILED(TaskDialogIndirect(&dlg,&result,&edge,nullptr))) throw std::runtime_error("GIF size");
    if (result != IDOK) return 0;
    if (!edge) throw std::runtime_error("GIF size");
    return edge;
}

bool chooseFile(HWND owner, Movie& movie) {
    wchar_t file[64];
    SYSTEMTIME t;
    GetLocalTime(&t);
    swprintf_s(file,L"SnapShade-%04d%02d%02d-%02d%02d%02d",t.wYear,t.wMonth,t.wDay,t.wHour,t.wMinute,t.wSecond);
    using Microsoft::WRL::ComPtr;
    auto check = [](HRESULT result) {
        if (FAILED(result)) throw std::runtime_error("save dialog");
    };
    ComPtr<IFileSaveDialog> dlg;
    check(CoCreateInstance(CLSID_FileSaveDialog,nullptr,CLSCTX_INPROC_SERVER,IID_PPV_ARGS(dlg.GetAddressOf())));
    FILEOPENDIALOGOPTIONS options{};
    check(dlg->GetOptions(&options));
    check(dlg->SetOptions(options | FOS_FORCEFILESYSTEM | FOS_STRICTFILETYPES | FOS_OVERWRITEPROMPT |
                          FOS_PATHMUSTEXIST | FOS_NOCHANGEDIR | FOS_NOREADONLYRETURN));
    const COMDLG_FILTERSPEC types[] = {{ui::mp4File(),L"*.mp4"},{ui::gifFile(),L"*.gif"}};
    check(dlg->SetFileTypes(ARRAYSIZE(types),types));
    check(dlg->SetFileTypeIndex(1));
    check(dlg->SetDefaultExtension(L"mp4"));
    check(dlg->SetFileName(file));
    HRESULT result = dlg->Show(owner);
    if (result == HRESULT_FROM_WIN32(ERROR_CANCELLED)) return false;
    check(result);
    UINT format = 0;
    ComPtr<IShellItem> item;
    check(dlg->GetFileTypeIndex(&format));
    check(dlg->GetResult(&item));
    PWSTR path = nullptr;
    check(item->GetDisplayName(SIGDN_FILESYSPATH,&path));
    std::unique_ptr<wchar_t,decltype(&CoTaskMemFree)> cleanup(path,CoTaskMemFree);
    // Encode the format the user chose. Never change the path after the
    // system's overwrite check, even if a conflicting extension was typed.
    auto ext = std::filesystem::path(path).extension();
    bool gif = format == 2;
    if ((!gif && format != 1) || _wcsicmp(ext.c_str(),gif ? L".gif" : L".mp4"))
        throw std::runtime_error("file type");
    int edge = gif ? chooseGifEdge(owner,movie.sourceSize()) : 0;
    if (gif && !edge) return false;
    movie.save(path,edge);
    return true;
}
} // namespace

void Editor::beginRecording() {
    if (busy() || review || mode != Mode::Edit || state != State::Ready) return;
    pending.reset();
    inDialog = true;
    bool start = confirmRecord(hwnd);
    inDialog = false;
    if (!start) return;
    try {
        movie = std::make_shared<Movie>();
        openControls(true);
        // The frozen image, desktop crop and top-level bar must all refer to
        // the original monitor in physical pixels, even on mixed-DPI desktops.
        MONITORINFO info{};
        info.cbSize = sizeof(info);
        RECT editor{};
        if (!GetMonitorInfoW(MonitorFromWindow(hwnd,MONITOR_DEFAULTTONULL),&info) ||
            !GetWindowRect(hwnd,&editor) || !EqualRect(&editor,&info.rcMonitor) ||
            editor.right-editor.left != frame->image.width || editor.bottom-editor.top != frame->image.height ||
            int(GetDpiForWindow(hwnd)) != dpi || int(GetDpiForWindow(controls)) != dpi)
            throw std::runtime_error("recording display changed");
        // Keep the bar outside the crop wherever possible. If it overlaps,
        // capture() also verifies exclusion before taking each frame.
        RECT bar{}, overlap{};
        if (!GetWindowRect(controls,&bar) ||
            (IntersectRect(&overlap,&bar,&desktopCrop) &&
             !SetWindowDisplayAffinity(controls,WDA_EXCLUDEFROMCAPTURE)))
            throw std::runtime_error("recording exclusion");
        ShowWindow(hwnd,SW_HIDE);
        ShowWindow(controls,SW_SHOWNOACTIVATE);
        if (FAILED(DwmFlush()) || !SetTimer(hwnd,recordTimer,100,nullptr))
            throw std::runtime_error("recording setup");
        movie->start(controls,frame->image,selection,desktopCrop,masks);
    } catch (...) {
        closeRecording();
        ShowWindow(hwnd,SW_SHOW);
        SetForegroundWindow(hwnd);
        inDialog = true;
        MessageBoxW(hwnd,ui::recordFailed(),L"SnapShade",MB_ICONWARNING);
        inDialog = false;
    }
}

void Editor::closeRecording() {
    if (!movie) return;
    KillTimer(hwnd,recordTimer);
    movie.reset();
    closeControls();
}

void Editor::finishRecording(bool accept) {
    if (!recording() || inDialog) return;
    if (accept && (movie->saving || !movie->hasFrames())) return;
    movie->stop(!accept);
    EnableWindow(doneButton,FALSE);
}

void Editor::tickRecording() {
    if (!recording() || inDialog) return;
    if (!movie->ready()) {
        if (movie->saving) {
            auto message = std::wstring(ui::recordSaving()) + L" " + std::to_wstring(movie->progress()) + L"%";
            SetWindowTextW(progress,message.c_str());
        } else if (movie->stopping() || movie->elapsed() == 60000) {
            SetWindowTextW(progress,ui::recordStopping());
            EnableWindow(doneButton,FALSE);
        } else {
            wchar_t status[128];
            unsigned seconds = movie->elapsed()/1000;
            swprintf_s(status,L"●  %ls   %02u:%02u / 01:00",ui::recordLive(),seconds/60,seconds%60);
            SetWindowTextW(progress,status);
            EnableWindow(doneButton,movie->hasFrames());
        }
        return;
    }
    inDialog = true;
    ShowWindow(controls,SW_HIDE);
    const bool ok = movie->succeeded();
    const bool saved = movie->saving && ok;
    if (!saved && !movie->canceled()) {
        if (!ok && !movie->saving) {
            MessageBoxW(hwnd,ui::recordFailed(),L"SnapShade",MB_ICONWARNING);
        } else {
            if (ok && movie->truncated())
                MessageBoxW(hwnd,ui::recordTruncated(),L"SnapShade",MB_ICONINFORMATION);
            bool retry = !ok;
            while (true) {
                if (retry && MessageBoxW(hwnd,ui::recordSaveFailed(),L"SnapShade",
                                         MB_ICONWARNING | MB_RETRYCANCEL) != IDRETRY) break;
                try {
                    if (!chooseFile(hwnd,*movie)) break;
                    SetWindowTextW(progress,ui::recordSaving());
                    EnableWindow(doneButton,FALSE);
                    ShowWindow(controls,SW_SHOWNOACTIVATE);
                    inDialog = false;
                    return;
                } catch (...) { retry = true; }
            }
        }
    }
    closeRecording();
    inDialog = false;
    if (saved) { stop(); return; }
    // A canceled recording or save returns to the unmodified screenshot.
    ShowWindow(hwnd,SW_SHOW);
    SetForegroundWindow(hwnd);
    SetFocus(hwnd);
    change();
}
} // namespace win
