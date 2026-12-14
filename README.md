# ImgTag – Nextpad++ plugin (macOS)

Inserts HTML `<img>` tags with the image's width and height filled in, and
keeps them up to date. It also resizes, renames and shows the images, and
builds a thumbnail gallery.

This is the macOS port of [ImgTag](https://sourceforge.net/projects/imgtag/)
for Notepad++ by Salvatore Martinico (version 2.0.1, source mirrored at
[chcg/ImgTag](https://github.com/chcg/ImgTag)). The Windows plugin is written
in C# for .NET, which Nextpad++ can't load, so this is a rewrite in
Objective-C++ with the same menu and the same dialogs.

Choose **Plugins → ImgTag → Insert Image…**, pick `photo.jpg`, and you get:
```html
<img src="images/photo.jpg" width="1200" height="800" alt="" />
```

## Menu commands

| Command | What it does |
|---|---|
| Insert Image… | Inserts an `<img>` tag for each image you choose. The `src` is the path from the document's folder. Also on the toolbar. |
| Update Image Size | Sets `width` and `height` to the image's real size. |
| Resize Image… | Changes `width` and `height`, or saves a resized copy of the image and points the tag to it. *Keep proportions* fills in the other side as you type. |
| Rename Image… | Renames the image file and updates `src`. |
| Show Image | Shows the image in a small floating window. Esc closes it. |
| Image Gallery… | Inserts a table of thumbnails, each one linked to its full-size image. You choose the two folders, the number of columns, and an optional `class` and `rel` for the links (for example `lightbox`). |
| About | |

Update, Resize, Rename and Show work on the `<img>` tag under the cursor, or
on a selected tag. A tag can span several lines. Only the attributes the
command changes are rewritten; the rest of the tag stays exactly as it was.

`src` can be relative (`images/a.png`, `../a.png`), start with `/` (looked
for in the document's folder and each folder above it), or be a `file://`
URL. Images on the web (`https://…`) can't be read. In a document that
hasn't been saved yet, Insert Image writes `file://` URLs.

Sizes:
* An image named `@2x` or `@3x` (`logo@2x.png`) gets half or a third of its
  pixel size, the size it is meant to be shown at.
* Photos taken in portrait get the size they are shown at: the EXIF
  orientation is applied.
* SVG sizes come from the file's `width` and `height`, or its `viewBox`.
* Any format macOS can read works: JPEG, PNG, GIF, WebP, AVIF, HEIC, TIFF,
  BMP, ICO and SVG.

A resized copy is saved in the format of its file name: JPEG, PNG, GIF,
TIFF, BMP or HEIC. The copy is stored upright and keeps its metadata (EXIF,
GPS) and color profile, and an animated GIF keeps its animation.

There are no default shortcuts. The Windows plugin used Alt+I, Alt+U and so
on, but Option+letter types characters on a Mac (ˆ, ¨, ®). You can assign
shortcuts in **Edit → Shortcut Mapper… → Plugin commands**.

## Differences from the Windows plugin
* **Tags are read correctly.** The Windows plugin split the tag at every
  space and `=`. A value with a space (`alt="my cat"`) or an `=`
  (`src="pic.php?id=3"`) came back broken (`alt="my" cat"=""`), and every
  attribute was rewritten and quoted again. Here only the changed values are
  replaced. Single-quoted and unquoted values and tags over several lines
  work too.
* **No exact selection needed.** Putting the cursor inside the tag is
  enough; the Windows plugin needed the whole tag selected.
* **GIFs and 8-bit PNGs can be resized.** The Windows plugin failed with
  "It's impossible to load the selected image!" for them, even for an HTML
  resize.
* **A resized copy is saved in the format its name says.** The Windows plugin
  always wrote PNG data, even into a `.jpg` file, and dropped the metadata,
  the color profile and the animation.
* **Portrait photos** get the right width and height (see Sizes above).
* **Paths:** a `src` with `%20` or other encoded characters, a `?query`, or a
  leading `/` is found, and a `src` written by Insert Image is encoded
  (`my%20photo.jpg`).
* **Line endings** follow the document. The Windows plugin always wrote
  CRLF, and the gallery mixed CRLF and LF.
* **Current HTML.** The obsolete `border="0"` and `align="center"` are no
  longer written. Gallery cells are centered with
  `style="text-align: center"`, and empty cells are `<td></td>`.
* **Gallery pairs thumbnails with full-size images by file name**, as its
  label always said. The Windows plugin paired them by position in each
  folder, so one missing file shifted every link after it. If no names match
  but both folders hold the same number of images, they are paired in order
  as before.
* **Rename** starts from the current name, keeps the `src` as it was written
  (only the file name changes), and doesn't overwrite another file.
* **Show Image** opens a floating window you can leave open and resize,
  instead of a modal one.
* The Windows plugin kept an `ImgTag.ini` with one setting it never used.
  This port has no settings file.

## Install

**From Plugins Admin.** ImgTag is in the Nextpad++ plugin store:
**Plugins → Plugins Admin**.

**By hand.** Unzip the release archive, move the `ImgTag` folder into
`~/Library/Application Support/Nextpad++/plugins/`, and restart Nextpad++.

## Build from source

Needs the Xcode command line tools and CMake 3.20 or later. The build uses no
network.

```sh
cmake -S . -B build
cmake --build build
```

That produces `build/ImgTag.dylib`. It's universal (Apple Silicon and
Intel), runs on macOS 11 or later, and records its version in the file.

```sh
ctest --test-dir build    # the tests
cmake --install build     # copy the plugin and its toolbar icons into Nextpad++; quit Nextpad++ first
```

## License

GPL-3.0, as the original plugin (see `LICENSE`). The toolbar icons
(`toolbar.png`, `toolbar_dark.png`) are drawn by `tools/make-toolbar-icons.m`
in the style of Nextpad++'s own icons, so they also work when Nextpad++
colors plugin icons.
