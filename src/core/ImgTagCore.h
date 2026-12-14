// ImgTag core: everything that is plain text processing, with no AppKit and
// no host, so the tests can run it directly.
//  - parsing an <img> tag and changing its attributes in place
//  - finding the <img> tag in the selection or under the caret
//  - turning a src value into a file path, and a file path into a src value
//  - the markup for Insert Image and Image Gallery
#pragma once
#include <functional>
#include <string>
#include <utility>
#include <vector>

namespace imgtag {

// ------------------------------------------------------------------ tags
struct Attr {
    std::string name;        // as written
    size_t nameStart = 0;
    bool hasValue = false;
    size_t valueStart = 0;   // the value without its quotes
    size_t valueEnd = 0;
    char quote = 0;          // '"', '\'' or 0 (unquoted)
    size_t end = 0;          // just past the attribute (past the closing quote)
};

struct Tag {
    size_t start = 0;        // the '<'
    size_t end = 0;          // just past the '>'
    std::string name;
    std::vector<Attr> attrs;
    size_t insertPos = 0;    // where a new attribute goes: after the last one
};

// Parses the start tag that begins at s[pos] ('<'). Quoted values may
// contain spaces, '=', '>' and line breaks. False when it isn't a complete,
// well-formed start tag.
bool parse_tag(const std::string& s, size_t pos, Tag& out);

bool is_img(const Tag& t);

// The <img> tag that contains `caret` (from just before its '<' to just
// after its '>'), looking back at most `maxBack` bytes.
bool find_img_at(const std::string& s, size_t caret, Tag& out, size_t maxBack = 16384);

enum class SelectionResult { Ok, NotATag, NotImg };
// The selection must be one tag, optionally with whitespace around it.
SelectionResult img_in_selection(const std::string& sel, Tag& out);

// The first attribute with this name (case-insensitive), or null.
const Attr* find_attr(const Tag& t, const std::string& name);
// The attribute's value with character references decoded; "" when absent.
std::string attr_value(const std::string& s, const Tag& t, const std::string& name);

// `tagText` with the given attributes set to the given (unescaped) values.
// Existing attributes change only their value and keep their quotes;
// missing ones are added after the last attribute. Everything else in the
// tag, spacing and line breaks included, stays as it was.
std::string set_attrs(const std::string& tagText,
                      const std::vector<std::pair<std::string, std::string>>& values);

std::string decode_entities(const std::string& s);
// Escapes a value for an attribute delimited by `quote` ('"' or '\'').
std::string escape_attr(const std::string& s, char quote = '"');

// ------------------------------------------------------------------ paths
// Decodes %XX sequences; a '%' that isn't followed by two hex digits stays.
std::string percent_decode(const std::string& s);
// Percent-encodes what a URL path can't hold literally: controls, space,
// " # % < > ? \ ^ ` { | }. Other bytes, UTF-8 included, stay as they are.
std::string percent_encode_path(const std::string& s);

enum class SrcKind { Empty, Relative, RootRelative, FileUrl, Remote };
struct Src {
    SrcKind kind = SrcKind::Empty;
    std::string path;    // the path part, still encoded (no ?query or #fragment)
    std::string suffix;  // ?query#fragment, as written
};
Src split_src(const std::string& src);

struct Resolved {
    SrcKind kind = SrcKind::Empty;
    std::string path;    // the file it names (the first candidate when none exists)
    bool found = false;
};
// The file a src refers to. Relative paths start at the document's folder;
// a path starting with '/' is tried against the document's folder and each
// folder above it (the site root is usually one of them).
Resolved resolve_src(const std::string& src, const std::string& docDir,
                     const std::function<bool(const std::string&)>& exists);

// The src for `file` as seen from a document in `fromDir`: relative and
// percent-encoded. With no folder (an unsaved document), a file:// URL.
std::string src_for_file(const std::string& fromDir, const std::string& file);

// `src` with its last path segment replaced by `newName` (percent-encoded);
// the folder part and any ?query#fragment stay as written.
std::string replace_src_name(const std::string& src, const std::string& newName);

std::string dir_name(const std::string& path);
std::string base_name(const std::string& path);

// 2 for "logo@2x.png", 3 for "@3x", otherwise 1.
int retina_scale(const std::string& fileName);
// Pixels to CSS pixels for that scale, rounded.
int css_pixels(int pixels, int scale);

// Size of an SVG from the width and height of its root element (unitless
// or px), else from its viewBox.
bool svg_size(const std::string& svgText, int& w, int& h);

// A file name a valid rename target? (Not empty, no '/', not "." or "..".)
bool valid_file_name(const std::string& name);

// ------------------------------------------------------------------ markup
// <img src="…" width="…" height="…" alt="" /> (width and height only when
// known, w > 0).
std::string img_tag(const std::string& src, int w, int h);

// Image files by extension (case-insensitive).
bool is_image_name(const std::string& name);

// Finder-like order: case-insensitive, digit runs compared as numbers.
bool natural_less(const std::string& a, const std::string& b);

struct GalleryPair { std::string thumb, full; };
// Pairs each thumbnail with the full-size image of the same name, or, if
// there is none, of the same name with another image extension. Both lists
// are file names; the result is in natural order of the thumbnails.
// `unmatched` gets the thumbnails without a full-size image.
std::vector<GalleryPair> pair_gallery(std::vector<std::string> thumbs,
                                      const std::vector<std::string>& fulls,
                                      std::vector<std::string>& unmatched);

struct GalleryCell { std::string thumbSrc, fullSrc; int w = 0, h = 0; };
std::string gallery_html(const std::vector<GalleryCell>& cells, int columns,
                         const std::string& linkClass, const std::string& linkRel,
                         const std::string& eol);

} // namespace imgtag
