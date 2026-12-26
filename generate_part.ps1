param(
    [double]$DrawerWidthMm = 73.0,
    [double]$FitOffsetMm = 0.0,
    [string]$OutputPrefix = "wedge_part",
    [string]$PreviewPath = ""
)

$ErrorActionPreference = 'Stop'

$outDir = Split-Path -Parent $MyInvocation.MyCommand.Path
if (-not $outDir) { $outDir = (Get-Location).Path }
New-Item -ItemType Directory -Force -Path $outDir | Out-Null

$stlPath = Join-Path $outDir "$OutputPrefix.stl"
$threemfPath = Join-Path $outDir "$OutputPrefix.3mf"
if (-not $PreviewPath) {
    $PreviewPath = Join-Path $outDir "${OutputPrefix}_preview.png"
}

$code = @"
using System;
using System.Collections.Generic;
using System.Drawing;
using System.Drawing.Drawing2D;
using System.Drawing.Imaging;
using System.Globalization;
using System.IO;
using System.IO.Compression;
using System.Runtime.InteropServices;
using System.Text;

public struct Vec3 {
    public double X, Y, Z;
    public Vec3(double x, double y, double z) { X = x; Y = y; Z = z; }
    public static Vec3 operator +(Vec3 a, Vec3 b) { return new Vec3(a.X + b.X, a.Y + b.Y, a.Z + b.Z); }
    public static Vec3 operator -(Vec3 a, Vec3 b) { return new Vec3(a.X - b.X, a.Y - b.Y, a.Z - b.Z); }
    public static Vec3 operator *(Vec3 a, double s) { return new Vec3(a.X * s, a.Y * s, a.Z * s); }
    public static double Dot(Vec3 a, Vec3 b) { return a.X * b.X + a.Y * b.Y + a.Z * b.Z; }
    public static Vec3 Cross(Vec3 a, Vec3 b) {
        return new Vec3(
            a.Y * b.Z - a.Z * b.Y,
            a.Z * b.X - a.X * b.Z,
            a.X * b.Y - a.Y * b.X
        );
    }
    public double Len() { return Math.Sqrt(X * X + Y * Y + Z * Z); }
    public Vec3 Norm() {
        double l = Len();
        return l > 1e-12 ? new Vec3(X / l, Y / l, Z / l) : new Vec3(0, 1, 0);
    }
}

public class WedgeGenerator {
    const double BaseDrawerWidth = 73.00;
    const double BaseHw0 = 36.15;
    const double BaseRibHalfLen = 19.50;

    const double L = 50.20;
    const double slope = 0.073;
    static readonly double alpha = Math.Atan(slope);
    static readonly double cosA = Math.Cos(alpha);
    static readonly double sinA = Math.Sin(alpha);
    static readonly double tanA = Math.Tan(alpha);

    const double R = 14.50;
    static readonly double u_c = L - R;
    static readonly double u_t = u_c + R * sinA;

    const double T0 = 10.60;
    const double TL = 20.70;

    const double rimFlat = 1.80;
    const double rimBevel = 1.40;
    const double rimDepth = 1.40;

    const double rib1U = 11.20;
    const double rib2U = 29.80;
    const double ribHalfW = 1.60;
    const double ribH = 1.10;
    const double ribBevel = 1.10;

    readonly double drawerWidth;
    readonly double fitOffset;
    readonly double hw0;
    readonly double x_c;
    readonly double ribHalfLen;

    public WedgeGenerator(double drawerWidthMm, double fitOffsetMm = 0.0) {
        drawerWidth = drawerWidthMm;
        fitOffset = fitOffsetMm;
        double widthDelta = (drawerWidthMm - BaseDrawerWidth) + fitOffsetMm;
        hw0 = BaseHw0 + widthDelta * 0.5;
        x_c = hw0 - slope * u_c - R * Math.Sqrt(1.0 + slope * slope);
        ribHalfLen = BaseRibHalfLen + widthDelta * 0.5;
        if (x_c <= 0.0) throw new Exception("DrawerWidthMm too narrow for R=14.50 corner radius.");
        if (ribHalfLen <= 0.0) throw new Exception("DrawerWidthMm too narrow for horizontal ribs.");
    }

