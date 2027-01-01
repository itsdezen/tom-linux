# tom-cursors

Tom's original pointer theme: black fill with a white outline and faint shadow, legible on any background. Built from the SVG sources in `src/` and `theme.json` by `build.py`; called by `tom cursor build`. Install and choose it with `tom cursor install` and `tom cursor status`.

All drawings are original (MIT). Do not copy third-party cursor artwork.

| Path | Contents |
|---|---|
| `src/<name>.svg` | One drawing per cursor, named as in CSS |
| `theme.json` | Name, version, sizes, shadow, per-cursor aliases and animation |
| `build.py` | Builds XCursor/Hyprcursor output |

SVG input rules: `viewBox="0 0 24 24"` and `data-hotspot="x y"` on the root; `<path>` with absolute `M`, `L`, `C`, `Z`; `fill`/`stroke` as `none` or `#rrggbb`; round joins/caps; optional `<g data-spin="x y">` for animation frames defined in `theme.json`.

To add a cursor, add the drawing and its entry in `theme.json`, then run `testbed/scenarios/s0-cursors.sh`.
