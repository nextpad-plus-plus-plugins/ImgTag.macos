// ImgTag - Nextpad++ plugin (macOS port of ImgTag for Notepad++ by
// Salvatore Martinico, https://sourceforge.net/projects/imgtag/).
// Inserts HTML <img> tags with the image's width and height, keeps them up
// to date, resizes, renames and shows the images, and builds a thumbnail
// gallery.
//
// src/core is the text processing (plain C++, tested on its own),
// Images.mm reads and resizes image files with ImageIO, Dialogs.mm holds the
// windows. This file is the menu and the editor side.
#import <Cocoa/Cocoa.h>
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>
#include <cerrno>
#include <cstdlib>
#include <cstring>
#include <string>
#include <sys/stat.h>
#include <vector>
#include "NppPluginInterfaceMac.h"
#include "Scintilla.h"
#include "core/ImgTagCore.h"
#include "Images.h"
#include "Dialogs.h"

#ifndef IMGTAG_PORT_VERSION
#define IMGTAG_PORT_VERSION "1.0.0"
#endif
#define IMGTAG_UPSTREAM_VERSION "2.0.1"

using namespace imgtag;

static const char PLUGIN_NAME[] = "ImgTag";
static struct NppData g_npp;

static NSString *ns(const std::string& s) { return [NSString stringWithUTF8String:s.c_str()] ?: @""; }
static std::string str(NSString *s) { return s.UTF8String ?: ""; }

// ---------------------------------------------------------------- host
static intptr_t npp(uint32_t msg, uintptr_t w = 0, intptr_t l = 0) {
    return g_npp._sendMessage(g_npp._nppHandle, msg, w, l);
}

static NppHandle currentScintilla(void) {
    int which = -1;
    npp(NPPM_GETCURRENTSCINTILLA, 0, (intptr_t)&which);
    if (which < 0) return 0;
    return which == 0 ? g_npp._scintillaMainHandle : g_npp._scintillaSecondHandle;
}

static intptr_t sci(NppHandle h, uint32_t msg, uintptr_t w = 0, intptr_t l = 0) {
    return g_npp._sendMessage(h, msg, w, l);
}

static std::string textRange(NppHandle h, intptr_t start, intptr_t end) {
    if (end <= start) return std::string();
    std::string text((size_t)(end - start) + 1, '\0');
    Sci_TextRangeFull range{{start, end}, text.data()};
    sci(h, SCI_GETTEXTRANGEFULL, 0, (intptr_t)&range);
    text.resize((size_t)(end - start));
    return text;
}

static std::string documentEol(NppHandle h) {
    switch (sci(h, SCI_GETEOLMODE)) {
        case SC_EOL_CRLF: return "\r\n";
        case SC_EOL_CR:   return "\r";
        default:          return "\n";
    }
}

// The folder of the current document; "" for a document never saved.
static std::string documentDir(void) {
    char buf[4096] = {0};
    npp(NPPM_GETCURRENTDIRECTORY, sizeof(buf), (intptr_t)buf);
    return buf;
}

static bool isFile(const std::string& path) {
    struct stat st;
    return stat(path.c_str(), &st) == 0 && S_ISREG(st.st_mode);
}

static std::string realPath(const std::string& p) {
    char buf[PATH_MAX];
    return realpath(p.c_str(), buf) ? std::string(buf) : p;
}

// The src for a file from the current document. When the plain relative path
// has to climb all the way to "/" (/tmp against /private/tmp, a symlinked
// folder), the path between the resolved locations is used if shorter.
static std::string srcFor(const std::string& docDir, const std::string& file) {
    std::string src = src_for_file(docDir, file);
    if (docDir.empty()) return src;
    std::string alt = src_for_file(realPath(docDir), realPath(file));
    return alt.size() < src.size() ? alt : src;
}

// Inserts text in place of the selection as one undo step.
static void insertText(NppHandle h, const std::string& text) {
    sci(h, SCI_BEGINUNDOACTION);
    sci(h, SCI_REPLACESEL, 0, (intptr_t)text.c_str());
    sci(h, SCI_ENDUNDOACTION);
}

// ---------------------------------------------------------------- the tag
struct TagRef {
    NppHandle h = 0;
    intptr_t start = 0, end = 0;   // in the document
    std::string text;              // the tag as written
    Tag tag;                       // parsed from `text`
    bool fromSelection = false;
    intptr_t caret = 0;
    intptr_t buffer = 0;           // the document it is in
};