    static double Clamp(double v, double lo, double hi) {
        if (v < lo) return lo;
        if (v > hi) return hi;
        return v;
    }

    double HwWall(double u) {
        return hw0 - slope * u;
    }

    double HwBase(double u) {
        if (u <= u_t) return HwWall(u);
        double du = u - u_c;
        double rem = R * R - du * du;
        if (rem < 0.0) rem = 0.0;
        return x_c + Math.Sqrt(rem);
    }

    static double Bump(double u, double center, double halfSpan, double height) {
        double t = (u - center) / halfSpan;
        if (Math.Abs(t) >= 1.0) return 0.0;
        return height * Math.Sqrt(1.0 - t * t);
    }

    double HwTotal(double u) {
        return HwBase(u)
            + Bump(u, 9.55, 2.15, 1.30)
            + Bump(u, 28.35, 2.35, 1.40);
    }

    static double HOuter(double u) {
        double T = T0 + (TL - T0) * (u / L);
        return T * 0.5;
    }

    double RimOffset(double x, double u) {
        double ax = Math.Abs(x);
        double dx = ax - x_c;
        double dz = u - u_c;
        double dRim;
        if (dx >= 0.0 && dz >= dx * tanA) {
            dRim = R - Math.Sqrt(dx * dx + dz * dz);
        } else if (ax < x_c && u > u_c) {
            dRim = L - u;
        } else {
            dRim = (HwWall(u) - ax) * cosA;
        }

        if (dRim <= rimFlat) return 0.0;
        if (dRim < rimFlat + rimBevel) return -rimDepth * (dRim - rimFlat) / rimBevel;
        return -rimDepth;
    }

    double RibHeight(double x, double u, double ribU) {
        double tz = Clamp((ribHalfW - Math.Abs(u - ribU)) / ribBevel, 0.0, 1.0);
        double tx = Clamp((ribHalfLen - Math.Abs(x)) / ribBevel, 0.0, 1.0);
        return ribH * Math.Min(tz, tx);
    }

    double HSurface(double x, double u) {
        double r = Math.Max(RibHeight(x, u, rib1U), RibHeight(x, u, rib2U));
        return HOuter(u) + RimOffset(x, u) + r;
    }

    static List<double> BuildUGrid() {
        var us = new List<double>();
        double cur = 0.0;
        while (cur < u_t - 1e-6) {
            us.Add(cur);
            bool dense =
                (cur >= 6.9 && cur <= 12.2) ||
                (cur >= 25.5 && cur <= 31.2) ||
                (cur >= 9.1 && cur <= 13.3) ||
                (cur >= 27.7 && cur <= 31.9);
            double step = dense ? 0.18 : 0.40;
            cur += step;
            if (cur > u_t) break;
        }
        us.Add(u_t);

        int nArc = 48;
        for (int k = 1; k <= nArc; k++) {
            double theta = alpha + (Math.PI * 0.5 - alpha) * ((double)k / nArc);
            double u = u_c + R * Math.Sin(theta);
            if (k == nArc) u = L;
            us.Add(u);
        }

        var clean = new List<double>();
        foreach (double u in us) {
            if (clean.Count == 0 || (u - clean[clean.Count - 1]) > 1e-5) {
                clean.Add(u);
            }
        }
        return clean;
    }

