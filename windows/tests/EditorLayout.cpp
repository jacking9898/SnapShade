#include "../EditorLayout.hpp"
#include "Annotation.hpp"
#include <cassert>

using namespace win;

void testWindowSelection() {
    // Left display, offset above the primary one. Coordinates are already
    // physical pixels, including on a scaled monitor.
    snap::Rect monitor{-2560,-180,2560,1440};
    std::vector<snap::Rect> windows{
        localWindow(monitor, -2240,60,-1440,760),
        localWindow(monitor, -2000,0,240,1900),
        localWindow(monitor, -3000,-500,-2400,80)
    };
    auto clipped = windows[1];
    assert(clipped.x == 560 && clipped.y == 180 && clipped.w == 2000 && clipped.h == 1260);
    assert(windows[2].x == 0 && windows[2].y == 0 && windows[2].w == 160 && windows[2].h == 260);
    assert(!localWindow(monitor, 0,0,1024,768).w);
    assert(!localWindow(monitor, -2,0,1024,768).w); // no unusably thin crops
    assert(windowAt(windows, 650,400) == &windows[0]); // overlap: frontmost wins
    assert(windowAt(windows, 1120,400) == &windows[1]); // exclusive right edge
    assert(windowAt(windows, 0,0) == &windows[2]);
    assert(!windowAt(windows, 300,300)); // desktop
    assert(!windowAt(windows, -1,-1)); // left the captured monitor
    assert(!windowAt({}, 300,300)); // no enumeration results
    for (int threshold : {4,5,6,8}) {
        assert(!startsDrag(0,0,threshold));
        assert(!startsDrag(1-threshold,threshold-1,threshold));
        assert(startsDrag(threshold,0,threshold));
        assert(startsDrag(0,-threshold,threshold));
    }
}

void testToolbar() {
    ToolStrip strip;
    for (int width : {320, 480, 576, 1280, 3840}) {
        for (int dpi : {96, 120, 144, 192, 240}) {
            for (bool alternate : {false, true}) {
                for (auto crop : {snap::Rect{0, 0, width, 720}, {0, 0, 10, 10},
                                  {width-40, 680, 40, 40}, {100, 300, 30, 50}}) {
                    strip.place(width, 720, dpi, crop, alternate);
                    auto bar = strip.bar;
                    assert(bar.x >= 0 && bar.y >= 0);
                    assert(bar.x+bar.w <= width && bar.y+bar.h <= 720);
                    assert(strip.hit(bar.x, bar.y) == Tool::None);
                    assert(strip.hit(strip.status.x, strip.status.y) == Tool::None);
                    assert(strip.hit(strip.hint.x, strip.hint.y) == Tool::None);
                    assert(strip.status.x+strip.status.w <= strip.hint.x);
                    auto meter = strip.meter;
                    assert(meter.x >= 0 && meter.y >= 0);
                    assert(meter.x+meter.w <= width && meter.y+meter.h <= 720);
                    assert(meter.y+meter.h <= bar.y || meter.y >= bar.y+bar.h ||
                           meter.x+meter.w <= bar.x || meter.x >= bar.x+bar.w);
                    int right = strip.hint.x+strip.hint.w;
                    for (std::size_t i = 0; i < strip.buttons.size(); ++i) {
                        auto b = strip.buttons[i];
                        assert(b.x >= right && b.y >= bar.y);
                        assert(b.x+b.w <= bar.x+bar.w && b.y+b.h <= bar.y+bar.h);
                        assert(strip.hit(b.x, b.y) == static_cast<Tool>(i));
                        assert(strip.hit(b.x+b.w-1, b.y+b.h-1) == static_cast<Tool>(i));
                        assert(strip.hit(b.x+b.w, b.y) != static_cast<Tool>(i));
                        right = b.x+b.w;
                    }
                }
            }
        }
    }
    strip.place(1280, 720, 96, {300,100,700,350}, false);
    assert(strip.bar.x+strip.bar.w == 1000 && strip.bar.y > 450);
    auto record = strip.buttons[static_cast<size_t>(Tool::Record)];
    assert(strip.hit(record.x + record.w/2,record.y + record.h/2) == Tool::Record);
    strip.place(1280, 720, 96, {250,400,700,310}, false);
    assert(strip.bar.y+strip.bar.h < 400);
    strip.place(1280, 720, 96, {0,0,1280,720}, false);
    assert(strip.bar.y > 600);
    assert(strip.meter.y < 100);
    strip.place(1280, 720, 96, {0,0,1280,720}, true);
    assert(strip.bar.y < 100);
    assert(strip.meter.y > 600);
}

