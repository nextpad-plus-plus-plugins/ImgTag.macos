// The plugin's windows: Resize, Rename, Image Gallery and the image viewer.
#pragma once
#include <string>

namespace imgtag {

struct ResizeChoice {
    int w = 0, h = 0;
    bool resizeFile = false;   // save a resized copy instead of changing the HTML only
};
// `curW`/`curH`: the values to start with; `natW`/`natH`: the image's own
// size, which sets the proportions. `canResizeFile` is false for SVG.
bool show_resize_dialog(const std::string& imageName, int curW, int curH, int natW, int natH,
                        bool canResizeFile, ResizeChoice& out);

// Asks for a new file name, starting from `current`. The result is trimmed.
bool ask_new_name(const std::string& current, std::string& out);

struct GalleryChoice {
    std::string thumbs, fulls;   // folders
    int columns = 1;
    std::string linkClass, linkRel;
};
// `io` holds the values to start with and receives the result.
bool show_gallery_dialog(const std::string& startDir, GalleryChoice& io);

// Shows the image in a floating window next to the editor (one at a time).
// False when macOS can't display the file.
bool show_image_window(const std::string& path, int cssW, int cssH, int pixelW, int pixelH);

void show_message(const std::string& message, const std::string& detail);

} // namespace imgtag
