#include "../UiText.hpp"
#include <cassert>
#include <cwchar>
#include <string>

using namespace win::ui;

static_assert(languageFor(0x0804) == Language::Simplified);  // zh-CN
static_assert(languageFor(0x1004) == Language::Simplified);  // zh-SG
static_assert(languageFor(0x0404) == Language::Traditional); // zh-TW
static_assert(languageFor(0x0c04) == Language::Traditional); // zh-HK
static_assert(languageFor(0x1404) == Language::Traditional); // zh-MO
static_assert(languageFor(0x7c04) == Language::Traditional); // zh-Hant
static_assert(languageFor(0x0409) == Language::English);     // en-US
static_assert(languageFor(0x040c) == Language::English);     // unsupported
static_assert(languageFor(0) == Language::English);
static_assert(storedLanguage(0) == Language::System);
static_assert(storedLanguage(1) == Language::Simplified);
static_assert(storedLanguage(2) == Language::Traditional);
static_assert(storedLanguage(3) == Language::English);
static_assert(storedLanguage(4) == Language::System);
static_assert(storedLanguage(0xffffffff) == Language::System);
static_assert(languageFor(0x0404, storedLanguage(42)) == Language::Traditional);

// Exercise the same no-argument text lookups used by the tray and editor
// without linking Win32 or reading the user's preferences.
static Language display = Language::English;
Language win::ui::language() { return display; }

static void testLanguageMenu() {
    for (auto system : {0x0804, 0x0404, 0x0409, 0x0411}) {
        for (auto choice : languageOptions) {
            auto saved = storedLanguage(static_cast<std::uint32_t>(choice));
            assert(saved == choice);
            display = languageFor(system, saved);
            auto expected = choice == Language::System ? languageFor(system) : choice;
            assert(display == expected);
            assert(std::wstring(trayTip()) == trayTip(expected));
            assert(std::wstring(aim()) == aim(expected));
            assert(std::wstring(languageLabel(Language::Simplified, display)) == L"简体中文");
            assert(std::wstring(languageLabel(Language::Traditional, display)) == L"繁體中文");
            assert(std::wstring(languageLabel(Language::English, display)) == L"English");
        }
        display = languageFor(system, Language::System);
        assert(std::wstring(capture()) == capture(languageFor(system)));
    }
    assert(std::wstring(languageLabel(Language::System, Language::Simplified)) == L"跟随系统");
    assert(std::wstring(languageLabel(Language::System, Language::Traditional)) == L"跟隨系統");
    assert(std::wstring(languageLabel(Language::System, Language::English)) == L"Follow System");
}

int main() {
    testLanguageMenu();
    assert(std::wstring(capture(languageFor(0x0804))) == L"截取区域");
    assert(std::wstring(capture(languageFor(0x0c04))) == L"擷取範圍");
    assert(std::wstring(capture(languageFor(0x0411))) == L"Capture area");
    assert(std::wstring(checkUpdate(Language::English)) == L"Check for Updates…");
    assert(std::wstring(checkUpdate(Language::Simplified)) == L"检查更新…");
    assert(std::wstring(checkUpdate(Language::Traditional)) == L"檢查更新…");
    for (auto lang : {Language::English, Language::Simplified, Language::Traditional}) {
        for (auto message : {checking, cancelCheck, cancelDownload, canceling, upToDate, installUpdate,
                             portableUpdate, networkError, invalidUpdate, storeError, launchError})
            assert(*message(lang));
        for (const auto& button : buttons) assert(*button(lang));
        for (const auto& message : {recordName,recordTitle,recordDetails,recordStart,recordLive,
                                    recordStopping,recordSaving,recordFailed,recordSaveFailed,
                                    recordTruncated,gifSize,gifSizeDetails,saveGif})
            assert(*message(lang));
        assert(std::wstring(mp4File(lang)).find(L"*.mp4") != std::wstring::npos);
        assert(std::wstring(gifFile(lang)).find(L"*.gif") != std::wstring::npos);
        assert(std::wstring(recordDetails(lang)).find(L"60") != std::wstring::npos);
        assert(std::wstring(instructions(lang)).find(L"Ctrl + Z") != std::wstring::npos);
        assert(std::wstring(aim(lang)).find(L"Esc") != std::wstring::npos);
        auto window = lang == Language::English ? L"window" :
                      lang == Language::Traditional ? L"視窗" : L"窗口";
        assert(std::wstring(aimWindow(lang)).find(window) != std::wstring::npos);
        assert(std::wstring(instructions(lang)).find(window) != std::wstring::npos);
        auto filter = pngFilter(lang);
        assert(std::wstring(filter).find(L"*.png") != std::wstring::npos);
        auto pattern = filter + std::wcslen(filter) + 1;
        assert(std::wstring(pattern) == L"*.png");
        assert(pattern[std::wcslen(pattern) + 1] == L'\0');
    }
}