// The <img> tag to work on: the selection, or the tag under the caret.
static bool currentImgTag(TagRef& r) {
    r.h = currentScintilla();
    if (!r.h) return false;
    const intptr_t ss = sci(r.h, SCI_GETSELECTIONSTART);
    const intptr_t se = sci(r.h, SCI_GETSELECTIONEND);
    r.caret = sci(r.h, SCI_GETCURRENTPOS);
    r.buffer = npp(NPPM_GETCURRENTBUFFERID);
    Tag t;
    if (ss != se) {
        const std::string sel = textRange(r.h, ss, se);
        switch (img_in_selection(sel, t)) {
            case SelectionResult::NotATag:
                show_message("The selection isn't an HTML tag.",
                             "Select a whole <img> tag, or put the cursor inside one with nothing selected.");
                return false;
            case SelectionResult::NotImg:
                show_message("The selected tag isn't an <img> tag.", "");
                return false;
            case SelectionResult::Ok:
                break;
        }
        r.start = ss + (intptr_t)t.start;
        r.end = ss + (intptr_t)t.end;
        r.fromSelection = true;
    } else {
        const intptr_t length = sci(r.h, SCI_GETLENGTH);
        const intptr_t lo = std::max<intptr_t>(0, r.caret - 16384);
        const intptr_t hi = std::min<intptr_t>(length, r.caret + 16384);
        const std::string window = textRange(r.h, lo, hi);
        if (!find_img_at(window, (size_t)(r.caret - lo), t)) {
            show_message("The cursor isn't in an <img> tag.", "Put the cursor inside an <img> tag, or select one.");
            return false;
        }
        r.start = lo + (intptr_t)t.start;
        r.end = lo + (intptr_t)t.end;
    }
    r.text = textRange(r.h, r.start, r.end);
    return parse_tag(r.text, 0, r.tag);
}

// Is the tag still where it was, unchanged, in the current document? A
// dialog or file panel was open in between, and the document can change
// meanwhile (another tab chosen, text typed). Checked before a command
// changes any file, so a file is never changed for a tag that is gone.
static bool tagUnchanged(const TagRef& r) {
    if (npp(NPPM_GETCURRENTBUFFERID) == r.buffer && currentScintilla() == r.h &&
        sci(r.h, SCI_GETLENGTH) >= r.end && textRange(r.h, r.start, r.end) == r.text)
        return true;
    show_message("The document changed while the dialog was open.", "Nothing was changed. Run the command again.");
    return false;
}

// Replaces the tag with `text` as one undo step. A selected tag stays
// selected; otherwise the caret stays where it was.
static void replaceTag(const TagRef& r, const std::string& text) {
    if (text == r.text || !tagUnchanged(r)) return;
    sci(r.h, SCI_BEGINUNDOACTION);
    sci(r.h, SCI_SETTARGETRANGE, (uintptr_t)r.start, r.end);
    sci(r.h, SCI_REPLACETARGET, text.size(), (intptr_t)text.data());
    sci(r.h, SCI_ENDUNDOACTION);
    const intptr_t newEnd = r.start + (intptr_t)text.size();
    if (r.fromSelection) sci(r.h, SCI_SETSEL, (uintptr_t)r.start, newEnd);
    else sci(r.h, SCI_SETEMPTYSELECTION, (uintptr_t)std::min(r.caret, newEnd));
}

// The image file the tag's src names.
static bool imageFile(const TagRef& r, std::string& path, std::string& src) {
    src = attr_value(r.text, r.tag, "src");
    const Resolved res = resolve_src(src, documentDir(), isFile);
    switch (res.kind) {
        case SrcKind::Empty:
            show_message("The <img> tag has no src.", "");
            return false;
        case SrcKind::Remote:
            show_message("The image isn't a file on this Mac.",
                         "ImgTag works with local image files. The src is: " + src);
            return false;
        case SrcKind::Relative:
            if (res.path.empty()) {
                show_message("Save the document first.",
                             "A relative src is read from the folder the document is saved in.");
                return false;
            }
            break;
        default:
            break;
    }
    if (!res.found) {
        show_message("The image file doesn't exist.", res.path);
        return false;
    }
    path = res.path;
    return true;
}

static bool readImage(const std::string& path, ImageInfo& info) {
    info = image_info(path);
    if (!info.ok) show_message("The image can't be read.", info.error + "\n\n" + path);
    return info.ok;
}

