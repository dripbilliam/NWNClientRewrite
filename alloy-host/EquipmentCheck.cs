using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Graphics.Rhi;
using CX.Rhi;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int CheckEquipment(long id, int turn)
    {
        try
        {
            RequireOwner();
            if (_ui != 0 || _window != null || _area is not { Ready: true } area)
                throw new InvalidOperationException("Expected an offscreen equipment check.");
            area.CheckEquipment(_vk!, checked((uint)id), turn);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // Inspect the current grafts through the actual placement and draw records.
    // No model, recipe or texture ownership is added by the check.
    internal void CheckEquipment(VkBackend vk, uint id, int turn)
    {
        var actor = BodyOf(id);
        if (!actor.Posed || actor.Pieces.Count != 4) throw new InvalidDataException("Incomplete equipment.");
        string expected = (turn & 1) == 0 ? "wswls" : "wspsc";
        int hand = DbAnim.PartByName(actor.Root, "rhand");
        if (hand < 0) throw new InvalidDataException("No right hand on the wearer.");
        Vector3 lo = new(float.PositiveInfinity), hi = new(float.NegativeInfinity);
        for (int i = 1; i < actor.Pieces.Count; i++)
        {
            int o = actor.Pieces[i].Index;
            if (SceneDb.ObjAttachTo[o] != actor.Root || SceneDb.ObjAttachPart[o] != hand ||
                SceneDb.ObjModel[o]?.Name != $"{expected}_{"bmt"[i - 1]}_011")
                throw new InvalidDataException($"Stale or misplaced equipped part {i} on turn {turn}.");
            int first = SceneDb.ObjPartFirst[o], end = first + SceneDb.ObjPartCount[o];
            for (int p = first; p < end; ++p)
            {
                if (SceneDb.PartMeshDef[p] is not { Render: true } mesh) continue;
                foreach (uint index in mesh.Indices)
                {
                    var point = Vector3.Transform(mesh.Positions[index], SceneDb.PartWorld[p]);
                    lo = Vector3.Min(lo, point);
                    hi = Vector3.Max(hi, point);
                }
            }
        }
        float size = (hi - lo).Length();
        if (!float.IsFinite(size) || size < .01f) throw new InvalidDataException("Empty equipment bounds.");
        var focus = (lo + hi) * .5f;
        var direction = Vector3.Normalize(new Vector3(.5f, -1, .25f));
        var camera = Quaternion.CreateFromRotationMatrix(Matrix4x4.CreateWorld(Vector3.Zero, -direction, Vector3.UnitZ));
        SceneDb.SceneFocus[Scene.Index] = focus;
        SetFog(Vector3.Zero, 0, 40, 60, .01f, 80);
        PresentTarget.Ensure(640, 360);
        var pixels = TilePixelCheck.ReadFrame(this, vk, focus + direction * size * 1.4f, camera, 45);
        if (ActorParts < 6 || vk.Presents != 0 || vk.Faults != 0)
            throw new InvalidOperationException($"Expected six equipped draws, got {ActorParts} resident parts.");
        if (turn < 2)
            File.WriteAllBytes(Path.Combine(Path.GetDirectoryName(typeof(LiveArea).Assembly.Location)!,
                                           "host-data", expected + ".bgra"), pixels);
    }
}