    List<double> BuildSGrid() {
        double sRibLo = Clamp((ribHalfLen - 2.5) / hw0, 0.0, 1.0);
        double sRibHi = Clamp((ribHalfLen + 2.5) / (hw0 - slope * rib2U), 0.0, 0.94);
        double sRimLo = Clamp(1.0 - 5.5 / hw0, 0.0, 1.0);

        double coarseStep = Math.Min(0.03, 2.4 / hw0);
        double ribStep = Math.Min(0.012, 0.38 / hw0);
        double rimStep = Math.Min(0.012, 0.32 / hw0);

        var pos = new List<double>();
        double cur = 0.0;
        while (cur < 1.0 - 1e-6) {
            pos.Add(cur);
            double step = coarseStep;
            if (cur >= sRimLo) {
                step = rimStep;
            } else if (cur >= sRibLo && cur <= sRibHi) {
                step = ribStep;
            }
            cur += step;
            if (cur > 1.0) break;
        }
        pos.Add(1.0);

        var sList = new List<double>(pos.Count * 2 - 1);
        for (int i = pos.Count - 1; i >= 1; i--) {
            sList.Add(-pos[i]);
        }
        for (int i = 0; i < pos.Count; i++) {
            sList.Add(pos[i]);
        }

        var clean = new List<double>();
        foreach (double s in sList) {
            if (clean.Count == 0 || (s - clean[clean.Count - 1]) > 1e-5) {
                clean.Add(s);
            }
        }
        return clean;
    }

    public static void Generate(double drawerWidthMm, string stlPath, string threemfPath, string previewPath, double fitOffsetMm = 0.0) {
        var gen = new WedgeGenerator(drawerWidthMm, fitOffsetMm);
        gen.Run(stlPath, threemfPath, previewPath);
    }

