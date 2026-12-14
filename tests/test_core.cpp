// Tests for src/core: tag parsing and editing, finding the tag, paths and
// the generated markup. No host and no files needed.
#include <cstdio>
#include <set>
#include <string>
#include "core/ImgTagCore.h"

using namespace imgtag;

static int g_checks = 0, g_failures = 0;

#define CHECK(cond)                                                                 \
    do {                                                                            \
        ++g_checks;                                                                 \
        if (!(cond)) { ++g_failures; std::printf("FAIL %s:%d: %s\n", __FILE__, __LINE__, #cond); } \
    } while (0)

#define CHECK_EQ(a, b)                                                              \
    do {                                                                            \
        ++g_checks;                                                                 \
        const std::string va_ = (a), vb_ = (b);                                     \
        if (va_ != vb_) {                                                           \
            ++g_failures;                                                           \
            std::printf("FAIL %s:%d: %s\n  got:      [%s]\n  expected: [%s]\n", __FILE__, __LINE__, #a, \
                        va_.c_str(), vb_.c_str());                                  \
        }                                                                           \
    } while (0)

static std::string value(const std::string& tag, const char* name) {
    Tag t;
    if (!parse_tag(tag, 0, t)) return "<parse failed>";
    return attr_value(tag, t, name);
}

static void test_parse() {
    Tag t;
    // The Windows plugin split on spaces and '=': alt="my cat" became
    // alt="my" cat"="".
    const std::string a = "<img src=\"a b.png\" alt=\"my cat\" />";
    CHECK(parse_tag(a, 0, t));
    CHECK(is_img(t));
    CHECK(t.attrs.size() == 2);
    CHECK(t.end == a.size());
    CHECK_EQ(attr_value(a, t, "src"), "a b.png");
    CHECK_EQ(attr_value(a, t, "alt"), "my cat");
    CHECK_EQ(value("<img src=\"pic.php?id=3&amp;s=2\">", "src"), "pic.php?id=3&s=2");
    CHECK_EQ(value("<img src='a.png'>", "src"), "a.png");
    CHECK_EQ(value("<img\n  src=\"a.png\"\n\talt=\"x\">", "alt"), "x");
    CHECK_EQ(value("<img src=a.png width=10>", "src"), "a.png");
    CHECK_EQ(value("<img src=a.png width=10>", "width"), "10");
    CHECK_EQ(value("<img alt=\"a > b\" src=\"x.png\">", "src"), "x.png");
    CHECK_EQ(value("<IMG SRC=\"A.PNG\">", "src"), "A.PNG");
    CHECK_EQ(value("<img src = \"a.png\" >", "src"), "a.png");
    CHECK_EQ(value("<img alt=\"a &amp; b &#39;q&#x27; &unknown; &\">", "alt"), "a & b 'q' &unknown; &");
    CHECK(parse_tag("<img src=\"a\" loading>", 0, t) && t.attrs.size() == 2 && !t.attrs[1].hasValue);
    CHECK(parse_tag("<IMG SRC=x>", 0, t) && is_img(t));
    CHECK(parse_tag("<imgx src=a>", 0, t) && !is_img(t));
    CHECK(!parse_tag("<img src=\"a.png", 0, t));
    CHECK(!parse_tag("<img src=\"a\"", 0, t));
    CHECK(!parse_tag("< img>", 0, t));
    CHECK(!parse_tag("<img src=>", 0, t));
    CHECK(!parse_tag("<img a <b>", 0, t));
    CHECK(!parse_tag("img", 0, t));
}

static void test_find() {
    const std::string doc = "<p>x</p><img src=\"a.png\" alt=\"1 > 0\"> tail <img src=b.png>";
    const size_t first = doc.find("<img"), firstEnd = doc.find("> tail") + 1;
    const size_t second = doc.rfind("<img");
    Tag t;
    CHECK(find_img_at(doc, first, t) && t.start == first && t.end == firstEnd);
    CHECK(find_img_at(doc, doc.find("1 > 0"), t) && t.start == first);
    CHECK(find_img_at(doc, doc.find("0\"") + 1, t) && t.start == first);
    CHECK(find_img_at(doc, firstEnd, t) && t.start == first);   // just after the '>'
    CHECK(!find_img_at(doc, firstEnd + 2, t));
    CHECK(!find_img_at(doc, 1, t));
    CHECK(find_img_at(doc, doc.size(), t) && t.start == second && t.end == doc.size());
    CHECK(find_img_at(doc, second + 5, t) && t.start == second);
    CHECK(!find_img_at("<img src=\"unclosed", 3, t));
    CHECK(!find_img_at("", 0, t));
    // Not further back than maxBack.
    CHECK(!find_img_at(doc, doc.find("1 > 0"), t, 5));

    CHECK(img_in_selection("  <img src=a>\n", t) == SelectionResult::Ok && t.start == 2 && t.end == 13);
    CHECK(img_in_selection("<a href=x>", t) == SelectionResult::NotImg);
    CHECK(img_in_selection("<img src=a> extra", t) == SelectionResult::NotATag);
    CHECK(img_in_selection("src=a", t) == SelectionResult::NotATag);
    CHECK(img_in_selection("", t) == SelectionResult::NotATag);
}

static void test_set_attrs() {
    using V = std::vector<std::pair<std::string, std::string>>;
    CHECK_EQ(set_attrs("<img src=\"a.png\" width=\"10\" height=\"20\" alt=\"\" />", V{{"width", "30"}, {"height", "40"}}),
             "<img src=\"a.png\" width=\"30\" height=\"40\" alt=\"\" />");
    CHECK_EQ(set_attrs("<img src=\"a.png\">", V{{"width", "3"}, {"height", "4"}}),
             "<img src=\"a.png\" width=\"3\" height=\"4\">");
    CHECK_EQ(set_attrs("<img src=\"a.png\" />", V{{"width", "3"}, {"height", "4"}}),
             "<img src=\"a.png\" width=\"3\" height=\"4\" />");
    CHECK_EQ(set_attrs("<img>", V{{"width", "3"}}), "<img width=\"3\">");
    // Line breaks, quotes and case stay as written.
    CHECK_EQ(set_attrs("<img\n  src='a.png'\n  ALT=\"x\"\n>", V{{"src", "b c.png"}}),
             "<img\n  src='b c.png'\n  ALT=\"x\"\n>");
    CHECK_EQ(set_attrs("<img SRC='a.png'>", V{{"src", "it's.png"}}), "<img SRC='it&#39;s.png'>");
    CHECK_EQ(set_attrs("<img src=\"a.png\">", V{{"src", "a&b \"q\".png"}}), "<img src=\"a&amp;b &quot;q&quot;.png\">");
    CHECK_EQ(set_attrs("<img src=a.png width=10>", V{{"width", "30"}}), "<img src=a.png width=30>");
    CHECK_EQ(set_attrs("<img src=a.png width=10>", V{{"src", "b c.png"}}), "<img src=\"b c.png\" width=10>");
    CHECK_EQ(set_attrs("<img src=a.png>", V{{"src", "b.png"}, {"width", "3"}}), "<img src=b.png width=\"3\">");
    CHECK_EQ(set_attrs("<img src=\"a\" width>", V{{"width", "3"}, {"height", "4"}}),
             "<img src=\"a\" width=\"3\" height=\"4\">");
    // The Windows plugin's damage case: other attributes are untouched.
    CHECK_EQ(set_attrs("<img src=\"a.png\" alt=\"my cat\" width=\"1\" class=\"x y\">", V{{"width", "2"}}),
             "<img src=\"a.png\" alt=\"my cat\" width=\"2\" class=\"x y\">");
    CHECK_EQ(set_attrs("not a tag", V{{"width", "2"}}), "not a tag");
    CHECK_EQ(escape_attr("a&b'\"", '\''), "a&amp;b&#39;\"");
    CHECK_EQ(decode_entities("&#233;&#x1F600;&lt;&#0;"), "\xC3\xA9\xF0\x9F\x98\x80<&#0;");
}

static void test_paths() {
    CHECK_EQ(percent_decode("my%20photo.png"), "my photo.png");
    CHECK_EQ(percent_decode("100%.png"), "100%.png");
    CHECK_EQ(percent_decode("%zz%4"), "%zz%4");
    CHECK_EQ(percent_decode("caf%C3%A9"), "caf\xC3\xA9");
    CHECK_EQ(percent_encode_path("my photo #1?.png"), "my%20photo%20%231%3F.png");
    CHECK_EQ(percent_encode_path("100%.png"), "100%25.png");
    CHECK_EQ(percent_encode_path("caf\xC3\xA9 (1).png"), "caf\xC3\xA9%20(1).png");

    CHECK(split_src("").kind == SrcKind::Empty);
    CHECK(split_src("  ").kind == SrcKind::Empty);
    CHECK(split_src("img/a.png").kind == SrcKind::Relative);
    CHECK(split_src(" ../a.png ").kind == SrcKind::Relative);
    CHECK(split_src("/img/a.png").kind == SrcKind::RootRelative);
    CHECK(split_src("//cdn.example.com/a.png").kind == SrcKind::Remote);
    CHECK(split_src("https://example.com/a.png").kind == SrcKind::Remote);
    CHECK(split_src("data:image/png;base64,AAAA").kind == SrcKind::Remote);
    CHECK(split_src("FILE:///Users/a/b.png").kind == SrcKind::FileUrl);
    CHECK_EQ(split_src("file:///Users/a/b%20c.png").path, "/Users/a/b%20c.png");
    CHECK_EQ(split_src("file://localhost/x.png").path, "/x.png");
    CHECK_EQ(split_src("file:/x.png").path, "/x.png");
    CHECK_EQ(split_src("a.png?v=2#f").path, "a.png");
    CHECK_EQ(split_src("a.png?v=2#f").suffix, "?v=2#f");

    const std::set<std::string> files = {"/site/img/a b.png", "/site/img/100%.png", "/site/img/x%41.png",
                                         "/site/blog/p.png", "/Users/me/pic.png",
                                         "/site/blog/../img/a b.png"};
    auto exists = [&](const std::string& p) { return files.count(p) > 0; };
    Resolved r = resolve_src("img/a%20b.png", "/site", exists);
    CHECK(r.found && r.path == "/site/img/a b.png");
    r = resolve_src("img/a b.png?v=1", "/site/", exists);
    CHECK(r.found && r.path == "/site/img/a b.png");
    r = resolve_src("img/100%.png", "/site", exists);
    CHECK(r.found && r.path == "/site/img/100%.png");
    r = resolve_src("img/x%41.png", "/site", exists);   // decodes to xA.png, which isn't there
    CHECK(r.found && r.path == "/site/img/x%41.png");
    r = resolve_src("../img/a%20b.png", "/site/blog", exists);
    CHECK(r.found && r.path == "/site/blog/../img/a b.png");   // the OS resolves ".."
    r = resolve_src("/img/a%20b.png", "/site/blog/posts", exists);
    CHECK(r.found && r.path == "/site/img/a b.png");
    r = resolve_src("/Users/me/pic.png", "/site/blog", exists);
    CHECK(r.found && r.path == "/Users/me/pic.png");
    r = resolve_src("file:///Users/me/pic.png", "", exists);
    CHECK(r.found && r.path == "/Users/me/pic.png");
    r = resolve_src("p.png", "", exists);
    CHECK(!r.found && r.kind == SrcKind::Relative && r.path.empty());
    r = resolve_src("missing.png", "/site", exists);
    CHECK(!r.found && r.path == "/site/missing.png");
    r = resolve_src("http://x/a.png", "/site", exists);
    CHECK(!r.found && r.kind == SrcKind::Remote);

    CHECK_EQ(src_for_file("/site", "/site/img/a b.png"), "img/a%20b.png");
    CHECK_EQ(src_for_file("/site/blog", "/site/img/a.png"), "../img/a.png");
    CHECK_EQ(src_for_file("/site/", "/site/a.png"), "a.png");
    CHECK_EQ(src_for_file("/a/b", "/c/d.png"), "../../c/d.png");
    CHECK_EQ(src_for_file("/a/b.png", "/a/b.png"), "../b.png");
    CHECK_EQ(src_for_file("", "/Users/x/a b.png"), "file:///Users/x/a%20b.png");

    CHECK_EQ(replace_src_name("img/a.png", "b c.png"), "img/b%20c.png");
    CHECK_EQ(replace_src_name("a.png?v=2", "b.png"), "b.png?v=2");
    CHECK_EQ(replace_src_name("/img/a.png#x", "b.png"), "/img/b.png#x");
    CHECK_EQ(replace_src_name("../a.png", "b.png"), "../b.png");
    CHECK_EQ(replace_src_name("file:///U/a.png", "b.png"), "file:///U/b.png");
    CHECK_EQ(replace_src_name("img/a.png?p=x/y", "b.png"), "img/b.png?p=x/y");

    CHECK_EQ(dir_name("/a/b.png"), "/a");
    CHECK_EQ(dir_name("/b.png"), "/");
    CHECK_EQ(base_name("/a/b.png"), "b.png");

    CHECK(retina_scale("logo@2x.png") == 2);
    CHECK(retina_scale("/x/logo@3X.png") == 3);
    CHECK(retina_scale("logo.png") == 1);
    CHECK(retina_scale("logo@4x.png") == 1);
    CHECK(retina_scale("a@2x") == 2);
    CHECK(css_pixels(101, 2) == 51);
    CHECK(css_pixels(100, 2) == 50);
    CHECK(css_pixels(1, 2) == 1);
    CHECK(css_pixels(99, 3) == 33);
    CHECK(css_pixels(7, 1) == 7);

    CHECK(valid_file_name("a b.png"));
    CHECK(!valid_file_name(""));
    CHECK(!valid_file_name("a/b.png"));
    CHECK(!valid_file_name("a:b.png"));
    CHECK(!valid_file_name(".."));
}

static void test_svg() {
    int w = 0, h = 0;
    CHECK(svg_size("<?xml version=\"1.0\"?>\n<svg xmlns=\"http://www.w3.org/2000/svg\" width=\"100\" height=\"50\">", w, h) &&
          w == 100 && h == 50);
    CHECK(svg_size("<svg width=\"100px\" height=\" 50.4px\">", w, h) && w == 100 && h == 50);
    CHECK(svg_size("<svg viewBox=\"0 0 24 24\">", w, h) && w == 24 && h == 24);
    CHECK(svg_size("<svg width=\"48\" viewBox=\"0 0 24 12\">", w, h) && w == 48 && h == 24);
    CHECK(svg_size("<svg width=\"100%\" height=\"100%\" viewBox=\"0,0,300,150\">", w, h) && w == 300 && h == 150);
    CHECK(svg_size("<!-- <svgx> --><svg\n height=\"10\" viewBox=\"0 0 20 10\">", w, h) && w == 20 && h == 10);
    CHECK(!svg_size("<svg width=\"2em\">", w, h));
    CHECK(!svg_size("<html></html>", w, h));
}

static void test_markup() {
    CHECK_EQ(img_tag("img/a.png", 10, 20), "<img src=\"img/a.png\" width=\"10\" height=\"20\" alt=\"\" />");
    CHECK_EQ(img_tag("a.png?x=1&y=2", 0, 0), "<img src=\"a.png?x=1&amp;y=2\" alt=\"\" />");
    CHECK(is_image_name("A.JPG"));
    CHECK(is_image_name("x.webp"));
    CHECK(is_image_name("x.svg"));
    CHECK(!is_image_name("a.txt"));
    CHECK(!is_image_name("png"));
    CHECK(!is_image_name(".png"));

    CHECK(natural_less("img2.jpg", "img10.jpg"));
    CHECK(!natural_less("img10.jpg", "img2.jpg"));
    CHECK(natural_less("a.jpg", "B.jpg"));
    CHECK(natural_less("img02.jpg", "img2.jpg") != natural_less("img2.jpg", "img02.jpg"));

    std::vector<std::string> unmatched;
    auto pairs = pair_gallery({"b.jpg", "a.jpg", "c.png"}, {"A.jpg", "b.jpg", "c.jpg"}, unmatched);
    CHECK(unmatched.empty() && pairs.size() == 3);
    CHECK(pairs.size() == 3 && pairs[0].thumb == "a.jpg" && pairs[0].full == "A.jpg" && pairs[2].full == "c.jpg");
    pairs = pair_gallery({"a.jpg", "b.jpg", "z.jpg"}, {"a.jpg", "b.jpg", "c.jpg"}, unmatched);
    CHECK(pairs.size() == 2 && unmatched.size() == 1 && unmatched[0] == "z.jpg");
    pairs = pair_gallery({"t10.jpg", "t1.jpg", "t2.jpg"}, {"f2.jpg", "f10.jpg", "f1.jpg"}, unmatched);
    CHECK(unmatched.empty() && pairs.size() == 3);
    CHECK(pairs.size() == 3 && pairs[0].full == "f1.jpg" && pairs[1].full == "f2.jpg" && pairs[2].full == "f10.jpg");
    pairs = pair_gallery({"t1.jpg", "t2.jpg"}, {"f1.jpg"}, unmatched);
    CHECK(pairs.empty() && unmatched.size() == 2);

    std::vector<GalleryCell> cells = {{"t/1.jpg", "f/1.jpg", 10, 5}, {"t/2.jpg", "f/2.jpg", 10, 5},
                                      {"t/3 a.jpg", "f/3.jpg", 0, 0}};
    CHECK_EQ(gallery_html(cells, 2, "g", "", "\n"),
             "<table>\n"
             "<tr>\n"
             "<td style=\"text-align: center\"><a href=\"f/1.jpg\" class=\"g\"><img src=\"t/1.jpg\" width=\"10\" height=\"5\" alt=\"\" /></a></td>\n"
             "<td style=\"text-align: center\"><a href=\"f/2.jpg\" class=\"g\"><img src=\"t/2.jpg\" width=\"10\" height=\"5\" alt=\"\" /></a></td>\n"
             "</tr>\n"
             "<tr>\n"
             "<td style=\"text-align: center\"><a href=\"f/3.jpg\" class=\"g\"><img src=\"t/3 a.jpg\" alt=\"\" /></a></td>\n"
             "<td></td>\n"
             "</tr>\n"
             "</table>");
    const std::string crlf = gallery_html(cells, 3, "", "lightbox", "\r\n");
    size_t lf = 0, crlfCount = 0;
    for (size_t i = 0; i < crlf.size(); ++i)
        if (crlf[i] == '\n') { ++lf; if (i > 0 && crlf[i - 1] == '\r') ++crlfCount; }
    CHECK(lf == 6 && crlfCount == 6);
    CHECK(crlf.find(" rel=\"lightbox\">") != std::string::npos);
    CHECK(crlf.find("class=") == std::string::npos);
    CHECK(crlf.find("<td></td>") == std::string::npos);   // a full row: no filler
}

int main() {
    test_parse();
    test_find();
    test_set_attrs();
    test_paths();
    test_svg();
    test_markup();
    std::printf("%d checks, %d failures\n", g_checks, g_failures);
    return g_failures ? 1 : 0;
}
