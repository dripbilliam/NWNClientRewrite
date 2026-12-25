using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics;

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
    }
}