    void Run(string stlPath, string threemfPath, string previewPath) {
        Console.WriteLine(string.Format(CultureInfo.InvariantCulture,
            "Params: drawerWidth={0:F3}, fitOffset={1:F3}, bodyWidth0={2:F3}, ribLen={3:F3}, L={4:F3}, x_c={5:F3}, u_c={6:F3}, u_t={7:F3}, front_flat_W={8:F3}, alpha={9:F3} deg",
            drawerWidth, fitOffset, 2.0 * hw0, 2.0 * ribHalfLen, L, x_c, u_c, u_t, 2.0 * x_c, alpha * 180.0 / Math.PI));

        var uList = BuildUGrid();
        var sList = BuildSGrid();
        int Nu = uList.Count - 1;
        int Nx = sList.Count - 1;
        int cols = Nx + 1;
        int halfVerts = (Nu + 1) * cols;

        var verts = new Vec3[halfVerts * 2];
        for (int i = 0; i <= Nu; i++) {
            double u = uList[i];
            double hw = HwTotal(u);
            for (int j = 0; j <= Nx; j++) {
                double s = sList[j];
                double x = s * hw;
                double h = HSurface(x, u);
                int topIdx = i * cols + j;
                int botIdx = halfVerts + topIdx;
                verts[topIdx] = new Vec3(x, h, u);
                verts[botIdx] = new Vec3(x, -h, u);
            }
        }

        var tris = new List<int[]>(Nu * Nx * 4 + Nx * 4 + Nu * 4);

        // Top (+Y) and Bottom (-Y) surfaces
        for (int i = 0; i < Nu; i++) {
            for (int j = 0; j < Nx; j++) {
                int t00 = i * cols + j;
                int t10 = (i + 1) * cols + j;
                int t11 = (i + 1) * cols + (j + 1);
                int t01 = i * cols + (j + 1);

                tris.Add(new int[] { t00, t10, t11 });
                tris.Add(new int[] { t00, t11, t01 });

                int b00 = halfVerts + t00;
                int b10 = halfVerts + t10;
                int b11 = halfVerts + t11;
                int b01 = halfVerts + t01;

                tris.Add(new int[] { b00, b11, b10 });
                tris.Add(new int[] { b00, b01, b11 });
            }
        }

        // Back wall (i = 0, -Z) and Front wall (i = Nu, +Z)
        for (int j = 0; j < Nx; j++) {
            int t0 = j;
            int t1 = j + 1;
            int b0 = halfVerts + t0;
            int b1 = halfVerts + t1;
            tris.Add(new int[] { t0, t1, b1 });
            tris.Add(new int[] { t0, b1, b0 });

            int ft0 = Nu * cols + j;
            int ft1 = Nu * cols + j + 1;
            int fb0 = halfVerts + ft0;
            int fb1 = halfVerts + ft1;
            tris.Add(new int[] { ft0, fb1, ft1 });
            tris.Add(new int[] { ft0, fb0, fb1 });
        }

        // Left side wall (j = 0, -X) and Right side wall (j = Nx, +X)
        for (int i = 0; i < Nu; i++) {
            int lt0 = i * cols;
            int lt1 = (i + 1) * cols;
            int lb0 = halfVerts + lt0;
            int lb1 = halfVerts + lt1;
            tris.Add(new int[] { lt0, lb0, lb1 });
            tris.Add(new int[] { lt0, lb1, lt1 });

            int rt0 = i * cols + Nx;
            int rt1 = (i + 1) * cols + Nx;
            int rb0 = halfVerts + rt0;
            int rb1 = halfVerts + rt1;
            tris.Add(new int[] { rt0, rb1, rb0 });
            tris.Add(new int[] { rt0, rt1, rb1 });
        }

        double minX = double.MaxValue, maxX = double.MinValue;
        double minY = double.MaxValue, maxY = double.MinValue;
        double minZ = double.MaxValue, maxZ = double.MinValue;
        foreach (var v in verts) {
            if (double.IsNaN(v.X) || double.IsNaN(v.Y) || double.IsNaN(v.Z))
                throw new Exception("NaN vertex detected!");
            if (v.X < minX) minX = v.X; if (v.X > maxX) maxX = v.X;
            if (v.Y < minY) minY = v.Y; if (v.Y > maxY) maxY = v.Y;
            if (v.Z < minZ) minZ = v.Z; if (v.Z > maxZ) maxZ = v.Z;
        }

        var edgeCounts = new Dictionary<long, int>(tris.Count * 2);
        double signedVol = 0.0;
        int degCount = 0;
        long vCount = verts.Length;

        foreach (var t in tris) {
            int a = t[0], b = t[1], c = t[2];
            Vec3 va = verts[a], vb = verts[b], vc = verts[c];
            Vec3 cr = Vec3.Cross(vb - va, vc - va);
            if (cr.Len() < 1e-10) degCount++;
            signedVol += Vec3.Dot(va, Vec3.Cross(vb, vc)) / 6.0;

            long e1 = ((long)a << 32) | (uint)b;
            long e2 = ((long)b << 32) | (uint)c;
            long e3 = ((long)c << 32) | (uint)a;
            int val;
            edgeCounts[e1] = edgeCounts.TryGetValue(e1, out val) ? val + 1 : 1;
            edgeCounts[e2] = edgeCounts.TryGetValue(e2, out val) ? val + 1 : 1;
            edgeCounts[e3] = edgeCounts.TryGetValue(e3, out val) ? val + 1 : 1;
        }

        int boundaryEdges = 0;
        int nonManifoldEdges = 0;
        foreach (var kv in edgeCounts) {
            if (kv.Value != 1) nonManifoldEdges++;
            int a = (int)(kv.Key >> 32);
            int b = (int)(kv.Key & 0xFFFFFFFF);
            long twin = ((long)b << 32) | (uint)a;
            int tc;
            if (!edgeCounts.TryGetValue(twin, out tc) || tc != 1) boundaryEdges++;
        }

        Console.WriteLine(string.Format(CultureInfo.InvariantCulture,
            "Mesh: Nu={0}, Nx={1}, vertices={2}, triangles={3}", Nu, Nx, vCount, tris.Count));
        Console.WriteLine(string.Format(CultureInfo.InvariantCulture,
            "BBox X=[{0:F3}, {1:F3}] ({2:F3} mm), Y=[{3:F3}, {4:F3}] ({5:F3} mm), Z=[{6:F3}, {7:F3}] ({8:F3} mm)",
            minX, maxX, maxX - minX, minY, maxY, maxY - minY, minZ, maxZ, maxZ - minZ));
        Console.WriteLine(string.Format(CultureInfo.InvariantCulture,
            "Signed volume = {0:F2} mm^3 ({1:F2} cm^3), degenerate={2}, boundaryEdges={3}, nonManifoldEdges={4}",
            signedVol, signedVol / 1000.0, degCount, boundaryEdges, nonManifoldEdges));

        if (signedVol <= 0.0) throw new Exception("Mesh winding is inverted (negative volume)!");
        if (boundaryEdges != 0) throw new Exception("Mesh has boundary edges: " + boundaryEdges);
        if (nonManifoldEdges != 0) throw new Exception("Mesh has non-manifold edges: " + nonManifoldEdges);
        if (degCount != 0) throw new Exception("Mesh has degenerate triangles: " + degCount);

        WriteBinaryStl(stlPath, verts, tris);
        Write3mf(threemfPath, verts, tris);
        RenderPreview(previewPath, verts, tris, minX, maxX, minY, maxY, minZ, maxZ);
    }

