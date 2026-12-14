#import <Cocoa/Cocoa.h>
#import <ImageIO/ImageIO.h>
#include <algorithm>
#include <cmath>
#include "Dialogs.h"
#include "core/ImgTagCore.h"

using namespace imgtag;

static NSString *ns(const std::string& s) { return [NSString stringWithUTF8String:s.c_str()] ?: @""; }
static std::string str(NSString *s) { return s.UTF8String ?: ""; }

static const int kMaxSide = 20000;

static NSTextField *label(NSString *text) {
    NSTextField *l = [NSTextField labelWithString:text];
    return l;
}

static NSTextField *smallLabel(NSString *text) {
    NSTextField *l = [NSTextField wrappingLabelWithString:text];
    l.font = [NSFont systemFontOfSize:NSFont.smallSystemFontSize];
    l.textColor = NSColor.secondaryLabelColor;
    return l;
}

static NSTextField *field(CGFloat width) {
    NSTextField *f = [NSTextField new];
    f.translatesAutoresizingMaskIntoConstraints = NO;
    [f.widthAnchor constraintEqualToConstant:width].active = YES;
    return f;
}

static NSWindow *dialogWindow(NSString *title, NSView *content, id<NSWindowDelegate> delegate) {
    NSWindow *w = [[NSWindow alloc] initWithContentRect:NSMakeRect(0, 0, 100, 100)
                                              styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable
                                                backing:NSBackingStoreBuffered defer:NO];
    w.title = title;
    w.releasedWhenClosed = NO;
    w.delegate = delegate;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [w.contentView addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.topAnchor constraintEqualToAnchor:w.contentView.topAnchor constant:20],
        [content.leadingAnchor constraintEqualToAnchor:w.contentView.leadingAnchor constant:20],
        [content.trailingAnchor constraintEqualToAnchor:w.contentView.trailingAnchor constant:-20],
        [content.bottomAnchor constraintEqualToAnchor:w.contentView.bottomAnchor constant:-20],
    ]];
    [w.contentView layoutSubtreeIfNeeded];
    [w setContentSize:w.contentView.fittingSize];
    return w;
}

static NSStackView *buttonRow(NSButton *cancel, NSButton *ok) {
    cancel.keyEquivalent = @"\033";
    ok.keyEquivalent = @"\r";
    NSView *spacer = [NSView new];
    [spacer setContentHuggingPriority:1 forOrientation:NSLayoutConstraintOrientationHorizontal];
    NSStackView *row = [NSStackView stackViewWithViews:@[spacer, cancel, ok]];
    row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    return row;
}

