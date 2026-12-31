#include "Movie.hpp"
#include "MovieMp4.hpp"
#include "Recording.hpp"
#include "Gif.hpp"
#include <wincodec.h>
#include <wrl/client.h>
#include <chrono>
#include <cstring>
#include <filesystem>
#include <fstream>
#include <stdexcept>
#include <thread>

namespace win {
namespace {
namespace fs = std::filesystem;
using Microsoft::WRL::ComPtr;
constexpr unsigned maxMs = 60000;
constexpr unsigned intervalMs = 100;

void require(bool ok) {
    if (!ok) throw std::runtime_error("recording");
}

struct Apartment {
    Apartment() { require(SUCCEEDED(CoInitializeEx(nullptr,COINIT_MULTITHREADED))); }
    ~Apartment() { CoUninitialize(); }
};

std::wstring uniqueName() {
    GUID id{};
    wchar_t name[40];
    require(SUCCEEDED(CoCreateGuid(&id)) && StringFromGUID2(id,name,ARRAYSIZE(name)));
    return std::wstring(L"SnapShade-") + name;
}

// Spool only PNGs made from already-redacted pixels. The handle is never
// shared and the OS removes the file when the handle or process closes.
struct Png {
    ComPtr<IWICImagingFactory> wic;

    Png() {
        require(SUCCEEDED(CoCreateInstance(CLSID_WICImagingFactory,nullptr,CLSCTX_INPROC_SERVER,
                                           IID_PPV_ARGS(wic.GetAddressOf()))));
    }

    DWORD store(HANDLE file, const Surface& image, uint64_t cached, const fs::path& folder) {
        ComPtr<IStream> stream;
        ComPtr<IWICBitmapEncoder> encoder;
        ComPtr<IWICBitmapFrameEncode> frame;
        auto format = GUID_WICPixelFormat32bppBGRA;
        require(SUCCEEDED(CreateStreamOnHGlobal(nullptr,TRUE,&stream)) &&
            SUCCEEDED(wic->CreateEncoder(GUID_ContainerFormatPng,nullptr,&encoder)) &&
            SUCCEEDED(encoder->Initialize(stream.Get(),WICBitmapEncoderNoCache)) &&
            SUCCEEDED(encoder->CreateNewFrame(&frame,nullptr)) && SUCCEEDED(frame->Initialize(nullptr)) &&
            SUCCEEDED(frame->SetSize(image.width,image.height)) && SUCCEEDED(frame->SetPixelFormat(&format)) &&
            format == GUID_WICPixelFormat32bppBGRA &&
            SUCCEEDED(frame->WritePixels(image.height,image.width*4,image.width*image.height*4,image.pixels)) &&
            SUCCEEDED(frame->Commit()) && SUCCEEDED(encoder->Commit()));
        STATSTG stat{};
        HGLOBAL block{};
        // A high-entropy native 4K PNG can exceed the old 16 MiB frame cap.
        MovieSize source{image.width,image.height};
        ULARGE_INTEGER available{};
        require(SUCCEEDED(stream->Stat(&stat,STATFLAG_NONAME)) && stat.cbSize.QuadPart > 0 &&
                stat.cbSize.QuadPart <= uint64_t(image.width)*image.height*5 + 65536 &&
                SUCCEEDED(GetHGlobalFromStream(stream.Get(),&block)) &&
                GetDiskFreeSpaceExW(folder.c_str(),&available,nullptr,nullptr));
        if (!fitsMovieCache(source.cacheLimit(),cached,stat.cbSize.QuadPart,available.QuadPart)) return 0;
        auto bytes = GlobalLock(block);
        require(bytes != nullptr);
        DWORD written = 0;
        bool ok = WriteFile(file,bytes,stat.cbSize.LowPart,&written,nullptr);
        DWORD error = ok ? ERROR_SUCCESS : GetLastError();
        GlobalUnlock(block);
        if (error == ERROR_DISK_FULL || error == ERROR_HANDLE_DISK_FULL ||
            (ok && written != stat.cbSize.LowPart)) return 0;
        require(ok);
        return written;
    }

