// Synthetic text only. Link the same harness separately with each engine.
// No screen, clipboard, network, or image files are accessed.
#import <Cocoa/Cocoa.h>
#include "SnapShade.hpp"
#include <algorithm>
#include <chrono>
#include <cmath>
#include <cstdio>
#include <cstdlib>
#include <stdexcept>
#include <string>
#include <vector>

namespace {
using Clock = std::chrono::steady_clock;
double ms(Clock::time_point start) {
    return std::chrono::duration<double,std::milli>(Clock::now()-start).count();
}

struct Field {
    std::string key, text;
    bool sensitive;
    NSRect bounds;
    std::vector<int> ink;
};

// Consider a printed value exactly recovered when the normalized, complete
// string appears in its reading order in spatially matching OCR boxes.
// This is prior to redaction. Never use this as the actual clipboard path.
std::string compact(NSString* s) {
    return [[s componentsSeparatedByCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]
            componentsJoinedByString:@""].UTF8String;
}

struct Page {
    int w, h, turn;
    bool dark;
    std::vector<uint8_t> pixels;
    std::vector<Field> fields;
    CGContextRef ctx;
    Page(int width, int height, int rotation = 0, bool night = false)
        : w(width), h(height), turn(rotation), dark(night), pixels(w*h*4) {
        auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        ctx = CGBitmapContextCreate(pixels.data(),w,h,8,w*4,space,
            uint32_t(kCGImageAlphaPremultipliedFirst) | kCGBitmapByteOrder32Little);
        CGColorSpaceRelease(space);
        if (!ctx) throw std::runtime_error("Could not create benchmark bitmap");
        [NSGraphicsContext saveGraphicsState];
        CGContextTranslateCTM(ctx,0,h);
        CGContextScaleCTM(ctx,1,-1);
        NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES];
        fill(0,0,w,h,night ? 0x1d222a : 0xeff3f8);
    }

    void fill(int x, int y, int width, int height, int rgb = 0xffffff) {
        auto color = [NSColor colorWithSRGBRed:((rgb>>16)&255)/255. green:((rgb>>8)&255)/255.
                      blue:(rgb&255)/255. alpha:1];
        [color setFill];
        NSRectFill(NSMakeRect(x,y,width,height));
    }

    void draw(NSString* s, int x, int y, int size, std::string key = {},
              bool sensitive = false, bool mono = false, NSColor* color = nil) {
        auto font = mono ? [NSFont monospacedSystemFontOfSize:size weight:NSFontWeightRegular]
                         : [NSFont systemFontOfSize:size];
        auto attr = @{NSFontAttributeName:font,
                      NSForegroundColorAttributeName:color ?: (dark ? NSColor.whiteColor : NSColor.blackColor)};
        [s drawAtPoint:NSMakePoint(x,y) withAttributes:attr];
        if (key.empty()) return;
        auto bounds = CGRectApplyAffineTransform({{double(x),double(y)},[s sizeWithAttributes:attr]},
                                                CGContextGetCTM(ctx));
        bounds.origin.y = h-NSMaxY(bounds);
        fields.push_back({key,compact(s),sensitive,NSIntegralRect(bounds),{}});
    }

    void finish() {
        [NSGraphicsContext restoreGraphicsState];
        CGContextRelease(ctx);
        ctx = nullptr;
        for (auto& field : fields) {
            auto b = field.bounds;
            if (NSMinX(b)<0 || NSMinY(b)<0 || NSMaxX(b)>w || NSMaxY(b)>h)
                throw std::runtime_error("Offscreen synthetic field: "+field.key);
            for (int y=NSMinY(b); y<NSMaxY(b); ++y) {
                for (int x=NSMinX(b); x<NSMaxX(b); ++x) {
                    int index = y*w+x;
                    // Ignore faint anti-aliasing fringe, labels and page backgrounds.
                    if (dark ? pixels[4*index+1]>90 : pixels[4*index+1]<210)
                        field.ink.push_back(index);
                }
            }
            if (field.ink.empty()) throw std::runtime_error("Missing synthetic ink: "+field.key);
        }
    }
};

