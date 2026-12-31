// Generate a moving, fictitious account panel without accessing a real screen.
#import "../RecordingClip.h"
#import <AVFoundation/AVFoundation.h>
#import <Cocoa/Cocoa.h>
#import <ImageIO/ImageIO.h>
#include <algorithm>
#include <cassert>
#include <cmath>

namespace {
constexpr int W = 960, H = 540;
constexpr int retinaW = 3024, retinaH = 1750, zoom = 3;
constexpr int left = (retinaW-W*zoom)/2, top = (retinaH-H*zoom)/2;
constexpr int cardX = 176, cardY = 112;
NSColor *rgb(unsigned c) {
    return [NSColor colorWithSRGBRed:(c>>16)/255. green:((c>>8)&255)/255. blue:(c&255)/255. alpha:1];
}
void fill(unsigned c, CGFloat x, CGFloat y, CGFloat w, CGFloat h, CGFloat r=0) {
    [rgb(c) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x,y,w,h) xRadius:r yRadius:r] fill];
}
void text(NSString *str, CGFloat x, CGFloat y, CGFloat size, unsigned c, bool bold=false) {
    [str drawAtPoint:NSMakePoint(x,y) withAttributes:@{
        NSFontAttributeName:[NSFont systemFontOfSize:size weight:bold ? NSFontWeightSemibold : NSFontWeightRegular],
        NSForegroundColorAttributeName:rgb(c)}];
}

CGImageRef fixture(int x, int y, BOOL showEmail, bool retina = false) {
    int w = retina ? retinaW : W, h = retina ? retinaH : H;
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto ctx = CGBitmapContextCreate(nullptr,w,h,8,w*4,space,
        kCGBitmapByteOrder32Little | uint32_t(kCGImageAlphaPremultipliedFirst));
    CGColorSpaceRelease(space);
    [NSGraphicsContext saveGraphicsState];
    CGContextTranslateCTM(ctx,0,h);
    CGContextScaleCTM(ctx,1,-1);
    NSGraphicsContext.currentContext = [NSGraphicsContext graphicsContextWithCGContext:ctx flipped:YES];
    if (retina) {
        fill(0xe8eff3,0,0,w,h);
        // One-pixel alternating colors expose a resize or lossy intermediate.
        for (int i=0; i<96; ++i) fill(i%2 ? 0xff0000 : 0x0000ff,32+i,16,1,16);
        CGContextTranslateCTM(ctx,left,top);
        CGContextScaleCTM(ctx,zoom,zoom);
    }
    fill(0xe8eff3,0,0,W,H);
    fill(0x132638,0,0,W,68);
    fill(0x50e3ba,42,24,20,20,6);
    text(@"SnapShade",76,18,24,0xffffff,true);
    text(@"录制测试   /   模拟资料",710,23,16,0xc5d9e4);
    fill(0xdde7ed,x+2,y+5,608,330,21);
    fill(0xffffff,x,y,608,330,21);
    text(@"个人资料",x+36,y+28,26,0x172c42,true);
    fill(0xe0f8ef,x+478,y+28,94,34,17);
    text(@"已验证",x+500,y+34,16,0x007759,true);
    fill(0xe7eef2,x+36,y+85,536,1);
    NSArray *keys = @[@"手机号码",@"邮箱",@"所属部门"];
    NSArray *values = @[@"138 0000 4321",showEmail ? @"demo@example.org" : @"未填写",@"产品设计部"];
    for (int i=0; i<3; ++i) {
        text(keys[i],x+36,y+112+66*i,20,0x597083);
        text(values[i],x+204,y+111+66*i,22,0x182d42);
    }
    [NSGraphicsContext restoreGraphicsState];
    CGImageRef image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    return image;
}

void checkPixels(const uint8_t *pixels, size_t stride, int x, int y, int width, int height=22) {
    // Inspect both ends of the text as well as the center, including after
    // YUV conversion or palette quantization.
    for (int part=0; part<3; ++part) {
        int mint = 0;
        for (int row=y; row<y+height; ++row)
            for (int col=x+part*width/3; col<x+(part+1)*width/3; ++col) {
                auto p = pixels + row*stride + col*4;
                if (p[1] > 190 && p[1] > p[2]+17 && p[0] > p[2]+6) ++mint;
            }
        if (mint < width*height/44) fprintf(stderr,"Missing mask at %d,%d part %d (%d)\n",x,y,part,mint);
        assert(mint >= width*height/44);
    }
}