static bool parseSide(NSString *text, int& out) {
    NSString *t = [text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    NSScanner *sc = [NSScanner scannerWithString:t];
    NSInteger v = 0;
    if (!t.length || ![sc scanInteger:&v] || !sc.isAtEnd || v < 1 || v > kMaxSide) return false;
    out = (int)v;
    return true;
}

namespace imgtag {

void show_message(const std::string& message, const std::string& detail) {
    NSAlert *alert = [NSAlert new];
    alert.alertStyle = NSAlertStyleWarning;
    alert.messageText = ns(message);
    alert.informativeText = ns(detail);
    [alert runModal];
}

} // namespace imgtag

// ------------------------------------------------------------------ Resize
@interface ITResizeController : NSObject <NSWindowDelegate, NSTextFieldDelegate> {
@public
    NSWindow *_window;
    NSTextField *_width, *_height;
    NSButton *_keep, *_html, *_file;
    double _ratio;   // width / height
}
@end

@implementation ITResizeController

- (void)controlTextDidChange:(NSNotification *)n {
    if (_keep.state != NSControlStateValueOn || _ratio <= 0) return;
    NSTextView *editor = n.userInfo[@"NSFieldEditor"];
    int v = 0;
    if (!parseSide(editor.string, v)) return;
    if (n.object == _width)
        _height.stringValue = [NSString stringWithFormat:@"%d", std::clamp((int)std::lround(v / _ratio), 1, kMaxSide)];
    else if (n.object == _height)
        _width.stringValue = [NSString stringWithFormat:@"%d", std::clamp((int)std::lround(v * _ratio), 1, kMaxSide)];
}

- (void)mode:(NSButton *)sender {
    _html.state = sender == _html ? NSControlStateValueOn : NSControlStateValueOff;
    _file.state = sender == _file ? NSControlStateValueOn : NSControlStateValueOff;
}

- (void)ok:(id)sender {
    [_window makeFirstResponder:nil];   // commit the field being edited
    int w = 0, h = 0;
    if (!parseSide(_width.stringValue, w) || !parseSide(_height.stringValue, h)) {
        NSAlert *alert = [NSAlert new];
        alert.messageText = @"Enter a width and a height from 1 to 20000 pixels.";
        [alert beginSheetModalForWindow:_window completionHandler:nil];
        return;
    }
    [NSApp stopModalWithCode:NSModalResponseOK];
}

- (void)cancel:(id)sender { [NSApp stopModalWithCode:NSModalResponseCancel]; }

- (void)windowWillClose:(NSNotification *)n {
    if (NSApp.modalWindow == _window) [NSApp stopModalWithCode:NSModalResponseCancel];
}

@end

namespace imgtag {

bool show_resize_dialog(const std::string& imageName, int curW, int curH, int natW, int natH,
                        bool canResizeFile, ResizeChoice& out) {
    ITResizeController *c = [ITResizeController new];
    c->_ratio = (natW > 0 && natH > 0) ? (double)natW / natH : (curH > 0 ? (double)curW / curH : 0);

    NSTextField *title = [NSTextField wrappingLabelWithString:[NSString stringWithFormat:@"“%@”", ns(imageName)]];
    title.font = [NSFont boldSystemFontOfSize:NSFont.systemFontSize];
    [title.widthAnchor constraintLessThanOrEqualToConstant:360].active = YES;
    NSTextField *size = smallLabel([NSString stringWithFormat:@"Image size: %d × %d pixels", natW, natH]);

    c->_width = field(80);
    c->_height = field(80);
    c->_width.stringValue = [NSString stringWithFormat:@"%d", std::clamp(curW, 1, kMaxSide)];
    c->_height.stringValue = [NSString stringWithFormat:@"%d", std::clamp(curH, 1, kMaxSide)];
    c->_width.delegate = c;
    c->_height.delegate = c;
    auto withUnit = [](NSTextField *f) {
        NSStackView *row = [NSStackView stackViewWithViews:@[f, label(@"px")]];
        row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        row.spacing = 6;
        return row;
    };
    NSGridView *grid = [NSGridView gridViewWithViews:@[
        @[label(@"Width:"), withUnit(c->_width)],
        @[label(@"Height:"), withUnit(c->_height)],
    ]];
    [grid columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
    [grid columnAtIndex:1].xPlacement = NSGridCellPlacementLeading;
    grid.rowAlignment = NSGridRowAlignmentFirstBaseline;
    grid.rowSpacing = 8;

    c->_keep = [NSButton checkboxWithTitle:@"Keep proportions" target:nil action:nil];
    c->_keep.state = NSControlStateValueOn;
    c->_html = [NSButton radioButtonWithTitle:@"Resize with HTML (change width and height only)"
                                       target:c action:@selector(mode:)];
    c->_file = [NSButton radioButtonWithTitle:@"Resize the image file (save a resized copy…)"
                                       target:c action:@selector(mode:)];
    c->_html.state = NSControlStateValueOn;
    c->_file.enabled = canResizeFile;

    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:c action:@selector(cancel:)];
    NSButton *ok = [NSButton buttonWithTitle:@"Resize" target:c action:@selector(ok:)];

    NSStackView *stack = [NSStackView stackViewWithViews:@[title, size, grid, c->_keep, c->_html, c->_file,
                                                           buttonRow(cancel, ok)]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 10;
    [stack setCustomSpacing:16 afterView:c->_keep];
    [stack setCustomSpacing:20 afterView:c->_file];
    [stack.arrangedSubviews.lastObject.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;

    c->_window = dialogWindow(@"Resize Image", stack, c);
    c->_window.initialFirstResponder = c->_width;
    [c->_window center];
    const NSModalResponse r = [NSApp runModalForWindow:c->_window];
    c->_window.delegate = nil;
    [c->_window orderOut:nil];
    if (r != NSModalResponseOK) return false;
    parseSide(c->_width.stringValue, out.w);
    parseSide(c->_height.stringValue, out.h);
    out.resizeFile = c->_file.state == NSControlStateValueOn;
    return true;
}

bool ask_new_name(const std::string& current, std::string& out) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @"Rename Image";
    alert.informativeText = [NSString stringWithFormat:
        @"Enter a new name for “%@”. The file is renamed and the tag's src is updated.", ns(current)];
    [alert addButtonWithTitle:@"Rename"];
    [alert addButtonWithTitle:@"Cancel"];
    NSTextField *f = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 300, 24)];
    f.stringValue = ns(current);
    alert.accessoryView = f;
    alert.window.initialFirstResponder = f;
    [alert layout];
    if ([alert.window makeFirstResponder:f]) {
        // Select the name without its extension, as Finder does.
        NSString *name = ns(current);
        NSRange dot = [name rangeOfString:@"." options:NSBackwardsSearch];
        NSUInteger len = (dot.location != NSNotFound && dot.location > 0) ? dot.location : name.length;
        f.currentEditor.selectedRange = NSMakeRange(0, len);
    }
    if ([alert runModal] != NSAlertFirstButtonReturn) return false;
    out = str([f.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet]);
    return true;
}

} // namespace imgtag

