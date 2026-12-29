using System.Numerics;
using CX.Alloy;
using CX.Framework;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class AreaFogCheck
{
    internal static void VerifyClear(Vector3 expected)
    {
        var state = RustHost.P19RendererScreenStats();
        var rgb = ScreenOwner.ClearRgba;
        if (new Vector3(state.ClearR, state.ClearG, state.ClearB) != expected ||
            state.ClearA != 1f || new Vector3(rgb) != expected || rgb[3] != 1f)
            throw new InvalidDataException($"CX screen clear disagrees with {expected}.");
    }

    internal static void RefuseForeignClear(AreaLightInputs lights, DbId other, nint scene, FrameHoist source)
    {
        try { lights.PublishFog(other, scene, ref source, Vector3.Zero, 0, 2, 8); }
        catch (InvalidOperationException e) when (e.Message == "Stale CX fog scene.")
        {
            VerifyClear(source.FogColour);
            Console.WriteLine($"CX screen clear managed and Rust agree {source.FogColour}, foreign scene refused");
            return;
        }
        throw new InvalidDataException("Accepted another scene's clear colour.");
    }

    internal static void Policy(int frame)
    {
        if (frame == 0)
        {
            if (SkyEngine.On || !ServerPolicy.Set("sky.driver", "server") ||
                !ServerPolicy.Set("sky.scene", """{"sun":[0,-40],"cover":0}""") ||
                !ServerPolicy.Set("sky.over.area", """{"fields":{"FOGBANK":1,"FOGBANK_SEE":20,"AURORA":1,"AURORA_TOWARD":[0,180],"AURORA_COL":[0,1,0],"AURORA_COL2":[0,1,0]}}""") ||
                !SkyEngine.On)
                throw new InvalidDataException("CX refused the test sky policy.");
        }
        if (frame == 3) Release();
    }

    internal static void Release()
    {
        if (SkyEngine.On && (!ServerPolicy.Set("sky.*", "") || SkyEngine.On))
            throw new InvalidDataException("CX kept the released sky.");
    }

    internal static void RejectStaleAndUnwind(DbId scene, DbId gui, FrameHoist input, AreaDayNight cycle)
    {
        static void Reject(DbId scene, FrameHoist input)
        {
            try { using var invalid = StandaloneArea.Bind(scene, in input); }
            catch (InvalidOperationException) { return; }
            throw new InvalidDataException("CX allowed an invalid area binding.");
        }
        var wrong = input;
        wrong.Area = (nint)gui.Value;
        Reject(scene, wrong);
        Reject(gui, wrong);
        wrong = input;
        wrong.HaveAreaScene = false;
        Reject(scene, wrong);
        // The frame object stays the same when the first submission fails.
        // An older copy of its lease must not release the replacement.
        var old = StandaloneArea.Bind(scene, in input);
        old.Dispose();
        using (var failed = StandaloneArea.Bind(scene, in input))
        {
            try { old.Dispose(); throw new InvalidDataException("Stale binding removed the next area."); }
            catch (InvalidOperationException) { }
            Reject(scene, input);
            try { cycle.RunPrePresent(scene, [1], 0); }
            catch (InvalidDataException)
            {
                try { failed.WorldFog(); }
                catch (InvalidOperationException)
                {
                    Console.WriteLine("CX fog rejected stale, GUI, missing and conflicting sources and unwound failed presentation");
                    return;
                }
            }
        }
        throw new InvalidDataException("Failed presentation produced an area receipt.");
    }

    internal static void Verify(RenderSnapshot.Frame snapshot, FrameHoist.ViewFog fog, DbId camera,
                                in FrameHoist source, int frame)
    {
        VerifyClear(source.FogColour);
        ref readonly var h = ref snapshot.Hoist;
        ref readonly var world = ref snapshot.Views[0];
        if (!h.HaveArea || !h.HaveAreaScene || h.Area != source.Area || h.Night != source.Night ||
            h.Interior != source.Interior || h.FogAmount != source.FogAmount || h.FogColour != source.FogColour ||
            !world.World || !world.Perspective || world.Camera != camera || !fog.On ||
            fog.Path != FrameHoist.ViewFog.AreaPath || fog.Colour != source.FogColour ||
            !FrameInputs.HasAreaFogAmount || FrameInputs.FogAmount != fog.Amount ||
            FrameInputs.SkyLight != h.SkyLight ||
            snapshot.ViewCount != 2 || snapshot.Views[1].World || !float.IsFinite(world.Far) ||
            SceneDb.CamRenderFar[camera.Index] != world.Far)
            throw new InvalidDataException($"Incorrect CX world fog path={fog.Path} amount={fog.Amount} area={source.FogAmount} far={world.Far}");
        if (frame is >= 0 and < 4)
        {
            // Query the same published camera while the fog bank changes.
            // CX owns both the rendered far plane and the pick endpoints.
            GuiUpscale.Ask(camera, world.X, world.Y, world.W, world.H, SeamFrame.GuiScale, out var up);
            if (!DbCamera.PickSegment(camera, world.X + world.W / 2, world.Y + world.H / 2,
                    world.X, world.Y, world.W, world.H, in up, out var from, out var to) ||
                !(MathF.Abs(Vector3.Distance(world.CamPos, from) - world.Near) < .001f) ||
                !(MathF.Abs(Vector3.Distance(world.CamPos, to) - world.Far) < .001f))
                throw new InvalidDataException($"CX pick missed the published clip distances in phase {frame}.");
            Console.WriteLine($"CX fog pick phase={frame} clip={SceneDb.CamFar[camera.Index]} rendered={world.Far} endpoints=matched");
        }
        if (frame is >= 0 and < 4)
            Console.WriteLine($"CX area fold phase={frame} path={fog.Path} amount={fog.Amount} authored={source.FogAmount} range={fog.Start}/{fog.End} far={world.Far} mixed=True interior={h.Interior} see={h.SkySee} light={h.SkyLight}");
        if (frame == 1)
        {
            if (h.Interior || h.SkySee != 20 || h.SkyLight.Y <= 0 || fog.End != h.SkySee ||
                fog.Start >= source.AreaFogStart || fog.Amount <= source.FogAmount)
                throw new InvalidDataException("CX did not apply the preceding outdoor sky bank.");
        }
        else if (h.SkySee != 0 || h.SkyLight != default || fog.Start != source.AreaFogStart ||
                 fog.End != source.AreaFogEnd || fog.Amount != source.FogAmount || h.Interior != (frame == 2))
            throw new InvalidDataException("Unexpected area fog or sky outside the exterior bank.");
        if (frame == 2 && !SkyEngine.On) throw new InvalidDataException("Interior lost the sky policy.");
        if (frame == 3 && (SkyEngine.On || !(world.Far > source.AreaFogEnd)))
            throw new InvalidDataException("CX failed to extend the active world camera on release.");
    }
}
