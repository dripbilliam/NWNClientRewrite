using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using Counters = CX.Alloy.AlloyRenderer.Counters;

namespace NWNAnalog.AlloyHost;

// Read the existing observations on the world thread. Snapshots are gauges in
// value, never event counts. None of these reads consume a renderer report.
internal static class WorkTraceRender
{
    internal static void Census()
    {
        if (!WorkTrace.Active) return;
        WorkTrace.Event("render.device.draws", value: AlloyRenderer.HostDraws);
        WorkTrace.Event("render.device.skipped", value: AlloyRenderer.HostSkipped);
        WorkTrace.Event("render.scene.objects", value: SceneDb.Objects.Live);
        WorkTrace.Event("render.scene.parts", value: SceneDb.Parts.Live);
        WorkTrace.Event("render.scene.tiles", value: SceneDb.Tiles.Live);
        WorkTrace.Event("render.scene.lights", value: SceneDb.Lights.Live);
        WorkTrace.Event("render.scene.recipes", value: DrawRecipe.Count);
        WorkTrace.Event("render.view.lights", value: FrameInputs.LightCount);
        WorkTrace.Event("render.view.cubeLights", value: FrameInputs.LightsWithCube);
        WorkTrace.Event("render.view.shadowViews", value: CasterPass.LastViews);

        // CX resets this group at the end of each report period. Recording
        // the period frame count makes that boundary visible in a trace.
        WorkTrace.Event("render.period.frames", value: Counters._frames);
        WorkTrace.Event("render.period.draws", value: Counters._draws);
        WorkTrace.Event("render.period.batches", value: Counters._batches);
        WorkTrace.Event("render.period.instanced", value: Counters._drawsGob);
        WorkTrace.Event("render.period.skin", value: Counters._skinDrawn);
        WorkTrace.Event("render.period.lodSkipped", value: Counters._skipLod);
        WorkTrace.Event("render.period.textureSkipped", value: Counters._skipTex);
        var classes = Counters._drawsByClass;
        WorkTrace.Event("render.period.opaque", value: classes[(int)AlloyClass.Opaque]);
        WorkTrace.Event("render.period.cutout", value: classes[(int)AlloyClass.Cutout]);
        WorkTrace.Event("render.period.blended", value: classes[(int)AlloyClass.Blended]);
        WorkTrace.Event("render.period.water", value: classes[(int)AlloyClass.Water]);
        WorkTrace.Event("render.period.additive", value: classes[(int)AlloyClass.Additive]);

        WorkTrace.Event("resource.models.resident", value: ModelCache.Resident);
        WorkTrace.Event("resource.models.hits", value: ModelCache.Hits);
        WorkTrace.Event("resource.models.misses", value: ModelCache.Misses);
        WorkTrace.Event("resource.models.evictions", value: ModelCache.Evictions);
        Textures();
    }

    // The same assembly publishes the catalog snapshot as an anonymous object.
    // Match its public shape without dynamic binding, reflection or a new CX
    // accessor. The lambda supplies only its type and is never invoked.
    private static T? Match<T>(object snapshot, Func<T> schema) where T : class => snapshot as T;

    private static void Textures()
    {
        var stats = Match(TexRegistry.StreamingStats, static () => new
        {
            inFlight = 0, receipts = 0, loadingTicks = 0, uploads = 0L, failed = 0L,
            acquires = 0L, shared = 0L, residentBytes = 0L, idleBytes = 0L
        });
        if (stats == null)
        {
            WorkTrace.Event("resource.textures.snapshot", result: "unavailable");
            return;
        }
        // These totals belong to the catalog. A job can finish many frames
        // after its offer and its texture can be shared by multiple actors.
        WorkTrace.Event("resource.textures.inFlight", value: stats.inFlight);
        WorkTrace.Event("resource.textures.receipts", value: stats.receipts);
        WorkTrace.Event("resource.textures.acquires", value: stats.acquires);
        WorkTrace.Event("resource.textures.shared", value: stats.shared);
        WorkTrace.Event("resource.textures.uploads", value: stats.uploads);
        WorkTrace.Event("resource.textures.failed", value: stats.failed);
        WorkTrace.Event("resource.textures.residentBytes", value: stats.residentBytes);
        WorkTrace.Event("resource.textures.idleBytes", value: stats.idleBytes);
    }
}
