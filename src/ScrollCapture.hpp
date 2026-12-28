#pragma once
#include "ScrollEdge.hpp"
#include <algorithm>
#include <array>
#include <cmath>
#include <cstdint>
#include <cstring>
#include <unordered_map>
#include <vector>

namespace snap {
enum class Join { First, Added, Still, Mismatch, Limit };

class ScrollCapture {
    static constexpr int columns = 24;
    static constexpr int lanes = 6;
    static constexpr int minChange = 8;
    struct Row {
        uint64_t hash;
        bool textured;
        std::array<uint32_t,lanes> local;
        std::array<uint8_t,columns> bands;
    };
    std::vector<Row> previous;
    std::vector<uint8_t> pixels;
    struct Panel { int width = 0, gap = 0; };
    Panel leftPanel, rightPanel;
    int w, h;
    ScrollEdge edge;
    static constexpr int maxHeight = 32768;
    static constexpr size_t maxPixels = 32u*1024*1024;

    // Look for an anchored navigation panel ending at a vertical divider.
    // Require stationary detail in the panel itself. A plain margin or a
    // vertical rule in a moving article is insufficient evidence.
    int fixedPanel(const uint8_t* data, int stride, int dy, bool fromRight) const {
        int minPanel = std::max(12,w/24);
        int detail = 0, divider = 0;
        int step = std::max(1,h/360);
        for (int i = 1; i < w/2; ++i) {
            int x = fromRight ? w-1-i : i;
            int edges = 0, steady = 0, shifted = 0, samples = 0;
            for (int y = 0; y+dy < h; y += step) {
                auto old = pixels.data()+4*(size_t(y)*w+x);
                auto current = data+size_t(y)*stride+4*x;
                auto adjacent = current+(fromRight ? 4 : -4);
                auto moved = old+size_t(dy)*w*4;
                auto difference = [](const uint8_t* a, const uint8_t* b) {
                    return std::abs(a[0]-b[0])+std::abs(a[1]-b[1])+std::abs(a[2]-b[2]);
                };
                ++samples;
                edges += difference(current,adjacent) >= 30;
                if (difference(old,moved) < 48) continue;
                steady += difference(old,current) <= 18;
                shifted += difference(moved,current) <= 18;
            }
            if (shifted > 2 && shifted > steady) break;
            if (steady >= 3 && steady > 3*shifted) ++detail;
            if (i >= minPanel && detail >= 5 && edges*3 >= samples*2) divider = i;
        }
        return divider;
    }

    // Grow a quiet gap between the navigation and its bottom actions.
    // The last scan line often contains a rounded window corner or shadow.
    int panelGap(int x, int width) const {
        if (!width) return 0;
        int best = h/2, length = 0, start = h/3;
        auto line = [&](int y) { return pixels.data()+4*(size_t(y)*w+x); };
        for (int y = h/3; y < h-h/10; ++y) {
            auto row = line(y);
            int edges = 0;
            for (int col = 1; col < width && edges <= 4; ++col)
                edges += std::memcmp(row+4*col,row+4*(col-1),3) != 0;
            if (edges > 4 || edges*6 > width) { start = y+1; continue; }
            if (std::memcmp(row,line(y-1),width*4)) start = y;
            // Prefer a gap before the footer to the bottom window chrome.
            if (y >= h/2 && y-start > length) {
                best = (start+y)/2;
                length = y-start;
            }
        }
        return length >= std::max(3,h/60) ? best : -1;
    }

    void extendPanel(int x, Panel panel, int oldHeight) {
        if (!panel.width) return;
        int gap = oldHeight-h+panel.gap;
        int dy = height()-oldHeight;
        auto line = [&](int y) { return pixels.data()+4*(size_t(y)*w+x); };
        // Move the footer down in reverse order before opening the gap.
        for (int y = oldHeight-1; y > gap; --y)
            std::memcpy(line(y+dy),line(y),4*panel.width);
        for (int y = gap+1; y <= gap+dy; ++y)
            std::memcpy(line(y),line(gap),4*panel.width);
    }

