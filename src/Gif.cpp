#include "Gif.hpp"
#include <algorithm>
#include <array>
#include <cstring>
#include <ostream>
#include <stdexcept>

namespace snap {
namespace {
using RGB = std::array<uint8_t,3>;

void word(std::ostream& out, int n) {
    out.put(char(n & 255)).put(char(n >> 8));
}

struct Region {
    int x, y, w, h;
    template<typename F>
    void each(const uint8_t* pixels, int stride, F f) const {
        for (int j = y; j < y+h; ++j) {
            const auto* p = pixels+size_t(j)*stride+4*x;
            for (int i = 0; i < w; ++i, p += 4) f(p);
        }
    }
};

// Encode only the changed rectangle. All pixels within it are opaque, so
// old text cannot show through a moving mask or a newly covered region.
Region changed(const uint8_t* pixels, int stride, int w, int h, std::vector<uint8_t>& previous) {
    if (previous.empty()) {
        previous.resize(size_t(w)*h*4);
        for (int y = 0; y < h; ++y)
            std::memcpy(previous.data()+size_t(y)*w*4, pixels+size_t(y)*stride, w*4);
        return {0,0,w,h};
    }
    int left = w, top = h, right = 0, bottom = 0;
    for (int y = 0; y < h; ++y) {
        auto* dst = previous.data()+size_t(y)*w*4;
        const auto* src = pixels+size_t(y)*stride;
        if (!std::memcmp(dst,src,w*4)) continue;
        int a = 0, b = w;
        while (a < left && !std::memcmp(dst+a*4,src+a*4,4)) ++a;
        while (b > right && !std::memcmp(dst+b*4-4,src+b*4-4,4)) --b;
        left = a;
        right = b;
        top = std::min(top,y);
        bottom = y+1;
        std::memcpy(dst+left*4,src+left*4,(right-left)*4);
    }
    // An identical frame still carries a delay.
    return bottom ? Region{left,top,right-left,bottom-top} : Region{0,0,1,1};
}

int bin(const uint8_t* p) {
    return (p[2]>>3)*1024 + (p[1]>>3)*32 + (p[0]>>3);
}

struct Sum {
    uint64_t n = 0, rgb[3]{};
    void append(const Sum& value) {
        n += value.n;
        for (int i = 0; i < 3; ++i) rgb[i] += value.rgb[i];
    }
    RGB mean() const {
        RGB color;
        for (int i = 0; i < 3; ++i) color[i] = uint8_t((rgb[i]+n/2)/n);
        return color;
    }
};

// Split the box that gives the largest reduction in squared color error.
// A 5-bit histogram bounds the work, but palette means use full RGB precision.
struct Box {
    int first, last;
    Sum total;
    double gain = 0;
    int shift = 0, cut = 0;
    bool lower(int key) const { return ((key >> shift)&31) <= cut; }
};

Box measure(int first, int last, const std::vector<int>& keys, const std::vector<Sum>& bins) {
    Box box{first,last,{}};
    Sum axes[3][32]{};
    for (int i = first; i < last; ++i) {
        int key = keys[i];
        box.total.append(bins[key]);
        for (int axis = 0; axis < 3; ++axis)
            axes[axis][(key >> (axis*5))&31].append(bins[key]);
    }
    for (int axis = 0; axis < 3; ++axis) {
        Sum left;
        for (int j = 0; j < 31; ++j) {
            if (!axes[axis][j].n) continue;
            left.append(axes[axis][j]);
            double right = double(box.total.n-left.n);
            if (!right) break;
            double gain = 0;
            for (int i = 0; i < 3; ++i) {
                double d = double(left.rgb[i])/left.n - double(box.total.rgb[i]-left.rgb[i])/right;
                gain += d*d;
            }
            gain *= left.n*right/box.total.n;
            if (gain > box.gain) {
                box.gain = gain;
                box.shift = axis*5;
                box.cut = j;
            }
        }
    }
    return box;
}

struct Palette {
    RGB colors[256]{};
    int count = 0;
    std::array<uint16_t,1024> exact{};
    std::vector<uint8_t> lookup;

