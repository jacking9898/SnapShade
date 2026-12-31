#include "Lac.hpp"

#include <algorithm>
#include <atomic>
#include <cmath>
#include <cstdint>
#include <filesystem>
#include <fstream>
#include <limits>
#include <memory>
#include <stdexcept>
#include <unordered_map>

namespace snap::lac {
namespace {
using Floats = std::vector<float>;
constexpr int hidden = 48, gates = 3 * hidden, features = 2 * hidden, classes = 49;
constexpr int vocabulary = 8224, unknown = vocabulary - 1;
constexpr char packedHeader[] = "LAC16v01";
static_assert(sizeof(float) == 4 && sizeof(__fp16) == 2);

void require(bool condition) {
    if (!condition) throw std::runtime_error("Invalid or unavailable LAC assets");
}

void readBytes(std::istream& in, void* data, std::size_t bytes) {
    require(bool(in.read(static_cast<char*>(data), bytes)));
}

template<typename T> T readNumber(std::istream& in) {
    T result;
    readBytes(in, &result, sizeof(result));
    return result;
}

struct Direction {
    Floats inputBias, inputWeights, recurrentBias, recurrentWeights;
};

struct Weights {
    Floats embedding, outputBias, outputWeights, transition;
    Direction directions[4];

    // Fixed graph and tensor order of Baidu's mobile LAC model, little endian.
    // model.nb has a Paddle Lite v0 graph followed by 20 named FP32 tensors.
    // model.fp16 holds the 8-byte version marker and their raw FP16 values only.
    explicit Weights(const std::string& path, bool packed) {
        std::ifstream in(std::filesystem::u8path(path), std::ios::binary);
        if (packed) {
            char magic[8];
            readBytes(in, magic, 8);
            require(std::equal(magic, magic + 8, packedHeader));
        } else {
            require(readNumber<uint16_t>(in) == 0);
            in.seekg(18);
            require(readNumber<uint64_t>(in) == 42273);
            in.seekg(42273, std::ios::cur);
            require(readNumber<uint64_t>(in) == 20);
        }
        tensors([&](Floats& dst, const std::string& key, std::initializer_list<int> shape) {
            std::size_t count = 1;
            for (auto dim : shape) count *= dim;
            dst.resize(count);
            if (packed) {
                std::vector<__fp16> raw(count);
                readBytes(in, raw.data(), count * sizeof(__fp16));
                std::copy(raw.begin(), raw.end(), dst.begin());
            } else {
                require(readNumber<uint64_t>(in) == key.size());
                std::string name(key.size(), ' ');
                readBytes(in, name.data(), name.size());
                require(name == key);
                for (int i = 0; i < 3; ++i) require(readNumber<uint64_t>(in) == 0);
                require(readNumber<uint32_t>(in) == 5);
                require(readNumber<uint64_t>(in) == shape.size());
                for (auto dim : shape) require(readNumber<uint64_t>(in) == uint64_t(dim));
                require(readNumber<uint64_t>(in) == count * sizeof(float));
                readBytes(in, dst.data(), count * sizeof(float));
            }
            for (float v : dst) require(std::isfinite(v) && std::abs(v) <= 65504.f);
        });
        require(in.peek() == std::char_traits<char>::eof() && in.eof());
    }

