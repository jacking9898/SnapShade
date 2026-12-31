#include "Platform.hpp"
#include "MovieMp4.hpp"
#include <mfapi.h>
#include <mfidl.h>
#include <mfreadwrite.h>
#include <wrl/client.h>
#include <cstring>
#include <stdexcept>

namespace win {
namespace {
using Microsoft::WRL::ComPtr;

void check(HRESULT status) {
    if (FAILED(status)) throw std::runtime_error("MP4");
}

// Media Foundation is optional on Windows N editions. Load it only when
// exporting MP4 so missing media components never prevent screenshots or GIF.
struct Module {
    HMODULE handle;
    explicit Module(const wchar_t* name)
        : handle(LoadLibraryExW(name,nullptr,LOAD_LIBRARY_SEARCH_SYSTEM32)) {
        if (!handle) throw std::runtime_error("Media Foundation");
    }
    ~Module() { FreeLibrary(handle); }

    template<typename T> T proc(const char* name) const {
        auto fn = GetProcAddress(handle,name);
        if (!fn) throw std::runtime_error("Media Foundation API");
        T result;
        static_assert(sizeof(fn) == sizeof(result));
        std::memcpy(&result, &fn, sizeof(result));
        return result;
    }
};

struct Foundation {
    Module platform{L"mfplat.dll"}, readWrite{L"mfreadwrite.dll"};
    decltype(&MFShutdown) shutdown = platform.proc<decltype(shutdown)>("MFShutdown");
    decltype(&MFCreateMemoryBuffer) buffer = platform.proc<decltype(buffer)>("MFCreateMemoryBuffer");
    decltype(&MFCreateSample) sample = platform.proc<decltype(sample)>("MFCreateSample");
    Foundation() { check(platform.proc<decltype(&MFStartup)>("MFStartup")(MF_VERSION,MFSTARTUP_FULL)); }
    ~Foundation() { shutdown(); }
};
} // namespace

struct MovieMp4::Writer {
    Foundation mf;
    ComPtr<IMFSinkWriter> writer;
    DWORD stream = 0;
    MovieSize inputSize, size;

    ComPtr<IMFMediaType> mediaType(REFGUID format) {
        ComPtr<IMFMediaType> type;
        check(mf.platform.proc<decltype(&MFCreateMediaType)>("MFCreateMediaType")(&type));
        check(type->SetGUID(MF_MT_MAJOR_TYPE,MFMediaType_Video));
        check(type->SetGUID(MF_MT_SUBTYPE,format));
        check(type->SetUINT32(MF_MT_INTERLACE_MODE,MFVideoInterlace_Progressive));
        check(MFSetAttributeSize(type.Get(),MF_MT_FRAME_SIZE,size.width,size.height));
        check(MFSetAttributeRatio(type.Get(),MF_MT_FRAME_RATE,10,1));
        check(MFSetAttributeRatio(type.Get(),MF_MT_PIXEL_ASPECT_RATIO,1,1));
        return type;
    }

    Writer(const wchar_t* file, MovieSize dimensions) : inputSize(dimensions), size(dimensions.mp4()) {
        ComPtr<IMFAttributes> settings;
        check(mf.platform.proc<decltype(&MFCreateAttributes)>("MFCreateAttributes")(&settings,1));
        // Keep Media Foundation's backpressure so decoded UHD frames cannot
        // pile up faster than the encoder accepts them.
        if (size.needsHevc()) check(settings->SetUINT32(MF_READWRITE_ENABLE_HARDWARE_TRANSFORMS,TRUE));
        auto create = mf.readWrite.proc<decltype(&MFCreateSinkWriterFromURL)>("MFCreateSinkWriterFromURL");
        check(create(file,nullptr,settings.Get(),&writer));
        auto output = mediaType(size.needsHevc() ? MFVideoFormat_HEVC : MFVideoFormat_H264);
        check(output->SetUINT32(MF_MT_AVG_BITRATE,std::clamp(size.width*size.height*4,400000,48000000)));
        check(writer->AddStream(output.Get(),&stream));
        auto input = mediaType(MFVideoFormat_NV12);
        check(input->SetUINT32(MF_MT_DEFAULT_STRIDE,size.width));
        check(writer->SetInputMediaType(stream,input.Get(),nullptr));
        check(writer->BeginWriting());
    }
};

MovieMp4::MovieMp4(const wchar_t* file, MovieSize size) : encoder(std::make_unique<Writer>(file,size)) {}
MovieMp4::~MovieMp4() = default;

void MovieMp4::add(const uint8_t* bgra, unsigned startMs, unsigned durationMs) {
    auto& e = *encoder;
    auto [w,h] = e.size;
    DWORD length = w*h*3/2;
    ComPtr<IMFMediaBuffer> buffer;
    check(e.mf.buffer(length,&buffer));
    BYTE* data = nullptr;
    check(buffer->Lock(&data,nullptr,nullptr));
    toNv12(bgra,e.inputSize.width,e.inputSize.height,data);
    check(buffer->Unlock());
    check(buffer->SetCurrentLength(length));
    ComPtr<IMFSample> sample;
    check(e.mf.sample(&sample));
    check(sample->AddBuffer(buffer.Get()));
    check(sample->SetSampleTime(startMs*10000LL));
    check(sample->SetSampleDuration(durationMs*10000LL));
    check(e.writer->WriteSample(e.stream,sample.Get()));
}

void MovieMp4::finish() { check(encoder->writer->Finalize()); }
} // namespace win