// A width or height attribute as a whole number of pixels, else 0.
static int intAttr(const TagRef& r, const char *name) {
    std::string v = attr_value(r.text, r.tag, name);
    while (!v.empty() && isspace((unsigned char)v.back())) v.pop_back();
    if (v.size() > 2 && v.compare(v.size() - 2, 2, "px") == 0) v.resize(v.size() - 2);
    if (v.empty() || v.size() > 6 || v.find_first_not_of("0123456789") != std::string::npos) return 0;
    return atoi(v.c_str());
}

// ---------------------------------------------------------------- commands
static NSString *g_lastInsertDir;

static void cmdInsertImage(void) {
    NppHandle h = currentScintilla();
    if (!h) return;
    const std::string docDir = documentDir();
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.allowsMultipleSelection = YES;
    panel.canChooseDirectories = NO;
    panel.allowedContentTypes = @[UTTypeImage];
    panel.message = @"Choose the images to insert.";
    panel.prompt = @"Insert";
    NSString *start = docDir.empty() ? g_lastInsertDir : ns(docDir);
    if (start.length) panel.directoryURL = [NSURL fileURLWithPath:start isDirectory:YES];
    if ([panel runModal] != NSModalResponseOK || panel.URLs.count == 0) return;
    g_lastInsertDir = panel.URLs.firstObject.URLByDeletingLastPathComponent.path;

    const std::string eol = documentEol(h);
    std::string text;
    std::vector<std::string> unreadable;
    for (NSURL *url in panel.URLs) {
        const std::string path = str(url.path);
        const ImageInfo info = image_info(path);
        if (!info.ok) unreadable.push_back(base_name(path));
        text += img_tag(srcFor(docDir, path), info.ok ? info.cssW : 0, info.ok ? info.cssH : 0) + eol;
    }
    insertText(h, text);
    if (!unreadable.empty()) {
        std::string list;
        for (const auto& n : unreadable) list += "\n" + n;
        show_message("The size of some images can't be read.",
                     "Their tags have no width and height:" + list);
    }
}

static void cmdUpdateImageSize(void) {
    TagRef r;
    std::string path, src;
    ImageInfo info;
    if (!currentImgTag(r) || !imageFile(r, path, src) || !readImage(path, info)) return;
    replaceTag(r, set_attrs(r.text, {{"width", std::to_string(info.cssW)}, {"height", std::to_string(info.cssH)}}));
}

static void cmdResizeImage(void) {
    TagRef r;
    std::string path, src;
    ImageInfo info;
    if (!currentImgTag(r) || !imageFile(r, path, src) || !readImage(path, info)) return;
    const int curW = intAttr(r, "width"), curH = intAttr(r, "height");
    ResizeChoice choice;
    if (!show_resize_dialog(base_name(path), curW > 0 ? curW : info.cssW, curH > 0 ? curH : info.cssH,
                            info.cssW, info.cssH, !info.vector, choice))
        return;
    if (!tagUnchanged(r)) return;
    if (!choice.resizeFile) {
        replaceTag(r, set_attrs(r.text, {{"width", std::to_string(choice.w)}, {"height", std::to_string(choice.h)}}));
        return;
    }
    NSString *original = ns(base_name(path));
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.message = [NSString stringWithFormat:@"Save the resized copy of \u201C%@\u201D (%d \u00D7 %d pixels).",
                                               original, choice.w, choice.h];
    panel.directoryURL = [NSURL fileURLWithPath:ns(dir_name(path)) isDirectory:YES];
    panel.nameFieldStringValue = [NSString stringWithFormat:@"%@-%dx%d.%@", original.stringByDeletingPathExtension,
                                                            choice.w, choice.h, original.pathExtension];
    panel.canCreateDirectories = YES;
    if ([panel runModal] != NSModalResponseOK) return;
    const std::string dst = str(panel.URL.path);
    if (!tagUnchanged(r)) return;
    if (!can_write_extension(str(panel.URL.pathExtension.lowercaseString))) {
        show_message("macOS can't save images in this format.",
                     "Choose a name ending in .png or .jpg. " + base_name(dst) + " was not saved.");
        return;
    }
    std::string error;
    if (!resize_image(path, dst, choice.w, choice.h, error)) {
        show_message("The image can't be resized.", error);
        return;
    }
    ImageInfo saved;
    if (!readImage(dst, saved)) return;
    // A copy next to the original keeps the src as written and changes only
    // the file name; elsewhere the src is the path from the document.
    const std::string newSrc = dir_name(realPath(dst)) == dir_name(realPath(path))
        ? replace_src_name(src, base_name(dst))
        : srcFor(documentDir(), dst);
    replaceTag(r, set_attrs(r.text, {{"src", newSrc},
                                     {"width", std::to_string(saved.cssW)},
                                     {"height", std::to_string(saved.cssH)}}));
}