void profile(Page& p, int scale, bool dense) {
    CGContextScaleCTM(p.ctx,scale,scale);
    p.fill(124,63,1032,670);
    p.draw(@"我的工作台   /   账户设置",184,103,16,"settings");
    p.draw(@"个人资料",184,155,30,"title");
    p.draw(@"已验证",994,166,16,"verified");
    p.fill(184,224,912,1,0xe7eef5);
    NSArray *keys = @[@"姓名", @"手机号码", @"邮箱", @"收货地址", @"IP 地址", @"所属部门", @"登录设备"];
    NSArray *values = @[@"李小明", @"138 0000 4321", @"demo@example.com", @"上海市示例路 123 号",
                        @"192.0.2.17", @"产品设计部", @"MacBook Air"];
    const char* ids[] = {"name","phone","email","address","ip","team","device"};
    for (int i=0;i<7;i++) {
        p.draw(keys[i],184,259+i*62,19);
        p.draw(values[i],342,259+i*62,19,ids[i],i<5);
    }
    if (dense) {
        for (int i=0;i<23;i++) {
            p.draw([NSString stringWithFormat:@"任务 %02d    检查",i],724,245+i*19,14,
                   "task"+std::to_string(i));
            p.draw([NSString stringWithFormat:@"demo%02d@example.org",i],842,245+i*19,14,
                   "mail"+std::to_string(i),true);
        }
    } else {
        p.fill(825,259,266,307,0xf4f7fa);
        p.draw(@"扫一扫添加联系人",878,502,16,"scan");
    }
}

void contacts(Page& p) {
    p.draw(@"协作成员",75,48,28,"members");
    NSArray *names = @[@"王小雨", @"李明", @"张伟", @"陈思远", @"周晓玲", @"赵云飞"];
    NSArray *roles = @[@"已确认", @"待处理", @"已完成", @"可编辑", @"已过期", @"仅查看"];
    for (int i=0;i<6;++i) {
        int y=140+76*i;
        p.draw(names[i],80,y,21,"person"+std::to_string(i),true);
        p.draw(roles[i],380,y,18,"role"+std::to_string(i));
        p.draw(@"查看详情",700,y,18,"view"+std::to_string(i));
    }
}

void small(Page& p) {
    p.draw(@"通讯录",62,38,19,"title");
    NSArray *labels = @[@"联系人", @"账号", @"电话号码", @"设备地址"];
    NSArray *values = @[@"林小雨", @"small@example.net", @"13900006543", @"192.0.2.155"];
    for (int i=0;i<4;++i) {
        p.draw(labels[i],62,110+i*53,12);
        p.draw(values[i],252,110+i*53,12,"tiny"+std::to_string(i),true);
        p.draw(@"查看",564,110+i*53,12,"button"+std::to_string(i));
    }
}

void unlabeled(Page& p) {
    p.draw(@"13800004321",175,140,19,"phone",true);
    p.draw(@"example@example.org",175,200,19,"email",true);
    p.draw(@"192.0.2.101",175,260,19,"ip",true);
    p.draw(@"README.md",175,320,19,"doc");
    p.draw(@"2026-01-17",175,380,19,"date");
    p.draw(@"返回首页",175,440,19,"back");
}

void controls(Page& p) {
    NSArray *buttons = @[@"扫一扫", @"保存", @"分享", @"新建文档", @"消息", @"联系人",
                          @"已读", @"切换账号", @"系统设置", @"天气预报", @"同步中", @"更新日志"];
    for (int i=0;i<12;i++)
        p.draw(buttons[i],80+(i%3)*237,62+(i/3)*80,20,"btn"+std::to_string(i));
}

