#include "Qr.hpp"
#include <cstdlib>
#include <iostream>

namespace {
constexpr int width = 630, height = 400, stride = 4 * width + 20;
std::vector<uint8_t> data(height * stride);
void marker(int x, int y, int unit) {
    for (int j = 0; j < 7 * unit; ++j) {
        for (int i = 0; i < 7 * unit; ++i) {
            int dx = std::abs(i / unit - 3), dy = std::abs(j / unit - 3);
            int pos = (y + j) * stride + 4 * (x + i);
            for (int c = 0; c < 3; ++c) data[pos + c] = std::max(dx, dy) == 2 ? 255 : 0;
        }
    }
}
auto detect() { return snap::findQR(data.data(), width, height, stride); }
} // namespace

int main() {
    for (int u : {1, 2, 3, 4, 5, 8, 12}) {
        std::fill(data.begin(), data.end(), 255);
        int x = u % 2, y = 105;
        if (!detect().empty()) return 1;
        marker(x, y, u);
        marker(x + 14 * u, y, u);
        marker(x + 24 * u, y + 9 * u, u);
        if (!detect().empty()) return 2;
        marker(x, y + 14 * u, u);
        for (int inverted = 0; inverted <= 1; ++inverted) {
            auto boxes = detect();
            if (boxes.size() != 1) return 3;
            auto b = boxes[0];
            if (b.x < 0 || b.y < 0 || b.x > x || b.y > y ||
                b.x + b.w < x + 21 * u || b.y + b.h < y + 21 * u ||
                b.x + b.w > width || b.y + b.h > height) return 4;
            for (auto& pixel : data) pixel ^= 255;
        }
    }
    if (!snap::findQR(nullptr, 0, 0, 0).empty()) return 5;
    std::cout << "QR marker geometry, scale, polarity and clipping passed\n";
}
