#include "Sensitive.hpp"
#include <algorithm>
#include <string_view>

namespace snap {
namespace {
using View = std::u32string_view;
using std::size_t;

bool digit(char32_t c) { return c >= U'0' && c <= U'9'; }
bool alpha(char32_t c) { return c >= U'a' && c <= U'z'; }
bool word(char32_t c) { return digit(c) || alpha(c) || c == U'_'; }
bool han(char32_t c) { return c >= 0x3400 && c <= 0x9fff; }
bool oneOf(char32_t c, View set) { return set.find(c) != View::npos; }

// Fold full-width OCR output and remove horizontal whitespace but retain the
// original byte extents. Gaps still distinguish e.g. "name" from "filename".
struct Line {
    std::u32string s;
    std::vector<Span> bytes;

    explicit Line(const std::string& text) {
        s.reserve(text.size());
        bytes.reserve(text.size());
        for (size_t i = 0; i < text.size();) {
            const size_t start = i;
            char32_t c = static_cast<unsigned char>(text[i++]);
            if (c >= 0x80) {
                int count = c < 0xc2 || c > 0xf4 ? 0 : c < 0xe0 ? 1 : c < 0xf0 ? 2 : 3;
                c = count ? (c & (0x3fu >> count)) : 0xfffd;
                for (; count; --count) {
                    if (i == text.size() || (text[i] & 0xc0) != 0x80) {
                        c = 0xfffd;
                        break;
                    }
                    c = (c << 6) | (text[i++] & 0x3f);
                }
            }
            if (c == U' ' || c == U'\t' || c == 0xa0 || c == 0x3000 ||
                (c >= 0x2000 && c <= 0x200b) || c == 0x202f) continue;
            if (c >= 0xff01 && c <= 0xff5e) c -= 0xfee0;
            if (c >= U'A' && c <= U'Z') c += U'a' - U'A';
            if (oneOf(c, U"‐‑–—−")) c = U'-';
            if (oneOf(c, U"“”")) c = U'"';
            s.push_back(c);
            bytes.push_back({start, i});
        }
    }

