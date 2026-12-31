#pragma once
#include <cstddef>
#include <string>
#include <vector>

namespace snap::lac {
struct Entity {
    std::size_t begin, end; // Half-open byte range in the unnormalized UTF-8 input.
    bool person;           // PER if true, LOC otherwise.
};

// Load one complete model and its dictionaries. Throws on missing or malformed assets.
// Readers already running continue to use their original immutable weights.
void load(const std::string& dir);
std::vector<Entity> analyze(const std::string& utf8);
} // namespace snap::lac
