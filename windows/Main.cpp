#include "Editor.hpp"
#include "UiText.hpp"
#include "Update.hpp"
#include <windowsx.h>
#include <commctrl.h>
#include <shellapi.h>
#include <objbase.h>

namespace {
namespace ui = win::ui;
constexpr wchar_t appClass[] = L"SnapShade.Desktop";
constexpr UINT trayClick = WM_APP + 2;
constexpr UINT capture = WM_APP + 3;
constexpr int hotkeyId = 1;
constexpr int trayDelay = 1;
const UINT taskbarCreated = RegisterWindowMessageW(L"TaskbarCreated");
std::unique_ptr<win::Editor> editor;
NOTIFYICONDATAW tray{};
std::wstring shortcut;
bool dialogOpen = false;

void updateTrayTip() {
    auto tip = std::wstring(ui::trayTip()) + L"  " + shortcut;
    wcscpy_s(tray.szTip, tip.c_str());
}

void addTray(HWND hwnd) {
    tray.cbSize = sizeof(tray);
    tray.hWnd = hwnd;
    tray.uID = 1;
    tray.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP | NIF_SHOWTIP;
    tray.uCallbackMessage = trayClick;
    updateTrayTip();
    if (Shell_NotifyIconW(NIM_ADD, &tray)) {
        tray.uVersion = NOTIFYICON_VERSION_4;
        Shell_NotifyIconW(NIM_SETVERSION, &tray);
    }
}

void help(HWND hwnd) {
    dialogOpen = true;
    std::wstring title = shortcut.empty() ? ui::trayTitle() :
        ui::shortcutTitle() + shortcut + ui::shortcutAction();
    std::wstring text;
    if (shortcut != L"Alt + A") text = ui::shortcutBusy();
    text += ui::instructions();
    TASKDIALOG_BUTTON actions[] = {{IDOK, ui::start()}, {IDCANCEL, ui::dismiss()}};
    TASKDIALOGCONFIG config{};
    config.cbSize = sizeof(config);
    config.hwndParent = hwnd;
    config.pszWindowTitle = L"SnapShade";
    config.pszMainInstruction = title.c_str();
    config.pszContent = text.c_str();
    config.cButtons = ARRAYSIZE(actions);
    config.pButtons = actions;
    config.nDefaultButton = IDCANCEL;
    config.dwFlags = TDF_ALLOW_DIALOG_CANCELLATION;
    int pressed = IDCANCEL;
    if (FAILED(TaskDialogIndirect(&config, &pressed, nullptr, nullptr)))
        MessageBoxW(hwnd, text.c_str(), title.c_str(), MB_OK);
    dialogOpen = false;
    if (pressed == IDOK) SetTimer(hwnd, trayDelay, 120, nullptr);
}

void trayMenu(HWND hwnd) {
    constexpr int firstLanguage = 4;
    constexpr int languageCount = ARRAYSIZE(ui::languageOptions);
    constexpr int update = firstLanguage + languageCount;
    HMENU menu = CreatePopupMenu();
    std::wstring item = std::wstring(ui::capture()) + L"\t" + shortcut;
    AppendMenuW(menu, MF_STRING, 1, item.c_str());
    if (HMENU languages = CreatePopupMenu()) {
        for (int i = 0; i < languageCount; ++i) {
            auto option = ui::languageOptions[i];
            UINT flags = MF_STRING | (option == ui::languagePreference() ? MF_CHECKED : MF_UNCHECKED);
            AppendMenuW(languages, flags, firstLanguage + i, ui::languageLabel(option, ui::language()));
        }
        if (!AppendMenuW(menu, MF_POPUP, reinterpret_cast<UINT_PTR>(languages), ui::languageTitle()))
            DestroyMenu(languages);
    }
    AppendMenuW(menu, MF_STRING, 2, ui::help());
    AppendMenuW(menu, MF_STRING, update, win::updates::menuLabel().c_str());
    AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    AppendMenuW(menu, MF_STRING, 3, ui::exit());
    SetMenuDefaultItem(menu, 1, FALSE);
    SetForegroundWindow(hwnd);
    POINT pt{};
    GetCursorPos(&pt);
    int choice = TrackPopupMenu(menu, TPM_RETURNCMD | TPM_RIGHTBUTTON | TPM_BOTTOMALIGN,
                                pt.x, pt.y, 0, hwnd, nullptr);
    PostMessageW(hwnd, WM_NULL, 0, 0);
    DestroyMenu(menu);
    if (choice == 1) SetTimer(hwnd, trayDelay, 120, nullptr);
    if (choice == 2) help(hwnd);
    if (choice == 3) DestroyWindow(hwnd);
    if (choice == update) win::updates::checkOrCancel(hwnd, tray);
    if (choice >= firstLanguage && choice < firstLanguage + languageCount) {
        if (ui::setLanguagePreference(ui::languageOptions[choice - firstLanguage])) {
            updateTrayTip();
            if (!Shell_NotifyIconW(NIM_MODIFY, &tray)) addTray(hwnd);
        } else {
            dialogOpen = true;
            MessageBoxW(hwnd, ui::languageError(), L"SnapShade", MB_ICONWARNING);
            dialogOpen = false;
        }
    }
}

LRESULT CALLBACK messages(HWND hwnd, UINT message, WPARAM w, LPARAM l) {
    if (message == WM_DESTROY) {
        if (editor && editor->recording()) editor->stop();
        win::updates::cancel();
        UnregisterHotKey(hwnd, hotkeyId);
        Shell_NotifyIconW(NIM_DELETE, &tray);
        PostQuitMessage(0);
        return 0;
    }
    if (!editor) return DefWindowProcW(hwnd, message, w, l);
    if (message == taskbarCreated && message != 0) {
        addTray(hwnd);
        return 0;
    }
    switch (message) {
    case trayClick:
        if (dialogOpen || editor->active()) return 0;
        if (LOWORD(l) == WM_CONTEXTMENU) {
            dialogOpen = true;
            trayMenu(hwnd);
            dialogOpen = false;
        }
        else if (LOWORD(l) == NIN_SELECT || LOWORD(l) == NIN_KEYSELECT)
            SetTimer(hwnd, trayDelay, 120, nullptr);
        return 0;
    case win::Editor::scrollEnd:
        if (editor->recording()) editor->finishRecording(w != 0);
        else editor->finishScroll(w != 0);
        return 0;
    case WM_TIMER:
        if (w == win::Editor::recordTimer) { editor->tickRecording(); return 0; }
        if (w == win::Editor::scrollTimer) { editor->tickScroll(); return 0; }
        if (w == win::updates::timer) {
            // A modal prompt would steal focus and cancel an active capture.
            if (!dialogOpen && !editor->active()) {
                dialogOpen = true;
                win::updates::poll(hwnd);
                dialogOpen = false;
            }
            return 0;
        }
        if (w != trayDelay) return 0;
        KillTimer(hwnd, trayDelay);
        [[fallthrough]];
    case capture:
    case WM_HOTKEY:
        if (editor->recording()) { editor->finishRecording(true); return 0; }
        if (editor->scrolling()) { editor->finishScroll(true); return 0; }
        if (!dialogOpen && !editor->active()) editor->start();
        return 0;
    case win::recognitionFinished:
        editor->finishDetection();
        return 0;
    case WM_CLOSE:
        if (editor->active()) editor->stop();
        return 0;
    case WM_DISPLAYCHANGE:
        if (editor->active()) editor->stop();
        return 0;
    case WM_ERASEBKGND:
        return 1;
    case WM_PAINT: {
        PAINTSTRUCT ps;
        auto dc = BeginPaint(hwnd, &ps);
        if (editor->active()) editor->paint(dc);
        EndPaint(hwnd, &ps);
        return 0;
    }
    }
    if (editor->active() && !editor->busy()) {
        POINT pt{GET_X_LPARAM(l), GET_Y_LPARAM(l)};
        switch (message) {
        case WM_SETCURSOR:
            GetCursorPos(&pt);
            ScreenToClient(hwnd, &pt);
            SetCursor(LoadCursorW(nullptr, editor->cursorName(pt)));
            return TRUE;
        case WM_ACTIVATEAPP:
            if (!w) editor->stop();
            return 0;
        case WM_MOUSEMOVE: {
            TRACKMOUSEEVENT track{sizeof(TRACKMOUSEEVENT), TME_LEAVE, hwnd, 0};
            TrackMouseEvent(&track);
            editor->move(pt);
            return 0;
        }
        case WM_MOUSELEAVE: editor->leave(); return 0;
        case WM_LBUTTONDOWN: editor->press(pt); return 0;
        case WM_LBUTTONUP: editor->release(pt); return 0;
        case WM_RBUTTONUP:
            editor->rightClick(pt);
            if (editor->active()) SetCursor(LoadCursorW(nullptr, editor->cursorName(pt)));
            return 0;
        case WM_CAPTURECHANGED: editor->cancelDrag(); return 0;
        case WM_KEYDOWN: editor->key(w); return 0;
        }
    }
    return DefWindowProcW(hwnd, message, w, l);
}
} // namespace

