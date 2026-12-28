#pragma once
#include <algorithm>
#include <array>
#include <cmath>
#include <string>
#include <vector>

namespace snap {
// Source-image coordinates, independent of crop changes and monitor origin.
enum class Mark { Mask, Rectangle, Ellipse, Arrow, Pen, Text };

struct Point {
    double x, y;
};

struct Annotation {
    Mark kind = Mark::Mask;
    double width = 4;
    std::vector<Point> points;
    std::u16string text;

    void extend(Point p) {
        auto& last = points.back();
        if (last.x == p.x && last.y == p.y) return;
        if (kind == Mark::Pen || points.size() == 1) points.push_back(p);
        else last = p;
    }

    bool visible() const {
        if (kind == Mark::Mask || points.empty()) return false;
        if (kind == Mark::Text) return !text.empty();
        if (points.size() < 2) return false;
        if (kind == Mark::Pen) return true;
        auto a = points.front(), b = points.back();
        if (kind == Mark::Arrow) return std::hypot(a.x-b.x, a.y-b.y) >= width;
        return std::abs(a.x-b.x) >= width && std::abs(a.y-b.y) >= width;
    }

    // Taper into the head, keeping the tip exactly at the release point.
    std::array<Point, 7> arrow() const {
        Point a = points.front(), b = points.back();
        double length = std::hypot(b.x-a.x, b.y-a.y);
        double dx = (b.x-a.x)/length, dy = (b.y-a.y)/length;
        double head = std::min(length*.55, width*5);
        auto at = [&](double back, double side) {
            return Point{b.x-back*dx-side*dy, b.y-back*dy+side*dx};
        };
        return {at(length,0), at(head,width*.85), at(head,head*.46), b,
                at(head,-head*.46), at(head,-width*.85), at(length,0)};
    }
};
} // namespace snap
