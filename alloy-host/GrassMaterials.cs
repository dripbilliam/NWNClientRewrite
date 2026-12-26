using System.Numerics;
using System.Text;
using CX.Alloy.Db;
using CX.Engine;
using CX.Framework;

namespace CX.Alloy;

internal static unsafe partial class GrassField
{
    // Original material records for the active world. Only CX enrolls
    // walkmesh parts and resolves grass textures during its passes.
    private static DbId _hostScene;
    private static readonly byte[] Records = GC.AllocateArray<byte>(
        MaxGrassMaterials * EngineLayout.GrassInfoStride, pinned: true);
    private static readonly float[] Distances = GC.AllocateArray<float>(2, pinned: true);
    private static readonly byte[] Enabled = GC.AllocateArray<byte>(1, pinned: true);
    private static int _hostMaterials, _hostDraws;

    internal static void HostBegin(DbId scene)
    {
        if (!_hostScene.IsNull || _standalone != null ||
            !SceneDb.Scenes.Valid(scene) || !SceneDb.SceneIsWorld[scene.Index])
            throw new InvalidOperationException("Alloy grass requires a single live world.");
        _hostScene = scene;
        // Supply the stock game's base distances when CX's range is Auto.
        // Never replace the user's grass preset on entry or travel.
        Distances[0] = 900f;
        Distances[1] = 225f;
        Enabled[0] = 1;
    }

    private static CAurGrassInfo HostRecord(int index)
    {
        fixed (byte* p = Records) return new CAurGrassInfo((nint)p)[index];
    }

    internal static void HostMaterial(int index, string name, float density, float height,
        Vector3 ambient, Vector3 diffuse, Vector4 weights)
    {
        if (_hostScene.IsNull || _standalone != null || (uint)index >= MaxGrassMaterials ||
            string.IsNullOrWhiteSpace(name) || name.Length > 31 || name.Any(c => c is < ' ' or > '~') ||
            !float.IsFinite(density) || density < 0 || !float.IsFinite(height) || height < 0 ||
            !float.IsFinite(ambient.LengthSquared()) || !float.IsFinite(diffuse.LengthSquared()) ||
            !float.IsFinite(weights.LengthSquared()) || Vector4.Min(weights, Vector4.Zero) != Vector4.Zero)
            throw new InvalidDataException($"Invalid grass material {index} ({name}).");
        var info = HostRecord(index);
        if (info.InUse != 0) throw new InvalidDataException($"Duplicate grass material {index}.");
        WriteGrass(info, name, density, height, ambient, diffuse, weights);
        ++_hostMaterials;
    }

    private static void WriteGrass(CAurGrassInfo info, string name, float density, float height,
        Vector3 ambient, Vector3 diffuse, Vector4 weights)
    {
        Span<byte> field = new((void*)(info.Ptr + EngineLayout.GrassInfoName), 32);
        field.Clear();
        Encoding.ASCII.GetBytes(name, field);
        info.Density = density;
        info.Height = height;
        info.Ambient = ambient;
        info.Diffuse = diffuse;
        weights.CopyTo(info.Prob);
        info.InUse = 1;
    }

    internal static void HostSeal(DbId scene)
    {
        if (_hostScene != scene || Distances[0] <= 0)
            throw new InvalidOperationException("Invalid area or missing grass settings.");
        // Replacing a tile can complete the same grid again. Its materials still belong to this scene.
        if (_standalone?.Scene == scene) return;
        fixed (byte* enabled = Enabled)
        fixed (float* distances = Distances)
            AttachStandalone(AlloyRenderer._log ?? throw new InvalidOperationException("Missing world renderer."),
                scene, HostRecord(0), MaxGrassMaterials, enabled, distances, distances + 1);
    }

    // Count a world frame only after CX actually recorded the indirect
    // draws for this pass. A previous frame's shadow data is insufficient.
    internal static void HostRecorded()
    {
        if (_hostMaterials == 0 || Enabled[0] == 0 || !Grass.Enabled.V || Grass.Density.V <= 0) return;
        if (!VkOn) throw new InvalidOperationException("Requested Alloy grass pass is unavailable.");
        if (_prepGen != AlloyRenderer.PassGen)
            throw new InvalidOperationException("Alloy skipped grass staging for the current world.");
        if (VkLast(out _).Patches > 0) ++_hostDraws;
    }

    internal static void HostEnd(DbId scene)
    {
        if (_hostScene.IsNull) return;
        if (scene != _hostScene) throw new InvalidOperationException("Wrong grass scene retired.");
        DetachStandalone(scene);
        Array.Clear(Records);
        Array.Clear(Distances);
        Array.Clear(Enabled);
        _hostMaterials = _hostDraws = 0;
        _hostScene = default;
    }
}