void testCrop() {
    snap::Rect screen{0,0,1280,720}, crop{200,100,600,400};
    assert(!handles(crop, 205, 105, 5));
    assert(!handles(crop, 194, 100, 5));
    assert(!handles(crop, 500, 505, 5));
    for (int x : {-1,0,1}) for (int y : {-1,0,1}) {
        int px = 500+300*x, py = 300+200*y;
        auto edges = handles(crop, px, py, 5);
        assert(edges.x == x && edges.y == y);
        auto changed = adjustMask(crop, screen, x, y, 20, -10, 3);
        assert(changed.x == 200+(x < 0 || (!x && !y) ? 20 : 0));
        assert(changed.y == 100-(y < 0 || (!x && !y) ? 10 : 0));
        assert(changed.w == 600+x*20 && changed.h == 400-y*10);
    }
    auto capped = adjustMask(crop, screen, -1, 1, 999, -999, 3);
    assert(capped.x == 797 && capped.w == 3 && capped.h == 3 && capped.y == 100);
    auto moved = adjustMask(crop, screen, 0, 0, 999, -999, 3);
    assert(moved.x == 680 && moved.y == 0 && moved.w == 600 && moved.h == 400);
    // Shrinking the selection never truncates the original face or text mask.
    snap::Rect clipped{180,90,700,80};
    auto click = adjustMask(clipped, crop, 0, 0, 0, 0);
    assert(click.x == 180 && click.y == 90 && click.w == 700 && click.h == 80);
    for (int side : {-1, 1}) {
        auto outward = adjustMask(clipped, crop, side, -1, side*20, -20);
        assert(outward.x == 180 && outward.y == 90 && outward.w == 700 && outward.h == 80);
    }
    auto larger = adjustMask(clipped, crop, 0, 1, 15, 50);
    assert(larger.x == 180 && larger.y == 90 && larger.w == 700 && larger.h == 130);
    auto dragged = adjustMask(clipped, crop, 0, 0, 100, 10);
    assert(dragged.x == 180 && dragged.y == 100 && dragged.w == 700 && dragged.h == 80);
    auto grip = gripRect({200,100,600,70}, crop, 8);
    assert(grip.x == 208 && grip.y == 108 && grip.w == 584 && grip.h == 62);
    assert(!handles(crop, 208, 108, 5));
    auto corner = handles(grip, 208, 108, 5);
    assert(corner.x == -1 && corner.y == -1);
    auto shrink = adjustMask(clipped, crop, -1, -1, 5, 0);
    assert(shrink.x == 205 && shrink.w == 675 && shrink.y == 90 && shrink.h == 80);
}

void testAdjustment() {
    snap::Rect crop{10,20,200,140}, mask{70,55,80,30};
    auto moved = adjustMask(mask, crop, 0, 0, -500, 500);
    assert(moved.x == 10 && moved.y == 130 && moved.w == 80 && moved.h == 30);
    auto wider = adjustMask(mask, crop, 1, 0, 30, 9);
    assert(wider.x == 70 && wider.w == 110 && wider.y == 55 && wider.h == 30);
    auto larger = adjustMask(mask, crop, -1, -1, -400, -90);
    assert(larger.x == 10 && larger.w == 140 && larger.y == 20 && larger.h == 65);
    auto tiny = adjustMask(mask, crop, -1, 1, 400, -400);
    assert(tiny.x == 149 && tiny.y == 55 && tiny.w == 1 && tiny.h == 1);
    for (int size : {1, 2, 3, 5, 10, 100}) {
        assert(edgeAt(-1, size, 5) == -1);
        assert(edgeAt(size/2, size, 5) == 0);
        assert(edgeAt(size, size, 5) == 1);
    }
    for (int x : {-1,0,1}) for (int y : {-1,0,1}) {
        auto click = adjustMask(mask, crop, x, y, 0, 0);
        assert(click.x == mask.x && click.y == mask.y && click.w == mask.w && click.h == mask.h);
    }
}

static void testAnnotations() {
    snap::Annotation mark;
    mark.kind = snap::Mark::Arrow;
    mark.points = {{80, 50}};
    mark.extend({80, 50});
    assert(!mark.visible());
    for (auto tip : {snap::Point{10,50}, {80,110}, {130,20}, {10,10}}) {
        mark.extend(tip);
        assert(mark.visible() && mark.points.size() == 2);
        auto path = mark.arrow();
        assert(std::abs(path[0].x-80) < 1e-6 && std::abs(path[0].y-50) < 1e-6);
        assert(path[3].x == tip.x && path[3].y == tip.y);
        for (auto p : path) assert(std::isfinite(p.x) && std::isfinite(p.y));
    }
    mark.kind = snap::Mark::Pen;
    mark.extend({15,20});
    mark.extend({15,20});
    assert(mark.points.size() == 3);
}

int main() {
    testAnnotations();
    testWindowSelection();
    testToolbar();
    testCrop();
    testAdjustment();
}