    // Sample RGB only. Desktop capture APIs disagree about the alpha byte.
    // Ignore thin side gutters where scrollbars blink or move.
    std::vector<Row> sample(const uint8_t* data, int stride) const {
        std::vector<Row> rows(h);
        const int border = std::min(26,w/12);
        for (int y = 0; y < h; ++y) {
            auto row = data+size_t(y)*stride;
            int low = 765, high = 0;
            uint64_t hash = 1469598103934665603ULL;
            uint32_t local = 0;
            int base = 0;
            for (int col = 0; col < columns; ++col) {
                int left = border+(w-2*border)*col/columns;
                int right = border+(w-2*border)*(col+1)/columns;
                int step = std::max(1,(right-left)/10);
                int sum = 0, count = 0;
                if (col % (columns/lanes) == 0) {
                    local = 2166136261U;
                    base = row[4*left]+row[4*left+1]+row[4*left+2];
                }
                for (int x = left; x < right; x += step) {
                    int value = row[4*x]+row[4*x+1]+row[4*x+2];
                    low = std::min(low,value);
                    high = std::max(high,value);
                    hash = (hash ^ uint64_t(value>>2))*1099511628211ULL;
                    local = (local ^ uint32_t(value-base))*16777619U;
                    sum += value;
                    ++count;
                }
                if ((col+1) % (columns/lanes) == 0) rows[y].local[col/(columns/lanes)] = local;
                rows[y].bands[col] = uint8_t(sum/(3*count));
            }
            rows[y].hash = hash;
            rows[y].textured = high-low >= 36;
        }
        return rows;
    }

    // When the pointer leaves the page, links, hover highlights and
    // scrollbars can change even though the document stayed in place.
    // Compare against the last accepted viewport, never the last miss.
    bool stationary(const std::vector<Row>& next) const {
        int changed = 0, stableDetail = 0, active = 0;
        for (int y = 0; y < h; ++y) {
            int differences = 0;
            for (int x = 0; x < columns; ++x)
                differences += std::abs(previous[y].bands[x]-next[y].bands[x]) >= minChange;
            changed += differences;
            if (previous[y].textured || next[y].textured) {
                ++active;
                if (!differences) ++stableDetail;
            }
        }
        return active >= 12 && stableDetail*4 >= active*3 && changed*6 <= h*columns;
    }

    int largestShift() const { return h-std::max(32,h/6); }

    // Local votes resolve nearby offsets on blurred panels, even when a
    // fixed navigation column prevents any complete scan line from matching.
    int localShift(const std::vector<Row>& next) const {
        std::vector<int> votes(2*h);
        std::unordered_map<uint32_t,int> index;
        index.reserve(h);
        for (int lane = 0; lane < lanes; ++lane) {
            index.clear();
            for (int y = 0; y < h; ++y) {
                auto key = previous[y].local[lane];
                if (y && key == previous[y-1].local[lane]) continue;
                if (!index.emplace(key,y).second) index[key] = -1;
            }
            for (int y = 0; y < h; ++y) {
                auto key = next[y].local[lane];
                if (key == previous[y].local[lane] || (y && key == next[y-1].local[lane])) continue;
                auto hit = index.find(key);
                if (hit != index.end() && hit->second >= 0) ++votes[h+hit->second-y];
            }
        }
        int best = int(std::max_element(votes.begin(),votes.end())-votes.begin());
        if (votes[best] < 8) return 0;
        for (int i = 1; i < 2*h; ++i)
            if (std::abs(best-i)>2 && votes[i]*2 >= votes[best]) return 0;
        return best-h;
    }

