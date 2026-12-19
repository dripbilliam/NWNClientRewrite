using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int CheckChunkRetirement(int generation, long objectId, int step)
    {
        try
        {
            var area = CurrentArea(generation, objectId);
            if (_ui != 0 || _window != null || area.Count != 1 || _timing != null)
                throw new InvalidOperationException("Expected a one-tile offscreen chunk check.");
            area.CheckChunks(_vk!, _log!, (uint)objectId, step);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // Observe only. EmitterSim decides when an object is born, pooled and destroyed.
    private sealed class ChunkSample(DbId owner)
    {
        internal readonly DbId Owner = owner;
        internal readonly long Over = ModelCache.OverReleases;
        internal bool Rejected;
        internal readonly int Refusals = DbInputs.ChunkSpawnsRefused;
        internal readonly long BridgeRefusals = SeamBridge.Refused;
        internal readonly List<(DbId Id, ModelDef Model)> Objects = new();
    }

    private ChunkSample? _chunkSample;

    internal void CheckChunks(VkBackend vk, ExtenderLog log, uint id, int step)
    {
        if (SeamBridge.ObjectBounds != ObjectSlots.PartRangeBounds)
            throw new InvalidDataException("Missing CX factory bounds query.");
        if (DbInputs.ChunkInit != ObjectFns.InitChunk)
            throw new InvalidDataException("CX chunk Init is not bound.");
        if (DbInputs.ChunkPlace != ObjectFns.PlaceChunk)
            throw new InvalidDataException("CX chunk Place is not bound.");
        if (DbInputs.ChunkSpawn?.Method.DeclaringType != typeof(ObjectFns))
            throw new InvalidDataException("The CX object factory is not bound.");
        if (DbInputs.ChunkScene != ObjectFns.ChunkJoin)
            throw new InvalidDataException("CX chunk Scene is not bound.");
        if (DbInputs.ChunkDestroy != ObjectSlots.DestroyRecord)
            throw new InvalidDataException("The stock chunk destructor is not bound.");
        if (step == 2)
        {
            if (_props.ContainsKey(id) || _chunkSample == null || SceneDb.Objects.Valid(_chunkSample.Owner))
                throw new InvalidDataException("The intact chest cannot prove object retirement.");
            CheckChunkRelease(log, false);
            return;
        }
        if (step is not (0 or 1) || !_props.TryGetValue(id, out var owner) ||
            !SceneDb.Objects.Valid(owner) || SceneDb.ObjModel[owner.Index]?.Name != "plc_a08" ||
            (step == 0 ? _chunkSample != null : _chunkSample?.Owner != owner))
            throw new InvalidOperationException("Expected the original installed chest.");
        if (step == 0) _chunkSample = new(owner);
        var sample = _chunkSample!;
        string clip = step == 0 ? "close" : "die";
        if (DbAnim.CurrentAnimation(owner) != clip)
            throw new InvalidDataException($"Expected CX {clip}, got {DbAnim.CurrentAnimation(owner)}.");
        PrepareProps();
        var focus = new Vector3(7, 5, 1);
        SetLighting(0, false, false, new(.35f), new(.65f), new(.65f, .45f, 1), new(1, 1, 2));
        SetFog(Vector3.Zero, 0, 40, 60, .5f, 80);
        SceneDb.SceneFocus[Scene.Index] = focus;
        PresentTarget.Ensure(640, 360);
        void Advance()
        {
            const float dt = .05f;
            Animate(dt);
            float elapsed = dt;
            for (int retry = 0; ; retry++)
            {
                if (retry >= 1800) throw new TimeoutException("Waiting for installed emitter assets.");
                if (!TexRegistry.TexturesReady()) { Thread.Sleep(1); continue; }
                PreparePresentation(0, elapsed);
                SetCamera(focus + Vector3.UnitZ * 8, Quaternion.Identity, 45);
                PresentCamera(0, Vector3.Zero);
                if (AlloyRenderer.RequestWorld(vk, Scene, Camera, out _, false, elapsed)) break;
                elapsed = 0;
            }
            if (!vk.WaitSubmitted() || vk.Presents != 0 || vk.Faults != 0 || vk.HostFrameHeld)
                throw new InvalidOperationException("The offscreen CX emitter step failed.");
            FrameRegistry.Global.Run(FramePhase.PostPresent);
        }
        for (int tick = 0; tick < (step == 0 ? 1 : 4); tick++) Advance();
        for (int i = 0; i < SceneDb.Objects.High; ++i)
        {
            if (!SceneDb.Objects.LiveAt(i) || SceneDb.ObjModel[i] is not { } model ||
                model.Name is not ("plc_chunk_w01" or "plc_chunk_w02")) continue;
            if (step == 0 || ModelCache.RefsOf(model) <= 0)
                throw new InvalidDataException("Unexpected chunk or missing CX model reference.");
            var child = SceneDb.Objects.IdAt(i);
            if (SceneDb.ObjScene[i] != Scene || DbScene.Members(Scene).IndexOf(child) < 0 ||
                SceneDb.ObjScale[owner.Index] != 1.5f || SceneDb.ObjScale[i] != SceneDb.ObjScale[owner.Index] ||
                SceneDb.ObjSeamScaleMode[i] != 0 || Facade.ObjectShell(child) == 0)
                throw new InvalidDataException($"Unexpected chunk admission {model.Name}, scale={SceneDb.ObjScale[i]}, owner={SceneDb.ObjScale[owner.Index]}.");
            sample.Objects.Add((child, model));
        }
        if (step == 0) return;
        int refused = DbInputs.ChunkSpawnsRefused - sample.Refusals;
        sample.Rejected = sample.Objects.Count == 0;
        if (refused != 0 || sample.Objects.Count != 6 || sample.Objects.Select(x => x.Model.Name).Distinct().Count() != 2)
            throw new InvalidDataException($"Expected both installed wood models, observed {sample.Objects.Count} objects, {refused} unbound spawns, Gob={SeamLayout.GobSize}, Part.GetWorld={EngineLayout.PartGetWorldSlot}, {ObjectFns.Stats()}.");
        var origins = sample.Objects.ToDictionary(x => x.Id, x => SceneDb.ObjPos[x.Id.Index]);
        Advance();
        if (sample.Objects.All(x => SceneDb.ObjPos[x.Id.Index] == origins[x.Id]))
            throw new InvalidDataException("No native debris moved after the burst.");
        // The installed chest's emitters have a 0.75 s life. Wait for CX to detach each
        // object while the chest still owns the pooled records.
        for (int i = 0; i < 20 && sample.Objects.Any(x => !SceneDb.ObjScene[x.Id.Index].IsNull); ++i)
            Advance();
        foreach (var (child, model) in sample.Objects)
        {
            if (!SceneDb.Objects.Valid(child) || !SceneDb.ObjScene[child.Index].IsNull ||
                DbScene.Members(Scene).IndexOf(child) >= 0 || SceneDb.ObjModel[child.Index] != model ||
                ModelCache.RefsOf(model) <= 0 || Facade.ObjectShell(child) == 0)
                throw new InvalidDataException($"Lost or attached pooled chunk {model.Name}.");
        }
        if (SeamBridge.Refused != sample.BridgeRefusals)
            throw new InvalidDataException("CX refused an object service during debris creation or pooling.");
        log.Info($"Chest {Generation} spawned, moved and pooled {sample.Objects.Count} CX debris objects.");
    }

    // Called after CX reset, before disposing any scene or evicting any model.
    internal void CheckChunkRelease(ExtenderLog log, bool reset)
    {
        if (_chunkSample is not { } sample) return;
        for (int i = 0; i < SceneDb.Objects.High; ++i)
            if (SceneDb.Objects.LiveAt(i) &&
                SceneDb.ObjModel[i]?.Name is "plc_chunk_w01" or "plc_chunk_w02")
                throw new InvalidDataException($"Live debris record {i} after cleanup of {Generation}.");
        if (SeamBridge.Refused != sample.BridgeRefusals)
            throw new InvalidDataException($"CX refused an object service during cleanup of {Generation}.");
        // A failed birth must leave both real definitions unowned even before
        // ModuleEdge evicts the catalog. This never satisfies the birth check.
        if (sample.Rejected)
        {
            if (reset != SceneDb.Objects.Valid(sample.Owner) || ModelCache.OverReleases != sample.Over)
                throw new InvalidDataException($"Unexpected rejected debris ownership for {Generation}, reset={reset}.");
            foreach (string key in new[] { "plc_chunk_w01", "plc_chunk_w02" })
            {
                if (ModelCache.FindModel(key) is not { } model || model.Refusals != 0 || ModelCache.RefsOf(model) != 0)
                    throw new InvalidDataException($"Missing or retained debris model {key} before retirement.");
            }
            log.Info($"Rejected debris cleanup {Generation}, reset={reset}, both definitions unowned, no over-release.");
            _chunkSample = null;
            return;
        }
        if (sample.Objects.Count == 0 || reset != SceneDb.Objects.Valid(sample.Owner) ||
            sample.Objects.Any(x => SceneDb.Objects.Valid(x.Id) || ModelCache.RefsOf(x.Model) != 0) ||
            ModelCache.OverReleases != sample.Over)
            throw new InvalidDataException($"Chunk retirement failed for {Generation}, reset={reset}.");
        log.Info($"Released {sample.Objects.Count} CX debris objects before scene disposal, reset={reset}.");
        _chunkSample = null;
    }
}
