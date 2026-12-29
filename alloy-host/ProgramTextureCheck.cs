using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int CheckProgramTexture(int generation, long id, byte* expected)
    {
        try
        {
            var area = CurrentArea(generation, id);
            if (_ui != 0 || _window != null)
                throw new InvalidOperationException("Expected an offscreen actor texture check.");
            area.CheckProgramTexture(_vk!, _log!, checked((uint)id), Text(expected));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // Offscreen check only. Save names and palette rows, never owning IDs.
    private Dictionary<uint, string[]>? _appearanceSamples;

    internal void CheckProgramTexture(VkBackend vk, ExtenderLog log, uint id, string expected)
    {
        var pieces = _actors.TryGetValue(id, out var body) ? body.Pieces : [AnimationOwner(id, 0)];
        if (_appearanceSamples == null)
        {
            SetLighting(0, false, true, new(.9f), new(.9f), new(.5f, -.45f, 1), new(1, 1, 2));
            SetFog(Vector3.Zero, 0, 60, 85, .25f, 100);
            PresentTarget.Ensure(640, 360);
            _appearanceSamples = new();
        }
        for (int i = 0; !TexRegistry.TexturesReady(); ++i)
        {
            if (i >= 1800) throw new TimeoutException("Programmed textures did not settle.");
            Thread.Sleep(1);
        }
        PreparePresentation(ControlledId, .016f);
        var target = new Vector3(10, 5, 1);
        SceneDb.SceneFocus[Scene.Index] = target;
        var ray = Vector3.Normalize(new Vector3(0, -1, .76f));
        var camera = Quaternion.CreateFromRotationMatrix(Matrix4x4.CreateWorld(Vector3.Zero, -ray, Vector3.UnitZ));
        TilePixelCheck.ReadFrame(this, vk, target + ray * 11.5f, camera, 40, .016f);
        if (vk.Faults != 0 || vk.Presents != 0 || ActorParts == 0)
            throw new InvalidDataException("Expected an offscreen CX actor draw.");
        List<string> sample = new();
        int matched = 0, grafts = 0, separate = 0;
        bool helmet = false;
        foreach (var obj in pieces)
        {
            int o = obj.Index;
            for (int n = 0; n < PltColors.Layers; ++n) sample.Add(PltColors.Row(obj, n).ToString());
            for (int p = SceneDb.ObjPartFirst[o], end = p + SceneDb.ObjPartCount[o]; p < end; ++p)
            {
                if (SceneDb.PartMeshDef[p] is not { Render: true }) continue;
                var tex = SceneDb.PartTex(p, 0);
                var name = TexRegistry.ResrefOf(tex);
                if (SceneDb.ObjSeamModelName[o] == "helm_006")
                {
                    helmet = true;
                    string wanted = expected.Length == 0 ? "helm_003" : expected;
                    if (name != wanted || !TexRegistry.Resident(tex))
                        throw new InvalidDataException($"Equipped helmet on {id} has {name}, expected {wanted}.");
                }
                sample.Add($"{SceneDb.ObjSeamModelName[o]}/{p - SceneDb.ObjPartFirst[o]} {name} {SceneDb.PartMtr[p]?.Name}");
                if (expected.Length == 0 || !expected.Equals(name, StringComparison.OrdinalIgnoreCase)) continue;
                if (tex.IsNull || SceneDb.PartTexId[p * PartSlots.Slots] != (int)tex.Value ||
                    TexRegistry.StateOf(tex) != TexState.Resident || !TexRegistry.Resident(tex))
                    throw new InvalidDataException($"Unbound CX program texture {name} on {id}/{p}.");
                ++matched;
                if (DbAnim.Grafted(o)) ++grafts;
                else if (obj != pieces[0]) ++separate;
            }
        }
        if (expected.Length == 0)
        {
            if (!_appearanceSamples.TryGetValue(id, out var first)) _appearanceSamples[id] = sample.ToArray();
            else if (!first.SequenceEqual(sample))
                throw new InvalidDataException($"Actor {id} appearance changed. Lost {string.Join(", ", first.Except(sample).Take(4))}. Gained {string.Join(", ", sample.Except(first).Take(4))}.");
        }
        else if (matched == 0 || (pieces.Count == 15 &&
                 (helmet ? (grafts != 9 || separate != 5) : (grafts != 10 || separate != 4))))
            throw new InvalidDataException($"CX program texture {expected} on {id} matched {matched}, grafts {grafts}, separate {separate}.");
        log.Info($"Programmed texture {id} '{expected}' matches={matched} grafts={grafts} separate={separate} pieces={pieces.Count} helmet={helmet}");
    }
}