void checkMint(CGImageRef image, int x, int y, int width) {
    assert(CGImageGetWidth(image)==W && CGImageGetHeight(image)==H);
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto ctx = CGBitmapContextCreate(nullptr,W,H,8,W*4,space,
        kCGBitmapByteOrder32Little | uint32_t(kCGImageAlphaPremultipliedFirst));
    CGColorSpaceRelease(space);
    CGContextDrawImage(ctx,CGRectMake(0,0,W,H),image);
    auto pixels = static_cast<const uint8_t *>(CGBitmapContextGetData(ctx));
    checkPixels(pixels,W*4,x,y,width);
    CGContextRelease(ctx);
}

void checkRetinaMasks(const uint8_t* pixels, size_t stride, int w, int h) {
    // Sample at output coordinates, independently of the smaller OCR raster.
    double sx = double(w)/retinaW, sy = double(h)/retinaH;
    auto row = [&](int dy, int length, int height) {
        checkPixels(pixels,stride,int((left+zoom*(cardX+208))*sx),int((top+zoom*(cardY+dy))*sy),
                    int(zoom*length*sx),int(zoom*height*sy));
    };
    row(115,138,22); // phone, detected by OCR
    row(181,190,22); // email, detected by OCR
    row(238,102,35); // department, full height of the manual box including the mint rim
}

void decodeVideo(NSURL *url, int w, int h, int frames, double duration,
                 void (^inspect)(const uint8_t*,size_t,int)) {
    auto asset = [AVURLAsset URLAssetWithURL:url options:nil];
    __block AVAssetTrack *track = nil;
    auto loaded = dispatch_semaphore_create(0);
    [asset loadTracksWithMediaType:AVMediaTypeVideo completionHandler:^(NSArray<AVAssetTrack *> *tracks, NSError *) {
        track = tracks.firstObject;
        dispatch_semaphore_signal(loaded);
    }];
    assert(!dispatch_semaphore_wait(loaded,dispatch_time(DISPATCH_TIME_NOW,5*NSEC_PER_SEC)) && track);
    auto reader = [AVAssetReader assetReaderWithAsset:asset error:nil];
    auto output = [AVAssetReaderTrackOutput assetReaderTrackOutputWithTrack:track outputSettings:
        @{(__bridge NSString *)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA)}];
    [reader addOutput:output];
    assert([reader startReading]);
    assert(std::abs(CMTimeGetSeconds(asset.duration)-duration)<.001);
    assert(std::abs(CMTimeGetSeconds(track.timeRange.duration)-duration)<.001);
    for (int i=0; i<frames; ++i) @autoreleasepool {
        auto sample = [output copyNextSampleBuffer];
        assert(sample);
        double t = CMTimeGetSeconds(CMSampleBufferGetPresentationTimeStamp(sample));
        assert(std::abs(t-i*.125) < .006);
        auto buffer = CMSampleBufferGetImageBuffer(sample);
        assert(buffer && CVPixelBufferGetWidth(buffer)==size_t(w) && CVPixelBufferGetHeight(buffer)==size_t(h));
        assert(CVPixelBufferLockBaseAddress(buffer,kCVPixelBufferLock_ReadOnly)==kCVReturnSuccess);
        auto pixels = static_cast<const uint8_t *>(CVPixelBufferGetBaseAddress(buffer));
        auto stride = CVPixelBufferGetBytesPerRow(buffer);
        inspect(pixels,stride,i);
        CVPixelBufferUnlockBaseAddress(buffer,kCVPixelBufferLock_ReadOnly);
        CFRelease(sample);
    }
    assert(![output copyNextSampleBuffer] && reader.status==AVAssetReaderStatusCompleted);
}

void checkVideo(NSURL *url, const int *px, const int *py, int frames, double duration) {
    decodeVideo(url,W,H,frames,duration,^(const uint8_t* pixels, size_t stride, int i) {
        checkPixels(pixels,stride,px[i]+208,py[i]+115,138);
        if (i>=14 || frames==1) checkPixels(pixels,stride,px[i]+208,py[i]+181,190);
    });
}

