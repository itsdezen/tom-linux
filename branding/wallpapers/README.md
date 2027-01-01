# Tom default wallpaper

Original default wallpaper with light and dark variants matching the active theme mode:

- `tom-default-light.svg` (2560 × 1600 source) and `tom-default-light.png`
- `tom-default-dark.svg` (source) and `tom-default-dark.png`

Both use the same three-layer composition: top-left glow, bottom-right glow and diagonal base gradient, in Tom's neutral palettes. `shell/ui/WallpaperImage.qml` selects the variant from `shell.theme.mode`; no other wallpaper assets are shipped.

All four files are original Tom artwork, MIT licensed, installed under `/usr/share/tom/branding/wallpapers/`. PNGs are deterministic renders of the SVG sources.