    // A fixed sidebar or a small change in glyph rendering can invalidate
    // every full-row hash. Compare the moving parts of the page by band.
    int matchBands(const std::vector<Row>& next, const uint8_t* data, int stride, int& seam) const {
        std::vector<int> moving;
        for (int y = 0; y < h; ++y) {
            for (int x = 0; x < columns; ++x) {
                if (std::abs(previous[y].bands[x]-next[y].bands[x]) >= minChange) {
                    moving.push_back(y);
                    break;
                }
            }
        }
        if (moving.size() < 3) return 0;
        // Mask the stationary footer at the bottom of the old frame. Its
        // displaced counterpart in the new frame is fresh page content.
        int bottom = moving.back();
        constexpr double minimum = .90;
        // Bound the search on very tall displays. Validate the winning
        // displacement on the entire overlap before accepting it.
        int step = std::max(1,int(moving.size())/240);
        int maxShift = largestShift();
        auto score = [&](int dy, int skip, int& cut) {
            int first = h, last = -1, matched = 0, weight = 0;
            for (int i = 0; i < int(moving.size()); i += skip) {
                int y = moving[i];
                if (y+dy > bottom) break;
                int support = 0, change = 0;
                for (int x = 0; x < columns; ++x) {
                    int value = next[y].bands[x];
                    int distance = std::abs(value-previous[y].bands[x]);
                    if (distance < minChange) continue;
                    int error = std::abs(value-previous[y+dy].bands[x]);
                    // A single high-contrast edge should not dominate the page.
                    int strength = std::min(distance,64);
                    change += strength;
                    support += std::max(0,strength-std::max(0,error-3));
                }
                weight += change;
                matched += support;
                if (support*4 >= change*3) {
                    first = std::min(first,y);
                    last = y;
                }
            }
            if (weight < 128 || last-first < 12) return 0.;
            cut = (first+last)/2;
            return double(matched)/weight;
        };
        int best = localShift(next);
        // A solitary short run in a repeated layout is not conclusive.
        if (best < 0 || best > maxShift || (best && score(best,1,seam) < minimum)) best = 0;
        if (!best) {
            std::vector<double> scores(h);
            for (int dy = 1; dy <= maxShift; ++dy)
                scores[dy] = score(dy,step,seam);
            best = int(std::max_element(scores.begin(),scores.end())-scores.begin());
            if (scores[best] < minimum) return -1;
            // Compare the residual error. A 100% match beats a nearby
            // 95% match on a smooth gradient, but equal peaks are ambiguous.
            double margin = std::max(.002,(1-scores[best])*.65);
            for (int dy = 1; dy <= maxShift; ++dy)
                if (std::abs(best-dy) > 2 && scores[dy] >= scores[best]-margin) return -1;
        }
        // Check the exact pixel offset, including adjacent candidates that
        // may tie on repeated or sub-sampled lines.
        int dy = best;
        double confidence = 0;
        for (int i = std::max(1,best-2); i <= std::min(maxShift,best+2); ++i) {
            int cut = 0;
            double value = score(i,1,cut);
            if (value > confidence) {
                confidence = value;
                seam = cut;
                dy = i;
            }
        }
        if (confidence < minimum) return -1;

        // Different fine patterns can have identical band averages. Reject
        // a proposed seam unless the moving pixels themselves line up.
        const uint8_t* anchor = pixels.data()+size_t(height()-h)*w*4;
        int count = 0, aligned = 0;
        int border = std::min(26,w/12);
        int stepX = std::max(1,w/120);
        for (int y : moving) {
            if (y+dy > bottom) break;
            auto before = anchor+size_t(y)*w*4;
            auto after = data+size_t(y)*stride;
            auto shifted = before+size_t(dy)*w*4;
            for (int x = border; x < w-border; x += stepX) {
                int band = ((x-border+1)*columns-1)/(w-2*border);
                if (std::abs(previous[y].bands[band]-next[y].bands[band]) < minChange) continue;
                auto light = [x](const uint8_t* row) {
                    return row[4*x]+row[4*x+1]+row[4*x+2];
                };
                if (std::abs(light(before)-light(after)) < 3*minChange) continue;
                ++count;
                aligned += std::abs(light(shifted)-light(after)) <= 18;
            }
        }
        return count >= 24 && aligned*4 >= count*3 ? dy : -1;
    }

