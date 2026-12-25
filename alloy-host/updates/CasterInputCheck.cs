using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class CasterInputCheck
{
    internal static void WithoutDatabase(ExtenderLog log, HookService hooks)
    {
        try
        {
            CasterPass.InitializeArena(log, hooks);
            throw new InvalidDataException("Accepted caster startup without a database.");
        }
        catch (InvalidOperationException e) when (e.Message.Contains("active CX database")) { }

        try
        {
            RendererSession.RequireShadowFrame();
            throw new InvalidDataException("Accepted an unregistered shadow frame callback.");
        }
        catch (InvalidOperationException e) when (e.Message.Contains("exactly one native shadow")) { }

        new CasterPass().Initialize(log, hooks);
        if (!new Checker(log).ExpectFlushed() || !ExtenderLog.TailHas("primitive-type table unresolved") ||
            RustHost.CasterSnapshot().Armed != 0)
            throw new InvalidDataException("Unexpected original-game caster startup without the game.");
        Console.WriteLine("CX caster refused missing database and original missing game hooks.");
    }

    internal static void Started(ExtenderLog log, HookService hooks)
    {
        if (RustHost.CasterSnapshot().Armed != 1 || !new Checker(log).ExpectFlushed() ||
            !ExtenderLog.TailHas("CasterPass: armed --"))
            throw new InvalidDataException("The managed and Rust caster services did not both arm.");
        try
        {
            CasterPass.InitializeArena(log, hooks);
            throw new InvalidDataException("Accepted duplicate caster startup.");
        }
        catch (InvalidOperationException e) when (e.Message.Contains("already has a submission owner")) { }
        Console.WriteLine($"CX caster active stage={Shadows.Stage.Boot}, Rust armed={RustHost.CasterSnapshot().Armed}");
    }

    internal static void ShadowSlot(DbId camera)
    {
        var before = RustHost.CasterSnapshot();
        SceneInputs.DbShadowSlot(camera);
        var first = RustHost.CasterSnapshot();
        SceneInputs.DbShadowSlot(camera);
        var second = RustHost.CasterSnapshot();
        Console.WriteLine($"CX caster slot {before.FrameSeq} -> {first.FrameSeq} -> {second.FrameSeq}, views={CasterPass.LastViews}");
        if (before.Armed != 1 || first.FrameSeq != before.FrameSeq + 1 || second.FrameSeq != first.FrameSeq ||
            SceneInputs.DbWorldCamera != camera || !FrameInputs.HasFocus || CasterPass.LastViews != 0)
            throw new InvalidDataException("Missing, repeated or unexpected shadow work before world entry.");

        // The real Rust PrePresent handler reopens the scene slot exactly once.
        int presents = FramePump.Presents;
        FrameRegistry.Global.Run(FramePhase.PrePresent);
        SceneInputs.DbShadowSlot(camera);
        var next = RustHost.CasterSnapshot();
        SceneInputs.DbShadowSlot(camera);
        var repeat = RustHost.CasterSnapshot();
        Console.WriteLine($"CX caster frame edge {second.FrameSeq} -> {next.FrameSeq} -> {repeat.FrameSeq}, views={CasterPass.LastViews}");
        if (FramePump.Presents != presents + 1 || next.FrameSeq != second.FrameSeq + 1 ||
            repeat.FrameSeq != next.FrameSeq || CasterPass.LastViews != 0 || AlloyDevice.VulkanMade is not { Faults: 0 })
            throw new InvalidDataException("The CX frame walk did not reopen exactly one clean shadow slot.");
    }
}
