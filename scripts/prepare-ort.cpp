// Compile fixed ORT graphs with the same CPU runtime and optimization level as the app.
#include <onnxruntime_cxx_api.h>
#include <filesystem>
#include <iostream>

int main(int argc, char** argv) {
    if (argc != 3) return 2;
    namespace fs = std::filesystem;
    try {
        if (std::string(OrtGetApiBase()->GetVersionString()) != "1.24.4") {
            std::cerr << "Expected ONNX Runtime 1.24.4\n";
            return 1;
        }
        Ort::Env env(ORT_LOGGING_LEVEL_ERROR, "SnapShadeModels");
        env.DisableTelemetryEvents();
        const fs::path source(argv[1]), out(argv[2]);
        fs::create_directories(out);
        for (std::string name : {"det", "rec", "yunet"}) {
            const auto input = source / (name + ".onnx");
            const auto output = out / (name + ".ort");
            Ort::SessionOptions opts;
            opts.SetIntraOpNumThreads(1);
            opts.DisableCpuMemArena();
            opts.DisableMemPattern();
            opts.SetGraphOptimizationLevel(GraphOptimizationLevel::ORT_ENABLE_ALL);
            opts.AddConfigEntry("session.save_model_format", "ORT");
            opts.SetOptimizedModelFilePath(output.c_str());
            Ort::Session session(env, input.c_str(), opts);
            std::cout << name << " " << fs::file_size(input) << " -> " << fs::file_size(output) << '\n';
        }
        fs::copy_file(source / "dict.txt", out / "dict.txt", fs::copy_options::overwrite_existing);
    } catch (const std::exception& e) {
        std::cerr << e.what() << '\n';
        return 1;
    }
}