void card(Page& p, double scale) {
    // Fictional sample with invalid district prefix, three lines of address.
    p.draw(@"订单日期   2025-01-17",28,14,22,"order");
    CGContextTranslateCTM(p.ctx,p.w/2,p.h/2);
    CGContextRotateCTM(p.ctx,p.turn*M_PI_2);
    CGContextScaleCTM(p.ctx,scale,scale);
    CGContextTranslateCTM(p.ctx,-592,-376);
    p.fill(0,0,1184,752);
    auto blue = [NSColor colorWithSRGBRed:.14 green:.39 blue:.63 alpha:1];
    auto label = [&](NSString* first, NSString* last, int y) {
        p.draw(first,76,y,36,{},false,true,blue);
        p.draw(last,139,y,36,{},false,true,blue);
    };
    label(@"姓",@"名",115);
    p.draw(@"小黑猫",218,112,40,"name",true,true);
    label(@"性",@"别",203);
    p.draw(@"女       民 族   汉",218,203,36,{},false,true,blue);
    label(@"出",@"生",296);
    p.draw(@"2000 年   1 月   1 日",218,293,36,"birth",true,true);
    label(@"住",@"址",390);
    p.draw(@"虚构省示例市云朵区测试街",218,387,38,"address1",true,true);
    p.draw(@"星光路8号样例小区",218,447,38,"address2",true,true);
    p.draw(@"7室",218,507,38,"address3",true,true);
    p.draw(@"公民身份号码",76,640,37,{},false,true,blue);
    p.draw(@"00000020000101321X",372,632,53,"id",true,true);
    p.draw(@"合成样本",846,405,34,"ordinary",false,true);
}

// Additional holdout fixtures. Keep the original eleven cases unchanged.
void chat(Page& p) {
    p.draw(@"项目讨论 / Release notes",60,42,23,"heading");
    auto message = [&](int y, NSString* prefix, NSString* name, NSString* suffix) {
        auto id = std::to_string(y);
        p.draw(prefix,64,y,20,"prefix"+id);
        int left = int(NSMaxX(p.fields.back().bounds))+9;
        p.draw(name,left,y,20,"speaker"+id,true);
        left = int(NSMaxX(p.fields.back().bounds))+9;
        p.draw(suffix,left,y,20,"suffix"+id);
    };
    message(124,@"请和",@"高雨彤",@"确认一下 API 文档。");
    message(192,@"Thanks,",@"孙浩",@"已完成 code review。");
    message(260,@"今天由",@"许清和",@"负责 UI 验收。");
    message(328,@"PR 已交给",@"戴雪",@"跟进，明早同步。");
    p.draw(@"输入消息",62,442,17,"input");
    p.draw(@"Send",820,442,17,"send");
}

void roster(Page& p) {
    p.fill(48,32,836,456);
    p.draw(@"本周排班",80,58,24,"heading");
    NSArray *names = @[@"欧阳若晨", @"邝颖", @"丁乐", @"单一帆", @"穆长青", @"贺婉莹"];
    NSArray *days = @[@"周一", @"周二", @"周三", @"周四", @"周五", @"周六"];
    for (int i=0;i<6;i++) {
        int y=124+i*55;
        auto id=std::to_string(i);
        p.draw(days[i],80,y,17,"day"+id);
        p.draw(names[i],310,y,18,"name"+id,true);
        p.draw(i%2 ? @"下午班" : @"上午班",640,y,17,"shift"+id);
    }
}

void shipping(Page& p) {
    // Invented street names and premises. Include both labeled and free text.
    p.draw(@"订单详情",72,50,25,"heading");
    p.draw(@"收货地址",72,138,18);
    p.draw(@"北京市海淀区示例街27号云朵小区3栋2单元502室",244,138,18,"address",true);
    p.draw(@"寄件地址",72,212,18);
    p.draw(@"浙江省杭州市西湖区虚构路18号A座601室",244,212,18,"sender",true);
    p.draw(@"配送方式",72,286,18,"delivery");
    p.draw(@"普通快递",244,286,18,"method");
    p.draw(@"其他可选地点",72,406,21,"more");
    p.draw(@"广东省深圳市南山区样例大道19号12栋805室",72,466,18,"alternative",true);
    p.draw(@"确认",854,540,18,"confirm");
}