// ------------------------------------------------------------------ Gallery
@interface ITGalleryController : NSObject <NSWindowDelegate, NSTextFieldDelegate> {
@public
    NSWindow *_window;
    NSTextField *_thumbs, *_fulls, *_columns, *_cls, *_rel;
    NSStepper *_stepper;
    NSString *_startDir;
}
@end

@implementation ITGalleryController

- (void)choose:(NSButton *)sender {
    NSTextField *target = sender.tag == 1 ? _thumbs : _fulls;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseFiles = NO;
    panel.canChooseDirectories = YES;
    panel.allowsMultipleSelection = NO;
    panel.message = sender.tag == 1 ? @"Choose the folder with the thumbnails."
                                    : @"Choose the folder with the full-size images.";
    NSString *start = target.stringValue.length ? target.stringValue : _startDir;
    if (start.length) panel.directoryURL = [NSURL fileURLWithPath:start isDirectory:YES];
    [panel beginSheetModalForWindow:_window completionHandler:^(NSModalResponse r) {
        if (r == NSModalResponseOK) target.stringValue = panel.URL.path;
    }];
}

- (void)step:(NSStepper *)sender { _columns.integerValue = sender.integerValue; }

- (void)controlTextDidChange:(NSNotification *)n {
    if (n.object != _columns) return;
    NSTextView *editor = n.userInfo[@"NSFieldEditor"];
    const NSInteger v = editor.string.integerValue;
    if (v >= 1 && v <= 100) _stepper.integerValue = v;
}

- (void)fail:(NSString *)message {
    NSAlert *alert = [NSAlert new];
    alert.messageText = message;
    [alert beginSheetModalForWindow:_window completionHandler:nil];
}

