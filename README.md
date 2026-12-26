# Bambu Drawer Divider

Parametric PowerShell + embedded C# generator that builds watertight, 3D-printable `.3mf` and binary `.stl` drawer divider wedges ready for **Bambu Studio**.

## Included Models

| File(s) | Drawer Top Inner Width | Non-Nub Body Width | Max Width (with Nubs) | Height (`Z`) | Thickness Taper (`Y`) |
| --- | --- | --- | --- | --- | --- |
| `wedge_part.3mf` / `.stl` | `73 mm` | `72.30 mm` | `73.52 mm` | `50.20 mm` | `10.60 → 20.70 mm` |
| `wedge_part_178mm.3mf` / `.stl` | `178 mm` (+0.80 mm snug fit) | `178.10 mm` | `179.32 mm` | `50.20 mm` | `10.60 → 20.70 mm` |

All sizes share the same mating geometry:
- `4.18°` per-side wall taper
- `R = 14.50 mm` rounded front corners
- Four full-thickness rounded side nubs (`1.30 mm` / `1.40 mm` protrusion)
- Mirrored faces with a `1.80 mm` raised U-shaped perimeter rim (`1.40 mm` recess with 45° bevel) and two chamfered horizontal ribs
- Solid interior (no hollow cavity)

## Generating Custom Widths

Requires only Windows PowerShell (uses built-in .NET `System.Drawing` and `System.IO.Compression`):

```powershell
.\generate_part.ps1 -DrawerWidthMm 120 -OutputPrefix "wedge_part_120mm"
```

Parameters:
- `-DrawerWidthMm` (default `73.0`): Target drawer top inner width in millimeters. Preserves the `0.70 mm` total clearance (`0.35 mm` per side) on the non-nub body width and extends the horizontal ribs to match.
- `-FitOffsetMm` (default `0.0`): Extra total width in millimeters (split evenly per side) to tune snap/friction fit (e.g., `-FitOffsetMm 0.8` for the `178 mm` divider).
- `-OutputPrefix` (default `"wedge_part"`): Output filename prefix for `<prefix>.3mf`, `<prefix>.stl`, and `<prefix>_preview.png`.
- `-PreviewPath` (optional): Custom path for the 4-view verification render PNG.

## Bambu Studio Print Tips

- **Orientation:** Already standing upright on the flat straight back edge (`Z = 0`) for **zero supports** and identical mirrored faces.
- **Bed adhesion:** Use a **5 mm outer brim**.
- **Plate fit (`178 mm` part):** Fits straight on **P1 / X1 / A1 / H2D** beds. On an **A1 mini**, rotate **45° diagonally** around Z.
- **Suggested settings:** `0.16 mm` or `0.20 mm` layer height, `15%` gyroid infill, `3` walls.
