#include "../UpdatePolicy.hpp"
#include <cassert>

using namespace win::updates;

int main() {
    assert(parseVersion(currentVersion));
    assert(parseVersion(L"0.1.10") > parseVersion(L"0.1.9"));
    assert(parseVersion(L"2.0.0") > parseVersion(L"1.99.99"));
    assert(parseVersion(L"0.1.12") == (Version{0, 1, 12}));
    assert(parseVersion(L"65535.65535.65535"));
    for (auto bad : {L"", L"v1.2.3", L"01.2.3", L"1.-2.3", L"1.2.3 ", L"1.2.3-rc1", L"0.1.2.3",
                     L"1..3", L"1.2", L"1.2.", L"1.2.65536", L"1.2.3/x", L"1.2.3\\a"})
        assert(!parseVersion(bad));

    auto setup = expectedAsset(L"0.1.12", true);
    auto zip = expectedAsset(L"0.1.12", false);
    assert(setup.name == L"SnapShade-0.1.12-win-x64-setup.exe");
    assert(zip.name == L"SnapShade-0.1.12-win-x64.zip");
    assert(setup.url == L"https://github.com/jacking9898/SnapShade/releases/download/v0.1.12/SnapShade-0.1.12-win-x64-setup.exe");
    const std::wstring hash = L"sha256:f318c6b82495ba708060c44de36bae39af76bb635c5e43e20a475f1d8f7dbc1a";
    assert(!acceptDetails(setup, L"uploaded", zip.url, hash, 10323589));
    assert(!acceptDetails(setup, L"uploaded", setup.url + L"?x", hash, 10323589));
    assert(!acceptDetails(setup, L"open", setup.url, hash, 10323589));
    for (double bad : {-1., 0., .5, 1.2, maxAssetBytes + 1.})
        assert(!acceptDetails(setup, L"uploaded", setup.url, hash, bad));
    for (const auto& bad : {hash + L"0", hash.substr(1), hash.substr(0, 70) + L"q"})
        assert(!acceptDetails(setup, L"uploaded", setup.url, bad, 10323589));
    assert(acceptDetails(setup, L"uploaded", setup.url, hash, 10323589));
    assert(setup.bytes == 10323589 && setup.digest == hash);
    assert(!acceptDetails(setup, L"uploaded", setup.url, hash, 10323589)); // duplicate

    assert(trustedDelivery(L"https://release-assets.githubusercontent.com/asset?foo=1&bar=%3F"));
    assert(trustedDelivery(L"https://objects.githubusercontent.com/asset"));
    for (auto bad : {L"http://release-assets.githubusercontent.com/file", L"https://github.com/file",
                     L"https://objects.githubusercontent.com.invalid/file", L"https://user@objects.githubusercontent.com/file",
                     L"https://objects.githubusercontent.com:444/file", L"https://objects.githubusercontent.com/file#url",
                     L"https://objects.githubusercontent.com/\n", L"https://objects.githubusercontent.com/x\\y"})
        assert(!trustedDelivery(bad));
}
