// Tests for Images.mm on image files the test creates: sizes, EXIF
// orientation, @2x names, SVG, resizing into each format, animated GIFs,
// metadata and color profiles. Argument: a scratch folder for the files.
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <vector>
#include <zlib.h>
#include <string>
#include "Images.h"

using namespace imgtag;

static int g_checks = 0, g_failures = 0;
#define CHECK(cond)                                                                 \
    do {                                                                            \
        ++g_checks;                                                                 \
        if (!(cond)) { ++g_failures; std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); } \
    } while (0)

static std::string g_dir;
static std::string path(const char *name) { return g_dir + "/" + name; }
static NSURL *url(const std::string& p) { return [NSURL fileURLWithPath:@(p.c_str())]; }

// An image whose left half is red and right half blue; `alpha` 0 makes it
// fully transparent.
static CGImageRef makeImage(int w, int h, CGColorSpaceRef space = nullptr, double alpha = 1) {
    CGColorSpaceRef cs = space ?: CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(nullptr, w, h, 8, 0, cs, kCGImageAlphaPremultipliedLast);
    CGContextSetRGBFillColor(ctx, 1, 0, 0, alpha);
    CGContextFillRect(ctx, CGRectMake(0, 0, w / 2.0, h));
    CGContextSetRGBFillColor(ctx, 0, 0, 1, alpha);
    CGContextFillRect(ctx, CGRectMake(w / 2.0, 0, w / 2.0, h));
    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGContextRelease(ctx);
    if (!space) CGColorSpaceRelease(cs);
    return img;
}

static bool write(const std::string& p, CFStringRef type, int w, int h, NSDictionary *props = nil,
                  int frames = 1, NSDictionary *container = nil, CGColorSpaceRef space = nullptr, double alpha = 1) {
    CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)url(p), type, frames, nullptr);
    if (!d) return false;
    if (container) CGImageDestinationSetProperties(d, (__bridge CFDictionaryRef)container);
    for (int i = 0; i < frames; ++i) {
        CGImageRef img = makeImage(w, h, space, alpha);
        CGImageDestinationAddImage(d, img, (__bridge CFDictionaryRef)props);
        CGImageRelease(img);
    }
    const bool ok = CGImageDestinationFinalize(d);
    CFRelease(d);
    return ok;
}

// An 8-bit palette PNG (color type 3), w x h, left half palette entry 0
// (red), right half entry 1 (blue). ImageIO doesn't write these, so the
// bytes are put together here.
static bool writePalettePng(const std::string& p, int w, int h) {
    auto be32 = [](std::string& s, uint32_t v) {
        for (int k = 3; k >= 0; --k) s += char((v >> (8 * k)) & 0xFF);
    };
    auto chunk = [&](std::string& out, const char *type, const std::string& data) {
        be32(out, (uint32_t)data.size());
        std::string td = std::string(type, 4) + data;
        out += td;
        be32(out, (uint32_t)crc32(0, (const Bytef *)td.data(), (uInt)td.size()));
    };
    std::string ihdr;
    be32(ihdr, (uint32_t)w);
    be32(ihdr, (uint32_t)h);
    ihdr += std::string("\x08\x03\x00\x00\x00", 5);
    const std::string plte("\xFF\x00\x00\x00\x00\xFF", 6);
    std::string raw;
    for (int y = 0; y < h; ++y) {
        raw += '\0';
        for (int x = 0; x < w; ++x) raw += char(x < w / 2 ? 0 : 1);
    }
    uLongf len = compressBound((uLong)raw.size());
    std::string z(len, '\0');
    if (compress((Bytef *)z.data(), &len, (const Bytef *)raw.data(), (uLong)raw.size()) != Z_OK) return false;
    z.resize(len);
    std::string png("\x89PNG\r\n\x1A\n", 8);
    chunk(png, "IHDR", ihdr);
    chunk(png, "PLTE", plte);
    chunk(png, "IDAT", z);
    chunk(png, "IEND", "");
    return [[NSData dataWithBytes:png.data() length:png.size()] writeToFile:@(p.c_str()) atomically:YES];
}