    void WriteBinaryStl(string path, Vec3[] verts, List<int[]> tris) {
        using (var fs = new FileStream(path, FileMode.Create, FileAccess.Write))
        using (var bw = new BinaryWriter(fs)) {
            byte[] header = new byte[80];
            string label = string.Format(CultureInfo.InvariantCulture,
                "Solid Wedge Part ({0:0.##}mm drawer) - Bambu Studio (mm)", drawerWidth);
            byte[] title = Encoding.ASCII.GetBytes(label);
            Array.Copy(title, header, Math.Min(title.Length, 80));
            bw.Write(header);
            bw.Write((uint)tris.Count);
            foreach (var t in tris) {
                Vec3 va = verts[t[0]], vb = verts[t[1]], vc = verts[t[2]];
                Vec3 n = Vec3.Cross(vb - va, vc - va).Norm();
                bw.Write((float)n.X); bw.Write((float)n.Y); bw.Write((float)n.Z);
                bw.Write((float)va.X); bw.Write((float)va.Y); bw.Write((float)va.Z);
                bw.Write((float)vb.X); bw.Write((float)vb.Y); bw.Write((float)vb.Z);
                bw.Write((float)vc.X); bw.Write((float)vc.Y); bw.Write((float)vc.Z);
                bw.Write((ushort)0);
            }
        }
        Console.WriteLine("Wrote STL: " + path + " (" + new FileInfo(path).Length + " bytes)");
    }

    void Write3mf(string path, Vec3[] verts, List<int[]> tris) {
        var utf8NoBom = new UTF8Encoding(false);
        var inv = CultureInfo.InvariantCulture;

        string contentTypes =
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" +
            "<Types xmlns=\"http://schemas.openxmlformats.org/package/2006/content-types\">\n" +
            "  <Default Extension=\"rels\" ContentType=\"application/vnd.openxmlformats-package.relationships+xml\"/>\n" +
            "  <Default Extension=\"model\" ContentType=\"application/vnd.ms-package.3dmanufacturing-3dmodel+xml\"/>\n" +
            "</Types>\n";

        string rels =
            "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n" +
            "<Relationships xmlns=\"http://schemas.openxmlformats.org/package/2006/relationships\">\n" +
            "  <Relationship Target=\"/3D/3dmodel.model\" Id=\"rel0\" Type=\"http://schemas.microsoft.com/3dmanufacturing/2013/01/3dmodel\"/>\n" +
            "</Relationships>\n";

        string title = string.Format(inv, "Wedge Part ({0:0.##}mm)", drawerWidth);
        string objName = string.Format(inv, "WedgePart_{0:0.##}mm", drawerWidth);

        var sb = new StringBuilder(verts.Length * 42 + tris.Count * 38 + 1024);
        sb.Append("<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n");
        sb.Append("<model unit=\"millimeter\" xml:lang=\"en-US\" xmlns=\"http://schemas.microsoft.com/3dmanufacturing/core/2015/02\">\n");
        sb.Append("  <metadata name=\"Title\">").Append(title).Append("</metadata>\n");
        sb.Append("  <metadata name=\"Application\">Parametric C# Mesh Generator</metadata>\n");
        sb.Append("  <resources>\n");
        sb.Append("    <object id=\"1\" name=\"").Append(objName).Append("\" type=\"model\">\n");
        sb.Append("      <mesh>\n");
        sb.Append("        <vertices>\n");
        for (int i = 0; i < verts.Length; i++) {
            Vec3 v = verts[i];
            sb.Append("          <vertex x=\"").Append(v.X.ToString("F4", inv))
              .Append("\" y=\"").Append(v.Y.ToString("F4", inv))
              .Append("\" z=\"").Append(v.Z.ToString("F4", inv))
              .Append("\"/>\n");
        }
        sb.Append("        </vertices>\n");
        sb.Append("        <triangles>\n");
        for (int i = 0; i < tris.Count; i++) {
            int[] t = tris[i];
            sb.Append("          <triangle v1=\"").Append(t[0])
              .Append("\" v2=\"").Append(t[1])
              .Append("\" v3=\"").Append(t[2])
              .Append("\"/>\n");
        }
        sb.Append("        </triangles>\n");
        sb.Append("      </mesh>\n");
        sb.Append("    </object>\n");
        sb.Append("  </resources>\n");
        sb.Append("  <build>\n");
        sb.Append("    <item objectid=\"1\"/>\n");
        sb.Append("  </build>\n");
        sb.Append("</model>\n");

        if (File.Exists(path)) File.Delete(path);
        using (var fs = new FileStream(path, FileMode.Create, FileAccess.Write))
        using (var zip = new ZipArchive(fs, ZipArchiveMode.Create)) {
            AddZipText(zip, "[Content_Types].xml", contentTypes, utf8NoBom);
            AddZipText(zip, "_rels/.rels", rels, utf8NoBom);
            AddZipText(zip, "3D/3dmodel.model", sb.ToString(), utf8NoBom);
        }
        Console.WriteLine("Wrote 3MF: " + path + " (" + new FileInfo(path).Length + " bytes)");
    }