    template<class F> void tensors(F visit) {
        visit(embedding, "word_emb", {vocabulary, hidden});
        auto projection = [&](int i) {
            auto name = "fc_" + std::to_string(i);
            visit(directions[i].inputBias, name + ".b_0", {gates});
            visit(directions[i].inputWeights, name + ".w_0", {i < 2 ? hidden : features, gates});
        };
        auto recurrent = [&](int i) {
            auto name = "gru_" + std::to_string(i);
            visit(directions[i].recurrentBias, name + ".b_0", {1, gates});
            visit(directions[i].recurrentWeights, name + ".w_0", {hidden, gates});
        };
        projection(0); recurrent(0);
        projection(1); recurrent(1);
        projection(3); projection(2);
        recurrent(3); recurrent(2);
        visit(outputBias, "fc_4.b_0", {classes});
        visit(outputWeights, "fc_4.w_0", {features, classes});
        visit(transition, "crfw", {classes + 2, classes});
    }
};

template<class F> void dictionary(const std::string& path, int bytes, int rows, F visit) {
    std::ifstream in(std::filesystem::u8path(path), std::ios::binary | std::ios::ate);
    require(in.tellg() == bytes);
    in.seekg(0);
    std::string line;
    int index = 0;
    while (std::getline(in, line)) {
        auto tab = line.find('\t');
        require(index < rows && tab != std::string::npos && tab && tab + 1 < line.size());
        visit(index++, line.substr(0, tab), line.substr(tab + 1));
    }
    require(in.eof() && index == rows);
}

template<int inputs, int outputs>
void accumulate(float* __restrict y, const float* __restrict x, const float* __restrict w) {
    for (int i = 0; i < inputs; ++i)
        for (int j = 0; j < outputs; ++j) y[j] += x[i] * w[i * outputs + j];
}

// The second layer consumes both directions of the first, in original text order.
// Paddle GRU stores the two gate matrices together, followed by the candidate matrix.
template<int inputs>
Floats bidirectional(const Floats& input, const Direction* layers) {
    std::size_t length = input.size() / inputs;
    Floats output(length * features);
    for (int reverse = 0; reverse <= 1; ++reverse) {
        const auto& layer = layers[reverse];
        float state[hidden]{}, reset[hidden], x[gates];
        for (std::size_t t = 0; t < length; ++t) {
            std::size_t pos = reverse ? length - 1 - t : t;
            std::copy_n(layer.inputBias.data(), gates, x);
            accumulate<inputs, gates>(x, &input[pos * inputs], layer.inputWeights.data());
            for (int k = 0; k < gates; ++k) x[k] += layer.recurrentBias[k];
            auto weights = layer.recurrentWeights.data();
            accumulate<hidden, features>(x, state, weights);
            for (int k = 0; k < hidden; ++k)
                reset[k] = state[k] / (1.f + std::exp(-x[k + hidden]));
            accumulate<hidden, hidden>(x + features, reset, weights + hidden * features);
            for (int k = 0; k < hidden; ++k) {
                float update = 1.f / (1.f + std::exp(-x[k]));
                state[k] += update * (std::tanh(x[k + features]) - state[k]);
            }
            std::copy_n(state, hidden, &output[pos * features + reverse * hidden]);
        }
    }
    return output;
}

// Viterbi decoding. The first two rows of crfw score start and end transitions.
std::vector<uint8_t> decode(const Floats& encoded, const Weights& weights) {
    std::size_t length = encoded.size() / features;
    std::vector<uint8_t> back(length * classes), result(length);
    float previous[classes], best[classes];
    const auto& transition = weights.transition;
    for (std::size_t t = 0; t < length; ++t) {
        if (!t) {
            std::copy_n(transition.data(), classes, best);
        } else {
            std::fill_n(best, classes, -std::numeric_limits<float>::infinity());
            for (int src = 0; src < classes; ++src) {
                for (int dst = 0; dst < classes; ++dst) {
                    float score = previous[src] + transition[(src + 2) * classes + dst];
                    if (score > best[dst]) {
                        best[dst] = score;
                        back[t * classes + dst] = uint8_t(src);
                    }
                }
            }
        }
        std::copy_n(weights.outputBias.data(), classes, previous);
        accumulate<features, classes>(previous, &encoded[t * features], weights.outputWeights.data());
        for (int j = 0; j < classes; ++j) previous[j] += best[j];
    }
    for (int j = 0; j < classes; ++j) previous[j] += transition[classes + j];
    result.back() = uint8_t(std::max_element(previous, previous + classes) - previous);
    for (std::size_t t = length - 1; t; --t) result[t - 1] = back[t * classes + result[t]];
    return result;
}

struct Model {
    Weights weights;
    std::unordered_map<std::string, int> words;

