// Compare raw tensor outputs before thresholding, region merging or OCR decoding.
// Use a separate process per dylib so the two ORT global API tables never mix.
#define ORT_API_MANUAL_INIT
#include "TensorAllocator.hpp"
#include <algorithm>
#include <cmath>
#include <cstring>
#include <dlfcn.h>
#include <filesystem>
#include <fstream>
#include <iostream>
#include <stdexcept>
#include <thread>
#include <vector>

namespace fs = std::filesystem;

static void loadRuntime(const char* path) {
    void* library = dlopen(path, RTLD_NOW | RTLD_LOCAL | RTLD_FIRST);
    if (!library) throw std::runtime_error(dlerror());
    void* symbol = dlsym(library, "OrtGetApiBase");
    Dl_info info{};
    if (!symbol || !dladdr(symbol, &info) || !fs::equivalent(path, info.dli_fname))
        throw std::runtime_error("Unexpected ONNX Runtime library");
    const auto* base = reinterpret_cast<decltype(&OrtGetApiBase)>(symbol)();
    const auto* api = base->GetApi(ORT_API_VERSION);
    if (!api) throw std::runtime_error("Incompatible ONNX Runtime API");
    Ort::InitApi(api);
    std::cerr << "ORT " << base->GetVersionString() << " " << fs::canonical(path) << '\n';
}

// Keep these settings in sync with the macOS branch of src/Engine.cpp.
static Ort::SessionOptions options(bool face) {
    int threads = face ? 1 : int(std::clamp(std::thread::hardware_concurrency()/2, 1u, 6u));
    Ort::SessionOptions opts;
    opts.DisableCpuMemArena();
    opts.DisableMemPattern();
    opts.AddConfigEntry("session.use_env_allocators", "1");
    if (threads > 1) opts.AddConfigEntry("session.dynamic_block_base", "4");
    opts.SetIntraOpNumThreads(threads);
    opts.AddConfigEntry("session.intra_op.allow_spinning", "1");
    opts.AddConfigEntry("session.force_spinning_stop", "1");
    opts.SetGraphOptimizationLevel(GraphOptimizationLevel::ORT_ENABLE_ALL);
    return opts;
}

struct Check {
    bool baseline;
    std::fstream file;
    size_t outputs = 0, elements = 0, different = 0;
    double maximum = 0;

    Check(bool write, const char* path) : baseline(write) {
        file.exceptions(std::ios::badbit | std::ios::failbit);
        file.open(path, std::ios::binary | (write ? std::ios::out : std::ios::in));
    }

    void compare(std::string label, const Ort::Value& value) {
        auto info = value.GetTensorTypeAndShapeInfo();
        if (info.GetElementType() != ONNX_TENSOR_ELEMENT_DATA_TYPE_FLOAT || !info.GetElementCount())
            throw std::runtime_error("Expected nonempty float output for " + label);
        for (auto dim : info.GetShape()) label += "/" + std::to_string(dim);
        const float* data = value.GetTensorData<float>();
        size_t count = info.GetElementCount();
        if (baseline) {
            file << label << '\n';
            file.write(reinterpret_cast<const char*>(data), count * sizeof(float));
            return;
        }
        std::string header;
        std::getline(file, header);
        if (label != header) throw std::runtime_error("Output mismatch: " + header + " vs " + label);
        std::vector<float> expected(count);
        file.read(reinterpret_cast<char*>(expected.data()), count * sizeof(float));
        size_t changed = 0;
        double delta = 0;
        for (size_t i = 0; i < count; ++i) {
            if (!std::isfinite(expected[i]) || !std::isfinite(data[i]))
                throw std::runtime_error("Nonfinite output for " + label);
            if (std::memcmp(&expected[i], data+i, sizeof(float))) {
                ++changed;
                delta = std::max(delta, std::abs(double(data[i]) - expected[i]));
            }
        }
        std::cout << label << " different=" << changed << "/" << count << " max_abs=" << delta << '\n';
        ++outputs;
        elements += count;
        different += changed;
        maximum = std::max(maximum, delta);
    }
};

struct Shape { int n, h, w; };

static void run(Ort::Env& env, Check& check, const fs::path& root, const std::string& name,
                std::initializer_list<Shape> inputs) {
    auto model = root / (name + (check.baseline ? ".onnx" : ".ort"));
    Ort::Session session(env, model.c_str(), options(name == "yunet"));
    auto names = session.GetOutputNames();
    if (session.GetInputCount() != 1 || names.empty()) throw std::runtime_error("Invalid model: " + name);
    std::vector<const char*> outputs;
    for (auto& s : names) outputs.push_back(s.c_str());
    auto input = session.GetInputNames().at(0);
    const char* in = input.c_str();
    auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
    for (auto [n,h,w] : inputs) {
        int64_t shape[] = {n, 3, h, w};
        std::vector<float> data(n*3*h*w);
        // Integer generator, with the same per-channel normalization as resize().
        uint32_t seed = 0x12345678;
        const float mean[] = {.485f, .456f, .406f}, sd[] = {.229f, .224f, .225f};
        for (size_t i = 0; i < data.size(); ++i) {
            seed = seed * 1664525u + 1013904223u;
            float pixel = float(seed >> 24);
            int c = i / (h*w) % 3;
            data[i] = name == "det" ? (pixel / 255.f - mean[c]) / sd[c]
                    : name == "rec" ? pixel / 127.5f - 1.f : pixel;
        }
        auto tensor = Ort::Value::CreateTensor<float>(memory, data.data(), data.size(), shape, 4);
        auto values = session.Run(Ort::RunOptions{nullptr}, &in, &tensor, 1, outputs.data(), outputs.size());
        auto label = name + " " + std::to_string(n) + "x3x" + std::to_string(h) + "x" + std::to_string(w);
        for (size_t i = 0; i < names.size(); ++i) check.compare(label + " " + names[i], values.at(i));
    }
}

int main(int argc, char** argv) {
    if (argc != 5 || (std::string(argv[1]) != "baseline" && std::string(argv[1]) != "candidate")) return 2;
    try {
        loadRuntime(argv[2]);
        Check check(std::string(argv[1]) == "baseline", argv[4]);
        snap::TensorAllocator storage;
        Ort::Env env(ORT_LOGGING_LEVEL_ERROR, "SnapShadeOutputs");
        env.DisableTelemetryEvents();
        env.RegisterAllocator(&storage);
        run(env, check, argv[3], "det", {{1,320,480}, {1,800,1280}, {1,992,1760}, {1,1792,1024}});
        run(env, check, argv[3], "rec", {{1,48,16}, {1,48,320}, {3,48,176}, {8,48,640}, {1,48,1536}});
        run(env, check, argv[3], "yunet", {{1,640,640}});
        if (!check.baseline) {
            if (check.file.peek() != EOF) throw std::runtime_error("Candidate is missing outputs");
            std::cout << "outputs=" << check.outputs << " elements=" << check.elements
                      << " bitwise_different=" << check.different << " max_abs=" << check.maximum << '\n';
        }
        check.file.close();
        return check.different ? 1 : 0;
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
