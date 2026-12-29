#include "Sensitive.hpp"
#include <cstdlib>
#include <iostream>

namespace {
int count = 0;
void check(const std::string& line, std::vector<std::string> expected = {}) {
    ++count;
    std::vector<std::string> values;
    for (const auto& span : snap::sensitiveSpans(line)) {
        if (span.begin >= span.end || span.end > line.size()) std::abort();
        values.push_back(line.substr(span.begin, span.end - span.begin));
    }
    if (values != expected) {
        std::cerr << "Rule case " << count << " failed\n";
        std::exit(1);
    }
}
} // namespace

int main() {
    check("姓名：张三；电话：１２３４５６７", {"张三", "１２３４５６７"});
    check("姓名张三 手机号 138 0000 0000", {"张三", "138 0000 0000"});
    check("🏠住址：示例市云朵路一号", {"示例市云朵路一号"});
    check("☎ +86 138-0000-0000", {"+86 138-0000-0000"});
    check("北京 (010) 0000 0000", {"(010) 0000 0000"});
    check("示例：１３８　００００　００００", {"１３８　００００　００００"});
    check("010-00000000", {"010-00000000"});
    check("+1 (415) 555-0100", {"+1 (415) 555-0100"});
    check("联系 sample+test @ example . org 周一", {"sample+test @ example . org"});
    check("测试 hello＠example．com。", {"hello＠example．com"});
    check("00000020000101000X", {"00000020000101000X"});
    check("4" + std::string(15, '1'), {"4" + std::string(15, '1')});
    check("192.0.2.1:8080", {"192.0.2.1"});
    check("主机 203．0．113．7", {"203．0．113．7"});
    check("用户名=示例 密码=假数据", {"示例", "假数据"});
    check("API Key: 虚构样例", {"虚构样例"});
    check("OTP 验证码 012345", {"012345"});
    check("token=fake", {"fake"});
    check("Authorization: Bearer fake", {"fake"});
    check("{\"password\":\"测试\"}", {"测试"});
    check("测试：１３８００００００００ / sample@example.org", {"１３８００００００００", "sample@example.org"});
    check("出 生  2000 年 1 月 1 日 民族 汉", {"2000 年 1 月 1 日"});
    check("出生年月：１９９３ 年 ０８ 月 性别女", {"１９９３ 年 ０８ 月"});
    check("出生年月日2001年12月31日性别男", {"2001年12月31日"});
    check("出生日期：1990-2-3 备注 测试", {"1990-2-3"});
    check("出生年月 2000 / 03 在读", {"2000 / 03"});
    check("生日 2 月 14 日 订单日期：2024-01-20", {"2 月 14 日"});
    check("出生 2000 1 2 民族 汉", {"2000 1 2"});
    check("生日：1990.10.3，星期三", {"1990.10.3"});
    check("DOB: 2000/12/01 Gender F", {"2000/12/01"});
    check("Date of birth 01/31/1995 Sex M", {"01/31/1995"});
    check("D.O.B. 31-01-1995", {"31-01-1995"});
    check("Birth Date: 2001-04-01 11:00", {"2001-04-01"});
    check("出生日期：2000年2月29日 姓名：张三", {"2000年2月29日", "张三"});
    check("公民身份号码 00000020000101000X 民族 汉", {"00000020000101000X"});
    check("身份号码 000000 000101 000 性别 男", {"000000 000101 000"});
    check("DOB20000102 Sex F", {"20000102"});
    check("出 生 2 0 0 0 1 2 3 1 汉族", {"2 0 0 0 1 2 3 1"});
    check("出生 2000 1 23 民族 汉", {"2000 1 23"});
    check("订单日期：2026年12月01日");
    check("Order date 02-11-2000 12:00");
    check("2000 年 1 月 1 日 性别 男");
    check("生日快乐，欢迎参加活动");
    check("请填写出生年月日");
    check("出生日期：待填写 性别男");
    check("2026-12-01 13:00 | 1920×1080");
    check("v1.5.1 价格￥1000");
    check("255.300.10.12");
    check("邮箱");
    check("图片文件名称 filename.txt");
    check("请点击这里修改密码");
    check("密码登录");
    check("api_token = 示例值", {"示例值"});
    check("2. Click Add custom connector. Name it box and leave the advanced settings empty.");
    check("Name it workspace and save; email: dev@example.org", {"dev@example.org"});
    check("Name: It Zhang", {"It Zhang"});
    check("Name Alice Brown", {"Alice Brown"});
    check("Name IT team", {"IT team"});
    check("Name IT Anderson", {"IT Anderson"});
    check("Name it box and click OK; Token: demo-value", {"demo-value"});
    check("Name Itzel", {"Itzel"});
    check("Review your account details");
    check("Review your account settings");
    check("The email addres");
    check("The email addres [icon] account");
    check("The email address");
    check("Your account demo_user", {"demo_user"});
    check("The name used on your account");
    check("The email address linked to your account");
    check("The age range used to apply account safeguards");
    check("The display name shown to others");
    check("Permanently delete your account and data");
    check("Your username: demo_user", {"demo_user"});
    check("The email address is sample@example.org", {"sample@example.org"});
    check("The name associated with your account");
    check("The display name on your profile");
    check("The email address associated with your account");
    check("The name is Dana", {"is Dana"});
    check("Your name Riley Chen", {"Riley Chen"});
    check("The username demo_user", {"demo_user"});
    check("Email address: sample@example.org", {"sample@example.org"});
    check("Account Riley", {"Riley"});
    check("Your unique username on this service");
    check("The name visible to other users");
    check("Your account preferences");
    check("Receive account updates");
    check("Email notifications");
    check("Email preferences");
    check("Phone number used for account recovery");
    check("The username displayed to other users");
    check("The email address we use for notifications");
    check("Your account is protected");
    check("Display name: Jamie Park", {"Jamie Park"});
    check("用户名：小白", {"小白"});
    check("用户名 sample_name", {"sample_name"});
    check("Email notifications: demo@example.org", {"demo@example.org"});
    check("Your username: demo42; The name shown here", {"demo42"});
    check("Name: The Artist", {"The Artist"});
    check("The name used on your account; Token: demo-test", {"demo-test"});
    check("Your account: sample_user", {"sample_user"});
    check("The display name used by sample@example.org", {"sample@example.org"});
    check("邮箱通知");
    check("邮箱地址：dev@example.org", {"dev@example.org"});
    check("用户名：用于测试", {"用于测试"});
    check("邮箱地址用于接收通知");
    check("用户名用于登录");
    check("姓名仅用于身份验证");
    check("昵称：小白", {"小白"});
    check("用户名：编辑", {"编辑"});
    check("用户名：demo42；密码：测试数据", {"demo42", "测试数据"});
    check("邮箱通知 demo@example.org", {"demo@example.org"});
    check("Username: Add", {"Add"});
    check("Name: Edit", {"Edit"});
    check("Your username river.one", {"river.one"});
    std::string repeated;
    for (int i = 0; i < 8192; ++i) repeated += "sk-";
    check(repeated, {repeated});
    check("张三");
    check(std::string(32768, '1'));
    check(std::string(32768, '.'));
    int labelCases = 0;
    for (auto label : {"手 机 号 :", "密 码", "银行卡号", "API KEY", "电子邮箱：", "Token:",
                       "出 生", "出生日期：", "出生年月", "出生年月日", "生日", "DOB", "D.O.B.",
                       "Date of birth", "公民 身份 号码", "身份号码"}) {
        if (!snap::isSensitiveLabel(label)) return 1;
        ++labelCases;
    }
    for (auto label : {"", "姓名：张三", "登录", "随机字符", "订单日期", "出生地", "生日快乐"}) {
        if (snap::isSensitiveLabel(label)) return 1;
        ++labelCases;
    }
    int dateCases = 0;
    for (auto date : {"2000年2月29日", "２０００ 年 ２ 月", "2000-01", "2000/01/02",
                      "2000 1 2", "2000 01", "2000 1", "2000.01.02", "20000102", "31-12-1999"}) {
        if (!snap::isBirthDate(date)) return 1;
        ++dateCases;
    }
    for (auto text : {"", "出生", "2000", "订单 2000-01-02", "2000年2月29日 女", "2000/13",
                      "20001", "2000121", "1990-00-10", "2000-01-32", "2000-01-", "2000-01-023", "192.0.2.1"}) {
        if (snap::isBirthDate(text)) return 1;
        ++dateCases;
    }
    for (auto label : {"出生日期：", "出 生", "出生年月", "生日", "DOB", "Date of birth"}) {
        if (!snap::isBirthLabel(label)) return 1;
        ++labelCases;
    }
    for (auto label : {"姓名", "订单日期", "生日快乐", "出生日期：2000-01-02"}) {
        if (snap::isBirthLabel(label)) return 1;
        ++labelCases;
    }
    std::cout << count << " span cases, " << labelCases << " label cases and "
              << dateCases << " date cases passed\n";
}