    // Require distinct matching scan lines and verify the overlap, not just
    // a recurring row background. A bad frame never becomes the next anchor.
    int shift(const std::vector<Row>& next, const uint8_t* data, int stride, int& seam) const {
        std::unordered_map<uint64_t,int> index;
        for (int i = 0; i < h; ++i) {
            if (!previous[i].textured) continue;
            // Equal adjacent scan lines are common on Retina displays. Vote
            // once per run, while rejecting patterns repeated elsewhere.
            if (i && previous[i].hash == previous[i-1].hash) continue;
            if (!index.emplace(previous[i].hash,i).second) index[previous[i].hash] = -1;
        }
        std::vector<int> votes(h), backwards(h);
        int changes = 0;
        for (int i = 0; i < h; ++i) {
            if (previous[i].hash == next[i].hash) continue;
            ++changes;
            if (i && next[i].hash == next[i-1].hash) continue;
            auto it = index.find(next[i].hash);
            if (it == index.end() || it->second < 0) continue;
            if (it->second > i) ++votes[it->second-i];
            else if (it->second < i) ++backwards[i-it->second];
        }
        if (changes < 3) return 0;
        auto best = std::max_element(votes.begin(),votes.end());
        int dy = int(best-votes.begin());
        auto approximate = [&] { return matchBands(next,data,stride,seam); };
        // Incidental backwards votes on unrelated rows must agree on a
        // single displacement before they can veto a genuine large step.
        int reverse = *std::max_element(backwards.begin(),backwards.end());
        if (reverse >= 5 && reverse >= *best) return -1;
        if (*best < 5 || dy > largestShift()) return approximate();
        for (int i = 1; i < h; ++i)
            if (std::abs(i-dy) > 2 && votes[i]*4 >= *best*3) return approximate();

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
        if (last-first < 5) return approximate();
        for (int y = first; y <= last; ++y) {
            if (!previous[y+dy].textured && !next[y].textured) continue;
            ++informative;
            matches += next[y].hash == previous[y+dy].hash;
        }
        if (matches*4 < informative*3) return approximate();
        seam = (first+last)/2;
        return dy;
    }

public:
    ScrollCapture(int width,int height) : w(width), h(height), edge(width,height) {}
    int width() const { return w; }
    int height() const { return w > 0 ? int(pixels.size()/(size_t(w)*4)) : 0; }
    int added() const { return std::max(0,height()-h); }
    const uint8_t* data() const { return pixels.data(); }

    Join append(const uint8_t* data, int stride) {
        if (!data || w < 48 || h < 80 || w > 16384 || h > maxHeight || stride < w*4)
            return Join::Mismatch;
        auto rows = sample(data,stride);
        int seam = 0;
        int delta = previous.empty() ? h : shift(rows,data,stride,seam);
        if (!delta) return Join::Still;
        if (delta < 0) {
            if (added() && stationary(rows)) return Join::Still;
            return Join::Mismatch;
        }
        int total = height()+delta;
        if (total > maxHeight || size_t(w)*total > maxPixels) return Join::Limit;
        int oldHeight = height();
        if (oldHeight == h) {
            int l = fixedPanel(data,stride,delta,false);
            int r = fixedPanel(data,stride,delta,true);
            leftPanel = {l,panelGap(0,l)};
            rightPanel = {r,panelGap(w-r,r)};
            if (leftPanel.gap < 0) leftPanel = {};
            if (rightPanel.gap < 0) rightPanel = {};
            if (!rightPanel.width) edge.inspect(pixels.data(),data,stride,delta);
        }
        pixels.resize(size_t(w)*total*4);
        int left = leftPanel.width, right = rightPanel.width;
        extendPanel(0,leftPanel,oldHeight);
        extendPanel(w-right,rightPanel,oldHeight);
        for (int y = seam; y < h; ++y)
            edge.copyRow(pixels.data()+size_t(total-h+y)*w*4,
                         data+size_t(y)*stride,y,delta,left,right);
        if (oldHeight) edge.compose(pixels.data()+size_t(oldHeight-h)*w*4,data,stride,delta,seam);
        previous = std::move(rows);
        return total == h ? Join::First : Join::Added;
    }
};
} // namespace snap