void account(Page& p) {
    p.draw(@"Account settings",70,46,25,"title");
    NSArray *labels = @[@"Full name", @"Username", @"Email", @"手机号", @"Language", @"Plan"];
    NSArray *values = @[@"Casey Lee", @"lake.river_27", @"test+work@example.org",
                        @"13600007216", @"简体中文", @"Premium"];
    for (int i=0;i<6;i++) {
        int y=138+i*72;
        auto id=std::to_string(i);
        p.draw(labels[i],72,y,17);
        p.draw(values[i],424,y,17,"value"+id,i<4);
        p.draw(@"Edit",846,y,16,"edit"+id);
    }
    p.draw(@"退出登录",72,604,17,"signout");
}

void events(Page& p) {
    // Public city names and event dates should stay readable.
    p.draw(@"线下活动日历",48,36,24,"title");
    NSArray *cities = @[@"上海市", @"北京", @"杭州", @"成都市", @"广州"];
    NSArray *dates = @[@"2026-03-11", @"4月16日", @"2026/05/18", @"2026年6月8日", @"July 20"];
    NSArray *events = @[@"设计分享会", @"开源社区日", @"摄影展", @"城市漫步", @"夏季音乐节"];
    for (int i=0;i<5;i++) {
        int y=122+i*60;
        auto id=std::to_string(i);
        p.draw(cities[i],48,y,18,"city"+id);
        p.draw(dates[i],260,y,18,"date"+id);
        p.draw(events[i],572,y,18,"event"+id);
    }
    p.draw(@"更多活动",48,465,17,"more");
}

bool matched(const Field& field, const snap::Result& r, int turn) {
    std::vector<std::pair<int,std::string>> pieces;
    for (const auto& run : r.runs) {
        auto b = run.box;
        auto overlap = NSIntersectionRect(field.bounds,NSMakeRect(b.x,b.y,b.w,b.h));
        if (NSIsEmptyRect(overlap)) continue;
        double thickness = turn ? overlap.size.width : overlap.size.height;
        double minimum = turn ? std::min<double>(field.bounds.size.width,b.w)
                              : std::min<double>(field.bounds.size.height,b.h);
        if (2*thickness<minimum) continue;
        pieces.emplace_back(turn ? turn*b.y : b.x,compact([NSString stringWithUTF8String:run.text.c_str()]));
    }
    std::sort(pieces.begin(),pieces.end());
    std::string text;
    for (auto& part : pieces) text += part.second;
    return text.find(field.text)!=std::string::npos;
}

