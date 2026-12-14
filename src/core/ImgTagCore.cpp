#include "ImgTagCore.h"
#include <algorithm>
#include <cctype>
#include <cmath>
#include <cstdlib>
#include <map>

namespace imgtag {

static bool is_space(char c) { return c == ' ' || c == '\t' || c == '\n' || c == '\r' || c == '\f'; }
static bool is_alpha(char c) { return (c >= 'a' && c <= 'z') || (c >= 'A' && c <= 'Z'); }
static bool is_digit(char c) { return c >= '0' && c <= '9'; }
static char lower(char c) { return (c >= 'A' && c <= 'Z') ? char(c - 'A' + 'a') : c; }

static std::string to_lower(std::string s) {
    for (char& c : s) c = lower(c);
    return s;
}

static bool iequals(const std::string& a, const std::string& b) {
    if (a.size() != b.size()) return false;
    for (size_t i = 0; i < a.size(); ++i)
        if (lower(a[i]) != lower(b[i])) return false;
    return true;
}

static std::string trim(const std::string& s) {
    size_t b = 0, e = s.size();
    while (b < e && is_space(s[b])) ++b;
    while (e > b && is_space(s[e - 1])) --e;
    return s.substr(b, e - b);
}

// ------------------------------------------------------------------ tags
bool parse_tag(const std::string& s, size_t pos, Tag& out) {
    out = Tag{};
    if (pos >= s.size() || s[pos] != '<') return false;
    size_t i = pos + 1;
    if (i >= s.size() || !is_alpha(s[i])) return false;
    const size_t nameStart = i;
    while (i < s.size() && (is_alpha(s[i]) || is_digit(s[i]) || s[i] == '-' || s[i] == ':' || s[i] == '_')) ++i;
    if (i >= s.size()) return false;
    if (!is_space(s[i]) && s[i] != '/' && s[i] != '>') return false;
    out.start = pos;
    out.name = s.substr(nameStart, i - nameStart);
    out.insertPos = i;

    for (;;) {
        while (i < s.size() && is_space(s[i])) ++i;
        if (i >= s.size()) return false;
        const char c = s[i];
        if (c == '>') { out.end = i + 1; return true; }
        if (c == '/') {
            if (i + 1 < s.size() && s[i + 1] == '>') { out.end = i + 2; return true; }
            ++i;
            continue;
        }
        if (c == '<' || c == '=' || c == '"' || c == '\'') return false;

        Attr a;
        a.nameStart = i;
        while (i < s.size() && !is_space(s[i]) && s[i] != '/' && s[i] != '>' && s[i] != '=' &&
               s[i] != '<' && s[i] != '"' && s[i] != '\'')
            ++i;
        if (i >= s.size()) return false;
        a.name = s.substr(a.nameStart, i - a.nameStart);
        a.end = i;
        size_t j = i;
        while (j < s.size() && is_space(s[j])) ++j;
        if (j < s.size() && s[j] == '=') {
            ++j;
            while (j < s.size() && is_space(s[j])) ++j;
            if (j >= s.size() || s[j] == '>') return false;
            if (s[j] == '"' || s[j] == '\'') {
                const size_t close = s.find(s[j], j + 1);
                if (close == std::string::npos) return false;
                a.quote = s[j];
                a.valueStart = j + 1;
                a.valueEnd = close;
                a.end = close + 1;
            } else {
                a.valueStart = j;
                while (j < s.size() && !is_space(s[j]) && s[j] != '>') ++j;
                if (j >= s.size()) return false;
                a.valueEnd = j;
                a.end = j;
            }
            a.hasValue = true;
            i = a.end;
        }
        out.insertPos = a.end;
        out.attrs.push_back(a);
    }
}

bool is_img(const Tag& t) { return iequals(t.name, "img"); }

static bool img_starts_at(const std::string& s, size_t k) {
    return k + 4 < s.size() && s[k] == '<' && lower(s[k + 1]) == 'i' && lower(s[k + 2]) == 'm' &&
           lower(s[k + 3]) == 'g' && (is_space(s[k + 4]) || s[k + 4] == '/' || s[k + 4] == '>');
}

bool find_img_at(const std::string& s, size_t caret, Tag& out, size_t maxBack) {
    if (caret > s.size()) caret = s.size();
    const size_t lo = caret > maxBack ? caret - maxBack : 0;
    for (size_t k = caret;; --k) {
        if (img_starts_at(s, k)) {
            // Only the nearest <img before the caret counts: the caret is in
            // it or in no <img> tag at all.
            Tag t;
            if (!parse_tag(s, k, t) || t.end < caret) return false;
            out = t;
            return true;
        }
        if (k == lo) return false;
    }
}

SelectionResult img_in_selection(const std::string& sel, Tag& out) {
    size_t b = 0, e = sel.size();
    while (b < e && is_space(sel[b])) ++b;
    while (e > b && is_space(sel[e - 1])) --e;
    if (b == e || !parse_tag(sel, b, out) || out.end != e) return SelectionResult::NotATag;
    return is_img(out) ? SelectionResult::Ok : SelectionResult::NotImg;
}

const Attr* find_attr(const Tag& t, const std::string& name) {
    for (const Attr& a : t.attrs)
        if (iequals(a.name, name)) return &a;
    return nullptr;
}

std::string attr_value(const std::string& s, const Tag& t, const std::string& name) {
    const Attr* a = find_attr(t, name);
    if (!a || !a->hasValue) return std::string();
    return decode_entities(s.substr(a->valueStart, a->valueEnd - a->valueStart));
}

static bool needs_quotes(const std::string& v) {
    if (v.empty()) return true;
    for (char c : v)
        if (is_space(c) || c == '"' || c == '\'' || c == '=' || c == '<' || c == '>' || c == '`') return true;
    return false;
}

std::string set_attrs(const std::string& tagText,
                      const std::vector<std::pair<std::string, std::string>>& values) {
    Tag t;
    if (!parse_tag(tagText, 0, t)) return tagText;
    struct Edit { size_t pos, len; std::string text; };
    std::vector<Edit> edits;
    std::string added;
    for (const auto& [name, value] : values) {
        const Attr* a = find_attr(t, name);
        if (!a) {
            added += " " + name + "=\"" + escape_attr(value, '"') + "\"";
        } else if (!a->hasValue) {
            edits.push_back({a->end, 0, "=\"" + escape_attr(value, '"') + "\""});
        } else if (a->quote) {
            edits.push_back({a->valueStart, a->valueEnd - a->valueStart, escape_attr(value, a->quote)});
        } else if (needs_quotes(value)) {
            edits.push_back({a->valueStart, a->valueEnd - a->valueStart, "\"" + escape_attr(value, '"') + "\""});
        } else {
            edits.push_back({a->valueStart, a->valueEnd - a->valueStart, escape_attr(value, '"')});
        }
    }
    std::string r = tagText;
    // New attributes first: insertPos is at or after every other edit, and
    // an edit at the same position must end up in front of them.
    if (!added.empty()) r.insert(t.insertPos, added);
    std::stable_sort(edits.begin(), edits.end(), [](const Edit& x, const Edit& y) { return x.pos > y.pos; });
    for (const Edit& e : edits) r.replace(e.pos, e.len, e.text);
    return r;
}

static void append_utf8(std::string& out, unsigned long cp) {
    if (cp < 0x80) out += char(cp);
    else if (cp < 0x800) { out += char(0xC0 | (cp >> 6)); out += char(0x80 | (cp & 0x3F)); }
    else if (cp < 0x10000) {
        out += char(0xE0 | (cp >> 12)); out += char(0x80 | ((cp >> 6) & 0x3F)); out += char(0x80 | (cp & 0x3F));
    } else {
        out += char(0xF0 | (cp >> 18)); out += char(0x80 | ((cp >> 12) & 0x3F));
        out += char(0x80 | ((cp >> 6) & 0x3F)); out += char(0x80 | (cp & 0x3F));
    }
}

std::string decode_entities(const std::string& s) {
    static const std::pair<const char*, const char*> named[] = {
        {"amp", "&"}, {"lt", "<"}, {"gt", ">"}, {"quot", "\""}, {"apos", "'"}, {"nbsp", "\xC2\xA0"},
    };
    std::string out;
    for (size_t i = 0; i < s.size(); ++i) {
        if (s[i] != '&') { out += s[i]; continue; }
        const size_t semi = s.find(';', i + 1);
        if (semi == std::string::npos || semi - i > 12) { out += s[i]; continue; }
        const std::string ent = s.substr(i + 1, semi - i - 1);
        bool done = false;
        if (ent.size() > 1 && ent[0] == '#') {
            const bool hex = ent[1] == 'x' || ent[1] == 'X';
            const std::string digits = ent.substr(hex ? 2 : 1);
            bool ok = !digits.empty();
            for (char c : digits) ok = ok && (hex ? isxdigit((unsigned char)c) != 0 : is_digit(c));
            if (ok) {
                const unsigned long cp = std::strtoul(digits.c_str(), nullptr, hex ? 16 : 10);
                if (cp > 0 && cp <= 0x10FFFF && !(cp >= 0xD800 && cp <= 0xDFFF)) {
                    append_utf8(out, cp);
                    done = true;
                }
            }
        } else {
            for (const auto& [name, text] : named)
                if (ent == name) { out += text; done = true; break; }
        }
        if (done) i = semi;
        else out += s[i];
    }
    return out;
}

std::string escape_attr(const std::string& s, char quote) {
    std::string out;
    for (char c : s) {
        if (c == '&') out += "&amp;";
        else if (c == '"' && quote == '"') out += "&quot;";
        else if (c == '\'' && quote == '\'') out += "&#39;";
        else out += c;
    }
    return out;
}

// ------------------------------------------------------------------ paths
static int hex_value(char c) {
    if (c >= '0' && c <= '9') return c - '0';
    c = lower(c);
    if (c >= 'a' && c <= 'f') return c - 'a' + 10;
    return -1;
}

std::string percent_decode(const std::string& s) {
    std::string out;
    for (size_t i = 0; i < s.size(); ++i) {
        if (s[i] == '%' && i + 2 < s.size() && hex_value(s[i + 1]) >= 0 && hex_value(s[i + 2]) >= 0) {
            out += char(hex_value(s[i + 1]) * 16 + hex_value(s[i + 2]));
            i += 2;
        } else {
            out += s[i];
        }
    }
    return out;
}

std::string percent_encode_path(const std::string& s) {
    static const char* hex = "0123456789ABCDEF";
    static const std::string special = " \"#%<>?\\^`{|}";
    std::string out;
    for (unsigned char c : s) {
        if (c < 0x20 || c == 0x7F || special.find((char)c) != std::string::npos) {
            out += '%';
            out += hex[c >> 4];
            out += hex[c & 15];
        } else {
            out += (char)c;
        }
    }
    return out;
}

Src split_src(const std::string& srcIn) {
    Src r;
    const std::string src = trim(srcIn);
    if (src.empty()) return r;
    size_t q = src.find_first_of("?#");
    if (q == std::string::npos) q = src.size();
    r.path = src.substr(0, q);
    r.suffix = src.substr(q);
    if (src.compare(0, 2, "//") == 0) { r.kind = SrcKind::Remote; return r; }
    size_t k = 0;
    if (is_alpha(src[0])) {
        k = 1;
        while (k < src.size() && (is_alpha(src[k]) || is_digit(src[k]) || src[k] == '+' || src[k] == '-' || src[k] == '.')) ++k;
        if (k < src.size() && src[k] == ':') {
            if (!iequals(src.substr(0, k), "file")) { r.kind = SrcKind::Remote; return r; }
            r.kind = SrcKind::FileUrl;
            std::string p = r.path.substr(k + 1);
            if (p.compare(0, 2, "//") == 0) {
                p = p.substr(2);
                const size_t slash = p.find('/');
                p = slash == std::string::npos ? "/" : p.substr(slash);   // drop the host ("localhost")
            }
            r.path = p;
            return r;
        }
    }
    r.kind = src[0] == '/' ? SrcKind::RootRelative : SrcKind::Relative;
    return r;
}

static std::string join_path(const std::string& dir, const std::string& rel) {
    std::string d = dir;
    while (!d.empty() && d.back() == '/') d.pop_back();
    if (!rel.empty() && rel[0] == '/') return d + rel;
    return d + "/" + rel;
}

Resolved resolve_src(const std::string& src, const std::string& docDir,
                     const std::function<bool(const std::string&)>& exists) {
    Resolved r;
    const Src s = split_src(src);
    r.kind = s.kind;
    if (s.kind == SrcKind::Empty || s.kind == SrcKind::Remote) return r;
    const std::string decoded = percent_decode(s.path);
    std::vector<std::string> candidates;
    auto add = [&](const std::string& dir) {
        candidates.push_back(dir.empty() ? decoded : join_path(dir, decoded));
        // A src written without encoding ("100%.png") is tried as written too.
        if (decoded != s.path) candidates.push_back(dir.empty() ? s.path : join_path(dir, s.path));
    };
    if (s.kind == SrcKind::FileUrl) {
        add("");
    } else if (s.kind == SrcKind::Relative) {
        if (docDir.empty()) return r;
        add(docDir);
    } else if (docDir.empty()) {
        add("");
    } else {
        std::string d = docDir;
        while (!d.empty() && d.back() == '/') d.pop_back();
        for (;;) {
            add(d);
            if (d.empty()) break;
            d = d.substr(0, d.rfind('/'));
        }
    }
    for (const std::string& c : candidates)
        if (exists(c)) { r.path = c; r.found = true; return r; }
    r.path = candidates.front();
    return r;
}

static std::vector<std::string> components(const std::string& p) {
    std::vector<std::string> parts;
    size_t i = 0;
    while (i <= p.size()) {
        size_t j = p.find('/', i);
        if (j == std::string::npos) j = p.size();
        if (j > i) parts.push_back(p.substr(i, j - i));
        i = j + 1;
    }
    return parts;
}

std::string src_for_file(const std::string& fromDir, const std::string& file) {
    if (fromDir.empty()) return "file://" + percent_encode_path(file);
    const auto from = components(fromDir), to = components(file);
    size_t n = 0;
    while (n < from.size() && n + 1 < to.size() && from[n] == to[n]) ++n;
    std::string r;
    for (size_t i = n; i < from.size(); ++i) r += "../";
    for (size_t i = n; i < to.size(); ++i) {
        r += percent_encode_path(to[i]);
        if (i + 1 < to.size()) r += '/';
    }
    return r;
}

std::string replace_src_name(const std::string& srcIn, const std::string& newName) {
    const std::string src = trim(srcIn);
    size_t q = src.find_first_of("?#");
    if (q == std::string::npos) q = src.size();
    const size_t slash = src.rfind('/', q == 0 ? 0 : q - 1);
    const size_t nameStart = (slash == std::string::npos || slash >= q) ? 0 : slash + 1;
    return src.substr(0, nameStart) + percent_encode_path(newName) + src.substr(q);
}

std::string dir_name(const std::string& path) {
    const size_t slash = path.rfind('/');
    if (slash == std::string::npos) return std::string();
    if (slash == 0) return "/";
    return path.substr(0, slash);
}

std::string base_name(const std::string& path) {
    const size_t slash = path.rfind('/');
    return slash == std::string::npos ? path : path.substr(slash + 1);
}

static std::string stem_of(const std::string& name) {
    const size_t dot = name.rfind('.');
    return (dot == std::string::npos || dot == 0) ? name : name.substr(0, dot);
}

static std::string ext_of(const std::string& name) {
    const size_t dot = name.rfind('.');
    return (dot == std::string::npos || dot == 0) ? std::string() : to_lower(name.substr(dot + 1));
}

int retina_scale(const std::string& fileName) {
    const std::string stem = stem_of(base_name(fileName));
    if (stem.size() > 3 && stem[stem.size() - 3] == '@' && lower(stem.back()) == 'x') {
        const char d = stem[stem.size() - 2];
        if (d == '2') return 2;
        if (d == '3') return 3;
    }
    return 1;
}

int css_pixels(int pixels, int scale) {
    if (scale <= 1) return pixels;
    return std::max(1, (pixels + scale / 2) / scale);
}

// A length in px or without a unit; -1 for anything else (%, em, …).
static double svg_length(const std::string& v) {
    std::string t = trim(v);
    if (t.size() > 2 && iequals(t.substr(t.size() - 2), "px")) t = trim(t.substr(0, t.size() - 2));
    if (t.empty()) return -1;
    char* end = nullptr;
    const double d = std::strtod(t.c_str(), &end);
    if (!end || *end != '\0' || !(d > 0) || !std::isfinite(d)) return -1;
    return d;
}

bool svg_size(const std::string& text, int& w, int& h) {
    size_t p = 0;
    Tag t;
    for (;;) {
        p = text.find("<svg", p);
        if (p == std::string::npos) return false;
        if (parse_tag(text, p, t) && iequals(t.name, "svg")) break;
        ++p;
    }
    double W = svg_length(attr_value(text, t, "width"));
    double H = svg_length(attr_value(text, t, "height"));
    double vw = -1, vh = -1;
    {
        std::string vb = attr_value(text, t, "viewBox");
        for (char& c : vb) if (c == ',') c = ' ';
        const char* s = vb.c_str();
        double v[4];
        int n = 0;
        while (n < 4) {
            char* end = nullptr;
            v[n] = std::strtod(s, &end);
            if (end == s) break;
            s = end;
            ++n;
        }
        if (n == 4 && v[2] > 0 && v[3] > 0) { vw = v[2]; vh = v[3]; }
    }
    if (!(W > 0 && H > 0)) {
        if (vw <= 0) return false;
        if (W > 0) H = W * vh / vw;
        else if (H > 0) W = H * vw / vh;
        else { W = vw; H = vh; }
    }
    w = std::max(1, (int)std::lround(W));
    h = std::max(1, (int)std::lround(H));
    return true;
}

bool valid_file_name(const std::string& name) {
    if (name.empty() || name == "." || name == "..") return false;
    return name.find_first_of(std::string("/:\0", 3)) == std::string::npos;
}

// ------------------------------------------------------------------ markup
std::string img_tag(const std::string& src, int w, int h) {
    std::string r = "<img src=\"" + escape_attr(src, '"') + "\"";
    if (w > 0 && h > 0) r += " width=\"" + std::to_string(w) + "\" height=\"" + std::to_string(h) + "\"";
    return r + " alt=\"\" />";
}

bool is_image_name(const std::string& name) {
    static const char* exts[] = {"jpg", "jpeg", "jpe", "jfif", "png", "apng", "gif", "bmp", "webp",
                                 "avif", "svg", "ico", "tif", "tiff", "heic", "heif"};
    const std::string e = ext_of(name);
    for (const char* x : exts)
        if (e == x) return true;
    return false;
}

bool natural_less(const std::string& a, const std::string& b) {
    size_t i = 0, j = 0;
    while (i < a.size() && j < b.size()) {
        if (is_digit(a[i]) && is_digit(b[j])) {
            size_t i2 = i, j2 = j;
            while (i2 < a.size() && is_digit(a[i2])) ++i2;
            while (j2 < b.size() && is_digit(b[j2])) ++j2;
            size_t za = i, zb = j;
            while (za + 1 < i2 && a[za] == '0') ++za;
            while (zb + 1 < j2 && b[zb] == '0') ++zb;
            const std::string na = a.substr(za, i2 - za), nb = b.substr(zb, j2 - zb);
            if (na.size() != nb.size()) return na.size() < nb.size();
            if (na != nb) return na < nb;
            i = i2;
            j = j2;
            continue;
        }
        const char x = lower(a[i]), y = lower(b[j]);
        if (x != y) return (unsigned char)x < (unsigned char)y;
        ++i;
        ++j;
    }
    if ((a.size() - i) != (b.size() - j)) return (a.size() - i) < (b.size() - j);
    return a < b;
}

std::vector<GalleryPair> pair_gallery(std::vector<std::string> thumbs,
                                      const std::vector<std::string>& fullsIn,
                                      std::vector<std::string>& unmatched) {
    unmatched.clear();
    std::vector<std::string> fulls = fullsIn;
    std::sort(thumbs.begin(), thumbs.end(), natural_less);
    std::sort(fulls.begin(), fulls.end(), natural_less);
    std::map<std::string, std::string> byName, byStem;
    for (const std::string& f : fulls) {
        byName.emplace(to_lower(f), f);
        byStem.emplace(to_lower(stem_of(f)), f);   // the first in natural order wins
    }
    std::vector<GalleryPair> pairs;
    for (const std::string& t : thumbs) {
        auto byNameIt = byName.find(to_lower(t));
        if (byNameIt != byName.end()) { pairs.push_back({t, byNameIt->second}); continue; }
        auto byStemIt = byStem.find(to_lower(stem_of(t)));
        if (byStemIt != byStem.end()) pairs.push_back({t, byStemIt->second});
        else unmatched.push_back(t);
    }
    // No name matches at all, but as many images as thumbnails: pair them in
    // order, as the Windows plugin always did.
    if (pairs.empty() && !thumbs.empty() && thumbs.size() == fulls.size()) {
        unmatched.clear();
        for (size_t i = 0; i < thumbs.size(); ++i) pairs.push_back({thumbs[i], fulls[i]});
    }
    return pairs;
}

std::string gallery_html(const std::vector<GalleryCell>& cells, int columns,
                         const std::string& linkClass, const std::string& linkRel,
                         const std::string& eol) {
    if (columns < 1) columns = 1;
    std::string attrs;
    if (!linkClass.empty()) attrs += " class=\"" + escape_attr(linkClass, '"') + "\"";
    if (!linkRel.empty()) attrs += " rel=\"" + escape_attr(linkRel, '"') + "\"";
    std::string r = "<table>" + eol;
    int td = 0;
    for (size_t i = 0; i < cells.size(); ++i) {
        const GalleryCell& c = cells[i];
        if (++td == 1) r += "<tr>" + eol;
        r += "<td style=\"text-align: center\"><a href=\"" + escape_attr(c.fullSrc, '"') + "\"" + attrs + ">" +
             img_tag(c.thumbSrc, c.w, c.h) + "</a></td>" + eol;
        if (td == columns) {
            r += "</tr>" + eol;
            td = 0;
        } else if (i + 1 == cells.size()) {
            for (int k = td; k < columns; ++k) r += "<td></td>" + eol;
            r += "</tr>" + eol;
        }
    }
    return r + "</table>";
}

} // namespace imgtag
