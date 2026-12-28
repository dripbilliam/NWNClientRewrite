using CX.Alloy;
using CX.Framework;
using CX.Services.Nui;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class WindowFeedbackCheck
{
    internal static void Original(ExtenderLog log, HookService hooks, int x, int y, Action draw, nint ctx, Action<bool, Action> frame)
    {
        var before = UiHost.Windows.ToArray();
        NuiHapticsService.Init(log, hooks);
        var created = UiHost.Windows.Except(before).ToArray();
        try
        {
            var nk = NuklearContext.NativeLayout;
            var fields = NuklearContext.WindowFields;
            bool symbols = SymbolMap.Require(log, "Window feedback", SymbolMap.NkSdlRender, SymbolMap.Nuklear);
            Console.WriteLine($"CX feedback original windows={created.Length} hook={symbols} " +
                $"begin={EngineLayout.NkCtxWindowBegin}/{nk.Begin} seq={EngineLayout.NkCtxSeq}/{nk.Seq} " +
                $"next={EngineLayout.NkWinNext}/{nk.Next} mask=4400/{fields[22]:x} min=10000/{Nuklear.Minimized:x}");
            if (symbols || created.Length != 2 || !NuiHitTest.TryGet(out var hit) || !hit.Token().SequenceEqual("third"u8))
                throw new InvalidDataException("Unexpected original NUI feedback inputs.");
            var atlas = TextRig.Atlas ?? throw new InvalidDataException("Missing CX text texture.");
            var batch = new VertexBatch(atlas.SolidU, atlas.SolidV);
            NuiHapticsService.OnPress(x, y);
            NuiHapticsService.EmitPressFeedback(batch, System.Diagnostics.Stopwatch.GetTimestamp());
            int pressed = batch.VertexCount;
            NuiHapticsService.Cancel();
            draw();
            batch.Reset(atlas.SolidU, atlas.SolidV);
            NuiHapticsService.EmitShadows(batch, TextRig.ViewportW, TextRig.ViewportH);
            Console.WriteLine($"CX feedback original hit=third press={pressed} shadows={batch.VertexCount}");
            if (EngineLayout.NkCtxMemPtr != nk.Memory || EngineLayout.NkCtxMemAllocated != nk.Allocated ||
                EngineLayout.NkCtxWindowBegin != nk.Begin || EngineLayout.NkCtxSeq != nk.Seq ||
                EngineLayout.NkWinNext != nk.Next)
                throw new InvalidDataException("Cannot borrow the native queue for feedback.");
            bool shadows = NuiKnobs.WindowShadows.V;
            try
            {
                NuiKnobs.WindowShadows.SetTransient(true);
                foreach (bool fold in new[] { false, true, false })
                {
                    frame(fold, () =>
                    {
                        NuiHapticsService.SnapshotContext(ctx, GameGate.InGame);
                        batch.Clear();
                        NuiHapticsService.EmitShadows(batch, TextRig.ViewportW, TextRig.ViewportH);
                        float bottom = 0;
                        var v = batch.AsSpan();
                        for (int i = 1; i < v.Length; i += VertexBatch.Floats) bottom = Math.Max(bottom, v[i]);
                        Console.WriteLine($"CX feedback direct fold={fold} shadow={batch.VertexCount} bottom={bottom} game={GameGate.InGame}");
                    });
                }
            }
            finally { NuiKnobs.WindowShadows.SetTransient(shadows); }
        }
        finally
        {
            NuiHapticsService.Cancel();
            foreach (var win in created) UiHost.Unregister(win);
        }
    }
}
