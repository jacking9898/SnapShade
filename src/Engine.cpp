#include "SnapShade.hpp"
#include "Card.hpp"
#include "Sensitive.hpp"
#include "Qr.hpp"

#ifdef SNAPSHADE_PADDLE_LAC
#include "lac/Entities.hpp"
#include "lac/Lac.hpp"
#endif

#ifdef _WIN32
#define NOMINMAX
#define ORT_API_MANUAL_INIT
#include <windows.h>
#endif
#include <onnxruntime_cxx_api.h>
#ifdef __APPLE__
#include "../mac/TensorAllocator.hpp"
#include <dispatch/dispatch.h>
#endif

#include <algorithm>
#include <chrono>
#include <cmath>
#include <filesystem>
#include <fstream>
#include <future>
#include <memory>
#include <stdexcept>
#include <thread>
#include <utility>

namespace snap {
namespace {
namespace fs = std::filesystem;
using Clock = std::chrono::steady_clock;
using Boxes = std::vector<Rect>;

Rect clip(int x0, int y0, int x1, int y1, Image image) {
    x0 = std::max(0, x0);
    y0 = std::max(0, y0);
    return {x0, y0, std::min(x1, image.w) - x0, std::min(y1, image.h) - y0};
}

Rect padded(Rect box, int dx, int dy, Image image) {
    return clip(box.x - dx, box.y - dy, box.x + box.w + dx, box.y + box.h + dy, image);
}

enum class Format { Detection, Recognition, Face };

#ifdef __APPLE__
TensorAllocator& tensorStorage();

// Supply the input planes from the same scratch storage as ORT's outputs.
// Recognition and face inputs have zero padding, even on a reused block.
class FloatBuffer {
    Ort::MemoryAllocation storage;
public:
    explicit FloatBuffer(size_t count, bool zero = true)
        : storage(tensorStorage().buffer(count * sizeof(float))) {
        if (!data()) throw std::bad_alloc();
        if (zero) std::fill_n(data(), count, 0.f);
    }
    float* data() { return static_cast<float*>(storage.get()); }
    size_t size() const { return storage.size() / sizeof(float); }
};
#else
struct FloatBuffer : std::vector<float> {
    explicit FloatBuffer(size_t count, bool = true) : std::vector<float>(count) {}
};
#endif

// Bilinear resize from top-down BGRA directly into the model's BGR planes.
void resize(Image image, Rect r, float* output, int width, int height, int pitch, Format format,
            int planeHeight = 0) {
    struct Sample { int left, right; float fraction; };
    auto sample = [](int i, int size, int scaled) -> Sample {
        float f = std::max(0.f, (i + .5f) * size / scaled - .5f);
        return {int(f), std::min(int(f) + 1, size - 1), f - int(f)};
    };
    std::vector<Sample> cols(width);
    for (int x = 0; x < width; ++x) cols[x] = sample(x, r.w, width);

    const float mean[] = {.485f, .456f, .406f}, stddev[] = {.229f, .224f, .225f};
    const int plane = (planeHeight ? planeHeight : height) * pitch;
    auto channel = [&](size_t c) {
        float scale = 1.f, bias = 0;
        if (format == Format::Detection) {
            scale = 1.f / (255.f * stddev[c]);
            bias = -mean[c] / stddev[c];
        } else if (format == Format::Recognition) {
            scale = 1.f / 127.5f;
            bias = -1.f;
        }
        for (int y = 0; y < height; ++y) {
            auto row = sample(y, r.h, height);
            auto base = image.pixels + r.y * image.stride + r.x * image.step + c;
            auto top = base + row.left * image.stride;
            auto bottom = base + row.right * image.stride;
            auto dst = output + c * plane + y * pitch;
            for (int x = 0; x < width; ++x) {
                auto [a, b, fraction] = cols[x];
                float t = top[image.step*a] + fraction * (top[image.step*b] - top[image.step*a]);
                float u = bottom[image.step*a] + fraction * (bottom[image.step*b] - bottom[image.step*a]);
                dst[x] = (t + row.fraction * (u - t)) * scale + bias;
            }
        }
    };
#ifdef __APPLE__
    // Large detector inputs have independent B/G/R planes. Small OCR crops
    // stay serial to avoid paying dispatch overhead for each text line.
    if (format == Format::Detection && width * height >= 512 * 512) {
        dispatch_apply_f(3, DISPATCH_APPLY_AUTO, &channel, [](void* context, size_t c) {
            (*static_cast<decltype(channel)*>(context))(c);
        });
        return;
    }
#endif
    for (int c = 0; c < 3; ++c) channel(c);
}

Ort::SessionOptions options(int threads) {
    Ort::SessionOptions opts;
    // Variable-size screen crops otherwise pin large per-session buffers
    // between captures, even while the menu-bar process is idle.
    opts.DisableCpuMemArena();
    opts.DisableMemPattern();
#ifdef __APPLE__
    opts.AddConfigEntry("session.use_env_allocators", "1");
    // Share the remaining work in smaller batches when some cores are busy.
    if (threads > 1) opts.AddConfigEntry("session.dynamic_block_base", "4");
#endif
    opts.SetIntraOpNumThreads(threads);
    opts.AddConfigEntry("session.intra_op.allow_spinning", "1");
    opts.AddConfigEntry("session.force_spinning_stop", "1");
    opts.SetGraphOptimizationLevel(GraphOptimizationLevel::ORT_ENABLE_ALL);
    return opts;
}

struct Model {
    Ort::Session session;
    Ort::AllocatorWithDefaultOptions allocator;
    Ort::AllocatedStringPtr input, output;