int WINAPI wWinMain(HINSTANCE instance, HINSTANCE, PWSTR, int) {
    if (HWND previous = FindWindowW(appClass, nullptr)) {
        PostMessageW(previous, capture, 0, 0);
        return 0;
    }
    SetDefaultDllDirectories(LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (FAILED(CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED))) return 1;
    WNDCLASSW wc{};
    wc.lpfnWndProc = messages;
    wc.hInstance = instance;
    // Both sizes come from the same embedded icon as Explorer and the installer.
    wc.hIcon = LoadIconW(instance, MAKEINTRESOURCEW(1));
    tray.hIcon = static_cast<HICON>(LoadImageW(instance, MAKEINTRESOURCEW(1), IMAGE_ICON,
        GetSystemMetrics(SM_CXSMICON), GetSystemMetrics(SM_CYSMICON), 0));
    if (!tray.hIcon) tray.hIcon = wc.hIcon;
    wc.hCursor = LoadCursorW(nullptr, IDC_CROSS);
    wc.lpszClassName = appClass;
    if (!RegisterClassW(&wc)) return 1;
    HWND hwnd = CreateWindowExW(WS_EX_TOOLWINDOW, appClass, L"SnapShade", WS_POPUP,
                                 0,0,0,0, nullptr, nullptr, instance, nullptr);
    if (!hwnd) return 1;
    editor = std::make_unique<win::Editor>(hwnd);
    if (RegisterHotKey(hwnd, hotkeyId, MOD_ALT | MOD_NOREPEAT, 'A')) shortcut = L"Alt + A";
    else if (RegisterHotKey(hwnd, hotkeyId, MOD_ALT | MOD_SHIFT | MOD_NOREPEAT, 'A'))
        shortcut = L"Alt + Shift + A";
    addTray(hwnd);
    help(hwnd);
    MSG message;
    while (GetMessageW(&message, nullptr, 0, 0) > 0) {
        TranslateMessage(&message);
        DispatchMessageW(&message);
    }
    editor.reset();
    if (tray.hIcon && tray.hIcon != wc.hIcon) DestroyIcon(tray.hIcon);
    CoUninitialize();
    return 0;
}
