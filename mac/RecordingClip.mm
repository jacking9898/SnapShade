#import "RecordingClip.h"
#import <AVFoundation/AVFoundation.h>
#include <compression.h>
#include <sys/mount.h>
#include "Gif.hpp"
#include "Recording.hpp"
#include <algorithm>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <memory>

namespace {
struct FrameIndex {
    long offset;
    NSUInteger length;
    int tick; // Hundredths of a second, shared by both exporters.
};

bool raster(std::vector<uint8_t>& bgra, CGImageRef source, int width, int height, CGFloat radius = 0,
            CGInterpolationQuality interpolation = kCGInterpolationDefault) {
    bgra.resize(size_t(width)*height*4);
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto ctx = CGBitmapContextCreate(bgra.data(),width,height,8,width*4,space,
        kCGBitmapByteOrder32Little | uint32_t(kCGImageAlphaPremultipliedFirst));
    CGColorSpaceRelease(space);
    if (!ctx) return false;
    CGContextSetInterpolationQuality(ctx,interpolation);
    CGRect box = CGRectMake(0,0,width,height);
    if (radius > 0) {
        CGContextFillRect(ctx,box);
        auto clip = CGPathCreateWithRoundedRect(box,radius,radius,nullptr);
        CGContextAddPath(ctx,clip);
        CGContextClip(ctx);
        CGPathRelease(clip);
    } else {
        // A recycled frame must be completely overwritten, even where the
        // incoming screen has transparent pixels.
        CGContextSetBlendMode(ctx,kCGBlendModeCopy);
    }
    CGContextDrawImage(ctx,box,source);
    CGContextRelease(ctx);
    return true;
}

// Leave room for other applications and for the final export.
bool enoughSpace(FILE *file, size_t offset, size_t length) {
    constexpr size_t MiB = 1024*1024;
    struct statfs disk{};
    return offset+length <= 2048*MiB && fstatfs(fileno(file),&disk)==0 &&
           uint64_t(disk.f_bavail)*disk.f_bsize >= length+256*MiB;
}
}

@implementation ShadeRecordingClip {
    CGRect _crop;
    CGFloat _radius;
    CGFloat _analysisRadius;
    std::unique_ptr<snap::RecordingMasks> _masks;
    std::vector<uint8_t> _native;
    std::unique_ptr<uint8_t[]> _packed;
    std::vector<FrameIndex> _frames;
    FILE *_stream;
    int _end;
}

- (instancetype)initWithCrop:(CGRect)crop radius:(CGFloat)radius {
    if (!(self = [super init])) return nil;
    double w = crop.size.width, h = crop.size.height;
    if (w < 64 || h < 64 || !std::isfinite(w*h) || std::max(w,h)>8192 || w*h>8192.*4320) return nil;
    _width = int(w);
    _height = int(h);
    // Preserve 0.1.17 detector inputs. The native raster never goes through
    // this resize; it is used for masking and all output formats.
    double scale = std::min({1.,1920./std::max(w,h),std::sqrt(1920.*1080/(w*h))});
    _analysisWidth = int(w*scale) & ~1;
    _analysisHeight = int(h*scale) & ~1;
    if (_analysisWidth < 32 || _analysisHeight < 32) return nil;
    _crop = crop;
    _radius = radius;
    _analysisRadius = radius*scale;
    return self;
}

- (void)dealloc { if (_stream) std::fclose(_stream); }
- (NSUInteger)count { return _frames.size(); }
- (double)duration { return _end / 100.; }