    void read(HANDLE file, DWORD bytes, Surface& image) {
        std::vector<BYTE> data(bytes);
        DWORD n = 0;
        ComPtr<IWICStream> stream;
        ComPtr<IWICBitmapDecoder> decoder;
        ComPtr<IWICBitmapFrameDecode> frame;
        ComPtr<IWICFormatConverter> converter;
        require(ReadFile(file,data.data(),bytes,&n,nullptr) && n == bytes &&
            SUCCEEDED(wic->CreateStream(&stream)) && SUCCEEDED(stream->InitializeFromMemory(data.data(),n)) &&
            SUCCEEDED(wic->CreateDecoderFromStream(stream.Get(),nullptr,WICDecodeMetadataCacheOnDemand,&decoder)) &&
            SUCCEEDED(decoder->GetFrame(0,&frame)) && SUCCEEDED(wic->CreateFormatConverter(&converter)) &&
            SUCCEEDED(converter->Initialize(frame.Get(),GUID_WICPixelFormat32bppBGRA,
                WICBitmapDitherTypeNone,nullptr,0,WICBitmapPaletteTypeCustom)) &&
            SUCCEEDED(converter->CopyPixels(nullptr,image.width*4,image.width*image.height*4,image.pixels)));
    }
};

void scale(Surface& target, HDC source, RECT r) {
    if (r.right-r.left == target.width && r.bottom-r.top == target.height) {
        require(BitBlt(target.dc,0,0,target.width,target.height,source,r.left,r.top,SRCCOPY));
    } else {
        require(SetStretchBltMode(target.dc,HALFTONE) && SetBrushOrgEx(target.dc,0,0,nullptr) &&
            StretchBlt(target.dc,0,0,target.width,target.height,source,r.left,r.top,
                       r.right-r.left,r.bottom-r.top,SRCCOPY));
    }
    require(GdiFlush());
}

void capture(Surface& target, RECT desktop, HWND bar, UINT dpi) {
    RECT r{}, overlap{};
    DWORD affinity = WDA_NONE;
    require(IsWindowVisible(bar) && GetDpiForWindow(bar) == dpi && GetWindowRect(bar,&r));
    if (IntersectRect(&overlap,&desktop,&r))
        require(GetWindowDisplayAffinity(bar,&affinity) && affinity == WDA_EXCLUDEFROMCAPTURE);
    HDC screen = GetDC(nullptr);
    require(screen != nullptr);
    try { scale(target,screen,desktop); }
    catch (...) { ReleaseDC(nullptr,screen); throw; }
    ReleaseDC(nullptr,screen);
}
} // namespace

Movie::~Movie() {
    stop(true);
    if (task.valid()) task.wait();
    if (spool != INVALID_HANDLE_VALUE) CloseHandle(spool);
}

void Movie::start(HWND bar, const Surface& frozen, RECT area, RECT desktop, const std::vector<Mask>& masks) {
    const snap::Rect crop{int(area.left),int(area.top),int(area.right-area.left),int(area.bottom-area.top)};
    require(desktop.right-desktop.left == crop.w && desktop.bottom-desktop.top == crop.h);
    size = {crop.w,crop.h};
    const auto scan = size.recognition();
    require(size.supported() && scan.width >= 16 && scan.height >= 16);
    Surface seed(scan.width,scan.height);
    scale(seed,frozen.dc,area);
    std::vector<snap::Rect> automatic, manual;
    for (auto& mask : masks) {
        if (!mask.enabled) continue;
        auto r = mask.area;
        auto box = scan.map(crop,{int(r.left),int(r.top),int(r.right-r.left),int(r.bottom-r.top)});
        if (box.w && box.h) (mask.manual ? manual : automatic).push_back(box);
    }
    snap::RecordingMasks tracking;
    tracking.seed(seed.pixels,scan.width,scan.height,scan.width*4,automatic,manual);
    auto dpi = GetDpiForWindow(bar);
    require(dpi != 0);
    task = std::async(std::launch::async,[this,bar,desktop,dpi,scan,tracking=std::move(tracking)]() mutable {
        Apartment com;
        Png codec;
        Surface image(size.width,size.height);
        std::unique_ptr<Surface> analysis;
        if (scan.width != size.width || scan.height != size.height)
            analysis = std::make_unique<Surface>(scan.width,scan.height);
        auto folder = fs::temp_directory_path();
        auto scratch = folder/uniqueName();
        spool = CreateFileW(scratch.c_str(),GENERIC_READ | GENERIC_WRITE,0,nullptr,CREATE_NEW,
                             FILE_FLAG_SEQUENTIAL_SCAN | FILE_FLAG_DELETE_ON_CLOSE,nullptr);
        require(spool != INVALID_HANDLE_VALUE);
        std::vector<uint8_t> previous(size_t(size.width)*size.height*4);
        uint64_t cached = 0;
        auto start = GetTickCount64();
        started = start;
        // There is no frame queue. Slow recognition reduces frame rate, never
        // the number of recognition passes per saved frame.
        while (!end) {
            auto now = GetTickCount64();
            if (now-start >= maxMs) break;
            // One native BitBlt. OCR and tracking see a downscaled copy of
            // that exact instant, then draw on the original before spooling.
            capture(image,desktop,bar,dpi);
            if (analysis) scale(*analysis,image.dc,{0,0,size.width,size.height});
            tracking.redact(analysis ? analysis->pixels : image.pixels,scan.width,scan.height,scan.width*4,
                            image.pixels,size.width,size.height,size.width*4);
            if (discard) return;
            // Repeated frames still pass through OCR. Store identical output
            // just once and hold it until the next different timestamp.
            if (samples.empty() || std::memcmp(previous.data(),image.pixels,previous.size())) {
                auto bytes = codec.store(spool,image,cached,folder);
                if (!bytes) {
                    // Only indexed, fully written frames can be exported.
                    require(!samples.empty());
                    hadLimit = true;
                    duration = std::clamp(unsigned(now-start),samples.back().time+1,maxMs);
                    return;
                }
                cached += bytes;
                samples.push_back({bytes,samples.empty() ? 0u : unsigned(now-start)});
                std::memcpy(previous.data(),image.pixels,previous.size());
                count = unsigned(samples.size());
            }
            auto spent = GetTickCount64()-now;
            if (spent < intervalMs) Sleep(DWORD(intervalMs-spent));
        }
        if (discard) return;
        require(!samples.empty());
        duration = std::clamp(elapsed(),samples.back().time+1,maxMs);
    });
}

void Movie::stop(bool cancel) {
    if (cancel) discard = true;
    ULONGLONG zero = 0;
    end.compare_exchange_strong(zero,GetTickCount64());
}

unsigned Movie::elapsed() const {
    auto start = started.load(), stop = end.load();
    if (!stop) stop = GetTickCount64();
    return start && stop >= start ? unsigned(std::min<ULONGLONG>(maxMs,stop-start)) : 0;
}

bool Movie::ready() const {
    return task.valid() && task.wait_for(std::chrono::seconds(0)) == std::future_status::ready;
}

bool Movie::succeeded() {
    try { task.get(); return !discard; }
    catch (...) { return false; }
}

void Movie::save(const std::wstring& target, int gifEdge) {
    require(!gifEdge || gifEdge == 960 || gifEdge == 1440 || gifEdge == 1920);
    saving = true;
    percent = 0;
    task = std::async(std::launch::async,[this,target,gifEdge] { encode(target,gifEdge); });
}

void Movie::encode(const std::wstring& target, int gifEdge) {
    Apartment com;
    Png codec;
    Surface image(size.width,size.height);
    bool gif = gifEdge != 0;
    MovieSize out = gif ? size.gif(gifEdge) : size;
    require(out.width && out.height);
    const auto tmp = fs::path(target).parent_path()/(uniqueName() + (gif ? L".gif" : L".mp4"));
    require(SetFilePointerEx(spool,{},nullptr,FILE_BEGIN));
    try {
        {
            std::ofstream stream;
            std::unique_ptr<snap::GifWriter> animation;
            std::unique_ptr<MovieMp4> video;
            std::unique_ptr<Surface> scaled;
            if (gif) {
                stream.exceptions(std::ios::failbit | std::ios::badbit);
                stream.open(tmp,std::ios::binary);
                animation = std::make_unique<snap::GifWriter>(stream,out.width,out.height);
                if (out.width != size.width || out.height != size.height)
                    scaled = std::make_unique<Surface>(out.width,out.height);
            } else video = std::make_unique<MovieMp4>(tmp.c_str(),out);
            for (size_t i=0; i<samples.size(); ++i) {
                require(!discard);
                codec.read(spool,samples[i].bytes,image);
                auto from = samples[i].time, to = i+1 < samples.size() ? samples[i+1].time : duration;
                if (gif) {
                    if (scaled) scale(*scaled,image.dc,{0,0,size.width,size.height});
                    animation->add(scaled ? scaled->pixels : image.pixels,out.width*4,
                                   std::max(1,int((to+5)/10)-int((from+5)/10)));
                } else video->add(image.pixels,from,to-from);
                percent = unsigned((i+1)*100/samples.size());
            }
            if (gif) { animation->finish(); stream.close(); }
            else video->finish();
        }
        require(!discard && MoveFileExW(tmp.c_str(),target.c_str(),MOVEFILE_REPLACE_EXISTING | MOVEFILE_WRITE_THROUGH));
    } catch (...) {
        DeleteFileW(tmp.c_str());
        throw;
    }
}
} // namespace win
