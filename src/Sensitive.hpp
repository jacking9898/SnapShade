#pragma once
#include <cstddef>
#include <string>
#include <vector>

namespace snap {
struct Span { std::size_t begin, end; };

// Sorted, non-overlapping [begin,end) ranges in the original UTF-8 bytes.
std::vector<Span> sensitiveSpans(const std::string& text);
bool isSensitiveLabel(const std::string& text);
bool isProfileLabel(const std::string& text, bool bareOnly = false);
bool isProfilePlaceholder(const std::string& text);
bool isBirthLabel(const std::string& text);
// Date shape only. The caller must establish document or label context.
bool isBirthDate(const std::string& text);
} // namespace snap