struct Read {
    NSString *type;
    size_t count = 0;
    NSDictionary *props, *container;
    CGImageRef image = nullptr;
    ~Read() { if (image) CGImageRelease(image); }
};

static void readBack(const std::string& p, Read& r) {
    CGImageSourceRef s = CGImageSourceCreateWithURL((__bridge CFURLRef)url(p), nullptr);
    if (!s) return;
    r.type = (__bridge NSString *)CGImageSourceGetType(s);
    r.count = CGImageSourceGetCount(s);
    r.props = (__bridge_transfer NSDictionary *)CGImageSourceCopyPropertiesAtIndex(s, 0, nullptr);
    r.container = (__bridge_transfer NSDictionary *)CGImageSourceCopyProperties(s, nullptr);
    r.image = CGImageSourceCreateImageAtIndex(s, 0, nullptr);
    CFRelease(s);
}

// RGBA of the pixel at (x, y), y = 0 being the top row.
static void pixel(CGImageRef img, int x, int y, unsigned char rgba[4]) {
    const size_t w = CGImageGetWidth(img), h = CGImageGetHeight(img);
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    std::vector<unsigned char> buf(w * h * 4);
    CGContextRef ctx = CGBitmapContextCreate(buf.data(), w, h, 8, w * 4, cs, kCGImageAlphaPremultipliedLast);
    CGContextDrawImage(ctx, CGRectMake(0, 0, w, h), img);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    memcpy(rgba, &buf[(y * w + x) * 4], 4);
}

static bool reddish(const unsigned char p[4]) { return p[0] > 180 && p[2] < 80; }
static bool bluish(const unsigned char p[4]) { return p[2] > 180 && p[0] < 80; }

