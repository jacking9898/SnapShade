#pragma once

#include "Sensitive.hpp"

namespace snap::lac {
// Add candidate name and address spans using the same rules for all platforms.
// The caller keeps all matches already produced by the deterministic rules.
void addEntities(const std::string& text, std::vector<Span>& spans);
} // namespace snap::lac