    Model(Ort::Env& env, const fs::path& path, int threads)
        : session(env, path.c_str(), options(threads)),
          input(session.GetInputNameAllocated(0, allocator)),
          output(session.GetOutputNameAllocated(0, allocator)) {}

    std::vector<Ort::Value> run(FloatBuffer& data, int n, int h, int w,
                                const char** names = nullptr, size_t count = 1) {
        const int64_t shape[] = {n, 3, h, w};
        auto memory = Ort::MemoryInfo::CreateCpu(OrtArenaAllocator, OrtMemTypeDefault);
        auto tensor = Ort::Value::CreateTensor<float>(memory, data.data(), data.size(), shape, 4);
        const char* in = input.get();
        const char* out = output.get();
        return session.Run(Ort::RunOptions{nullptr}, &in, &tensor, 1, names ? names : &out, count);
    }
};

// Desktop text is axis-aligned. Restore the outer stroke margin after the
// DB detector's shrunken text mask, keeping adjacent rows separate.
Boxes textRegions(Model& model, Image image) {
    // Preserve more detail on 4K displays. Recognition always uses the original crop.
    int longest = std::max(image.w, image.h);
    float scale = std::min(1.f, std::clamp(longest * .46f, 1280.f, 1792.f) / longest);
    int w = std::max(1, int(std::round(image.w * scale / 32))) * 32;
    int h = std::max(1, int(std::round(image.h * scale / 32))) * 32;
    FloatBuffer input(3 * h * w, false);
    resize(image, {0, 0, image.w, image.h}, input.data(), w, h, w, Format::Detection);
    auto prediction = model.run(input, 1, h, w);
    auto shape = prediction.front().GetTensorTypeAndShapeInfo().GetShape();
    if (shape.size() != 4 || shape[2] != h || shape[3] != w)
        throw std::runtime_error("unexpected text detector dimensions");
    auto map = prediction[0].GetTensorMutableData<float>();
    Boxes regions;
    std::vector<int> stack;
    constexpr float threshold = .2f;
    for (int i = 0; i < h*w; ++i) {
        if (map[i] < threshold) continue;
        int x0 = w, y0 = h, x1 = 0, y1 = 0, area = 0;
        float score = 0;
        auto push = [&](int k) {
            if (map[k] >= threshold) {
                score += map[k];
                map[k] = 0;
                stack.push_back(k);
            }
        };
        push(i);
        while (!stack.empty()) {
            int k = stack.back();
            stack.pop_back();
            int x = k % w, y = k / w;
            ++area;
            x0 = std::min(x, x0); x1 = std::max(x + 1, x1);
            y0 = std::min(y, y0); y1 = std::max(y + 1, y1);
            if (x) push(k - 1);
            if (x + 1 < w) push(k + 1);
            if (y) push(k - w);
            if (y + 1 < h) push(k + w);
        }
        if (area < 10 || score < .4f * area || x1 - x0 < 3 || y1 - y0 < 2) continue;
        float margin = .7f * (x1-x0) * (y1-y0) / (x1-x0 + y1-y0);
        Rect r = clip(int((x0-margin)*image.w/w), int((y0-margin)*image.h/h),
                      int(std::ceil((x1+margin)*image.w/w)), int(std::ceil((y1+margin)*image.h/h)), image);
        if (r.h > 0 && r.w > 0) regions.push_back(r);
    }
    return regions;
}


std::vector<OcrLine> recognize(Model& model, const std::vector<std::string>& alphabet,
                            Image image, Boxes regions) {
    auto width = [](Rect r) { return std::clamp(int(std::ceil(48.0 * r.w / r.h)), 16, 1536); };
    std::sort(regions.begin(), regions.end(), [&](Rect a, Rect b) { return width(a) < width(b); });
    std::vector<OcrLine> lines;
    constexpr int height = 48, batch = 8;
    for (size_t first = 0; first < regions.size();) {
        int n = 1;
        while (n < batch && first + n < regions.size() &&
               width(regions[first+n]) <= width(regions[first]) * 1.3 + 16) ++n;
        int pitch = (width(regions[first+n-1]) + 15) / 16 * 16;
        int step = 3 * height * pitch;
        FloatBuffer input(n * step);
        for (int k = 0; k < n; ++k) {
            Rect r = regions[first+k];
            resize(image, r, input.data() + step * k, width(r), height, pitch, Format::Recognition);
        }
        auto prediction = model.run(input, n, height, pitch);
        auto shape = prediction.front().GetTensorTypeAndShapeInfo().GetShape();
        if (shape.size() != 3 || shape[0] != n || size_t(shape[2]) != alphabet.size())
            throw std::runtime_error("recognition dictionary mismatch");
        auto data = prediction[0].GetTensorData<float>();
        for (int k = 0; k < n; ++k) {
            Rect r = regions[first+k];
            OcrLine line{r, {}, {}};
            int previous = 0;
            for (int t = 0; t < shape[1]; ++t, data += shape[2]) {
                int index = int(std::max_element(data, data + shape[2]) - data);
                if (index && index != previous) {
                    const auto& glyph = alphabet[index];
                    int x = int((t + .5) * pitch / shape[1] * r.w / width(r));
                    line.text += glyph;
                    line.centers.insert(line.centers.end(), glyph.size(), std::min(r.w, x));
                }
                previous = index;
            }
            lines.push_back(std::move(line));
        }
        first += n;
    }
    return lines;
}

Rect enclosing(Rect a, Rect b) {
    int x = std::min(a.x,b.x), y = std::min(a.y,b.y);
    return {x,y,std::max(a.x+a.w,b.x+b.w)-x,std::max(a.y+a.h,b.y+b.h)-y};
}

bool intersects(Rect a, Rect b) {
    return a.x < b.x+b.w && b.x < a.x+a.w && a.y < b.y+b.h && b.y < a.y+a.h;
}

// A date by itself is not sensitive. Accept it below a form label, or on a
// card where the nearby ID encodes that same birth date.
bool birthContext(const std::string& text, Rect box, const std::vector<OcrLine>& lines) {
    if (!isBirthDate(text)) return false;
    std::string digits;
    int group = 0;
    for (unsigned char c : text) {
        if (c >= '0' && c <= '9') {
            digits += c;
            ++group;
        } else {
            if (group == 1) digits.insert(digits.size()-1,1,'0');
            group = 0;
        }
    }
    if (group == 1) digits.insert(digits.size()-1,1,'0');
    for (const auto& line : lines) {
        Rect r = line.box;
        int gap = box.y-r.y-r.h;
        if (gap >= -r.h/4 && gap <= 2*r.h && r.x < box.x+box.w &&
            r.x+r.w > box.x && isBirthLabel(line.text)) return true;
        if (r.y <= box.y || r.y-box.y > 12*box.h || std::abs(r.x-box.x) > 9*box.h ||
            (digits.size()!=6 && digits.size()!=8)) continue;
        std::string code;
        for (char c : line.text) {
            if ((c >= '0' && c <= '9') || c == 'x' || c == 'X') code += c;
        }
        if (code.size()==18 && code.compare(6,digits.size(),digits)==0) return true;
    }
    return false;
}

// A bare profile cue can be a column heading. Look for two other
// cells on the same baseline with a vertical rule at each leading edge.
// This works across languages, even when individual columns are reordered.
bool gridHeading(Rect key, const std::vector<OcrLine>& lines, Image image) {
    int mid = key.y+key.h/2;
    auto divider = [&](Rect cell) {
        int dx = std::max(2,key.h/6);
        int left = std::max(dx,cell.x-key.h/2);
        int right = std::min(image.w-dx,cell.x+key.h/4);
        // A sort icon or a sticker may occlude the rule in the header.
        // Its continuation below the baseline is equivalent evidence.
        int span = key.h*3/2;
        for (int top : {mid-span/2,mid+span/2}) {
            if (top < 0 || top+span > image.h) continue;
            for (int x=left; x<right; ++x) {
                int hits = 0;
                for (int y=top; y<top+span; ++y) {
                    auto p = image.pixels + y*image.stride + x*image.step;
                    auto contrast = [&](int offset) {
                        int delta = 0;
                        for (int c=0; c<3; ++c)
                            delta = std::max(delta,std::abs(p[c]-p[c+offset*image.step]));
                        return delta;
                    };
                    if (contrast(-dx) >= 16 && contrast(dx) >= 16) ++hits;
                }
                if (hits*4 >= 3*span) return true;
            }
        }
        return false;
    };
    int count = 0, end = key.x + key.w;
    for (const auto& item : lines) {
        auto r = item.box;
        if (r.x <= end || std::abs(2*r.y+r.h-2*mid) > key.h) continue;
        if (!divider(r)) return false; // A nearby value takes priority over a distant grid.
        end = r.x+r.w;
        if (++count == 2) return true;
    }
    return false;
}

// The description starts below the label. A value can be centered
// between them, far beyond the usual limits for joining OCR fragments.
void protectProfileRows(Boxes& masks, const std::vector<OcrLine>& lines, Image image,
                        std::vector<bool>& used) {
    struct Row { Rect key, value; bool centered; };
    std::vector<Row> rows;
    for (size_t i=0; i<lines.size(); ++i) {
        const auto& line = lines[i];
        if (!isProfileLabel(line.text)) continue;
        Rect key = line.box, value{};
        if (gridHeading(key,lines,image) && isProfileLabel(line.text,true)) {
            // Consume only the heading. Independently scan every other cell.
            used[i] = true;
            continue;
        }
        bool hasHelp = false;
        for (const auto& candidate : lines) {
            Rect r = candidate.box;
            const int dy = (2*r.y+r.h) - (2*key.y+key.h);
            if (std::abs(r.x-key.x) <= key.h && dy > key.h && dy < 4*key.h &&
                r.w > key.w && !isSensitiveLabel(candidate.text)) hasHelp = true;
            if (r.x < key.x+key.w+2*key.h || r.h*2 < key.h || r.h > 2*key.h ||
                dy < -key.h || dy > 2*key.h) continue;
            if (isSensitiveLabel(candidate.text) || isProfilePlaceholder(candidate.text)) break;
            if (value.w && (r.x-value.x-value.w > key.h ||
                std::abs(2*r.y+r.h-2*value.y-value.h) > key.h)) break;
            value = value.w ? enclosing(value,r) : r;
        }
        if (!value.w) continue;
        int dy = (2*value.y+value.h) - (2*key.y+key.h);
        rows.push_back({key,value,hasHelp && dy > key.h/2});
    }
    for (const auto& row : rows) {
        // A centered value and a left-aligned description identify even
        // an isolated row. Otherwise require a second aligned pair.
        auto aligned = [&](const Row& other) {
            int h = row.key.h;
            int dy = std::abs(row.key.y-other.key.y);
            if (dy < 2*h || dy > 8*h || std::abs(row.key.x-other.key.x) > h) return false;
            int dx = row.value.x-other.value.x;
            return std::abs(dx) <= 2*h || std::abs(dx+row.value.w-other.value.w) <= 2*h;
        };
        if (row.centered || std::any_of(rows.begin(),rows.end(),aligned))
            masks.push_back(padded(row.value,3,2,image));
    }
}

// Reconnect fragments on the same baseline (split phone numbers, form
// labels and their values). Do not carry a label across unrelated columns.
Boxes masks(std::vector<OcrLine> lines, Image image, const Boxes& regions) {
    std::sort(lines.begin(), lines.end(), [](const OcrLine& a, const OcrLine& b) {
        return a.box.x < b.box.x;
    });
    Boxes result;
    std::vector<bool> used(lines.size());
    protectProfileRows(result,lines,image,used);
    for (size_t i = 0; i < lines.size(); ++i) {
        if (used[i]) continue;
        auto last = lines[i].box;
        std::string text;
        std::vector<std::pair<size_t, OcrLine*>> row;
        for (size_t j = i; j < lines.size(); ++j) {
            if (used[j]) continue;
            auto& line = lines[j];
            auto r = line.box;
            int gap = r.x - last.x - last.w;
            int dy = std::abs((2*r.y+r.h) - (2*last.y+last.h));
            if (gap > 10 * last.h) break;
            if (dy > std::max(r.h, last.h) * .72 || (j != i && gap < -last.h)) continue;
            if (j != i && gap > 1.6 * last.h) {
                const auto& cue = row.back().second->text;
                if (!isSensitiveLabel(cue)) break;
                if (isProfileLabel(cue) && isProfilePlaceholder(line.text)) break;
            }
            // Overlapping OCR crops can read the first digit twice, as in
            // "出生2" + "2000年…". Only trim a duplicate after a birth label.
            if (gap < 0 && !row.empty() && !line.text.empty()) {
                auto& prev = *row.back().second;
                if (!prev.text.empty() && prev.text.back() == line.text.front() &&
                    line.text.front() >= '0' && line.text.front() <= '9' &&
                    isBirthLabel(prev.text.substr(0,prev.text.size()-1))) {
                    prev.text.pop_back();
                    prev.centers.pop_back();
                    text.pop_back();
                }
            }
            if (!row.empty()) text += " ";
            row.emplace_back(text.size(), &line);
            text += line.text;
            last = r;
            used[j] = true;
        }
        auto spans = sensitiveSpans(text);
        Rect rowBounds = enclosing(lines[i].box,last);
        if (spans.empty() && birthContext(text,rowBounds,lines)) {
            result.push_back(padded(rowBounds,3,2,image));
            continue;
        }
        // A partial entity must never turn off full-value masking after
        // an explicit field label, or suppress a contextual birth date.
        const size_t ruleCount = spans.size();
#ifdef SNAPSHADE_PADDLE_LAC
        lac::addEntities(text,spans);
#endif
        bool followsLabel = false;
        Boxes values(spans.size());
        for (auto [start, line] : row) {
            auto r = line->box;
            size_t end = start + line->text.size();
            bool label = isSensitiveLabel(line->text);
            if (!label) {
                bool matched = false;
                for (size_t k = 0; k < spans.size(); ++k) {
                    auto span = spans[k];
                    if (span.end <= start || span.begin >= end || start == end) continue;
                    int pad = std::max(4, int(r.h * .55));
                    int left = span.begin <= start ? -3 : line->centers[span.begin-start] - pad;
                    int right = span.end >= end ? r.w + 3 : line->centers[span.end-start-1] + pad;
                    Rect piece = clip(r.x+left, r.y-2, r.x+right, r.y+r.h+2, image);
                    // One sticker per value, including spaces between date components.
                    values[k] = values[k].w ? enclosing(values[k],piece) : piece;
                    if (k < ruleCount) matched = true;
                }
                if (followsLabel && !matched)
                    result.push_back(padded(r, 3, 2, image));
            }
            followsLabel = label;
        }
        for (Rect value : values) if (value.w > 0) result.push_back(value);
    }
    // Merge adjacent OCR fragments for a single value into one sticker.
    Boxes merged;
    for (Rect r : result) {
        auto it = std::find_if(merged.begin(),merged.end(),[&](Rect other) {
            return std::abs((2*r.y+r.h)-(2*other.y+other.h)) < std::max(r.h,other.h)*.65 &&
                   intersects(padded(r,std::min(r.h,other.h)/3,0,image),other);
        });
        if (it == merged.end()) merged.push_back(r);
        else *it = enclosing(*it,r);
    }
    protectCardFields(merged,lines,regions,image);
    return merged;
}

// Deskew only candidate text strips. A rotated image here is a pair of
// signed strides into the same frozen BGRA buffer, never a second screenshot.
Image quarterTurn(Image src, bool clockwise) {
    if (clockwise) return {src.pixels+(src.h-1)*src.stride,src.h,src.w,4,-src.stride};
    return {src.pixels+(src.w-1)*4,src.h,src.w,-4,src.stride};
}

Rect quarterTurn(Rect r, Image src, bool clockwise) {
    if (clockwise) return {src.h-r.y-r.h,r.x,r.h,r.w};
    return {r.y,src.w-r.x-r.w,r.h,r.w};
}

// Some vertical strings consist of upright digits. Find the blank scanlines
// between characters and lay the glyphs out horizontally for the same reader.
bool stackedNumber(Model& model, const std::vector<std::string>& alphabet, Image image, Rect column) {
    if (column.h < 8*column.w || column.w < 6) return false;
    std::vector<int> contrast(column.h);
    for (int row=0; row<column.h; ++row) {
        auto p = image.pixels + (column.y+row)*image.stride + column.x*4;
        int low = 255, high = 0;
        for (int x=0; x<column.w; ++x,p+=4) {
            const int luma = (p[0]+2*p[1]+p[2])/4;
            low = std::min(low,luma);
            high = std::max(high,luma);
        }
        contrast[row] = high-low;
    }
    const int threshold = std::max(24,*std::max_element(contrast.begin(),contrast.end())/3);
    Boxes glyphs;
    for (int i=0; i<column.h;) {
        if (contrast[i] < threshold) { ++i; continue; }
        int start = i;
        while (i<column.h && contrast[i]>=threshold) ++i;
        if (i-start >= std::max(3,column.w/4))
            glyphs.push_back({column.x,column.y+start,column.w,i-start});
    }
    if (glyphs.size()<15 || glyphs.size()>28) return false;
    // Keep the padding between characters narrow enough for a CTC text line.
    int cell = std::min(column.w, int(column.h/glyphs.size()));
    int h = int(column.h/glyphs.size());
    if (h < 5 || h > column.w*3) return false;
    int w = int(glyphs.size())*cell;
    std::vector<uint8_t> strip(size_t(w)*h*4);
    for (int i=0; i<int(glyphs.size()); ++i) {
        Rect r = glyphs[i];
        int start = r.y+(r.h-h)/2;
        int left = r.x+(r.w-cell)/2;
        for (int y=0; y<h; ++y) {
            int srcY = std::clamp(start+y,column.y,column.y+column.h-1);
            auto src = image.pixels+srcY*image.stride+left*4;
            std::copy_n(src,cell*4,strip.data()+(y*w+i*cell)*4);
        }
    }
    auto result = recognize(model,alphabet,{strip.data(),w,h,w*4},{{0,0,w,h}});
    const auto& text = result.front().text;
    int digits = int(std::count_if(text.begin(),text.end(),[](char c){return c>='0' && c<='9';}));
    return digits >= 14 && (glyphs.size()==18 || !sensitiveSpans(text).empty());
}

struct VerticalResult {
    Boxes boxes;
    bool checkFaces[2] = {}; // counterclockwise, clockwise
};

VerticalResult verticalMasks(Model& model, const std::vector<std::string>& alphabet, Image image,
                             const Boxes& regions) {
    Boxes strips;
    for (Rect r : regions) if (r.h >= 2*r.w && r.h >= 15) strips.push_back(r);
    if (strips.empty()) return {};
    // Short rotated labels and individual date components may be nearly
    // square. Include the ones aligned with a longer vertical text strip.
    const auto tall = strips.size();
    for (Rect r : regions) {
        if (r.h >= 2*r.w || r.w > 2*r.h) continue;
        for (size_t i=0; i<tall; ++i) {
            Rect s = strips[i];
            if (std::abs(2*r.x+r.w-2*s.x-s.w) > s.w || r.w > 2*s.w) continue;
            if (r.y > s.y+s.h+5*s.w || s.y > r.y+r.h+5*s.w) continue;
            strips.push_back(r);
            break;
        }
    }
    VerticalResult result;
    auto& found = result.boxes;
    for (bool clockwise : {false,true}) {
        Image view = quarterTurn(image,clockwise);
        Boxes rotated;
        for (Rect r : strips) rotated.push_back(quarterTurn(r,image,clockwise));
        auto lines = recognize(model,alphabet,view,std::move(rotated));
        // Keep short name/label boxes as geometry even if OCR skipped them.
        Boxes layout;
        layout.reserve(regions.size());
        for (Rect r : regions) layout.push_back(quarterTurn(r,image,clockwise));
        auto detected = masks(std::move(lines),view,layout);
        // Retry portraits only in a direction with a long value or several
        // sensitive fields. A vertical heading alone shouldn't add a face pass.
        result.checkFaces[clockwise] = detected.size() >= 2 ||
            std::any_of(detected.begin(),detected.end(),[](Rect b){return b.w >= 6*b.h;});
        for (auto box : detected) {
            found.push_back(quarterTurn(box,view,!clockwise));
        }
    }
    for (Rect r : strips) {
        if (r.h < 5*r.w) continue;
        // A detector may split the first or last digit off a long column.
        for (Rect piece : regions) {
            if (piece.w > r.w*1.4 || std::abs(2*piece.x+piece.w-2*r.x-r.w)>r.w*.65) continue;
            if (piece.y > r.y+r.h+r.w || piece.y+piece.h < r.y-r.w) continue;
            r = enclosing(r,piece);
        }
        if (std::any_of(found.begin(),found.end(),[&](Rect b){return intersects(b,r);})) continue;
        if (stackedNumber(model,alphabet,image,r))
            found.push_back(padded(r,2,3,image));
    }
    return result;
}

bool sameFace(Rect r, Rect q) {
    int overlap = std::max(0, std::min(q.x+q.w,r.x+r.w)-std::max(q.x,r.x)) *
                  std::max(0, std::min(q.y+q.h,r.y+r.h)-std::max(q.y,r.y));
    return overlap > .3f * (r.w*r.h + q.w*q.h - overlap);
}

Boxes faces(Model& model, Image image) {
    constexpr int side = 640;
    FloatBuffer input(3 * side * side);
    // Fit the screen into YuNet's fixed-size canvas with padding, not stretching.
    float ratio = float(side) / std::max(image.w, image.h);
    int w = std::clamp(int(image.w * ratio), 1, side);
    int h = std::clamp(int(image.h * ratio), 1, side);
    resize(image, {0,0,image.w,image.h}, input.data(), w, h, side, Format::Face, side);
    const char* names[] = {"cls_8", "cls_16", "cls_32", "obj_8", "obj_16", "obj_32",
                           "bbox_8", "bbox_16", "bbox_32"};
    auto values = model.run(input, 1, side, side, names, 9);
    std::vector<std::pair<float,Rect>> candidates;
    for (int level = 0; level < 3; ++level) {
        int stride = 8 << level;
        int grid = side/stride;
        auto cls = values[level].GetTensorData<float>();
        auto obj = values[level+3].GetTensorData<float>();
        auto boxes = values[level+6].GetTensorData<float>();
        for (int k = 0; k < grid * grid; ++k) {
            float score = cls[k] * obj[k];
            if (score < .72f * .72f) continue;
            auto b = boxes + k*4;
            float x = (k % grid + b[0]) * stride / ratio;
            float y = (k / grid + b[1]) * stride / ratio;
            float dx = std::exp(b[2]) * stride * .62f / ratio;
            float dy = std::exp(b[3]) * stride * .64f / ratio;
            auto r = clip(int(x-dx), int(y-dy), int(x+dx), int(y+dy), image);
            if (r.w > 0 && r.h > 0) candidates.emplace_back(score,r);
        }
    }
    std::sort(candidates.begin(), candidates.end(), [](auto& a, auto& b) { return a.first > b.first; });
    Boxes result;
    for (auto& candidate : candidates) {
        auto r = candidate.second;
        bool duplicate = std::any_of(result.begin(), result.end(), [&](Rect q) { return sameFace(r,q); });
        if (!duplicate) result.push_back(r);
    }
    // YuNet locates facial features. Leave room for the hairline and ears
    // after deduplication, while "up" still follows the portrait orientation.
    for (auto& r : result) {
        int sidePad = (r.w+11)/12;
        r = clip(r.x-sidePad, r.y-(r.h+4)/5, r.x+r.w+sidePad, r.y+r.h, image);
    }
    return result;
}

Ort::Env localEnvironment() {
    Ort::Env env(ORT_LOGGING_LEVEL_FATAL, "SnapShade");
    env.DisableTelemetryEvents();
    return env;
}

#ifdef __APPLE__
// Register once, even when replacing a warmed engine. ORT keeps a borrowed
// allocator, so the environment must be destroyed before its backing storage.
struct MacRuntime {
    TensorAllocator tensors;
    Ort::Env env = localEnvironment();
    MacRuntime() { env.RegisterAllocator(&tensors); }
};

MacRuntime& runtime() {
    static MacRuntime instance;
    return instance;
}

TensorAllocator& tensorStorage() { return runtime().tensors; }

struct ScanScope {
    ~ScanScope() { runtime().tensors.discardUnused(); }
};
#endif

struct Engine {
#ifdef __APPLE__
    Ort::Env& env = runtime().env;
#else
    Ort::Env env = localEnvironment();
#endif
    const int threads = int(std::clamp(std::thread::hardware_concurrency()/2, 1u, 6u));
    Model detector, reader, face;
    std::vector<std::string> alphabet{""};
    // Load one complete model set. The minimal runtime consumes the fixed
    // graphs produced on the target architecture by scripts/prepare-ort.cpp.
    explicit Engine(const fs::path& path)
        : Engine(path, fs::is_regular_file(path/"det.onnx") ? ".onnx" : ".ort") {}