- (BOOL)seed:(CGImageRef)screen automatic:(const std::vector<snap::Rect>&)automatic
      manual:(const std::vector<snap::Rect>&)manual {
    if (_stream || !screen) return NO;
    CGImageRef region = CGImageCreateWithImageInRect(screen,_crop);
    if (!region) return NO;
    auto convert = [&](const std::vector<snap::Rect>& boxes) {
        std::vector<snap::Rect> result;
        double sx = _analysisWidth / _crop.size.width, sy = _analysisHeight / _crop.size.height;
        for (auto r : boxes) {
            CGRect clipped = CGRectIntersection(_crop, CGRectMake(r.x,r.y,r.w,r.h));
            if (CGRectIsEmpty(clipped)) continue;
            int x = int(std::floor((CGRectGetMinX(clipped)-_crop.origin.x)*sx));
            int y = int(std::floor((CGRectGetMinY(clipped)-_crop.origin.y)*sy));
            int right = std::min(_analysisWidth,int(std::ceil((CGRectGetMaxX(clipped)-_crop.origin.x)*sx)));
            int bottom = std::min(_analysisHeight,int(std::ceil((CGRectGetMaxY(clipped)-_crop.origin.y)*sy)));
            result.push_back({x,y,right-x,bottom-y});
        }
        return result;
    };
    BOOL ok = NO;
    try {
        std::vector<uint8_t> pixels;
        if (raster(pixels,region,_analysisWidth,_analysisHeight,_analysisRadius)) {
            _masks = std::make_unique<snap::RecordingMasks>();
            _masks->seed(pixels.data(),_analysisWidth,_analysisHeight,_analysisWidth*4,convert(automatic),convert(manual));
            _stream = std::tmpfile(); // Unlinked automatically, including on cancel.
            ok = _stream != nullptr;
        }
    } catch (const std::exception&) { ok = NO; }
    CGImageRelease(region);
    return ok;
}

- (BOOL)append:(CGImageRef)frame at:(double)seconds {
    if (!frame || !_stream || !_masks || _end || !(seconds >= 0 && seconds < 60) ||
        CGImageGetWidth(frame) != size_t(_width) || CGImageGetHeight(frame) != size_t(_height)) return NO;
    try {
        auto& pixels = _native;
        if (!raster(pixels,frame,_width,_height,_radius)) return NO;
        if (_width == _analysisWidth && _height == _analysisHeight) {
            _masks->redact(pixels.data(),_width,_height,_width*4);
        } else {
            std::vector<uint8_t> analysis;
            if (!raster(analysis,frame,_analysisWidth,_analysisHeight,_analysisRadius)) return NO;
            _masks->redact(analysis.data(),_analysisWidth,_analysisHeight,_analysisWidth*4,
                           pixels.data(),_width,_height,_width*4);
        }
        // LZ4 runs only after redaction. If it cannot shrink a noisy frame,
        // store the masked bytes verbatim, distinguished by their exact size.
        if (!_packed) _packed.reset(new uint8_t[pixels.size()]);
        size_t length = compression_encode_buffer(_packed.get(),pixels.size()-1,pixels.data(),
                                                  pixels.size(),nullptr,COMPRESSION_LZ4);
        auto bytes = length ? _packed.get() : pixels.data();
        if (!length) length = pixels.size();
        long offset = std::ftell(_stream);
        if (offset < 0 || !enoughSpace(_stream,offset,length) ||
            std::fwrite(bytes,1,length,_stream) != length || std::fflush(_stream)) return NO;
        int tick = _frames.empty() ? 0 : std::max(_frames.back().tick+1,std::min(5999,int(seconds*100+.5)));
        _frames.push_back({offset,length,tick});
        return YES;
    } catch (const std::exception&) { return NO; }
}

- (void)seal:(double)seconds {
    _masks.reset(); // No more unmasked tracking pixels are needed.
    std::vector<uint8_t>().swap(_native);
    _packed.reset();
    if (!_frames.empty()) _end = std::max(_frames.back().tick+1,int(std::clamp(seconds,.1,60.)*100+.5));
}

- (NSData *)pixelsAtIndex:(NSUInteger)index {
    auto entry = _frames[index];
    NSMutableData *data = [NSMutableData dataWithLength:entry.length];
    if (std::fseek(_stream,entry.offset,SEEK_SET) ||
        std::fread(data.mutableBytes,1,entry.length,_stream) != entry.length) return nil;
    size_t bytes = size_t(_width)*_height*4;
    if (entry.length == bytes) return data;
    auto decoded = [NSMutableData dataWithLength:bytes];
    size_t n = compression_decode_buffer(static_cast<uint8_t *>(decoded.mutableBytes),bytes,
        static_cast<const uint8_t *>(data.bytes),entry.length,nullptr,COMPRESSION_LZ4);
    return n == bytes ? decoded : nil;
}

