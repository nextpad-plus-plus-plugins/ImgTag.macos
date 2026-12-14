#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <algorithm>
#include "Images.h"
#include "core/ImgTagCore.h"

namespace imgtag {

static NSString *ns(const std::string& s) { return [NSString stringWithUTF8String:s.c_str()] ?: @""; }

static std::string lower_ext(const std::string& path) {
    std::string e = ns(path).pathExtension.lowercaseString.UTF8String ?: "";
    return e;
}

static int int_prop(NSDictionary *d, CFStringRef key) {
    id v = d[(__bridge NSString *)key];
    return [v respondsToSelector:@selector(intValue)] ? [v intValue] : 0;
}

ImageInfo image_info(const std::string& path) {
    ImageInfo info;
    if (lower_ext(path) == "svg") {
        NSFileHandle *fh = [NSFileHandle fileHandleForReadingAtPath:ns(path)];
        NSData *head = [fh readDataOfLength:256 * 1024];
        [fh closeFile];
        if (!fh) { info.error = "The file can't be opened."; return info; }
        const std::string text((const char *)head.bytes, head.length);
        if (!svg_size(text, info.pixelW, info.pixelH)) {
            info.error = "The SVG file has no width and height or viewBox in pixels.";
            return info;
        }
        info.ok = info.vector = true;
        info.cssW = info.pixelW;
        info.cssH = info.pixelH;
        info.frames = 1;
        return info;
    }
    NSURL *url = [NSURL fileURLWithPath:ns(path)];
    CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, nullptr);
    if (!source) { info.error = "The file can't be opened."; return info; }
    const size_t count = CGImageSourceGetCount(source);
    if (count == 0) {
        CFRelease(source);
        info.error = "The file isn't an image format macOS can read.";
        return info;
    }
    const size_t index = CGImageSourceGetPrimaryImageIndex(source);
    NSDictionary *props = (__bridge_transfer NSDictionary *)CGImageSourceCopyPropertiesAtIndex(source, index, nullptr);
    int w = int_prop(props, kCGImagePropertyPixelWidth);
    int h = int_prop(props, kCGImagePropertyPixelHeight);
    if (w <= 0 || h <= 0) {
        CGImageRef image = CGImageSourceCreateImageAtIndex(source, index, nullptr);
        if (image) {
            w = (int)CGImageGetWidth(image);
            h = (int)CGImageGetHeight(image);
            CGImageRelease(image);
        }
    }
    CFRelease(source);
    if (w <= 0 || h <= 0) { info.error = "The image's size can't be read."; return info; }
    // EXIF orientations 5-8 turn the image by 90 degrees.
    const int orientation = int_prop(props, kCGImagePropertyOrientation);
    if (orientation >= 5 && orientation <= 8) std::swap(w, h);
    const int scale = retina_scale(base_name(path));
    info.ok = true;
    info.pixelW = w;
    info.pixelH = h;
    info.cssW = css_pixels(w, scale);
    info.cssH = css_pixels(h, scale);
    info.frames = (int)count;
    return info;
}

static UTType *type_for_extension(const std::string& ext) API_AVAILABLE(macos(11.0)) {
    if (ext.empty()) return nil;
    return [UTType typeWithFilenameExtension:ns(ext)];
}

static bool writable(UTType *type) API_AVAILABLE(macos(11.0)) {
    if (!type) return false;
    NSArray *ids = (__bridge_transfer NSArray *)CGImageDestinationCopyTypeIdentifiers();
    return [ids containsObject:type.identifier];
}

bool can_write_extension(const std::string& ext) {
    return writable(type_for_extension(ext));
}

// The frame's properties for the resized copy: upright, with the new size.
static NSDictionary *output_properties(NSDictionary *source, int w, int h, bool lossy) {
    NSMutableDictionary *p = [source mutableCopy] ?: [NSMutableDictionary dictionary];
    [p removeObjectForKey:(__bridge NSString *)kCGImagePropertyPixelWidth];
    [p removeObjectForKey:(__bridge NSString *)kCGImagePropertyPixelHeight];
    p[(__bridge NSString *)kCGImagePropertyOrientation] = @1;
    NSString *tiffKey = (__bridge NSString *)kCGImagePropertyTIFFDictionary;
    if ([p[tiffKey] isKindOfClass:NSDictionary.class]) {
        NSMutableDictionary *tiff = [p[tiffKey] mutableCopy];
        tiff[(__bridge NSString *)kCGImagePropertyTIFFOrientation] = @1;
        p[tiffKey] = tiff;
    }
    NSString *exifKey = (__bridge NSString *)kCGImagePropertyExifDictionary;
    if ([p[exifKey] isKindOfClass:NSDictionary.class]) {
        NSMutableDictionary *exif = [p[exifKey] mutableCopy];
        exif[(__bridge NSString *)kCGImagePropertyExifPixelXDimension] = @(w);
        exif[(__bridge NSString *)kCGImagePropertyExifPixelYDimension] = @(h);
        p[exifKey] = exif;
    }
    if (lossy) p[(__bridge NSString *)kCGImageDestinationLossyCompressionQuality] = @0.9;
    return p;
}