void checkRetinaImage(CGImageRef image, int w, bool lossless) {
    int h = int(std::lround(double(retinaH)*w/retinaW));
    assert(image && CGImageGetWidth(image)==size_t(w) && CGImageGetHeight(image)==size_t(h));
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto ctx = CGBitmapContextCreate(nullptr,w,h,8,w*4,space,
        kCGBitmapByteOrder32Little | uint32_t(kCGImageAlphaPremultipliedFirst));
    CGColorSpaceRelease(space);
    CGContextDrawImage(ctx,CGRectMake(0,0,w,h),image);
    auto pixels = static_cast<const uint8_t*>(CGBitmapContextGetData(ctx));
    checkRetinaMasks(pixels,w*4,w,h);
    if (lossless) for (int i=0; i<96; ++i) {
        auto p = pixels + 4*(24*w+32+i);
        assert(p[0]==(i%2 ? 0 : 255) && !p[1] && p[2]==(i%2 ? 255 : 0) && p[3]==255);
    }
    CGContextRelease(ctx);
}

void checkRetina(NSURL *dir) {
    auto clip = [[ShadeRecordingClip alloc] initWithCrop:CGRectMake(0,0,retinaW,retinaH) radius:0];
    assert(clip.width==retinaW && clip.height==retinaH);
    assert(clip.analysisWidth==1892 && clip.analysisHeight==1094);
    auto screen = fixture(cardX,cardY,YES,true);
    snap::Rect department{left+zoom*(cardX+200),top+zoom*(cardY+238),zoom*120,zoom*35};
    assert([clip seed:screen automatic:{} manual:{department}]);
    assert([clip append:screen at:0]);
    CGImageRelease(screen);
    [clip seal:.37];
    auto preview = [clip previewAt:0];
    checkRetinaImage(preview,retinaW,true);
    CGImageRelease(preview);
    auto progress = ^BOOL(double) { return YES; };
    assert(![clip write:[dir URLByAppendingPathComponent:@"invalid.gif"] gif:YES gifEdge:720 progress:progress]);
    for (int edge : {0,960,1440,1920}) @autoreleasepool {
        auto url = [dir URLByAppendingPathComponent:[NSString stringWithFormat:@"retina-%d.gif",edge]];
        if (edge) assert([clip write:url gif:YES gifEdge:edge progress:progress]);
        else assert([clip write:url gif:YES progress:progress]);
        auto src = CGImageSourceCreateWithURL((__bridge CFURLRef)url,nullptr);
        assert(src && CGImageSourceGetCount(src)==1);
        auto frame = CGImageSourceCreateImageAtIndex(src,0,nullptr);
        checkRetinaImage(frame,edge ? edge : 1440,false);
        CGImageRelease(frame);
        CFRelease(src);
    }
    auto video = [dir URLByAppendingPathComponent:@"retina.mp4"];
    assert([clip write:video gif:NO progress:progress]);
    decodeVideo(video,retinaW,retinaH,1,.37,^(const uint8_t* pixels, size_t stride, int) {
        checkRetinaMasks(pixels,stride,retinaW,retinaH);
    });
    puts("Retina: lossless preview, mapped OCR and manual masks, native MP4 and all GIF sizes passed");
}

void checkOddSize(NSURL *dir) {
    // Draw exactly one white pixel along the bottom and right of a black crop.
    // Replication gives a two-pixel stripe; stretching gives one or a gray fringe.
    constexpr int w=319, h=197;
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto ctx = CGBitmapContextCreate(nullptr,w,h,8,w*4,space,
        kCGBitmapByteOrder32Little | uint32_t(kCGImageAlphaNoneSkipFirst));
    CGColorSpaceRelease(space);
    CGContextSetGrayFillColor(ctx,1,1);
    CGContextFillRect(ctx,CGRectMake(0,0,w,h));
    CGContextSetGrayFillColor(ctx,0,1);
    CGContextFillRect(ctx,CGRectMake(0,1,w-1,h-1));
    auto image = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    auto clip = [[ShadeRecordingClip alloc] initWithCrop:CGRectMake(0,0,w,h) radius:0];
    assert(clip.width==w && clip.height==h);
    assert([clip seed:image automatic:{} manual:{}] && [clip append:image at:0]);
    CGImageRelease(image);
    [clip seal:.37];
    auto url = [dir URLByAppendingPathComponent:@"odd.mp4"];
    assert([clip write:url gif:NO progress:^BOOL(double){ return YES; }]);
    decodeVideo(url,w+1,h+1,1,.37,^(const uint8_t* pixels, size_t stride, int) {
        for (int i=0; i<3; ++i) {
            int right = pixels[h/2*stride+4*(w-i)+1];
            int bottom = pixels[(h-i)*stride+4*(w/2)+1];
            assert(i<2 ? right>225 && bottom>225 : right<30 && bottom<30);
        }
    });
    puts("Odd MP4: right and bottom padding preserve original edge pixels");
}
}