    static void AddZipText(ZipArchive zip, string entryName, string content, Encoding enc) {
        var entry = zip.CreateEntry(entryName, CompressionLevel.Optimal);
        using (var s = entry.Open()) {
            byte[] data = enc.GetBytes(content);
            s.Write(data, 0, data.Length);
        }
    }

    static void RenderView(
        int[] pixels, double[] zbuf, int canvasW, int vx, int vy, int vw, int vh,
        Vec3[] verts, List<int[]> tris,
        Vec3 camPos, Vec3 target, Vec3 upHint, double orthoScale, Vec3 lightDir, bool persp, double fovDist
    ) {
        Vec3 forward = (target - camPos).Norm();
        Vec3 right = Vec3.Cross(forward, upHint).Norm();
        Vec3 up = Vec3.Cross(right, forward).Norm();
        Vec3 lDir = lightDir.Norm();

        double cx = vx + vw * 0.5;
        double cy = vy + vh * 0.5 + 18.0; // shift down slightly for panel title

        var sx = new double[verts.Length];
        var sy = new double[verts.Length];
        var sz = new double[verts.Length];
        double camDist = (camPos - target).Len();
        for (int i = 0; i < verts.Length; i++) {
            Vec3 d = verts[i] - target;
            double x = Vec3.Dot(d, right);
            double y = Vec3.Dot(d, up);
            double z = Vec3.Dot(d, forward);
            if (persp) {
                double dist = camDist + z;
                if (dist < 1.0) dist = 1.0;
                double k = fovDist / dist;
                sx[i] = cx + x * k * orthoScale;
                sy[i] = cy - y * k * orthoScale;
                sz[i] = z;
            } else {
                sx[i] = cx + x * orthoScale;
                sy[i] = cy - y * orthoScale;
                sz[i] = z;
            }
        }

        int bgColor = unchecked((int)0xFF1F242B);
        for (int py = vy; py < vy + vh; py++) {
            int row = py * canvasW;
            for (int px = vx; px < vx + vw; px++) {
                pixels[row + px] = bgColor;
                zbuf[row + px] = double.MaxValue;
            }
        }

        foreach (var t in tris) {
            int i0 = t[0], i1 = t[1], i2 = t[2];
            Vec3 n = Vec3.Cross(verts[i1] - verts[i0], verts[i2] - verts[i0]).Norm();
            if (Vec3.Dot(n, forward) > 0.05) continue;

            double ndl = Math.Max(0.0, Vec3.Dot(n, lDir));
            Vec3 viewDir = (forward * -1.0);
            Vec3 halfV = (lDir + viewDir).Norm();
            double spec = Math.Pow(Math.Max(0.0, Vec3.Dot(n, halfV)), 28.0);
            double shade = 0.28 + 0.62 * ndl + 0.16 * spec;
            int cr = (int)Clamp(165.0 * shade + 12.0 * spec * 10.0, 20, 245);
            int cg = (int)Clamp(182.0 * shade + 12.0 * spec * 10.0, 20, 248);
            int cb = (int)Clamp(202.0 * shade + 10.0 * spec * 10.0, 25, 252);
            int col = unchecked((int)0xFF000000) | (cr << 16) | (cg << 8) | cb;

            double x0 = sx[i0], y0 = sy[i0], z0 = sz[i0];
            double x1 = sx[i1], y1 = sy[i1], z1 = sz[i1];
            double x2 = sx[i2], y2 = sy[i2], z2 = sz[i2];

            double area = (x1 - x0) * (y2 - y0) - (x2 - x0) * (y1 - y0);
            if (Math.Abs(area) < 1e-6) continue;
            double invA = 1.0 / area;

            int minPX = Math.Max(vx, (int)Math.Floor(Math.Min(x0, Math.Min(x1, x2))));
            int maxPX = Math.Min(vx + vw - 1, (int)Math.Ceiling(Math.Max(x0, Math.Max(x1, x2))));
            int minPY = Math.Max(vy, (int)Math.Floor(Math.Min(y0, Math.Min(y1, y2))));
            int maxPY = Math.Min(vy + vh - 1, (int)Math.Ceiling(Math.Max(y0, Math.Max(y1, y2))));

            for (int py = minPY; py <= maxPY; py++) {
                double pcy = py + 0.5;
                int row = py * canvasW;
                for (int px = minPX; px <= maxPX; px++) {
                    double pcx = px + 0.5;
                    double w0 = ((x1 - pcx) * (y2 - pcy) - (x2 - pcx) * (y1 - pcy)) * invA;
                    double w1 = ((x2 - pcx) * (y0 - pcy) - (x0 - pcx) * (y2 - pcy)) * invA;
                    double w2 = 1.0 - w0 - w1;
                    if (w0 >= -1e-4 && w1 >= -1e-4 && w2 >= -1e-4) {
                        double z = w0 * z0 + w1 * z1 + w2 * z2;
                        if (z < zbuf[row + px]) {
                            zbuf[row + px] = z;
                            pixels[row + px] = col;
                        }
                    }
                }
            }
        }
    }

