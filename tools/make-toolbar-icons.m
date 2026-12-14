// Draws toolbar.png and toolbar_dark.png: a picture outline (frame,
// mountains, sun) in the style of Nextpad++'s own toolbar icons: 96 x 96
// pixels, 4-pixel lines with round ends, transparent background, #212121
// (light) and #DEDEDE (dark). Being outlines on transparency, the icons also
// work when Nextpad++ colors plugin icons (Settings > Toolbar).
//
//   clang -fobjc-arc -framework Foundation -framework ImageIO -framework CoreGraphics \
//         tools/make-toolbar-icons.m -o build/make-toolbar-icons
//   build/make-toolbar-icons .
#import <Foundation/Foundation.h>
#import <ImageIO/ImageIO.h>

static const int kSize = 96;

static bool draw(NSString *path, CGFloat gray) {
    CGColorSpaceRef cs = CGColorSpaceCreateWithName(kCGColorSpaceSRGB);
    CGContextRef ctx = CGBitmapContextCreate(NULL, kSize, kSize, 8, 0, cs,
                                             (CGBitmapInfo)kCGImageAlphaPremultipliedLast);
    // Top-left origin, like the host's icon sources.
    CGContextTranslateCTM(ctx, 0, kSize);
    CGContextScaleCTM(ctx, 1, -1);
    CGContextSetRGBStrokeColor(ctx, gray, gray, gray, 1);
    CGContextSetLineWidth(ctx, 4);
    CGContextSetLineCap(ctx, kCGLineCapRound);
    CGContextSetLineJoin(ctx, kCGLineJoinRound);

    // Frame.
    const CGRect frame = CGRectMake(6, 16, 84, 64);
    CGPathRef rounded = CGPathCreateWithRoundedRect(frame, 9, 9, NULL);
    CGContextAddPath(ctx, rounded);
    CGContextStrokePath(ctx);

    // Mountains, clipped to the inside of the frame.
    CGContextSaveGState(ctx);
    CGContextAddPath(ctx, rounded);
    CGContextClip(ctx);
    CGContextMoveToPoint(ctx, 4, 76);
    CGContextAddLineToPoint(ctx, 34, 46);
    CGContextAddLineToPoint(ctx, 55, 67);
    CGContextAddLineToPoint(ctx, 66, 56);
    CGContextAddLineToPoint(ctx, 92, 82);
    CGContextStrokePath(ctx);
    CGContextRestoreGState(ctx);
    CGPathRelease(rounded);

    // Sun.
    CGContextStrokeEllipseInRect(ctx, CGRectMake(62, 28, 14, 14));

    CGImageRef img = CGBitmapContextCreateImage(ctx);
    CGImageDestinationRef d = CGImageDestinationCreateWithURL((__bridge CFURLRef)[NSURL fileURLWithPath:path],
                                                              CFSTR("public.png"), 1, NULL);
    CGImageDestinationAddImage(d, img, NULL);
    const bool ok = CGImageDestinationFinalize(d);
    CFRelease(d);
    CGImageRelease(img);
    CGContextRelease(ctx);
    CGColorSpaceRelease(cs);
    return ok;
}

int main(int argc, char **argv) {
    @autoreleasepool {
        NSString *dir = argc > 1 ? @(argv[1]) : @".";
        const bool ok = draw([dir stringByAppendingPathComponent:@"toolbar.png"], 0x21 / 255.0) &&
                        draw([dir stringByAppendingPathComponent:@"toolbar_dark.png"], 0xDE / 255.0);
        return ok ? 0 : 1;
    }
}