    bool gap(size_t i) const {
        return i == 0 || i == s.size() || bytes[i - 1].end != bytes[i].begin;
    }
};

enum class Kind { Name, Address, Number, Identity, Birth, Secret, Account };
struct Label { View text; Kind kind; };

// Spaces are already folded, so "API Key" and "apiKey" use the same entry.
constexpr Label labels[] = {
    {U"收件人姓名", Kind::Name}, {U"真实姓名", Kind::Name}, {U"姓名拼音", Kind::Name},
    {U"联系人", Kind::Name}, {U"收件人", Kind::Name}, {U"收货人", Kind::Name},
    {U"持卡人", Kind::Name}, {U"姓名", Kind::Name}, {U"昵称", Kind::Name},
    {U"displayname", Kind::Name}, {U"fullname", Kind::Name}, {U"name", Kind::Name},
    {U"家庭住址", Kind::Address}, {U"通讯地址", Kind::Address},
    {U"居住地址", Kind::Address}, {U"收货地址", Kind::Address}, {U"收件地址", Kind::Address},
    {U"详细地址", Kind::Address}, {U"住址", Kind::Address}, {U"地址", Kind::Address},
    {U"address", Kind::Address},
    {U"手机号码", Kind::Number}, {U"手机号", Kind::Number}, {U"手机", Kind::Number},
    {U"联系电话", Kind::Number}, {U"联系方式", Kind::Number},
    {U"电话号码", Kind::Number}, {U"电话", Kind::Number}, {U"座机", Kind::Number},
    {U"出生年月日", Kind::Birth}, {U"出生日期", Kind::Birth}, {U"出生年月", Kind::Birth},
    {U"出生", Kind::Birth}, {U"生日", Kind::Birth}, {U"dateofbirth", Kind::Birth},
    {U"birthdate", Kind::Birth}, {U"birthday", Kind::Birth}, {U"dob", Kind::Birth},
    {U"d.o.b.", Kind::Birth}, {U"d.o.b", Kind::Birth},
    {U"公民身份号码", Kind::Identity}, {U"身份号码", Kind::Identity},
    {U"身份证号码", Kind::Identity}, {U"身份证号", Kind::Identity}, {U"身份证", Kind::Identity},
    {U"证件号码", Kind::Number}, {U"证件号", Kind::Number}, {U"护照号", Kind::Number},
    {U"银行卡号", Kind::Number}, {U"银行卡", Kind::Number}, {U"卡号", Kind::Number},
    {U"验证码", Kind::Number}, {U"ip地址", Kind::Number}, {U"ip", Kind::Number},
    {U"phonenumber", Kind::Number}, {U"phone", Kind::Number}, {U"tel", Kind::Number},
    {U"mobile", Kind::Number}, {U"cardnumber", Kind::Number}, {U"ssn", Kind::Number},
    {U"电子邮箱", Kind::Account}, {U"邮箱地址", Kind::Account}, {U"邮箱", Kind::Account}, {U"邮件地址", Kind::Account},
    {U"用户名", Kind::Account}, {U"账号", Kind::Account}, {U"帐号", Kind::Account},
    {U"微信号", Kind::Account}, {U"username", Kind::Account},
    {U"emailaddress", Kind::Account}, {U"email", Kind::Account},
    {U"e-mail", Kind::Account}, {U"account", Kind::Account},
    {U"登录密码", Kind::Secret}, {U"密码", Kind::Secret}, {U"口令", Kind::Secret},
    {U"密钥", Kind::Secret}, {U"令牌", Kind::Secret}, {U"凭证", Kind::Secret},
    {U"password", Kind::Secret}, {U"passwd", Kind::Secret}, {U"pwd", Kind::Secret},
    {U"authorization", Kind::Secret}, {U"bearer", Kind::Secret}, {U"cookie", Kind::Secret},
    {U"token", Kind::Secret}, {U"access_token", Kind::Secret}, {U"accesstoken", Kind::Secret},
    {U"refresh_token", Kind::Secret}, {U"api_key", Kind::Secret}, {U"apikey", Kind::Secret},
    {U"api-key", Kind::Secret}, {U"x-api-key", Kind::Secret}, {U"accesskey", Kind::Secret},
    {U"secretkey", Kind::Secret}, {U"client_secret", Kind::Secret}, {U"secret", Kind::Secret},
    {U"appsecret", Kind::Secret}, {U"api_token", Kind::Secret}, {U"apitoken", Kind::Secret}
};

struct Field { size_t start, value; Kind kind; bool explicitValue; };

// Implicit English fields can also occur in UI help. Match the prose
// around the cue, never suppress the rest of the line (e.g. a real email).
bool helpText(const Line& line, const Label& label, size_t i, size_t j) {
    View s = line.s;
    if (label.kind != Kind::Name && label.kind != Kind::Account) return false;
    auto tail = s.substr(j);
    if (han(s[i])) {
        if (label.text == U"邮箱" && tail.substr(0,2) == U"通知") return true;
        return tail.substr(0,2) == U"用于" || tail.substr(0,3) == U"仅用于";
    }
    if (!line.gap(i) || !line.gap(j)) return false;
    auto follows = [&](View word) {
        return i >= word.size() && line.gap(i-word.size()) &&
               s.substr(i-word.size(),word.size()) == word;
    };
    auto startsWith = [&](View prefix) {
        return tail.substr(0,prefix.size()) == prefix &&
               (tail.size() == prefix.size() || line.gap(j+prefix.size()) || !word(tail[prefix.size()]));
    };
    // OCR can split help text mid-word at a sticker or crop.
    if (label.text == U"email" && follows(U"the")) {
        constexpr View address = U"address";
        for (size_t n = 4; n <= address.size(); ++n)
            if (startsWith(address.substr(0,n))) return true;
    }
    auto anyNext = [&](std::initializer_list<View> words) {
        return std::any_of(words.begin(),words.end(),startsWith);
    };
    if (label.text == U"account") {
        if (follows(U"delete") || follows(U"apply") ||
            (follows(U"for") && startsWith(U"recovery"))) return true;
        if (follows(U"your") || follows(U"review") || follows(U"manage") || follows(U"receive"))
            return anyNext({U"details", U"settings", U"preferences", U"information", U"and", U"data",
                            U"is", U"recovery", U"updates", U"access", U"security"});
    }
    if ((label.text == U"email" || label.text == U"e-mail") &&
        anyNext({U"notifications", U"preferences", U"settings"})) return true;
    if (label.text == U"emailaddress" && startsWith(U"is")) return true;
    // Descriptive clauses after a field, e.g. "The name visible to ...".
    if (follows(U"the") || follows(U"display") || follows(U"your") || follows(U"unique"))
        return anyNext({U"used", U"shown", U"associated", U"linked", U"that", U"you",
                        U"visible", U"displayed", U"on", U"for", U"we"});
    return false;
}

std::vector<Field> fields(const Line& line) {
    const View s = line.s;
    std::vector<Field> result;
    for (size_t i = 0; i < s.size(); ++i) {
        if (!alpha(s[i]) && !han(s[i])) continue;
        if (!line.gap(i) && alpha(s[i]) && word(s[i - 1])) continue;
        for (const auto& label : labels) {
            if (s[i] != label.text.front() || s.substr(i, label.text.size()) != label.text) continue;
            size_t j = i + label.text.size();
            if (j < s.size() && oneOf(s[j], U"\"'") && i && s[j] == s[i - 1]) ++j;
            bool sep = j < s.size() && oneOf(s[j], U":=");
            if (sep) {
                ++j;
                if (j < s.size() && oneOf(s[j], U"\"'")) ++j;
            } else if (j < s.size()) {
                if (helpText(line,label,i,j)) {
                    i = j-1; // Consume the entire cue, including "address" in "email address".
                    break;
                }
                // Without a delimiter avoid e.g. "请输入密码" and "nameplate".
                // In "Name it ... and leave ..." the verb introduces a
                // setup instruction. Only skip this implicit field when
                // a second verb confirms the reading. "Name: ..." still wins.
                if (label.text == U"name" && line.gap(j) && s.substr(j,2) == U"it" &&
                    j+2 < s.size() && line.gap(j+2)) {
                    size_t k = s.find(U"and",j+3);
                    if (k != View::npos && k-j < 48 && line.gap(k) && line.gap(k+3) &&
                        (s.substr(k+3,5) == U"leave" || s.substr(k+3,4) == U"save" ||
                         s.substr(k+3,5) == U"click")) continue;
                }
                bool numericField = label.kind == Kind::Birth || label.kind == Kind::Identity;
                if (numericField && !digit(s[j]) && s[j] != U'*') continue;
                if (!numericField && alpha(s[i]) && !line.gap(j) && word(s[j])) continue;
                if (!numericField && han(s[i]) && !line.gap(i) && han(s[i - 1])) continue;
                if (label.kind == Kind::Number && !digit(s[j]) && !oneOf(s[j], U"+(")) continue;
                if (label.kind == Kind::Secret && han(s[j]) && !line.gap(j)) continue;
            }
            result.push_back({i, j, label.kind, sep});
            i = j - 1;
            break;
        }
    }
    return result;
}

const Label* singleLabel(const Line& line) {
    View s = line.s;
    while (!s.empty() && oneOf(s.front(), U"*\"'【[")) s.remove_prefix(1);
    while (!s.empty() && oneOf(s.back(), U":=*\"'】]")) s.remove_suffix(1);
    for (const auto& label : labels) if (s == label.text) return &label;
    return nullptr;
}

// Only consume the date itself. OCR can join the next field into the same
// text box, or insert whitespace between any digit and its 年/月/日 marker.
size_t dateEnd(const Line& line, size_t start, size_t limit, bool labelled) {
    const View s = View(line.s).substr(0, limit);
    size_t i = start;
    auto read = [&](size_t maxDigits) {
        int n = 0;
        size_t begin = i;
        while (i < s.size() && i-begin < maxDigits && digit(s[i]))
            n = n*10 + int(s[i++] - U'0');
        return n;
    };
    auto take = [&](char32_t c) {
        if (i == s.size() || s[i] != c) return false;
        ++i;
        return true;
    };
    auto month = [](int n) { return n >= 1 && n <= 12; };
    auto day = [](int n) { return n >= 1 && n <= 31; };
    auto year = [](int n) { return n >= 1800 && n <= 2099; };
    int first = read(4);
    if (!first || i == s.size()) return start;
    bool yearFirst = year(first);
    if (yearFirst && take(U'年')) {
        if (!month(read(2)) || !take(U'月')) return start;
        if (i == s.size() || !digit(s[i])) return i;
        if (!day(read(2))) return start;
        if (i < s.size() && oneOf(s[i], U"日号")) ++i;
        return i;
    }
    if (labelled && month(first) && take(U'月')) {
        if (!day(read(2))) return start;
        if (i < s.size() && oneOf(s[i], U"日号")) ++i;
        return i;
    }
    if (oneOf(s[i], U"-/.")) {
        char32_t separator = s[i++];
        int second = read(2);
        if (yearFirst) {
            if (!month(second)) return start;
            if (take(separator) && !day(read(2))) return start;
        } else {
            // Accept both month-first and day-first DOB fields.
            if (!(month(first) && day(second)) && !(day(first) && month(second))) return start;
            if (take(separator)) {
                if (!year(read(4))) return start;
            } else if (!labelled) return start;
        }
        return i;
    }
    if (!yearFirst || !digit(s[i])) return start;
    // YYYYMMDD, YYYY MM DD or a single-digit month/day with OCR spaces.
    size_t suffix = i;
    int value = read(4);
    bool valid = false;
    switch (i-suffix) {
    case 1:
        valid = line.gap(suffix) && month(value);
        break;
    case 2:
        valid = month(value) || (line.gap(suffix+1) && month(value/10) && day(value%10));
        break;
    case 3:
        valid = (line.gap(suffix+1) && month(value/100) && day(value%100)) ||
                (line.gap(suffix+2) && month(value/10) && day(value%10));
        break;
    case 4:
        valid = month(value/100) && day(value%100);
        break;
    }
    return valid ? i : start;
}

bool luhn(View digits) {

    unsigned sum = 0;
    bool twice = false;
    for (auto i = digits.rbegin(); i != digits.rend(); ++i) {
        unsigned n = *i - U'0';
        if (twice) n *= 2;
        sum += n > 9 ? n - 9 : n;
        twice = !twice;
    }
    return sum % 10 == 0;
}

bool numericMatch(View d, bool plus, size_t group, bool checkX) {
    const size_t n = d.size();
    if (n == 18 || (n == 17 && checkX)) {
        int year = (d[6] - U'0') * 1000 + (d[7] - U'0') * 100 +
                   (d[8] - U'0') * 10 + (d[9] - U'0');
        int month = (d[10] - U'0') * 10 + d[11] - U'0';
        int day = (d[12] - U'0') * 10 + d[13] - U'0';
        if (year >= 1800 && year <= 2099 && month >= 1 && month <= 12 && day >= 1 && day <= 31)
            return true;
    }
    if (plus && n >= 8 && n <= 15) return true;
    if (n >= 13 && n <= 19 && d[0] != U'0' && (luhn(d) || d.substr(0, 2) == U"62" ||
        (group && (n == 16 || n == 19) && oneOf(d[0], U"3456")))) return true;
    if (n == 15 && d.substr(0, 4) == U"0086") d.remove_prefix(4);
    if (d.size() == 13 && d.substr(0, 2) == U"86") d.remove_prefix(2);
    if (d.size() == 11 && d[0] == U'1' && (d[1] >= U'3' || group == 1)) return true;
    if (n >= 10 && n <= 12 && d[0] == U'0' && d[1] != U'0') return true;
    return n == 10 && (group == 3 || d.substr(0, 3) == U"400" || d.substr(0, 3) == U"800");
}

size_t numberEnd(const Line& line, size_t start) {
    const View s = line.s;
    bool plus = s[start] == U'+';
    size_t i = start + plus;
    if (i < s.size() && s[i] == U'(') ++i;
    char32_t buffer[19];
    size_t n = 0, best = start;
    size_t group = 0;
    while (i < s.size() && n < 19 && digit(s[i])) {
        buffer[n++] = s[i++];
        const bool x = n == 17 && i < s.size() && s[i] == U'x';
        if (i == s.size() || !digit(s[i]) || line.gap(i)) {
            if (numericMatch({buffer, n}, plus, group, x)) best = i + x;
        }
        if (i < s.size() && oneOf(s[i], U"-()")) {
            ++i;
            if (!group) group = n;
        } else if (line.gap(i)) {
            // A DD-MM-YYYY followed by a time must not become a phone number.
            if (group == 2 && n == 8 && i-start == 10 && dateEnd(line, start, i, false) == i)
                break;
            if (!group) group = n;
        }
    }
    return best;
}

size_t ipv4End(View s, size_t start) {
    size_t i = start;
    for (int part = 0; part < 4; ++part) {
        if (part && (i == s.size() || s[i++] != U'.')) return start;
        unsigned num = 0;
        size_t begin = i;
        while (i < s.size() && digit(s[i]) && i - begin < 3)
            num = num * 10 + s[i++] - U'0';
        if (i == begin || num > 255 || (i < s.size() && digit(s[i]))) return start;
    }
    return i;
}

// Email tokens may have OCR spaces around punctuation. Keep unrelated words
// on either side outside the original result range.
Span emailAt(const Line& line, size_t at) {
    const View s = line.s;
    size_t left = at, right = at + 1, dot = right;
    while (left && (word(s[left - 1]) || oneOf(s[left - 1], U".+%-"))) {
        if (left < at && line.gap(left) && word(s[left - 1]) && word(s[left])) break;
        --left;
    }
    while (right < s.size() && (word(s[right]) || oneOf(s[right], U".-"))) {
        if (right > at + 1 && line.gap(right) && word(s[right - 1]) && word(s[right])) break;
        if (s[right] == U'.' && right + 1 < s.size() && word(s[right + 1])) dot = right;
        ++right;
    }
    while (right > dot && s[right - 1] == U'.') --right;
    if (left == at || dot <= at + 1 || right < dot + 3) return {at, at};
    return {left, right};
}

size_t secretEnd(View s, size_t start) {
    constexpr View prefixes[] = {U"sk-", U"sk_live_", U"ghp_", U"github_pat_", U"akia",
                                 U"xoxb-", U"eyj"};
    for (View prefix : prefixes) {
        if (s.substr(start, prefix.size()) != prefix) continue;
        size_t i = start + prefix.size();
        while (i < s.size() && (word(s[i]) || oneOf(s[i], U".-+/="))) ++i;
        if (i - start >= 16) return i;
    }
    return start;
}
} // namespace

bool isSensitiveLabel(const std::string& text) {
    return singleLabel(Line(text)) != nullptr;
}

bool isProfileLabel(const std::string& text, bool bareOnly) {
    Line line(text);
    const auto* label = singleLabel(line);
    if (bareOnly && label && label->text != line.s) return false;
    // "Account" alone is frequently a page title or sidebar entry.
    return label && (label->kind == Kind::Name ||
                     (label->kind == Kind::Account && label->text != U"account"));
}

// Suppress standalone actions and empty states only when inferring a
// value from layout. Explicit fields and independent patterns still win.
bool isProfilePlaceholder(const std::string& text) {
    Line line(text);
    View s = line.s;
    return s == U"notset" || s == U"notprovided" || s == U"add" || s == U"edit" ||
           s == U"change" || s == U"未设置" || s == U"未填写" || s == U"添加" ||
           s == U"编辑" || s == U"修改";
}

bool isBirthLabel(const std::string& text) {
    const auto* label = singleLabel(Line(text));
    return label && label->kind == Kind::Birth;
}

bool isBirthDate(const std::string& text) {
    const Line line(text);
    return !line.s.empty() && dateEnd(line, 0, line.s.size(), false) == line.s.size();
}

std::vector<Span> sensitiveSpans(const std::string& text) {
    const Line line(text);
    const View s = line.s;
    std::vector<Span> found;
    auto add = [&](size_t start, size_t end) {
        if (start < end) found.push_back({line.bytes[start].begin, line.bytes[end - 1].end});
    };

    auto keys = fields(line);
    for (size_t k = 0; k < keys.size(); ++k) {
        const auto& f = keys[k];
        size_t end = f.value;
        size_t limit = k + 1 < keys.size() ? keys[k + 1].start : s.size();
        if (f.kind == Kind::Birth) {
            add(f.value, dateEnd(line, f.value, limit, true));
            continue;
        }
        if (f.kind == Kind::Identity) {
            while (end < limit && end-f.value < 18 && (digit(s[end]) || oneOf(s[end], U"x*")))
                ++end;
            add(f.value, end);
            continue;
        }
        while (end < limit && !oneOf(s[end], U"\r\n;|。")) {
            if (f.kind != Kind::Secret && oneOf(s[end], U",\"'")) break;
            ++end;
        }
        while (end > f.value && oneOf(s[end - 1], U"\"',}")) --end;
        if (!f.explicitValue && end - f.value < 2) continue;
        add(f.value, end);
    }

    for (size_t i = 0; i < s.size(); ++i) {
        if (s[i] == U'@') {
            auto span = emailAt(line, i);
            add(span.begin, span.end);
        }
        if (digit(s[i]) && (line.gap(i) || !digit(s[i - 1]))) add(i, ipv4End(s, i));
        if ((digit(s[i]) && (line.gap(i) || !digit(s[i - 1]))) || oneOf(s[i], U"+("))
            add(i, numberEnd(line, i));
        if (alpha(s[i]) && (line.gap(i) || !word(s[i - 1]))) {
            auto end = secretEnd(s, i);
            if (end > i) {
                add(i, end);
                i = end - 1;
            }
        }
    }
    std::sort(found.begin(), found.end(), [](Span a, Span b) { return a.begin < b.begin; });
    size_t n = 0;
    for (Span span : found) {
        if (n && found[n - 1].end >= span.begin)
            found[n - 1].end = std::max(found[n - 1].end, span.end);
        else found[n++] = span;
    }
    found.resize(n);
    return found;
}
} // namespace snap