int main(int argc, const char *argv[]) {
    @autoreleasepool {
        assert(argc == 3);
        NSURL *dir = [NSURL fileURLWithPath:@(argv[1]) isDirectory:YES];
        snap::warmup(argv[2]);
        assert(![[ShadeRecordingClip alloc] initWithCrop:CGRectMake(0,0,40,90) radius:0]);
        auto large = [[ShadeRecordingClip alloc] initWithCrop:CGRectMake(0,0,4096,2304) radius:0];
        assert(large.width == 4096 && large.height == 2304);
        assert(large.analysisWidth == 1920 && large.analysisHeight == 1080);
        auto clip = [[ShadeRecordingClip alloc] initWithCrop:CGRectMake(0,0,W,H) radius:0];
        auto first = fixture(68,104,NO);
        // No seed boxes. The model must find the moving phone on the first
        // frame, and the newly appearing email halfway through the recording.
        assert([clip seed:first automatic:{} manual:{}]);
        assert(![clip append:nullptr at:0] && ![clip append:first at:60]);
        CGImageRelease(first);
        constexpr int frames = 32;
        int px[frames], py[frames];
        for (int i=0; i<frames; ++i) @autoreleasepool {
            double phase = (1-std::cos(std::clamp((i-4)/22.,0.,1.)*M_PI))*.5;
            px[i] = 68+int(216*phase);
            py[i] = 104+int(55*phase);
            auto img = fixture(px[i],py[i],i>=14);
            assert([clip append:img at:i*.125]);
            CGImageRelease(img);
        }
        [clip seal:4];
        assert(clip.count == frames && clip.duration == 4);
        for (int i=0; i<frames; ++i) @autoreleasepool {
            auto frame = [clip previewAt:i*.125+.02];
            assert(frame && CGImageGetWidth(frame)==W);
            checkMint(frame,px[i]+208,py[i]+115,138);
            if (i>=14) checkMint(frame,px[i]+208,py[i]+181,190);
            CGImageRelease(frame);
        }
        for (NSString *file in @[@"SnapShade.mp4",@"SnapShade.gif"]) {
            auto dest = [dir URLByAppendingPathComponent:file];
            assert([clip write:dest gif:[file hasSuffix:@"gif"] progress:^BOOL(double) { return YES; }]);
        }
        auto src = CGImageSourceCreateWithURL((__bridge CFURLRef)[dir URLByAppendingPathComponent:@"SnapShade.gif"],nullptr);
        assert(src && CGImageSourceGetCount(src)==frames);
        for (int i=0;i<frames;++i) @autoreleasepool {
            auto decoded = CGImageSourceCreateImageAtIndex(src,i,nullptr);
            assert(decoded);
            checkMint(decoded,px[i]+208,py[i]+115,138);
            if (i>=14) checkMint(decoded,px[i]+208,py[i]+181,190);
            CGImageRelease(decoded);
        }
        CFRelease(src);
        checkVideo([dir URLByAppendingPathComponent:@"SnapShade.mp4"],px,py,frames,4);
        auto single = [[ShadeRecordingClip alloc] initWithCrop:CGRectMake(0,0,W,H) radius:0];
        auto still = fixture(68,104,YES);
        assert([single seed:still automatic:{} manual:{}]);
        assert([single append:still at:0]);
        CGImageRelease(still);
        [single seal:.37];
        assert([single write:[dir URLByAppendingPathComponent:@"single.mp4"] gif:NO
                    progress:^BOOL(double) { return YES; }]);
        checkVideo([dir URLByAppendingPathComponent:@"single.mp4"],px,py,1,.37);
        checkRetina(dir);
        checkOddSize(dir);
        puts("Recording: moving phone + new email, 32 frames, MP4 and GIF export passed");
    }
}