    void RenderPreview(string path, Vec3[] verts, List<int[]> tris,
        double minX, double maxX, double minY, double maxY, double minZ, double maxZ) {
        int W = 1200, H = 900;
        int pw = W / 2, ph = H / 2;
        var pixels = new int[W * H];
        var zbuf = new double[W * H];

        double spanX = maxX - minX;
        double spanY = maxY - minY;
        double spanZ = maxZ - minZ;
        double maxSpan = Math.Max(spanX, Math.Max(spanY, spanZ));
        Vec3 center = new Vec3((minX + maxX) * 0.5, (minY + maxY) * 0.5, (minZ + maxZ) * 0.5);

        double scaleFlat = Math.Min(500.0 / spanX, 300.0 / spanZ);
        double scaleSide = Math.Min(440.0 / spanY, 300.0 / spanZ);
        double scaleBack = Math.Min(500.0 / spanX, 270.0 / spanY);

        double camDist = Math.Max(180.0, maxSpan * 1.55);
        Vec3 isoDir = new Vec3(0.65, 0.78, -0.58).Norm();
        double scaleIso = Math.Min(440.0 / maxSpan, 290.0 / Math.Max(spanZ, spanY * 1.6)) * 1.05;

        // Top-left: Flat face view (+Y looking down at XZ)
        RenderView(pixels, zbuf, W, 0, 0, pw, ph, verts, tris,
            center + new Vec3(0, camDist, 0), center, new Vec3(0, 0, 1),
            scaleFlat, new Vec3(0.35, 0.85, 0.45), false, camDist);

        // Top-right: Side profile (+X looking at YZ)
        RenderView(pixels, zbuf, W, pw, 0, pw, ph, verts, tris,
            center + new Vec3(camDist, 0, 0), center, new Vec3(0, 0, 1),
            scaleSide, new Vec3(0.85, 0.40, 0.45), false, camDist);

        // Bottom-left: Back closed end (-Z looking at XY)
        RenderView(pixels, zbuf, W, 0, ph, pw, ph, verts, tris,
            center + new Vec3(0, 0, -camDist), center, new Vec3(0, 1, 0),
            scaleBack, new Vec3(0.35, 0.55, -0.80), false, camDist);

        // Bottom-right: Shaded 3D isometric perspective
        RenderView(pixels, zbuf, W, pw, ph, pw, ph, verts, tris,
            center + isoDir * camDist, center, new Vec3(0, 0, 1),
            scaleIso, new Vec3(0.45, 0.80, -0.35), true, camDist * 0.95);

        using (var bmp = new Bitmap(W, H, PixelFormat.Format32bppArgb)) {
            var data = bmp.LockBits(new Rectangle(0, 0, W, H), ImageLockMode.WriteOnly, PixelFormat.Format32bppArgb);
            Marshal.Copy(pixels, 0, data.Scan0, pixels.Length);
            bmp.UnlockBits(data);

            using (var g = Graphics.FromImage(bmp)) {
                g.SmoothingMode = SmoothingMode.AntiAlias;
                var borderPen = new Pen(Color.FromArgb(80, 92, 108), 2);
                g.DrawLine(borderPen, pw, 0, pw, H);
                g.DrawLine(borderPen, 0, ph, W, ph);

                var font = new Font("Segoe UI", 13, FontStyle.Bold);
                var subFont = new Font("Segoe UI", 10, FontStyle.Regular);
                var brush = Brushes.White;
                var subBrush = new SolidBrush(Color.FromArgb(190, 205, 222));

                g.DrawString("Flat Face (+Y View)", font, brush, 16, 12);
                g.DrawString(string.Format(CultureInfo.InvariantCulture, "Width {0:F2} mm (nubs) / {1:F2} mm (body) x Length {2:F1} mm", spanX, 2.0 * hw0, spanZ), subFont, subBrush, 16, 36);

                g.DrawString("Side Profile (+X View)", font, brush, pw + 16, 12);
                g.DrawString(string.Format(CultureInfo.InvariantCulture, "Taper {0:F1} -> {1:F1} mm | Nubs & Rim (unchanged)", T0, TL), subFont, subBrush, pw + 16, 36);

                g.DrawString("Back Closed End (-Z View)", font, brush, 16, ph + 12);
                g.DrawString("Build plate contact face (I-profile)", subFont, subBrush, 16, ph + 36);

                g.DrawString("3D Isometric View", font, brush, pw + 16, ph + 12);
                string isoSubtitle = Math.Abs(fitOffset) > 1e-6
                    ? string.Format(CultureInfo.InvariantCulture, "Solid manifold mesh ({0:0.##} mm drawer, {1:+0.00;-0.00} mm fit)", drawerWidth, fitOffset)
                    : string.Format(CultureInfo.InvariantCulture, "Solid manifold mesh ({0:0.##} mm drawer section)", drawerWidth);
                g.DrawString(isoSubtitle, subFont, subBrush, pw + 16, ph + 36);
            }

            bmp.Save(path, ImageFormat.Png);
        }
        Console.WriteLine("Wrote preview: " + path);
    }
}
"@

Add-Type -ReferencedAssemblies System.Drawing, System.IO.Compression, System.IO.Compression.FileSystem -TypeDefinition $code
[WedgeGenerator]::Generate($DrawerWidthMm, $stlPath, $threemfPath, $PreviewPath, $FitOffsetMm)