void test(const char* name, Page& p, int repeats, double preload) {
    p.finish();
    double first = 0;
    std::vector<double> times;
    snap::Result result;
    for (int i=0;i<=repeats;i++) {
        @autoreleasepool {
            auto start = Clock::now();
            auto reading = snap::detect(p.pixels.data(),p.w,p.h,p.w*4);
            double duration = ms(start);
            if (i==0) first=duration;
            else times.push_back(duration);
            result = std::move(reading);
        }
    }
    std::vector<uint8_t> mask(p.w*p.h);
    for (auto b : result.boxes) {
        if (b.x<0 || b.y<0 || b.w<=0 || b.h<=0 || b.x>p.w-b.w || b.y>p.h-b.h)
            throw std::runtime_error("Invalid output box");
        for (int y=b.y;y<b.y+b.h;y++) std::fill_n(mask.begin()+y*p.w+b.x,b.w,1);
    }
    int positive=0,covered=0,negative=0,errors=0,exact=0;
    for (const auto& field : p.fields) {
        size_t ink = field.ink.size();
        size_t count = std::count_if(field.ink.begin(),field.ink.end(),[&](int i){return mask[i];});
        bool hit = count==ink, spill = 10*count>=ink;
        bool ocr = matched(field,result,p.turn);
        if (field.sensitive) {
            ++positive;
            covered+=hit;
            exact+=ocr;
        } else {
            ++negative;
            errors+=spill;
        }
        if (std::getenv("BENCH_DETAIL") && (field.sensitive ? !hit || !ocr : spill))
            fprintf(stderr,"%s %s %s ink=%zu/%zu ocr=%d\n",name,field.key.c_str(),
                    field.sensitive ? "sensitive" : "plain",count,ink,int(ocr));
    }
    std::sort(times.begin(),times.end());
    double median = (times[(repeats-1)/2]+times[repeats/2])*.5;
    printf("%s\t%d\t%d\t%d\t%.3f\t%.3f\t%.3f\t%.3f\t%d\t%d\t%d\t%d\t%d\t%zu\t%zu\n",
           name,p.w,p.h,repeats,preload,first,median,times[size_t(ceil(.95*repeats))-1],
           positive,covered,negative,errors,exact,result.runs.size(),result.boxes.size());
    fflush(stdout);
}
} // namespace

int main(int argc, char** argv) {
    @autoreleasepool {
        try {
            if (argc<3 || argc>4) throw std::runtime_error("Usage: Bench <modelDir> <repeats> [caseFilter]");
            int repeats = std::stoi(argv[2]);
            if (repeats<1 || repeats>1000) throw std::runtime_error("Expected 1..1000 warm runs");
            std::string filter = argc==4 ? argv[3] : "";
            auto start = Clock::now();
            snap::warmup(argv[1]);
            double preload=ms(start);
            puts("case\twidth\theight\trepeats\tpreload_ms\tfirst_ms\tmedian_ms\tp95_ms\tsensitive\tcovered\tplain\tfalse_mask\tocr_exact\truns\tboxes");
            int cases=0;
            auto run = [&](const char* name, int w, int h, auto generate, int turn=0, bool dark=false) {
                if (std::string(name).find(filter)==std::string::npos) return;
                @autoreleasepool {
                    Page page(w,h,turn,dark);
                    generate(page);
                    if (std::string(name).find("holdout-")==0) {
                        for (const auto& a : page.fields)
                            for (const auto& b : page.fields)
                                if (a.sensitive && !b.sensitive && NSIntersectsRect(a.bounds,b.bounds))
                                    throw std::runtime_error("Overlapping field: "+a.key+" and "+b.key);
                    }
                    test(name,page,repeats,preload);
                    ++cases;
                }
            };
            run("profile-1x",1280,800,[](Page& p){profile(p,1,false);});
            run("profile-2x",2560,1600,[](Page& p){profile(p,2,false);});
            run("dense-2x",2560,1600,[](Page& p){profile(p,2,true);});
            run("small-12px",760,385,small);
            run("dark",1280,720,unlabeled,0,true);
            run("contacts",960,660,contacts);
            run("controls",820,420,controls);
            run("card-flat",1440,900,[](Page& p){card(p,.75);});
            run("card-cw",900,1440,[](Page& p){card(p,.75);},1);
            run("card-ccw",900,1440,[](Page& p){card(p,.75);},-1);
            run("card-small-cw",2560,1600,[](Page& p){card(p,.62);},1);
            run("holdout-chat",948,522,chat,0,true);
            run("holdout-roster",932,520,roster);
            run("holdout-shipping",996,616,shipping);
            run("holdout-account",1010,700,account,0,true);
            run("holdout-events",842,536,events);
            if (!cases) throw std::runtime_error("No matching case");
        } catch (const std::exception& e) {
            fprintf(stderr,"Bench: %s\n",e.what());
            return 2;
        }
    }
}