- (void)ok:(id)sender {
    [_window makeFirstResponder:nil];
    BOOL dir = NO;
    for (NSTextField *f in @[_thumbs, _fulls]) {
        NSString *p = [f.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        if (!p.length || ![NSFileManager.defaultManager fileExistsAtPath:p isDirectory:&dir] || !dir) {
            [self fail:f == _thumbs ? @"Choose the folder with the thumbnails."
                                    : @"Choose the folder with the full-size images."];
            return;
        }
    }
    const NSInteger cols = _columns.stringValue.integerValue;
    if (cols < 1 || cols > 100) { [self fail:@"Enter a number of columns from 1 to 100."]; return; }
    [NSApp stopModalWithCode:NSModalResponseOK];
}

- (void)cancel:(id)sender { [NSApp stopModalWithCode:NSModalResponseCancel]; }

- (void)windowWillClose:(NSNotification *)n {
    if (NSApp.modalWindow == _window) [NSApp stopModalWithCode:NSModalResponseCancel];
}

@end

namespace imgtag {

bool show_gallery_dialog(const std::string& startDir, GalleryChoice& io) {
    ITGalleryController *c = [ITGalleryController new];
    c->_startDir = ns(startDir);
    auto folderRow = [&](NSTextField *__strong& f, NSInteger tag, const std::string& value) {
        f = field(320);
        f.stringValue = ns(value);
        f.placeholderString = @"Folder";
        NSButton *b = [NSButton buttonWithTitle:@"Choose…" target:c action:@selector(choose:)];
        b.tag = tag;
        NSStackView *row = [NSStackView stackViewWithViews:@[f, b]];
        row.orientation = NSUserInterfaceLayoutOrientationHorizontal;
        return row;
    };
    NSStackView *thumbRow = folderRow(c->_thumbs, 1, io.thumbs);
    NSStackView *fullRow = folderRow(c->_fulls, 2, io.fulls);

    c->_columns = field(50);
    c->_columns.integerValue = std::clamp(io.columns, 1, 100);
    c->_columns.delegate = c;
    c->_stepper = [NSStepper new];
    c->_stepper.minValue = 1;
    c->_stepper.maxValue = 100;
    c->_stepper.increment = 1;
    c->_stepper.valueWraps = NO;
    c->_stepper.integerValue = c->_columns.integerValue;
    c->_stepper.target = c;
    c->_stepper.action = @selector(step:);
    NSStackView *colRow = [NSStackView stackViewWithViews:@[c->_columns, c->_stepper]];
    colRow.orientation = NSUserInterfaceLayoutOrientationHorizontal;
    colRow.spacing = 4;
    c->_cls = field(200);
    c->_cls.stringValue = ns(io.linkClass);
    c->_rel = field(200);
    c->_rel.stringValue = ns(io.linkRel);
    c->_rel.placeholderString = @"for example lightbox";

    NSGridView *grid = [NSGridView gridViewWithViews:@[
        @[label(@"Thumbnails folder:"), thumbRow],
        @[label(@"Full-size images folder:"), fullRow],
        @[NSGridCell.emptyContentView,
          smallLabel(@"A thumbnail and its full-size image must have the same file name.")],
        @[label(@"Columns:"), colRow],
        @[label(@"Link class:"), c->_cls],
        @[label(@"Link rel:"), c->_rel],
    ]];
    [grid columnAtIndex:0].xPlacement = NSGridCellPlacementTrailing;
    [grid columnAtIndex:1].xPlacement = NSGridCellPlacementLeading;
    grid.rowSpacing = 10;
    grid.rowAlignment = NSGridRowAlignmentFirstBaseline;

    NSButton *cancel = [NSButton buttonWithTitle:@"Cancel" target:c action:@selector(cancel:)];
    NSButton *ok = [NSButton buttonWithTitle:@"Insert" target:c action:@selector(ok:)];
    NSStackView *buttons = buttonRow(cancel, ok);
    NSStackView *stack = [NSStackView stackViewWithViews:@[grid, buttons]];
    stack.orientation = NSUserInterfaceLayoutOrientationVertical;
    stack.alignment = NSLayoutAttributeLeading;
    stack.spacing = 20;
    [buttons.widthAnchor constraintEqualToAnchor:stack.widthAnchor].active = YES;

    c->_window = dialogWindow(@"Insert Image Gallery", stack, c);
    c->_window.initialFirstResponder = c->_thumbs;
    [c->_window center];
    const NSModalResponse r = [NSApp runModalForWindow:c->_window];
    c->_window.delegate = nil;
    [c->_window orderOut:nil];
    if (r != NSModalResponseOK) return false;
    NSCharacterSet *ws = NSCharacterSet.whitespaceCharacterSet;
    io.thumbs = str([c->_thumbs.stringValue stringByTrimmingCharactersInSet:ws]);
    io.fulls = str([c->_fulls.stringValue stringByTrimmingCharactersInSet:ws]);
    io.columns = (int)c->_columns.stringValue.integerValue;
    io.linkClass = str([c->_cls.stringValue stringByTrimmingCharactersInSet:ws]);
    io.linkRel = str([c->_rel.stringValue stringByTrimmingCharactersInSet:ws]);
    return true;
}

} // namespace imgtag

// ------------------------------------------------------------------ viewer
@interface ITViewerPanel : NSPanel
@end

@implementation ITViewerPanel
- (void)cancelOperation:(id)sender { [self close]; }
@end

static ITViewerPanel *g_viewer;
static const double kViewerMinW = 280, kViewerMinH = 120;

namespace imgtag {

bool show_image_window(const std::string& path, int cssW, int cssH, int pixelW, int pixelH) {
    NSImage *image = nil;
    if (str(ns(path).pathExtension.lowercaseString) == "svg") {
        image = [[NSImage alloc] initWithContentsOfFile:ns(path)];
    } else {
        NSURL *url = [NSURL fileURLWithPath:ns(path)];
        CGImageSourceRef source = CGImageSourceCreateWithURL((__bridge CFURLRef)url, nullptr);
        if (source && CGImageSourceGetCount(source) > 0) {
            NSDictionary *opts = @{
                (__bridge NSString *)kCGImageSourceCreateThumbnailFromImageAlways: @YES,
                (__bridge NSString *)kCGImageSourceCreateThumbnailWithTransform: @YES,
                (__bridge NSString *)kCGImageSourceThumbnailMaxPixelSize: @(std::min(std::max(pixelW, pixelH), 4096)),
            };
            CGImageRef cg = CGImageSourceCreateThumbnailAtIndex(source, CGImageSourceGetPrimaryImageIndex(source),
                                                                (__bridge CFDictionaryRef)opts);
            if (cg) {
                image = [[NSImage alloc] initWithCGImage:cg size:NSMakeSize(cssW, cssH)];
                CGImageRelease(cg);
            }
        }
        if (source) CFRelease(source);
    }
    if (!image || cssW <= 0 || cssH <= 0) return false;
    image.size = NSMakeSize(cssW, cssH);

    // At most 600 points on the longer side, as in the Windows plugin, and
    // never bigger than the screen.
    NSRect screen = (NSApp.keyWindow.screen ?: NSScreen.mainScreen).visibleFrame;
    double scale = std::min({1.0, 600.0 / std::max(cssW, cssH), screen.size.width * 0.8 / cssW,
                             screen.size.height * 0.8 / cssH});
    // Small images are shown at their size, centered in a window wide
    // enough for its title.
    NSSize contentSize = NSMakeSize(std::max(kViewerMinW, std::round(cssW * scale)),
                                    std::max(kViewerMinH, std::round(cssH * scale)));

    if (!g_viewer) {
        g_viewer = [[ITViewerPanel alloc] initWithContentRect:NSMakeRect(0, 0, contentSize.width, contentSize.height)
                                                    styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable |
                                                              NSWindowStyleMaskResizable |
                                                              NSWindowStyleMaskUtilityWindow
                                                      backing:NSBackingStoreBuffered defer:NO];
        g_viewer.releasedWhenClosed = NO;
        g_viewer.hidesOnDeactivate = YES;
        NSImageView *view = [NSImageView new];
        view.imageScaling = NSImageScaleProportionallyDown;
        view.editable = NO;
        g_viewer.contentView = view;
        g_viewer.contentMinSize = NSMakeSize(kViewerMinW, kViewerMinH);
        [g_viewer center];
    }
    NSString *name = ns(path).lastPathComponent;
    g_viewer.title = (cssW == pixelW && cssH == pixelH)
        ? [NSString stringWithFormat:@"%@ — %d × %d", name, cssW, cssH]
        : [NSString stringWithFormat:@"%@ — %d × %d (%d × %d pixels)", name, cssW, cssH, pixelW, pixelH];
    ((NSImageView *)g_viewer.contentView).image = image;
    NSRect frame = [g_viewer frameRectForContentRect:NSMakeRect(0, 0, contentSize.width, contentSize.height)];
    NSRect old = g_viewer.frame;
    frame.origin = NSMakePoint(NSMinX(old), NSMaxY(old) - frame.size.height);   // keep the top-left corner
    [g_viewer setFrame:frame display:YES];
    [g_viewer makeKeyAndOrderFront:nil];
    return true;
}

} // namespace imgtag