    Engine(const fs::path& path, const std::string& suffix)
        : detector(env, path/("det" + suffix), threads),
          reader(env, path/("rec" + suffix), threads),
          face(env, path/("yunet" + suffix), 1) {
        std::ifstream file(path/"dict.txt", std::ios::binary);
        std::string line;
        while (std::getline(file, line)) alphabet.push_back(line);
        if (alphabet.size() != 6905) throw std::runtime_error("invalid recognition dictionary");
        alphabet.emplace_back(" ");
        FloatBuffer blank(3 * 640 * 640);
        detector.run(blank, 1, 320, 480);
        reader.run(blank, 1, 48, 320);
        face.run(blank, 1, 640, 640);
    }
};
// Register destruction after the runtime's own lazy globals have been
// initialized, so sessions are torn down before their allocator and locks.
std::unique_ptr<Engine>& sharedEngine() {
#ifdef __APPLE__
    // Even a call to detect() before warmup must create the allocator first.
    (void)runtime();
#endif
    static std::unique_ptr<Engine> instance;
    return instance;
}
} // namespace

void warmup(const std::string& modelDirectory) {
    auto path = fs::u8path(modelDirectory);
#ifdef _WIN32
    // Only search the application directory and System32, never the working directory.
    static HMODULE runtime = LoadLibraryExW(L"onnxruntime.dll", nullptr,
        LOAD_LIBRARY_SEARCH_APPLICATION_DIR | LOAD_LIBRARY_SEARCH_SYSTEM32);
    if (!runtime) throw std::runtime_error("runtime missing");
    auto getAPI = reinterpret_cast<decltype(&OrtGetApiBase)>(GetProcAddress(runtime, "OrtGetApiBase"));
    const OrtApi* api = getAPI ? getAPI()->GetApi(ORT_API_VERSION) : nullptr;
    if (!api) throw std::runtime_error("incompatible runtime");
    Ort::InitApi(api);
#endif
    auto loaded = std::make_unique<Engine>(path);
#ifdef SNAPSHADE_PADDLE_LAC
    lac::load(modelDirectory);
#endif
    sharedEngine() = std::move(loaded);
#ifdef __APPLE__
    runtime().tensors.discardUnused();
#endif
}

Result detect(const uint8_t* bgra, int width, int height, int stride) {
    auto start = Clock::now();
    auto* engine = sharedEngine().get();
    if (!engine || !bgra || width < 1 || height < 1 || width > 32768 || height > 32768 ||
        stride < width * 4 || int64_t(stride) * height > INT32_MAX)
        throw std::invalid_argument("invalid frame or engine");
#ifdef __APPLE__
    // Destroyed after all outputs and the asynchronous visual task.
    ScanScope scratch;
#endif
    Image image{bgra,width,height,stride};
    auto visual = std::async(std::launch::async, [image, engine] {
        return std::make_pair(faces(engine->face,image),findQR(image.pixels,image.w,image.h,image.stride));
    });
    auto regions = textRegions(engine->detector, image);
    auto vertical = verticalMasks(engine->reader, engine->alphabet, image, regions);
    regions.erase(std::remove_if(regions.begin(), regions.end(), [](Rect r) {
        return r.h >= 2*r.w && r.h >= 15;
    }), regions.end());
    auto lines = recognize(engine->reader, engine->alphabet, image, regions);
    // Mask detection reorders and joins fragments. Preserve the original
    // regions for crop and manual-mask checks when the user requests text.
    std::vector<TextRun> runs;
    for (const auto& line : lines)
        if (!line.text.empty()) runs.push_back({line.box, line.text});
    auto boxes = masks(std::move(lines), image, regions);
    boxes.insert(boxes.end(), vertical.boxes.begin(), vertical.boxes.end());
    auto visuals = visual.get();
    auto& portraits = visuals.first;
    for (bool clockwise : {false,true}) {
        if (!vertical.checkFaces[clockwise]) continue;
        Image view = quarterTurn(image,clockwise);
        for (Rect b : faces(engine->face,view)) {
            Rect r = quarterTurn(b,view,!clockwise);
            auto it = std::find_if(portraits.begin(),portraits.end(),[&](Rect q){return sameFace(r,q);});
            if (it == portraits.end()) portraits.push_back(r);
            else *it = enclosing(*it,r);
        }
    }
    boxes.insert(boxes.end(), portraits.begin(), portraits.end());
    boxes.insert(boxes.end(), visuals.second.begin(), visuals.second.end());
    return {std::move(boxes), std::chrono::duration<double,std::milli>(Clock::now()-start).count(), std::move(runs)};
}
} // namespace snap
