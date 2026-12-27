#include "Update.hpp"
#include "UpdatePolicy.hpp"
#include "UiText.hpp"

#include <bcrypt.h>
#include <roapi.h>
#include <shlobj.h>
#include <windows.data.json.h>
#include <winhttp.h>
#include <wrl/client.h>
#include <wrl/wrappers/corewrappers.h>
#include <atomic>
#include <filesystem>
#include <future>

namespace win::updates {
namespace {
namespace fs = std::filesystem;
using namespace ABI::Windows::Data::Json;
using Microsoft::WRL::ComPtr;
using Microsoft::WRL::Wrappers::HString;
using Microsoft::WRL::Wrappers::HStringReference;
using Http = std::unique_ptr<void, decltype(&WinHttpCloseHandle)>;
using File = std::unique_ptr<void, decltype(&CloseHandle)>;
using Bytes = std::vector<unsigned char>;

enum class Status { Current, Ready, Network, Invalid, Storage, Canceled };
struct Result {
    Status status = Status::Network;
    Asset asset;
    bool installed = false;
    fs::path file;
};

std::atomic<bool> canceled{false};
std::atomic<int> percent{-1};
std::future<Result> pending;

void require(bool ok, Status error = Status::Invalid) {
    if (!ok) throw error;
}

void checkCanceled() {
    require(!canceled, Status::Canceled);
}

Bytes fetch(HINTERNET session, const std::wstring& url, unsigned expected, bool allowCDN) {
    checkCanceled();
    const auto slash = url.find(L'/', 8); // Fixed HTTPS origin or trustedDelivery().
    auto domain = url.substr(8, slash - 8);
    Http connection(WinHttpConnect(session, domain.c_str(), INTERNET_DEFAULT_HTTPS_PORT, 0), WinHttpCloseHandle);
    require(connection != nullptr, Status::Network);
    Http request(WinHttpOpenRequest(connection.get(), L"GET", url.c_str() + slash, nullptr, nullptr,
                                   WINHTTP_DEFAULT_ACCEPT_TYPES, WINHTTP_FLAG_SECURE | WINHTTP_FLAG_ESCAPE_DISABLE),
                 WinHttpCloseHandle);
    DWORD flags = WINHTTP_DISABLE_REDIRECTS | WINHTTP_DISABLE_COOKIES | WINHTTP_DISABLE_AUTHENTICATION;
    require(request && WinHttpSetOption(request.get(), WINHTTP_OPTION_DISABLE_FEATURE, &flags, sizeof(flags)) &&
            WinHttpSendRequest(request.get(), WINHTTP_NO_ADDITIONAL_HEADERS, 0, nullptr, 0, 0, 0) &&
            WinHttpReceiveResponse(request.get(), nullptr), Status::Network);

    DWORD code = 0, size = sizeof(code);
    require(WinHttpQueryHeaders(request.get(), WINHTTP_QUERY_STATUS_CODE | WINHTTP_QUERY_FLAG_NUMBER,
                                nullptr, &code, &size, nullptr), Status::Network);
    if (allowCDN && (code == 301 || code == 302 || code == 303 || code == 307 || code == 308)) {
        wchar_t location[8192];
        size = sizeof(location);
        require(WinHttpQueryHeaders(request.get(), WINHTTP_QUERY_LOCATION, nullptr, location, &size, nullptr));
        std::wstring redirect(location, size / sizeof(wchar_t));
        require(trustedDelivery(redirect));
        return fetch(session, redirect, expected, false);
    }
    require(code == 200, Status::Network);
    Bytes bytes((expected ? expected : 1024 * 1024) + 1);
    unsigned used = 0;
    while (true) {
        checkCanceled();
        DWORD count = 0;
        auto want = std::min<size_t>(bytes.size() - used, 64 * 1024);
        require(WinHttpReadData(request.get(), bytes.data() + used, want, &count), Status::Network);
        if (!count) break;
        used += count;
        require(used < bytes.size());
        if (expected) percent = static_cast<int>(used * 100ULL / expected);
    }
    require(used && (!expected || used == expected));
    bytes.resize(used);
    return bytes;
}

std::wstring field(IJsonObject* object, const wchar_t* name) {
    HString text;
    require(SUCCEEDED(object->GetNamedString(HStringReference(name).Get(), text.GetAddressOf())));
    unsigned length;
    auto raw = text.GetRawBuffer(&length);
    return {raw, length};
}

std::optional<Asset> selectAsset(const Bytes& bytes, bool installed) {
    auto data = reinterpret_cast<const char*>(bytes.data());
    std::wstring json(bytes.size(), L'\0');
    int size = MultiByteToWideChar(CP_UTF8, MB_ERR_INVALID_CHARS, data, bytes.size(), json.data(), json.size());
    require(size > 0);
    json.resize(size);
    ComPtr<IJsonValueStatics> parser;
    ComPtr<IJsonValue> value;
    ComPtr<IJsonObject> release;
    require(SUCCEEDED(RoGetActivationFactory(HStringReference(RuntimeClass_Windows_Data_Json_JsonValue).Get(),
                                             IID_PPV_ARGS(&parser))) &&
            SUCCEEDED(parser->Parse(HStringReference(json.c_str(), size).Get(), &value)) &&
            SUCCEEDED(value->GetObject(&release)));
    boolean draft, prerelease;
    require(SUCCEEDED(release->GetNamedBoolean(HStringReference(L"draft").Get(), &draft)) &&
            SUCCEEDED(release->GetNamedBoolean(HStringReference(L"prerelease").Get(), &prerelease)));
    if (draft || prerelease) return {};
    auto tag = field(release.Get(), L"tag_name");
    require(!tag.empty() && tag.front() == L'v');
    auto version = tag.substr(1);
    auto remote = parseVersion(version), local = parseVersion(currentVersion);
    require(remote && local);
    if (*remote <= *local) return {};

    Asset wanted = expectedAsset(version, installed);
    ComPtr<IJsonArray> assets;
    ComPtr<ABI::Windows::Foundation::Collections::IVector<IJsonValue*>> list;
    unsigned count = 0;
    require(SUCCEEDED(release->GetNamedArray(HStringReference(L"assets").Get(), &assets)) &&
            SUCCEEDED(assets.As(&list)) && SUCCEEDED(list->get_Size(&count)));
    for (unsigned i = 0; i < count; ++i) {
        ComPtr<IJsonObject> item;
        require(SUCCEEDED(assets->GetObjectAt(i, &item)));
        if (field(item.Get(), L"name") != wanted.name) continue;
        double length = 0;
        require(SUCCEEDED(item->GetNamedNumber(HStringReference(L"size").Get(), &length)) &&
                acceptDetails(wanted, field(item.Get(), L"state"), field(item.Get(), L"browser_download_url"),
                              field(item.Get(), L"digest"), length));
    }
    require(wanted.bytes != 0);
    return wanted;
}

bool verified(Bytes& bytes, const Asset& asset) {
    unsigned char hash[32];
    if (bytes.size() != asset.bytes || BCryptHash(BCRYPT_SHA256_ALG_HANDLE, nullptr, 0, bytes.data(),
                                                 bytes.size(), hash, sizeof(hash)) < 0) return false;
    constexpr wchar_t digits[] = L"0123456789abcdef";
    std::wstring digest = L"sha256:";
    for (auto byte : hash) {
        digest += digits[byte >> 4];
        digest += digits[byte & 15];
    }
    return digest == asset.digest;
}

fs::path folder(REFKNOWNFOLDERID id) {
    PWSTR raw = nullptr;
    require(SUCCEEDED(SHGetKnownFolderPath(id, 0, nullptr, &raw)), Status::Storage);
    std::unique_ptr<wchar_t, decltype(&CoTaskMemFree)> path(raw, CoTaskMemFree);
    return path.get();
}

bool installedCopy() {
    auto dir = folder(FOLDERID_LocalAppData) / L"Programs" / L"SnapShade";
    wchar_t exe[32768], registered[32768];
    DWORD length = GetModuleFileNameW(nullptr, exe, ARRAYSIZE(exe)), size = sizeof(registered);
    return length && length < ARRAYSIZE(exe) && !_wcsicmp(exe, (dir / L"SnapShade.exe").c_str()) &&
           RegGetValueW(HKEY_CURRENT_USER, L"Software\\Microsoft\\Windows\\CurrentVersion\\Uninstall\\SnapShade",
                        L"InstallLocation", RRF_RT_REG_SZ, nullptr, registered, &size) == ERROR_SUCCESS &&
           !_wcsicmp(registered, dir.c_str());
}

// Never overwrite an earlier download. Keep the system's attachment security
// checks and provenance for both the setup executable and the portable ZIP.
fs::path save(const Asset& asset, const Bytes& bytes) {
    auto downloads = folder(FOLDERID_Downloads);
    fs::path dir;
    for (int n = 0; ; ++n) {
        dir = downloads / (L"SnapShade-" + asset.version + (n ? L" (" + std::to_wstring(n) + L")" : L""));
        if (CreateDirectoryW(dir.c_str(), nullptr)) break;
        require(GetLastError() == ERROR_ALREADY_EXISTS && n < 99, Status::Storage);
    }
    auto path = dir / asset.name;
    HANDLE target = CreateFileW(path.c_str(), GENERIC_WRITE, 0, nullptr, CREATE_NEW, FILE_ATTRIBUTE_NORMAL, nullptr);
    if (target == INVALID_HANDLE_VALUE) {
        RemoveDirectoryW(dir.c_str());
        throw Status::Storage;
    }
    try {
        File file(target, CloseHandle);
        DWORD count = 0;
        require(WriteFile(file.get(), bytes.data(), bytes.size(), &count, nullptr) && count == bytes.size(),
                Status::Storage);
        file.reset();
        ComPtr<IAttachmentExecute> security;
        require(SUCCEEDED(CoCreateInstance(CLSID_AttachmentServices, nullptr, CLSCTX_INPROC_SERVER,
                                           IID_PPV_ARGS(&security))) &&
                SUCCEEDED(security->SetLocalPath(path.c_str())) && SUCCEEDED(security->SetSource(asset.url.c_str())) &&
                security->Save() == S_OK, Status::Storage);
        checkCanceled();
    } catch (...) {
        DeleteFileW(path.c_str());
        RemoveDirectoryW(dir.c_str());
        throw;
    }
    return path;
}

Result run() {
    Result result;
    if (FAILED(RoInitialize(RO_INIT_MULTITHREADED))) {
        result.status = Status::Invalid;
        return result;
    }
    try {
        Http session(WinHttpOpen(L"SnapShade-Updater", WINHTTP_ACCESS_TYPE_AUTOMATIC_PROXY,
                                 nullptr, nullptr, 0), WinHttpCloseHandle);
        require(session && WinHttpSetTimeouts(session.get(), 8000, 8000, 10000, 15000), Status::Network);
        result.installed = installedCopy();
        auto asset = selectAsset(fetch(session.get(), latest, 0, false), result.installed);
        if (asset) {
            result.asset = *asset;
            percent = 0;
            auto bytes = fetch(session.get(), asset->url, asset->bytes, true);
            require(verified(bytes, *asset));
            checkCanceled();
            result.file = save(*asset, bytes);
            result.status = Status::Ready;
        } else {
            result.status = Status::Current;
        }
    } catch (Status status) {
        result.status = status;
    } catch (...) {
        result.status = Status::Storage;
    }
    RoUninitialize();
    return result;
}

// Verification also covers changes made while the confirmation was open.
// Keep the file read-locked until the shell has handled the launch.
bool launch(HWND owner, const Result& result) {
    HANDLE target = CreateFileW(result.file.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING,
                                FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (target == INVALID_HANDLE_VALUE) return false;
    File file(target, CloseHandle);
    LARGE_INTEGER length{};
    if (!GetFileSizeEx(file.get(), &length) || length.QuadPart != result.asset.bytes) return false;
    Bytes bytes(result.asset.bytes);
    DWORD count = 0;
    if (!ReadFile(file.get(), bytes.data(), bytes.size(), &count, nullptr) ||
        count != bytes.size() || !verified(bytes, result.asset)) return false;

    SHELLEXECUTEINFOW info{};
    info.cbSize = sizeof(info);
    info.fMask = SEE_MASK_NOASYNC;
    info.hwnd = owner;
    info.lpFile = result.file.c_str();
    info.lpParameters = L"/UPDATE";
    info.nShow = SW_SHOWNORMAL;
    return ShellExecuteExW(&info);
}

void present(HWND owner, const Result& result) {
    if (result.status == Status::Current) {
        auto text = std::wstring(L"SnapShade ") + currentVersion + L"\n\n" + ui::upToDate();
        MessageBoxW(owner, text.c_str(), L"SnapShade", MB_ICONINFORMATION);
    } else if (result.status == Status::Ready) {
        auto text = L"SnapShade " + result.asset.version + L"\n\n" +
                    (result.installed ? ui::installUpdate() : ui::portableUpdate()) + L"\n\n" + result.file.wstring();
        if (result.installed) {
            if (MessageBoxW(owner, text.c_str(), L"SnapShade", MB_ICONQUESTION | MB_YESNO | MB_DEFBUTTON2) == IDYES) {
                if (launch(owner, result)) DestroyWindow(owner);
                else MessageBoxW(owner, ui::launchError(), L"SnapShade", MB_ICONWARNING);
            }
        } else {
            MessageBoxW(owner, text.c_str(), L"SnapShade", MB_ICONINFORMATION);
            if (auto item = ILCreateFromPathW(result.file.c_str())) {
                SHOpenFolderAndSelectItems(item, 0, nullptr, 0);
                CoTaskMemFree(item);
            }
        }
    } else if (result.status != Status::Canceled) {
        auto text = result.status == Status::Storage ? ui::storeError() :
                    result.status == Status::Invalid ? ui::invalidUpdate() : ui::networkError();
        MessageBoxW(owner, text, L"SnapShade", MB_ICONWARNING);
    }
}
} // namespace

std::wstring menuLabel() {
    if (!pending.valid()) return ui::checkUpdate();
    if (canceled) return ui::canceling();
    int progress = percent;
    if (progress < 0) return ui::cancelCheck();
    return std::wstring(ui::cancelDownload()) + L" (" + std::to_wstring(progress) + L"%)";
}

void cancel() { canceled = true; }

void checkOrCancel(HWND owner, const NOTIFYICONDATAW& tray) {
    if (pending.valid()) {
        cancel();
        return;
    }
    canceled = false;
    percent = -1;
    try {
        require(SetTimer(owner, timer, 250, nullptr) != 0, Status::Network);
        pending = std::async(std::launch::async, run);
        auto notice = tray;
        notice.uFlags = NIF_INFO;
        notice.dwInfoFlags = NIIF_INFO | NIIF_NOSOUND;
        wcscpy_s(notice.szInfoTitle, L"SnapShade");
        wcscpy_s(notice.szInfo, ui::checking());
        Shell_NotifyIconW(NIM_MODIFY, &notice);
    } catch (...) {
        KillTimer(owner, timer);
        MessageBoxW(owner, ui::networkError(), L"SnapShade", MB_ICONWARNING);
    }
}

void poll(HWND owner) {
    if (!pending.valid() || pending.wait_for(std::chrono::seconds(0)) != std::future_status::ready) return;
    KillTimer(owner, timer);
    try {
        auto result = pending.get();
        if (!canceled) present(owner, result);
    } catch (...) {
        MessageBoxW(owner, ui::storeError(), L"SnapShade", MB_ICONWARNING);
    }
}
} // namespace win::updates