static void cmdRenameImage(void) {
    TagRef r;
    std::string path, src;
    if (!currentImgTag(r) || !imageFile(r, path, src)) return;
    const std::string oldName = base_name(path);
    std::string newName;
    if (!ask_new_name(oldName, newName) || newName == oldName) return;
    if (!valid_file_name(newName)) {
        show_message("\u201C" + newName + "\u201D isn't a valid file name.",
                     "A file name can't be empty or contain \u201C/\u201D or \u201C:\u201D.");
        return;
    }
    if (!tagUnchanged(r)) return;
    const std::string newPath = dir_name(path) + "/" + newName;
    struct stat a, b;
    // Only a change of case may "replace" the file itself.
    if (lstat(newPath.c_str(), &b) == 0 &&
        !(stat(path.c_str(), &a) == 0 && a.st_dev == b.st_dev && a.st_ino == b.st_ino)) {
        show_message("\u201C" + newName + "\u201D already exists.", "Choose another name.");
        return;
    }
    if (rename(path.c_str(), newPath.c_str()) != 0) {
        show_message("The image can't be renamed.", strerror(errno));
        return;
    }
    replaceTag(r, set_attrs(r.text, {{"src", replace_src_name(src, newName)}}));
}

static void cmdShowImage(void) {
    TagRef r;
    std::string path, src;
    ImageInfo info;
    if (!currentImgTag(r) || !imageFile(r, path, src) || !readImage(path, info)) return;
    if (!show_image_window(path, info.cssW, info.cssH, info.pixelW, info.pixelH))
        show_message("macOS can't display this image.", path);
}

static std::vector<std::string> imagesIn(const std::string& dir) {
    std::vector<std::string> names;
    NSArray<NSString *> *items = [NSFileManager.defaultManager contentsOfDirectoryAtPath:ns(dir) error:nil];
    for (NSString *n in items) {
        const std::string name = str(n);
        if (name.empty() || name[0] == '.' || !is_image_name(name) || !isFile(dir + "/" + name)) continue;
        names.push_back(name);
    }
    return names;
}

static GalleryChoice g_gallery;   // remembered until Nextpad++ quits

static void cmdImageGallery(void) {
    NppHandle h = currentScintilla();
    if (!h) return;
    const std::string docDir = documentDir();
    GalleryChoice choice = g_gallery;
    if (!show_gallery_dialog(docDir, choice)) return;
    g_gallery = choice;
    const std::vector<std::string> thumbs = imagesIn(choice.thumbs), fulls = imagesIn(choice.fulls);
    if (thumbs.empty()) {
        show_message("There are no images in the thumbnails folder.", choice.thumbs);
        return;
    }
    std::vector<std::string> unmatched;
    const std::vector<GalleryPair> pairs = pair_gallery(thumbs, fulls, unmatched);
    if (!unmatched.empty()) {
        std::string list;
        for (size_t i = 0; i < unmatched.size() && i < 10; ++i) list += "\n" + unmatched[i];
        if (unmatched.size() > 10) list += "\n\u2026";
        show_message("Some thumbnails have no full-size image with the same name.",
                     "Nothing was inserted. Thumbnails without a full-size image:" + list);
        return;
    }
    std::vector<GalleryCell> cells;
    for (const GalleryPair& p : pairs) {
        GalleryCell c;
        const std::string thumbPath = choice.thumbs + "/" + p.thumb;
        c.thumbSrc = srcFor(docDir, thumbPath);
        c.fullSrc = srcFor(docDir, choice.fulls + "/" + p.full);
        const ImageInfo info = image_info(thumbPath);
        if (info.ok) { c.w = info.cssW; c.h = info.cssH; }
        cells.push_back(c);
    }
    insertText(h, gallery_html(cells, choice.columns, choice.linkClass, choice.linkRel, documentEol(h)));
}