- (CGImageRef)frameAtIndex:(NSUInteger)index CF_RETURNS_RETAINED {
    NSData *data = [self pixelsAtIndex:index];
    if (!data) return nullptr;
    auto provider = CGDataProviderCreateWithCFData((__bridge CFDataRef)data);
    auto space = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    auto image = CGImageCreate(_width,_height,8,32,_width*4,space,
        kCGBitmapByteOrder32Little | uint32_t(kCGImageAlphaNoneSkipFirst),provider,nullptr,true,kCGRenderingIntentDefault);
    CGColorSpaceRelease(space);
    CGDataProviderRelease(provider);
    return image;
}

- (CGImageRef)previewAt:(double)seconds {
    if (!_end) return nullptr;
    auto it = std::upper_bound(_frames.begin(),_frames.end(),int(std::clamp(seconds,0.,self.duration)*100+.5),
        [](int tick,const FrameIndex& entry) { return tick < entry.tick; });
    return [self frameAtIndex:std::distance(_frames.begin(),it)-1];
}

- (BOOL)gif:(NSURL *)file edge:(int)edge progress:(BOOL (^)(double))progress {
    if (edge != 960 && edge != 1440 && edge != 1920) return NO;
    double scale = std::min(1.,double(edge)/std::max(_width,_height));
    int w = int(_width*scale+.5), h = int(_height*scale+.5);
    std::ofstream out(file.fileSystemRepresentation,std::ios::binary);
    snap::GifWriter writer(out,w,h);
    std::vector<uint8_t> pixels;
    for (size_t i=0; i<_frames.size(); ++i) @autoreleasepool {
        if (!progress(double(i)/_frames.size())) return NO;
        auto image = [self frameAtIndex:i];
        if (!image) return NO;
        bool ok = raster(pixels,image,w,h,0,kCGInterpolationHigh);
        CGImageRelease(image);
        if (!ok) return NO;
        int next = i+1 < _frames.size() ? _frames[i+1].tick : _end;
        writer.add(pixels.data(),w*4,next-_frames[i].tick);
    }
    writer.finish();
    out.close();
    return out.good();
}

