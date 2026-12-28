#pragma once
#include <algorithm>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <unordered_map>
#include <vector>

namespace snap {
enum class Join { First, Added, Still, Mismatch, Limit };

class ScrollCapture {
    struct Row { uint64_t hash; bool textured; };
    std::vector<Row> previous;
    std::vector<uint8_t> pixels;
    int w, h;
    static constexpr int maxHeight = 32768;
    static constexpr size_t maxPixels = 32u*1024*1024;

    // Sample RGB only. Desktop capture APIs disagree about the alpha byte.
    // Ignore thin side gutters where scrollbars blink or move.
    std::vector<Row> sample(const uint8_t* data, int stride) const {
        std::vector<Row> rows(h);
        const int border = std::min(26,w/12);
        for (int y = 0; y < h; ++y) {
            auto row = data+size_t(y)*stride;
            int low = 765, high = 0;
            uint64_t hash = 1469598103934665603ULL;
            for (int x = border; x < w-border; x += std::max(1,w/240)) {
                int value = row[4*x]+row[4*x+1]+row[4*x+2];
                low = std::min(low,value);
                high = std::max(high,value);
                hash = (hash ^ uint64_t(value>>2))*1099511628211ULL;
            }
            rows[y] = {hash,high-low >= 36};
        }
        return rows;
    }

    // Require distinct matching scan lines and verify the overlap, not just
    // a recurring row background. A bad frame never becomes the next anchor.
    int shift(const std::vector<Row>& next, int& seam) const {
        std::unordered_map<uint64_t,int> index;
        for (int i = 0; i < h; ++i) {
            if (!previous[i].textured) continue;
            if (!index.emplace(previous[i].hash,i).second) index[previous[i].hash] = -1;
        }
        std::vector<int> votes(h);
        int changes = 0;
        for (int i = 0; i < h; ++i) {
            if (previous[i].hash == next[i].hash) continue;
            ++changes;
            auto it = index.find(next[i].hash);
            if (it != index.end() && it->second > i) ++votes[it->second-i];
        }
        if (changes < 3) return 0;
        auto best = std::max_element(votes.begin(),votes.end());
        int dy = int(best-votes.begin());
        if (*best < 5 || h-dy < std::max(32,h/6)) return -1;
        for (int i = 1; i < h; ++i)
            if (std::abs(i-dy) > 2 && votes[i]*4 >= *best*3) return -1;

        // Choose a cut in the matching interior. Static headers and footers
        // remain only on the first and last page, respectively.
        int first = h, last = -1, matches = 0, informative = 0;
        for (int y = 0; y < h-dy; ++y) {
            if (next[y].hash == previous[y+dy].hash && next[y].textured &&
                next[y].hash != previous[y].hash) {
                first = std::min(first,y);
                last = y;
            }
        }
        if (last-first < 5) return -1;
        for (int y = first; y <= last; ++y) {
            if (!previous[y+dy].textured && !next[y].textured) continue;
            ++informative;
            matches += next[y].hash == previous[y+dy].hash;
        }
        if (matches*4 < informative*3) return -1;
        seam = (first+last)/2;
        return dy;
    }

public:
    ScrollCapture(int width,int height) : w(width), h(height) {}
    int width() const { return w; }
    int height() const { return w > 0 ? int(pixels.size()/(size_t(w)*4)) : 0; }
    int added() const { return std::max(0,height()-h); }
    const uint8_t* data() const { return pixels.data(); }

    Join append(const uint8_t* data, int stride) {
        if (!data || w < 48 || h < 80 || w > 16384 || h > maxHeight || stride < w*4)
            return Join::Mismatch;
        auto rows = sample(data,stride);
        int seam = 0;
        int delta = previous.empty() ? h : shift(rows,seam);
        if (!delta) return Join::Still;
        if (delta < 0) return Join::Mismatch;
        int total = height()+delta;
        if (total > maxHeight || size_t(w)*total > maxPixels) return Join::Limit;
        pixels.resize(size_t(w)*total*4);
        for (int y = seam; y < h; ++y)
            std::memcpy(pixels.data()+size_t(total-h+y)*w*4,data+size_t(y)*stride,size_t(w)*4);
        previous = std::move(rows);
        return total == h ? Join::First : Join::Added;
    }
};
} // namespace snap
