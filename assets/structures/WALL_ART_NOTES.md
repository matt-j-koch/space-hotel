# Wall art notes

The wall sheets in this folder are Goonstation reference art
(CC BY-NC-SA 3.0 US), added 2026-12-27 as placeholder/prototype art
only. They are NOT shippable in a commercial release; if the game
ships commercially, replace them with original art in the same
geometry (hire an artist).

Format: full-tile 47-state sheets, 256x192 (8 cols x 6 rows of
32px). Index = position in the canonical 47-mask list
[0..15, 21, 23, 29, 31, 38, 39, 46, 47, 55, 63, 74, 75, 78, 79,
95, 110, 111, 127, 137, 139, 141, 143, 157, 159, 175, 191, 203,
207, 223, 239, 255], goon bit order N=1 S=2 E=4 W=8 NE=16 SE=32
SW=64 NW=128, diagonal counts only when both adjacent cardinals
connect. Rendered by `_draw_wall_texture` / `_wall47_mask` in
`src/world/station_view.gd` (marker WALL47_MASKS).

In use:
- `wall.png` — basic wall (goon "lead-white")
- `plated_wall.png` — polished wall (goon "precursor")

Parked for later rename/implementation (not wired up):
- `supernorn-white_wall47.png`
- `shuttle-white_wall47.png`
- `panel_wall47.png`
- `wood_wall47.png` (only 16 cardinal states in source; diagonal
  slots fall back to cardinal tiles)