bool resize_image(const std::string& src, const std::string& dst, int w, int h, std::string& error) {
    error.clear();
    if (w < 1 || h < 1) { error = "The size must be at least 1 x 1 pixels."; return false; }
    const std::string dstExt = lower_ext(dst);
    UTType *dstType = type_for_extension(dstExt);
    if (!writable(dstType)) {
        error = "macOS can't save images as ." + dstExt + ". Choose a name ending in .png or .jpg.";
        return false;
    }
    NSData *data = [NSData dataWithContentsOfFile:ns(src)];
    if (!data) { error = "The image can't be opened."; return false; }
    CGImageSourceRef source = CGImageSourceCreateWithData((__bridge CFDataRef)data, nullptr);
    const size_t count = source ? CGImageSourceGetCount(source) : 0;
    if (count == 0) {
        if (source) CFRelease(source);
        error = lower_ext(src) == "svg" ? "An SVG image has no pixels to resize. Resize it with HTML instead."
                                        : "The file isn't an image format macOS can read.";
        return false;
    }
    NSString *srcType = (__bridge NSString *)CGImageSourceGetType(source);
    const bool gifToGif = [dstType conformsToType:UTTypeGIF] && [srcType isEqualToString:UTTypeGIF.identifier];
    const bool allFrames = gifToGif && count > 1;
    const bool lossy = [dstType conformsToType:UTTypeJPEG] || [dstType.identifier isEqualToString:@"public.heic"] ||
                       [dstType.identifier isEqualToString:@"public.avif"];
    const bool opaque = [dstType conformsToType:UTTypeJPEG];

    NSMutableData *out = [NSMutableData data];
    CGImageDestinationRef dest = CGImageDestinationCreateWithData((__bridge CFMutableDataRef)out,
                                                                  (__bridge CFStringRef)dstType.identifier,
                                                                  allFrames ? count : 1, nullptr);
    if (!dest) { CFRelease(source); error = "The image can't be written."; return false; }
    if (allFrames) {
        NSDictionary *container = (__bridge_transfer NSDictionary *)CGImageSourceCopyProperties(source, nullptr);
        NSDictionary *gif = container[(__bridge NSString *)kCGImagePropertyGIFDictionary];
        if (gif) CGImageDestinationSetProperties(dest, (__bridge CFDictionaryRef)@{
            (__bridge NSString *)kCGImagePropertyGIFDictionary: gif });
    }

    bool ok = true;
    const size_t first = allFrames ? 0 : CGImageSourceGetPrimaryImageIndex(source);
    const size_t last = allFrames ? count : first + 1;
    for (size_t i = first; i < last && ok; ++i) {
        NSDictionary *props = (__bridge_transfer NSDictionary *)CGImageSourceCopyPropertiesAtIndex(source, i, nullptr);
        const int maxSide = std::max(int_prop(props, kCGImagePropertyPixelWidth), int_prop(props, kCGImagePropertyPixelHeight));
        // A "thumbnail" at full size with the transform applied is the
        // upright image.
        NSDictionary *opts = @{
            (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
            (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
            (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @(std::max(maxSide, std::max(w, h))),
        };
        CGImageRef upright = CGImageSourceCreateThumbnailAtIndex(source, i, (__bridge CFDictionaryRef)opts);
        if (!upright) { ok = false; break; }
        CGColorSpaceRef space = CGImageGetColorSpace(upright);
        CGColorSpaceRef srgb = nullptr;
        if (!space || CGColorSpaceGetModel(space) != kCGColorSpaceModelRGB)
            space = srgb = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
        CGContextRef ctx = CGBitmapContextCreate(nullptr, (size_t)w, (size_t)h, 8, 0, space,
                                                 kCGImageAlphaPremultipliedLast | kCGBitmapByteOrder32Big);
        if (ctx) {
            CGContextSetInterpolationQuality(ctx, kCGInterpolationHigh);
            if (opaque) {
                CGContextSetRGBFillColor(ctx, 1, 1, 1, 1);
                CGContextFillRect(ctx, CGRectMake(0, 0, w, h));
            }
            CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), upright);
            CGImageRef scaled = CGBitmapContextCreateImage(ctx);
            if (scaled) {
                CGImageDestinationAddImage(dest, scaled, (__bridge CFDictionaryRef)output_properties(props, w, h, lossy));
                CGImageRelease(scaled);
            } else {
                ok = false;
            }
            CGContextRelease(ctx);
        } else {
            ok = false;
        }
        if (srgb) CGColorSpaceRelease(srgb);
        CGImageRelease(upright);
    }
    if (ok) ok = CGImageDestinationFinalize(dest);
    CFRelease(dest);
    CFRelease(source);
    if (!ok) { error = "The resized image can't be created."; return false; }
    NSError *writeError = nil;
    if (![out writeToFile:ns(dst) options:NSDataWritingAtomic error:&writeError]) {
        error = std::string("The image can't be saved: ") + (writeError.localizedDescription.UTF8String ?: "unknown error");
        return false;
    }
    return true;
}

} // namespace imgtag