    // Flat UI frames often fit exactly. Keep even close shades distinct.
    int slot(const uint8_t* p) const {
        uint32_t k = uint32_t(p[2])<<16 | uint32_t(p[1])<<8 | p[0];
        int i = (k*2654435761u) >> 22;
        while (exact[i]) {
            const auto& c = colors[exact[i]-1];
            if (c[0] == p[2] && c[1] == p[1] && c[2] == p[0]) break;
            i = (i+1)&1023;
        }
        return i;
    }
    Palette(Region r, const uint8_t* pixels, int stride) {
        for (int y = r.y; y < r.y+r.h; ++y) {
            const auto* p = pixels+size_t(y)*stride+r.x*4;
            for (int x = 0; x < r.w; ++x, p += 4) {
                int i = slot(p);
                if (exact[i]) continue;
                if (count == 256) {
                    quantize(r,pixels,stride);
                    return;
                }
                colors[count] = {p[2],p[1],p[0]};
                exact[i] = uint16_t(++count);
            }
        }
    }
    void quantize(Region r, const uint8_t* pixels, int stride) {
        std::vector<Sum> bins(32768);
        lookup.resize(bins.size());
        std::vector<int> keys;
        r.each(pixels,stride,[&](const uint8_t* p) {
            int k = bin(p);
            Sum& s = bins[k];
            if (!s.n++) keys.push_back(k);
            for (int i = 0; i < 3; ++i) s.rgb[i] += p[2-i];
        });
        std::vector<Box> boxes;
        boxes.push_back(measure(0,int(keys.size()),keys,bins));
        while (boxes.size() < 256) {
            auto split = std::max_element(boxes.begin(),boxes.end(),[](const Box& a,const Box& b) {
                return a.gain < b.gain;
            });
            if (!split->gain) break;
            auto mid = std::partition(keys.begin()+split->first,keys.begin()+split->last,
                                      [&](int k){ return split->lower(k); });
            int cut = int(mid-keys.begin()), last = split->last;
            *split = measure(split->first,cut,keys,bins);
            boxes.push_back(measure(cut,last,keys,bins));
        }
        count = 0;
        for (const auto& box : boxes) {
            for (int j = box.first; j < box.last; ++j) lookup[keys[j]] = uint8_t(count);
            colors[count++] = box.total.mean();
        }
    }
    int index(const uint8_t* p) const {
        return lookup.empty() ? exact[slot(p)]-1 : lookup[bin(p)];
    }
};

// GIF packs variable-width codes least significant bit first, then breaks
// the bytes into sub-blocks. One hash entry packs prefix, suffix and code.
class Lzw {
    std::ostream& out;
    const int minimum, clear;
    int next, bits, prefix = -1;
    uint32_t table[8192]{}, pending = 0;
    char block[255];
    int length = 0, used = 0;

    void flush() {
        if (length) out.put(char(length)).write(block,length);
        length = 0;
    }
    void emit(int code) {
        pending |= uint32_t(code) << used;
        used += bits;
        while (used >= 8) {
            block[length++] = char(pending&255);
            if (length == 255) flush();
            pending >>= 8;
            used -= 8;
        }
        // The decoder adds a dictionary entry one code after the encoder.
        if (bits < 12 && next == (1 << bits)) ++bits;
    }
public:
    Lzw(std::ostream& stream, int minBits) : out(stream), minimum(minBits), clear(1 << minimum),
        next(clear+2), bits(minimum+1) {
        out.put(char(minimum));
        emit(clear);
    }
    void add(int value) {
        if (prefix < 0) { prefix = value; return; }
        uint32_t key = uint32_t(prefix*256+value);
        unsigned slot = (key*2654435761u) >> 19;
        while (table[slot]) {
            if (table[slot]>>12 == key) { prefix = int(table[slot]&4095); return; }
            slot = (slot+1)&8191;
        }
        emit(prefix);
        if (next == 4096) {
            emit(clear);
            bits = minimum+1;
            next = clear+2;
            std::memset(table,0,sizeof(table));
        } else table[slot] = key<<12 | uint32_t(next++);
        prefix = value;
    }
    void finish() {
        emit(prefix);
        emit(clear+1);
        if (used) block[length++] = char(pending);
        flush();
        out.put(0);
    }
};
} // namespace

GifWriter::GifWriter(std::ostream& stream, int w, int h) : out(stream), width(w), height(h) {
    if (w < 1 || h < 1 || w > 65535 || h > 65535) throw std::invalid_argument("GIF dimensions");
}

void GifWriter::add(const uint8_t* pixels, int stride, int delay) {
    if (finished || !pixels || stride < width*4 || delay < 1 || delay > 65535)
        throw std::invalid_argument("GIF frame");
    bool first = previous.empty();
    Region r = changed(pixels,stride,width,height,previous);
    Palette palette(r,pixels,stride);
    int bits = 1;
    while ((1 << bits) < palette.count) ++bits;
    int size = 1 << bits;
    if (first) {
        out.write("GIF89a",6);
        word(out,width);
        word(out,height);
        out.put(char(0xf0 | (bits-1))).put(0).put(0);
        out.write(reinterpret_cast<const char*>(palette.colors),3*size);
        out.write("!\xff\x0bNETSCAPE2.0\x03\x01\x00\x00\x00",19);
    }
    out.write("!\xf9\x04\x04",4); // leave the previous image in place
    word(out,delay);
    out.put(0).put(0).put(',');
    for (int n : {r.x,r.y,r.w,r.h}) word(out,n);
    if (first) out.put(0);
    else {
        out.put(char(0x80 | (bits-1)));
        out.write(reinterpret_cast<const char*>(palette.colors),3*size);
    }
    Lzw compressor(out,std::max(bits,2));
    r.each(pixels,stride,[&](const uint8_t* p){ compressor.add(palette.index(p)); });
    compressor.finish();
    if (!out) throw std::runtime_error("GIF write failed");
}

void GifWriter::finish() {
    if (finished) return;
    if (previous.empty()) throw std::logic_error("GIF has no frames");
    out.put(';').flush();
    if (!out) throw std::runtime_error("GIF write failed");
    finished = true;
}
} // namespace snap