    Model(const std::string& dir, bool packed)
        : weights(dir + (packed ? "/model.fp16" : "/model.nb"), packed) {
        words.reserve(vocabulary + 5880);
        dictionary(dir + "/word.dic", 72549, vocabulary, [&](int row, auto id, auto token) {
            require(id == std::to_string(row) && words.emplace(token, row).second);
        });
        auto fallback = words.find("OOV");
        require(fallback != words.end() && fallback->second == unknown);
        // Resolve variants against the unmodified vocabulary (one substitution).
        std::unordered_map<std::string, int> variants;
        dictionary(dir + "/q2b.dic", 45051, 5880, [&](int, auto key, auto normalized) {
            auto it = words.find(normalized);
            require(variants.emplace(key, it == words.end() ? unknown : it->second).second);
        });
        for (auto& pair : variants) words[pair.first] = pair.second;

        // tag.dic ends with named-entity aliases for the original POS IDs.
        constexpr int aliases[] = {16, 17, 18, 19, 20, 21, 34, 35, 48};
        constexpr const char* names[] = {"PER-B", "PER-I", "LOC-B", "LOC-I", "ORG-B",
                                         "ORG-I", "TIME-B", "TIME-I", "O"};
        dictionary(dir + "/tag.dic", 425, 57, [&](int row, auto id, auto token) {
            if (row < 48) require(id == std::to_string(row));
            else require(id == std::to_string(aliases[row - 48]) && token == names[row - 48]);
        });
    }

    std::vector<uint8_t> predict(const std::string& text, std::vector<std::size_t>& offsets) const {
        Floats input;
        for (std::size_t i = 0; i < text.size();) {
            auto begin = i++;
            while (i < text.size() && (text[i] & 0xc0) == 0x80) ++i;
            offsets.push_back(begin);
            auto it = words.find(text.substr(begin, i - begin));
            int id = it == words.end() ? unknown : it->second;
            auto start = weights.embedding.data() + id * hidden;
            input.insert(input.end(), start, start + hidden);
        }
        offsets.push_back(text.size());
        auto first = bidirectional<hidden>(input, weights.directions);
        return decode(bidirectional<features>(first, weights.directions + 2), weights);
    }
};

std::shared_ptr<const Model> activeModel;
} // namespace

void load(const std::string& dir) {
    bool packed = std::filesystem::is_regular_file(std::filesystem::u8path(dir) / "model.fp16");
    std::atomic_store(&activeModel, std::make_shared<const Model>(dir, packed));
}

std::vector<Entity> analyze(const std::string& text) {
    if (text.empty()) return {};
    auto model = std::atomic_load(&activeModel);
    if (!model) throw std::logic_error("LAC unavailable");
    std::vector<std::size_t> offsets;
    auto tags = model->predict(text, offsets);
    std::vector<Entity> result;
    for (std::size_t i = 0; i < tags.size(); ++i) {
        auto tag = tags[i];
        if (tag < 16 || tag > 19) continue;
        bool person = tag < 18;
        if ((tag & 1) && !result.empty() && result.back().end == offsets[i] &&
            result.back().person == person)
            result.back().end = offsets[i + 1];
        else
            result.push_back({offsets[i], offsets[i + 1], person});
    }
    return result;
}

#ifdef SNAPSHADE_PACK_LAC
void packWeights(const std::string& source, const std::string& destination) {
    Weights weights(source, false);
    require(!std::filesystem::exists(destination) ||
            !std::filesystem::equivalent(source, destination));
    std::ofstream out(destination, std::ios::binary);
    out.write(packedHeader, 8);
    weights.tensors([&](Floats& values, const std::string&, std::initializer_list<int>) {
        std::vector<__fp16> half(values.begin(), values.end());
        out.write(reinterpret_cast<const char*>(half.data()), half.size() * sizeof(__fp16));
    });
    out.close();
    require(bool(out));
}
#endif
} // namespace snap::lac
