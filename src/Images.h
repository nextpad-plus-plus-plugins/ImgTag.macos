// Reading and resizing image files with ImageIO.
#pragma once
#include <string>

namespace imgtag {

struct ImageInfo {
    bool ok = false;
    int pixelW = 0, pixelH = 0;   // as displayed: EXIF orientation applied
    int cssW = 0, cssH = 0;       // pixelW/H divided by the @2x/@3x scale of the name
    bool vector = false;          // SVG: the size comes from the file's markup
    int frames = 0;
    std::string error;
};

// The size of an image file. SVG sizes come from the root element.
ImageInfo image_info(const std::string& path);

// Is `ext` (no dot, any case) a format ImageIO can write here?
bool can_write_extension(const std::string& ext);

// Writes `src` scaled to w x h pixels to `dst`, in the format of dst's
// extension. EXIF orientation is applied (the result is stored upright),
// metadata and the color profile are kept, and an animated GIF saved as GIF
// keeps all its frames. `dst` may be `src`. False with `error` set on failure.
bool resize_image(const std::string& src, const std::string& dst, int w, int h, std::string& error);

} // namespace imgtag