int main(int argc, char **argv) {
    @autoreleasepool {
        if (argc < 2) { std::printf("usage: imgtag-images <scratch folder>\n"); return 2; }
        g_dir = argv[1];
        NSFileManager *fm = NSFileManager.defaultManager;
        // Every file is written fresh by the test, so nothing needs deleting.
        [fm createDirectoryAtPath:@(g_dir.c_str()) withIntermediateDirectories:YES attributes:nil error:nil];
        std::string err;
        unsigned char px[4];

        // --- sizes
        CHECK(write(path("a.png"), CFSTR("public.png"), 40, 20));
        ImageInfo i = image_info(path("a.png"));
        CHECK(i.ok && i.pixelW == 40 && i.pixelH == 20 && i.cssW == 40 && i.cssH == 20 && !i.vector && i.frames == 1);

        CHECK(write(path("logo@2x.png"), CFSTR("public.png"), 101, 60));
        i = image_info(path("logo@2x.png"));
        CHECK(i.ok && i.pixelW == 101 && i.cssW == 51 && i.cssH == 30);

        // EXIF orientation 6: stored 40x20, shown 20x40.
        NSDictionary *exif = @{
            (__bridge NSString *)kCGImagePropertyOrientation: @6,
            (__bridge NSString *)kCGImagePropertyExifDictionary:
                @{ (__bridge NSString *)kCGImagePropertyExifDateTimeOriginal: @"2024:05:06 07:08:09" },
        };
        CHECK(write(path("photo.jpg"), CFSTR("public.jpeg"), 40, 20, exif));
        i = image_info(path("photo.jpg"));
        CHECK(i.ok && i.pixelW == 20 && i.pixelH == 40);

        [@"<svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"0 0 30 15\"><rect width=\"30\" height=\"15\"/></svg>"
            writeToFile:@(path("icon.svg").c_str()) atomically:YES encoding:NSUTF8StringEncoding error:nil];
        i = image_info(path("icon.svg"));
        CHECK(i.ok && i.vector && i.cssW == 30 && i.cssH == 15);
        [@"<svg width=\"50%\"/>" writeToFile:@(path("bad.svg").c_str()) atomically:YES encoding:NSUTF8StringEncoding error:nil];
        CHECK(!image_info(path("bad.svg")).ok);

        [@"hello" writeToFile:@(path("x.txt").c_str()) atomically:YES encoding:NSUTF8StringEncoding error:nil];
        i = image_info(path("x.txt"));
        CHECK(!i.ok && !i.error.empty());
        CHECK(!image_info(path("missing.png")).ok);

        // --- formats
        CHECK(can_write_extension("png"));
        CHECK(can_write_extension("JPG"));
        CHECK(can_write_extension("gif"));
        CHECK(!can_write_extension("txt"));
        CHECK(!can_write_extension("svg"));
        CHECK(!can_write_extension(""));

        // --- resizing
        // The oriented JPEG comes out upright (orientation 1), 10x20, red
        // on top, with its EXIF date kept.
        CHECK(resize_image(path("photo.jpg"), path("photo-small.jpg"), 10, 20, err));
        {
            Read r;
            readBack(path("photo-small.jpg"), r);
            CHECK([r.type isEqualToString:UTTypeJPEG.identifier]);
            CHECK(r.image && CGImageGetWidth(r.image) == 10 && CGImageGetHeight(r.image) == 20);
            CHECK([r.props[(__bridge NSString *)kCGImagePropertyOrientation] intValue] <= 1);
            NSDictionary *e = r.props[(__bridge NSString *)kCGImagePropertyExifDictionary];
            CHECK([e[(__bridge NSString *)kCGImagePropertyExifDateTimeOriginal] isEqual:@"2024:05:06 07:08:09"]);
            if (r.image) {
                pixel(r.image, 5, 1, px);
                CHECK(reddish(px));
                pixel(r.image, 5, 18, px);
                CHECK(bluish(px));
            }
            i = image_info(path("photo-small.jpg"));
            CHECK(i.ok && i.pixelW == 10 && i.pixelH == 20);
        }

        // A file name decides the format: PNG to JPEG. Transparent pixels
        // become white, not black.
        CHECK(write(path("clear.png"), CFSTR("public.png"), 8, 8, nil, 1, nil, nullptr, 0));
        CHECK(resize_image(path("clear.png"), path("clear.jpg"), 4, 4, err));
        {
            Read r;
            readBack(path("clear.jpg"), r);
            CHECK([r.type isEqualToString:UTTypeJPEG.identifier]);
            if (r.image) { pixel(r.image, 2, 2, px); CHECK(px[0] > 240 && px[1] > 240 && px[2] > 240); }
        }
        // PNG keeps its transparency.
        CHECK(resize_image(path("clear.png"), path("clear-small.png"), 4, 4, err));
        {
            Read r;
            readBack(path("clear-small.png"), r);
            if (r.image) { pixel(r.image, 2, 2, px); CHECK(px[3] == 0); }
        }

        // GIF (an indexed format: the Windows plugin couldn't resize it).
        // An animated GIF keeps its frames, delays and loop count as GIF;
        // as PNG it keeps the first frame.
        NSDictionary *frame = @{ (__bridge NSString *)kCGImagePropertyGIFDictionary:
                                     @{ (__bridge NSString *)kCGImagePropertyGIFDelayTime: @0.25 } };
        NSDictionary *loop = @{ (__bridge NSString *)kCGImagePropertyGIFDictionary:
                                    @{ (__bridge NSString *)kCGImagePropertyGIFLoopCount: @3 } };
        CHECK(write(path("anim.gif"), CFSTR("com.compuserve.gif"), 30, 30, frame, 3, loop));
        CHECK(image_info(path("anim.gif")).frames == 3);
        CHECK(resize_image(path("anim.gif"), path("anim-small.gif"), 15, 10, err));
        {
            Read r;
            readBack(path("anim-small.gif"), r);
            CHECK([r.type isEqualToString:UTTypeGIF.identifier] && r.count == 3);
            CHECK(r.image && CGImageGetWidth(r.image) == 15 && CGImageGetHeight(r.image) == 10);
            NSDictionary *g = r.props[(__bridge NSString *)kCGImagePropertyGIFDictionary];
            CHECK(fabs([g[(__bridge NSString *)kCGImagePropertyGIFDelayTime] doubleValue] - 0.25) < 0.011);
            NSDictionary *c = r.container[(__bridge NSString *)kCGImagePropertyGIFDictionary];
            CHECK([c[(__bridge NSString *)kCGImagePropertyGIFLoopCount] intValue] == 3);
        }
        CHECK(resize_image(path("anim.gif"), path("anim-first.png"), 15, 15, err));
        {
            Read r;
            readBack(path("anim-first.png"), r);
            CHECK([r.type isEqualToString:UTTypePNG.identifier] && r.count == 1);
        }

        // An 8-bit palette PNG (the Windows plugin couldn't resize these).
        CHECK(writePalettePng(path("palette.png"), 16, 8));
        i = image_info(path("palette.png"));
        CHECK(i.ok && i.pixelW == 16 && i.pixelH == 8);
        CHECK(resize_image(path("palette.png"), path("palette-small.png"), 8, 4, err));
        {
            Read r;
            readBack(path("palette-small.png"), r);
            CHECK(r.image && CGImageGetWidth(r.image) == 8 && CGImageGetHeight(r.image) == 4);
            if (r.image) {
                pixel(r.image, 1, 2, px);
                CHECK(reddish(px));
                pixel(r.image, 6, 2, px);
                CHECK(bluish(px));
            }
        }

        // The color profile stays (Display P3 here).
        CGColorSpaceRef p3 = CGColorSpaceCreateWithName(kCGColorSpaceDisplayP3);
        CHECK(write(path("p3.png"), CFSTR("public.png"), 20, 20, nil, 1, nil, p3));
        CGColorSpaceRelease(p3);
        CHECK(resize_image(path("p3.png"), path("p3-small.png"), 10, 10, err));
        {
            Read r;
            readBack(path("p3-small.png"), r);
            CFStringRef name = r.image ? CGColorSpaceCopyName(CGImageGetColorSpace(r.image)) : nullptr;
            CHECK(name && CFStringCompare(name, kCGColorSpaceDisplayP3, 0) == kCFCompareEqualTo);
            if (name) CFRelease(name);
        }

        // Overwriting the original in place.
        CHECK(resize_image(path("a.png"), path("a.png"), 20, 10, err));
        i = image_info(path("a.png"));
        CHECK(i.ok && i.pixelW == 20 && i.pixelH == 10);

        // Failures leave nothing behind.
        CHECK(!resize_image(path("a.png"), path("a.txt"), 5, 5, err) && !err.empty());
        CHECK(![fm fileExistsAtPath:@(path("a.txt").c_str())]);
        if (!can_write_extension("webp")) {
            CHECK(!resize_image(path("a.png"), path("a.webp"), 5, 5, err) && err.find(".webp") != std::string::npos);
        }
        CHECK(!resize_image(path("icon.svg"), path("icon.png"), 5, 5, err) && err.find("SVG") != std::string::npos);
        CHECK(!resize_image(path("x.txt"), path("x.png"), 5, 5, err));
        CHECK(!resize_image(path("missing.png"), path("m.png"), 5, 5, err));
        CHECK(!resize_image(path("a.png"), path("zero.png"), 0, 5, err));
        CHECK(![fm fileExistsAtPath:@(path("zero.png").c_str())]);

        std::printf("%d checks, %d failures\n", g_checks, g_failures);
        return g_failures ? 1 : 0;
    }
}
