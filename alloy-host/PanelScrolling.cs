using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private static int ScrollPart(DbId scroll, string name)
    {
        int p = DbAnim.PartByName(scroll, name);
        if (p < 0 || SceneDb.PartObj[p] != scroll)
            throw new InvalidDataException($"Missing scrollbar_simple part {name}.");
        return p;
    }

    private static void SetScrollClip(DbId obj, string clip, float? sample = null)
    {
        bool playing = DbAnim.GetAnimation(obj, clip, out float current, out float length) != 0;
        float time = sample ?? length;
        if (!float.IsFinite(time) || !float.IsFinite(length) || time < 0 || time > length)
            throw new InvalidDataException($"Invalid party scrollbar clip or sample {clip}/{time}.");
        if (playing && time == current) return;
        int flags = RunFlags.NoReuse | RunFlags.NoFadeIn;
        if (clip == "thumbsize")
        {
            // Only the thumb layers over the rail. Retire its old sample before
            // replacing it, or each page change would keep another add-in run.
            if (playing && DbAnim.PlayAnimation(obj, clip, 0, RunFlags.EndOnly, 0) == 0)
                throw new InvalidOperationException("CX did not release the previous thumb pose.");
            flags |= RunFlags.AddIn;
        }
        if (DbAnim.PlayAnimation(obj, clip, 0, flags, time) == 0)
            throw new InvalidDataException($"CX refused scrollbar animation {clip}.");
        DbAnim.AnimateObject(obj, 0);
    }

    private static unsafe void SetScrollOffset(DbId scroll, float offsetPixels)
    {
        Vector3 at = PanelHook(scroll, "min") - Vector3.UnitY * (offsetPixels * TextObjects.UnitPerPixel);
        if (Vector3.DistanceSquared(PanelHook(scroll, "thumb"), at) < 1e-12f) return;
        nint shell = Facade.ObjectShell(scroll);
        var position = (delegate* unmanaged<nint, nint, EVec, EQuat, int>)GobSlot(shell, 39);
        fixed (byte* thumb = "thumb\0"u8)
            if (position(shell, (nint)thumb, EVec.From(at), EQuat.Identity) == 0)
                throw new InvalidOperationException("CX refused the scrollbar thumb position.");
        DbAnim.ComposeFor(scroll);
    }

    private static (Vector3 Lo, Vector3 Hi) ThumbBounds(DbId scroll)
    {
        // Animmesh broad-phase boxes cover the entire clip. The two rigid
        // end caps delimit the current thumb, even before a GPU upload.
        int top = ScrollPart(scroll, "thumbTop"), bottom = ScrollPart(scroll, "thumbBot");
        TileBuild.Bounds(SceneDb.HitPartBMin[top], SceneDb.HitPartBMax[top],
            SceneDb.PartWorld[top], out var a, out var b);
        TileBuild.Bounds(SceneDb.HitPartBMin[bottom], SceneDb.HitPartBMax[bottom],
            SceneDb.PartWorld[bottom], out var c, out var d);
        return (Vector3.Min(a, c), Vector3.Max(b, d));
    }

    private static Vector4 DocumentMetrics(TextDoc doc, int step, int viewport)
    {
        float top = doc.SubLineScroll;
        for (int i = 0; i < doc.TopLine && i < doc.LineCount; ++i) top += doc.Lines[i].Height;
        const float unit = TextObjects.UnitPerPixel;
        return new(doc.TotalHeight / unit, top / unit, step, viewport);
    }

    private static Vector4 ScrollDocument(DbId label, TextDoc doc, int requestedTop, int step, int viewport)
    {
        if (requestedTop < 0) throw new ArgumentOutOfRangeException(nameof(requestedTop));
        int end = Math.Max(0, (int)MathF.Round(doc.TotalHeight / TextObjects.UnitPerPixel) - viewport);
        TextSlots.ScrollToPixel(label, viewport == 0 ? 0 : Math.Min(requestedTop, end));
        TextObjects.ShowAsManyLines(doc);
        return DocumentMetrics(doc, step, viewport);
    }
}