- (BOOL)mp4:(NSURL *)file progress:(BOOL (^)(double))progress {
    AVAssetWriter *writer = [[AVAssetWriter alloc] initWithURL:file fileType:AVFileTypeMPEG4 error:nil];
    // Pad odd crops by replicating only the last row or column for 4:2:0.
    int w = (_width+1)&~1, h = (_height+1)&~1;
    AVVideoCodecType codec = std::max(w,h)>4096 || w*h>4096*2304 ? AVVideoCodecTypeHEVC : AVVideoCodecTypeH264;
    NSDictionary *settings = @{AVVideoCodecKey:codec, AVVideoWidthKey:@(w),
        AVVideoHeightKey:@(h), AVVideoCompressionPropertiesKey:@{
            AVVideoAverageBitRateKey:@(std::clamp(w*h*4,400000,48000000)),
            AVVideoExpectedSourceFrameRateKey:@10, AVVideoAllowFrameReorderingKey:@NO}};
    if (![writer canApplyOutputSettings:settings forMediaType:AVMediaTypeVideo]) return NO;
    AVAssetWriterInput *input = [AVAssetWriterInput assetWriterInputWithMediaType:AVMediaTypeVideo
                                                                 outputSettings:settings];
    NSDictionary *attrs = @{(__bridge NSString *)kCVPixelBufferPixelFormatTypeKey:@(kCVPixelFormatType_32BGRA),
                            (__bridge NSString *)kCVPixelBufferWidthKey:@(w),
                            (__bridge NSString *)kCVPixelBufferHeightKey:@(h)};
    if (![writer canAddInput:input]) return NO;
    [writer addInput:input];
    if (![writer startWriting]) return NO;
    [writer startSessionAtSourceTime:kCMTimeZero];
    CVPixelBufferPoolRef pool = nullptr;
    BOOL ok = CVPixelBufferPoolCreate(nullptr,nullptr,(__bridge CFDictionaryRef)attrs,&pool) == kCVReturnSuccess;
    for (size_t i=0; i<_frames.size() && ok; ++i) @autoreleasepool {
        double fraction = double(i)/_frames.size();
        double deadline = NSProcessInfo.processInfo.systemUptime+10;
        while (!input.readyForMoreMediaData && writer.status == AVAssetWriterStatusWriting &&
               NSProcessInfo.processInfo.systemUptime < deadline && progress(fraction))
            [NSThread sleepForTimeInterval:.01];
        if (!input.readyForMoreMediaData || !progress(fraction)) { ok=NO; break; }
        CVPixelBufferRef buffer = nullptr;
        if (CVPixelBufferPoolCreatePixelBuffer(nullptr,pool,&buffer) != kCVReturnSuccess) {
            ok = NO;
            break;
        }
        NSData *pixels = [self pixelsAtIndex:i];
        ok = pixels && CVPixelBufferLockBaseAddress(buffer,0) == kCVReturnSuccess;
        if (ok) {
            auto dest = static_cast<uint8_t *>(CVPixelBufferGetBaseAddress(buffer));
            auto source = static_cast<const uint8_t *>(pixels.bytes);
            auto stride = CVPixelBufferGetBytesPerRow(buffer);
            for (int y=0; y<h; ++y) {
                auto row = dest+y*stride;
                std::memcpy(row,source+std::min(y,_height-1)*_width*4,_width*4);
                if (w>_width) std::memcpy(row+_width*4,row+(_width-1)*4,4);
            }
            CVPixelBufferUnlockBaseAddress(buffer,0);
            // OCR is variable-rate. Give each sample an explicit duration,
            // including the last frame and recordings with only one frame.
            int tick = _frames[i].tick;
            int next = i+1 < _frames.size() ? _frames[i+1].tick : _end;
            CMSampleTimingInfo timing = {CMTimeMake(next-tick,100),CMTimeMake(tick,100),kCMTimeInvalid};
            CMVideoFormatDescriptionRef desc = nullptr;
            CMSampleBufferRef sample = nullptr;
            ok = ok && CMVideoFormatDescriptionCreateForImageBuffer(nullptr,buffer,&desc) == noErr &&
                 CMSampleBufferCreateReadyWithImageBuffer(nullptr,buffer,desc,&timing,&sample) == noErr &&
                 [input appendSampleBuffer:sample];
            if (sample) CFRelease(sample);
            if (desc) CFRelease(desc);
        }
        CVPixelBufferRelease(buffer);
    }
    if (pool) CVPixelBufferPoolRelease(pool);
    if (!ok) { [writer cancelWriting]; return NO; }
    [writer endSessionAtSourceTime:CMTimeMake(_end,100)];
    [input markAsFinished];
    auto done = dispatch_semaphore_create(0);
    [writer finishWritingWithCompletionHandler:^{ dispatch_semaphore_signal(done); }];
    if (dispatch_semaphore_wait(done,dispatch_time(DISPATCH_TIME_NOW,30*NSEC_PER_SEC))) {
        [writer cancelWriting];
        return NO;
    }
    return writer.status == AVAssetWriterStatusCompleted;
}

- (BOOL)write:(NSURL *)file gif:(BOOL)gif progress:(BOOL (^)(double))progress {
    return [self write:file gif:gif gifEdge:1440 progress:progress];
}

- (BOOL)write:(NSURL *)file gif:(BOOL)gif gifEdge:(int)edge progress:(BOOL (^)(double))progress {
    if (!_end || !file.isFileURL) return NO;
    try { return gif ? [self gif:file edge:edge progress:progress] : [self mp4:file progress:progress]; }
    catch (const std::exception&) { return NO; }
}
@end
