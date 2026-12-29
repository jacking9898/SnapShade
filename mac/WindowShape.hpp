#pragma once
#include <CoreGraphics/CoreGraphics.h>
#include <algorithm>
#include <array>
#include <cmath>

namespace shade {
struct WindowShape {
    CGRect bounds;
    CGFloat radius;
};

// Some alerts own a much larger transparent input area. Look only inside
// the system target on the frozen screen. Never guess a radius from size.
inline WindowShape windowShape(CGImageRef frame, CGRect target, CGFloat scale) {
    const WindowShape fallback{target,0};
    int w = target.size.width, h = target.size.height;
    // Skip thin system strips and large desktop surfaces on the pointer path.
    if (std::min(w,h) < 48*scale || w > 1600*scale || h > 1200*scale) return fallback;

    CGImageRef crop = CGImageCreateWithImageInRect(frame,target);
    if (!crop) return fallback;
    auto space = CGColorSpaceCreateDeviceGray();
    auto ctx = CGBitmapContextCreate(nullptr,w,h,8,w,space,kCGImageAlphaNone);
    CGColorSpaceRelease(space);
    if (!ctx) {
        CGImageRelease(crop);
        return fallback;
    }
    CGContextDrawImage(ctx,CGRectMake(0,0,w,h),crop);
    CGImageRelease(crop);
    const auto *data = static_cast<const unsigned char *>(CGBitmapContextGetData(ctx));
    auto pixel = [&](int x, int y) { return int(data[y*w+x]); };

    // A shadow is gradual. Require a sharp step along the middle of all
    // four sides. Horizontal and vertical input margins may differ.
    auto edge = [&](int d, int side) {
        std::array<int,17> changes;
        for (int i=0; i<17; ++i) {
            int y = (side < 2 ? h : w)*(12+i)/40;
            auto sample = [&](int offset) {
                int a = side%2 ? (side<2 ? w : h)-1-offset : offset;
                return side<2 ? pixel(a,y) : pixel(y,a);
            };
            changes[i] = std::abs(sample(d)-sample(d-1));
        }
        std::nth_element(changes.begin(),changes.begin()+8,changes.end());
        return changes[8];
    };
    auto marginFor = [&](int side) {
        int inset = 0, best = 9;
        int limit = std::min(int(100*scale),(side ? h : w)/3);
        for (int d=1; d<=limit; ++d) {
            int score = edge(d,side);
            if (score <= best) continue;
            score = std::min(score,edge(d,side+1));
            if (score > best) {
                inset = d;
                best = score;
                // A visible outer window border takes precedence over a
                // higher-contrast card in the content area.
                if (d <= 2*scale) break;
            }
        }
        return inset;
    };

    // Trace several rays from each corner. A point (x,y) on a quarter
    // circle satisfies (r-x)^2 + (r-y)^2 = r^2. A common transition on
    // all four mirrored rays rules out square windows and interior text.
    auto radiusAt = [&](int mx, int my) -> CGFloat {
        int extent = std::min(int(40*scale),std::min(w-2*mx,h-2*my)/3);
        std::array<double,5> radii;
        for (int ray=0; ray<5; ++ray) {
            int strongest = 5;
            double radius = 0;
            for (int d=1; d<=extent; ++d) {
                auto position = [ray](int i) { return (i*(3-std::abs(ray-2))+1)/3; };
                int x = ray<2 ? position(d) : d;
                int y = ray>2 ? position(d) : d;
                int dx = ray<2 ? position(d-1) : d-1;
                int dy = ray>2 ? position(d-1) : d-1;
                int strength = 255;
                for (int c=0; c<4; ++c) {
                    auto corner = [&](int a, int b) {
                        return pixel(c&1 ? w-1-mx-a : mx+a, c&2 ? h-1-my-b : my+b);
                    };
                    strength = std::min(strength,std::abs(corner(x,y)-corner(dx,dy)));
                }
                if (strength > strongest) {
                    strongest = strength;
                    double u = (x+dx+1)*.5, v = (y+dy+1)*.5;
                    radius = u+v+std::sqrt(2*u*v);
                }
            }
            radii[ray] = radius;
        }
        std::sort(radii.begin(),radii.end());
        double r = radii[2];
        if (r < 5*scale || r > extent || radii[1] < .83*r || radii[3] > 1.17*r) return 0;
        // Continuous macOS corners taper more slowly near the axes.
        // Round inward so a sliver of desktop cannot survive the arc.
        return std::ceil(r+2*scale);
    };
    int mx = marginFor(0), my = marginFor(2);
    // When the window is already tight on one axis, a highlight just
    // inside the other edge can mimic a small transparent input margin.
    CGFloat radius = 0;
    if (!mx || !my) {
        radius = radiusAt(0,0);
        if (radius) mx = my = 0;
    }
    if (!radius && (mx || my)) {
        radius = radiusAt(mx,my);
        if (!radius) {
            if (mx && my) radius = radiusAt(0,0);
            mx = my = 0;
        }
    }
    CGContextRelease(ctx);
    return {CGRectInset(target,mx,my),radius};
}
} // namespace shade
