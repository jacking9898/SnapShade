#include "Qr.hpp"
#include <algorithm>
#include <cmath>

namespace snap {
namespace {
struct Finder {
    int x, y;
    double unit;
    bool dark;
};

struct Image {
    const uint8_t* data;
    int width, height, stride;
    bool dark(int x, int y) const {
        const auto* p = data + static_cast<std::size_t>(y) * stride + 4 * x;
        return p[0] + 2 * p[1] + p[2] < 512;
    }
};

// A finder consists of nested squares with a 1:1:3:1:1 centre line.
double module(const int* runs) {
    int total = runs[0] + runs[1] + runs[2] + runs[3] + runs[4];
    if (total < 7 || runs[2] < 3) return 0;
    const double u = total / 7.0;
    for (int i = 0; i < 5; ++i) {
        double ideal = i == 2 ? 3 * u : u;
        if (std::abs(runs[i] - ideal) > ideal * 0.48) return 0;
    }
    return u;
}

bool cross(const Image& image, int x, int& y, int dx, bool dark, double unit) {
    int runs[5]{};
    int up = 0;
    for (int dir : {-1, 1}) {
        int distance = dir < 0 ? 0 : 1;
        for (int ring = 0; ring < 3; ++ring) {
            while (distance <= 7 * unit) {
                int px = x + dir * dx * distance, py = y + dir * distance;
                if (px < 0 || px >= image.width || py < 0 || py >= image.height ||
                    image.dark(px, py) != (ring == 1 ? !dark : dark)) break;
                ++runs[2 + dir * ring];
                ++distance;
            }
            if (dir == -1 && ring == 0) up = distance;
        }
    }
    if (std::abs(module(runs) - unit) > 0.25 * unit) return false;
    if (!dx) y = y - up + 1 + runs[2] / 2;
    return true;
}

void addFinder(const Image& image, std::vector<Finder>& found, int x, int y,
               bool dark, double unit) {
    for (const auto& f : found)
        if (std::abs(f.x - x) < 2 * unit && std::abs(f.y - y) < 2 * unit) return;
    if (!cross(image, x, y, 0, dark, unit)) return;
    if (!cross(image, x, y, 1, dark, unit) && !cross(image, x, y, -1, dark, unit)) return;
    found.push_back({x, y, unit, dark});
}
} // namespace

std::vector<Rect> findQR(const uint8_t* bgra, int width, int height, int stride) {
    if (!bgra || width < 21 || height < 21 || stride / 4 < width) return {};
    const Image image{bgra, width, height, stride};
    std::vector<Finder> finders;
    // Step two rows: even one-pixel modules have a three-row centre.
    for (int y = 0; y < height && finders.size() < 128; y += 2) {
        int runs[5]{};
        int count = 0;
        for (int x = 0; x < width && finders.size() < 128;) {
            int first = x;
            const bool dark = image.dark(x, y);
            do { ++x; } while (x < width && dark == image.dark(x, y));
            runs[0] = runs[1]; runs[1] = runs[2]; runs[2] = runs[3]; runs[3] = runs[4];
            runs[4] = x - first;
            if (++count < 5) continue;
            if (double u = module(runs))
                addFinder(image, finders, x - runs[4] - runs[3] - (runs[2] + 1) / 2, y, dark, u);
        }
    }

    std::vector<Rect> boxes;
    // Find the right-angle corner and two equally distant neighbours.
    for (const auto& a : finders) {
        int nearest = width;
        Rect best{};
        for (const auto& b : finders) {
            int side = std::abs(b.x - a.x);
            if (side >= nearest || side < 13 * a.unit || side > 174 * a.unit ||
                a.dark != b.dark || std::abs(b.y - a.y) > a.unit ||
                std::abs(b.unit - a.unit) > a.unit * 0.25) continue;
            for (const auto& c : finders) {
                if (a.dark != c.dark || std::abs(c.x - a.x) > a.unit ||
                    std::abs(c.unit - a.unit) > a.unit * 0.25 ||
                    std::abs(std::abs(c.y - a.y) - side) > 2 * a.unit) continue;
                int pad = static_cast<int>(std::ceil(4.5 * std::max({a.unit, b.unit, c.unit})));
                int x = std::max(0, std::min(a.x, b.x) - pad);
                int y = std::max(0, std::min(a.y, c.y) - pad);
                best = {x, y, std::min(width, std::max(a.x, b.x) + pad + 1) - x,
                              std::min(height, std::max(a.y, c.y) + pad + 1) - y};
                nearest = side;
            }
        }
        if (best.w) boxes.push_back(best);
    }
    return boxes;
}
} // namespace snap
