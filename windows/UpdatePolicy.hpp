#pragma once

#include "Version.hpp"
#include <array>
#include <optional>
#include <string>
#include <string_view>

namespace win::updates {
inline constexpr wchar_t currentVersion[] = L"" SNAPSHADE_VERSION;
inline constexpr wchar_t latest[] = L"https://api.github.com/repos/jacking9898/SnapShade/releases/latest";
inline constexpr unsigned maxAssetBytes = 64 * 1024 * 1024;
using Version = std::array<unsigned, 3>;

// Only published stable X.Y.Z versions fit our Windows version resources.
inline std::optional<Version> parseVersion(std::wstring_view value) {
    Version parts{};
    for (unsigned i = 0; i < parts.size(); ++i) {
        if (i) {
            if (value.empty() || value.front() != L'.') return {};
            value.remove_prefix(1);
        }
        auto start = value;
        while (!value.empty() && value.front() >= L'0' && value.front() <= L'9') {
            parts[i] = parts[i] * 10 + (value.front() - L'0');
            if (parts[i] > 65535) return {};
            value.remove_prefix(1);
        }
        auto digits = start.size() - value.size();
        if (!digits || (digits != 1 && start.front() == L'0')) return {};
    }
    if (!value.empty()) return {};
    return parts;
}

struct Asset {
    std::wstring version, name, url, digest;
    unsigned bytes = 0;
};

inline Asset expectedAsset(const std::wstring& version, bool installed) {
    Asset asset{};
    asset.version = version;
    asset.name = L"SnapShade-" + version + (installed ? L"-win-x64-setup.exe" : L"-win-x64.zip");
    asset.url = L"https://github.com/jacking9898/SnapShade/releases/download/v" + version + L"/" + asset.name;
    return asset;
}

inline bool acceptDetails(Asset& wanted, std::wstring_view state, std::wstring_view url,
                          std::wstring_view digest, double size) {
    if (wanted.bytes || state != L"uploaded" || url != wanted.url ||
        !(size > 0 && size <= maxAssetBytes && size == static_cast<unsigned>(size)) ||
        digest.size() != 71 || digest.substr(0, 7) != L"sha256:" ||
        digest.find_first_not_of(L"0123456789abcdef", 7) != digest.npos) return false;
    wanted.digest = digest;
    wanted.bytes = static_cast<unsigned>(size);
    return true;
}

// Do not follow redirects for metadata. Only the exact, validated asset URL
// may redirect once to GitHub's HTTPS delivery hosts.
inline bool trustedDelivery(std::wstring_view url) {
    for (auto c : url)
        if (c <= L' ' || c > L'~' || c == L'\\' || c == L'#') return false;
    return url.rfind(L"https://release-assets.githubusercontent.com/", 0) == 0 ||
           url.rfind(L"https://objects.githubusercontent.com/", 0) == 0;
}
} // namespace win::updates