static void cmdAbout(void) {
    NSAlert *alert = [NSAlert new];
    alert.messageText = @(PLUGIN_NAME);
    alert.informativeText = [NSString stringWithFormat:
        @"Version %s for Nextpad++ (macOS), based on ImgTag %s for Notepad++ by Salvatore Martinico.\n\n"
        @"Inserts HTML <img> tags with the image's width and height, updates them, resizes, renames "
        @"and shows the images, and builds a thumbnail gallery.\n\n"
        @"Distributed under the GNU General Public License, version 3.",
        IMGTAG_PORT_VERSION, IMGTAG_UPSTREAM_VERSION];

    NSTextView *links = [[NSTextView alloc] initWithFrame:NSMakeRect(0, 0, 220, 10)];
    links.editable = NO;
    links.drawsBackground = NO;
    links.textContainerInset = NSZeroSize;
    NSMutableAttributedString *text = [NSMutableAttributedString new];
    NSMutableParagraphStyle *centered = [NSMutableParagraphStyle new];
    centered.alignment = NSTextAlignmentCenter;
    centered.paragraphSpacing = 3;
    NSDictionary *plain = @{ NSFontAttributeName: [NSFont systemFontOfSize:NSFont.smallSystemFontSize],
                             NSParagraphStyleAttributeName: centered };
    auto addLink = [&](NSString *label, NSString *url) {
        if (text.length)
            [text appendAttributedString:[[NSAttributedString alloc] initWithString:@"\n" attributes:plain]];
        NSMutableDictionary *attrs = [plain mutableCopy];
        attrs[NSLinkAttributeName] = [NSURL URLWithString:url];
        attrs[NSToolTipAttributeName] = url;
        [text appendAttributedString:[[NSAttributedString alloc] initWithString:label attributes:attrs]];
    };
    addLink(@"ImgTag for Notepad++", @"https://sourceforge.net/projects/imgtag/");
    addLink(@"Source code (macOS port)", @"https://github.com/nextpad-plus-plus-plugins/ImgTag.macos");
    [links.textStorage setAttributedString:text];
    [links.layoutManager ensureLayoutForTextContainer:links.textContainer];
    NSRect used = [links.layoutManager usedRectForTextContainer:links.textContainer];
    [links setFrameSize:NSMakeSize(220, ceil(used.size.height) + 2)];
    alert.accessoryView = links;
    [alert runModal];
}

// ---------------------------------------------------------------- menu
// The same items, order and separators as the Windows plugin. No default
// shortcuts: its Alt+letter keys type characters on a Mac (Option+I, ...).
// Shortcuts can be set in Edit > Shortcut Mapper.
static struct FuncItem g_funcs[] = {
    {"Insert Image\u2026", cmdInsertImage, 0, false, nullptr},
    {"", nullptr, 0, false, nullptr},
    {"Update Image Size", cmdUpdateImageSize, 0, false, nullptr},
    {"Resize Image\u2026", cmdResizeImage, 0, false, nullptr},
    {"Rename Image\u2026", cmdRenameImage, 0, false, nullptr},
    {"", nullptr, 0, false, nullptr},
    {"Show Image", cmdShowImage, 0, false, nullptr},
    {"", nullptr, 0, false, nullptr},
    {"Image Gallery\u2026", cmdImageGallery, 0, false, nullptr},
    {"", nullptr, 0, false, nullptr},
    {"About", cmdAbout, 0, false, nullptr},
};
static const int kItemCount = (int)(sizeof(g_funcs) / sizeof(g_funcs[0]));

// ---------------------------------------------------------------- exports
extern "C" {

NPP_EXPORT void setInfo(struct NppData data) { g_npp = data; }

NPP_EXPORT const char *getName(void) { return PLUGIN_NAME; }

NPP_EXPORT struct FuncItem *getFuncsArray(int *nbF) {
    *nbF = kItemCount;
    return g_funcs;
}

NPP_EXPORT void beNotified(struct SCNotification *n) {
    // The toolbar button runs Insert Image; the icon is toolbar.png next to
    // the plugin.
    if (n->nmhdr.code == NPPN_TBMODIFICATION && g_funcs[0]._cmdID)
        npp(NPPM_ADDTOOLBARICON_FORDARKMODE, (uintptr_t)g_funcs[0]._cmdID, 0);
}

NPP_EXPORT intptr_t messageProc(uint32_t, uintptr_t, intptr_t) { return 0; }

}
