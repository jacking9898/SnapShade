#include "Entities.hpp"
#include "Lac.hpp"
#include <algorithm>
#include <string_view>

namespace snap::lac {
namespace {
bool addressTail(std::string_view text) {
    // A place by itself is often a region selector or a news headline.
    bool street = false;
    for (auto unit : {"街","路","巷","村","弄","小区","镇","大道","胡同"})
        if (text.find(unit) != text.npos) street = true;
    if (!street) return false;
    for (auto unit : {"号","室","栋","幢","楼","单元","座"})
        if (text.find(unit) != text.npos) return true;
    return false;
}

bool personalName(std::string_view name, bool standalone) {
    // Short actions such as 扫一扫 can also receive a PER tag from LAC.
    if (name.size() < 6 || name.size() > 12 || name.size() % 3) return false;
    for (size_t i=0; i<name.size(); i+=3) {
        auto c = static_cast<unsigned char>(name[i]);
        if (c < 0xe4 || c > 0xe9) return false;
    }
    if (name.size()==9 && name.substr(0,3)==name.substr(6) && name.substr(3,3)=="一")
        return false;
    // Keep rare surnames in isolated roster cells. In longer prose, a
    // common surname serves as an additional check on a partial PER match.
    if (standalone) return true;
    constexpr std::string_view surnames =
        "李王张刘陈杨赵黄周吴徐孙胡朱高林何郭马罗梁宋郑谢韩唐冯于董萧肖程曹袁邓许傅沈曾彭吕苏卢"
        "蒋蔡贾丁魏薛叶阎余潘杜戴夏钟汪田任姜范方石姚谭廖邹熊金陆郝孔白崔康毛邱秦江史顾侯邵孟龙"
        "万段雷钱汤尹黎易常武乔贺赖龚文庞樊兰殷施陶洪翟安颜倪严牛温芦季俞章鲁葛伍韦韶欧阳司徒诸"
        "齐尤闫梅辛庄裴祝蓝舒阮向莫卓纪童詹桑甘桂车祁屈池费盛滕成穆单沙容惠谷符焦褚邢";
    return surnames.find(name.substr(0,3)) != surnames.npos;
}
} // namespace

void addEntities(const std::string& text, std::vector<Span>& spans) {
    if (text.size()<6 || text.size()>1536 ||
        std::none_of(text.begin(),text.end(),[](unsigned char c){ return c>=0xe4 && c<=0xe9; }))
        return;
    for (auto hit : analyze(text)) {
        std::string_view token(text.data()+hit.begin,hit.end-hit.begin);
        auto end = hit.end;
        if (hit.person) {
            if (!personalName(token,token.size()==text.size())) continue;
        } else {
            end = text.find_first_of("\n|;,",hit.begin);
            if (end==text.npos) end = text.size();
            if (!addressTail(std::string_view(text).substr(hit.begin,end-hit.begin))) continue;
        }
        if (std::none_of(spans.begin(),spans.end(),[&](auto s){
                return s.begin<=hit.begin && s.end>=end;
            })) spans.push_back({hit.begin,end});
    }
}
} // namespace snap::lac
