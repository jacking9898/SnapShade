#pragma once
#include "MovieGeometry.hpp"
#include <memory>

namespace win {
class MovieMp4 {
public:
    MovieMp4(const wchar_t* file, MovieSize size);
    ~MovieMp4();
    void add(const uint8_t* bgra, unsigned startMs, unsigned durationMs);
    void finish();
private:
    struct Writer;
    std::unique_ptr<Writer> encoder;
};
} // namespace win
