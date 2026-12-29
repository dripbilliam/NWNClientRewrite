using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;
using CX.Graphics;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

// The next catalog has resources before the first menu frame. EndFrame must
// not interpret that presentation as another departure from the old module.
internal static class ModuleSessionCheck
{
    internal static void Run(SessionCatalog source, ExtenderLog log)
    {
        var frames = FrameRegistry.Global;
        var vk = AlloyDevice.VulkanMade ?? throw new InvalidOperationException("No device.");
        if (GameGate.InModule || vk.HostFrameHeld) throw new InvalidDataException("World still active.");
        using var window = new SecondaryWindow(640, 360);
        window.Attach(vk, hidden: true);
        TexRegistry.SessionSource = source;
        try
        {
            source.InstallModels();
            PresentTarget.Ensure(640, 360);
            WindowInputs.PublishViewport(1, .016f);
            WindowInputs.PublishSession(false, mainMenu: true);
            const string name = "pmh0_head001";
            ModelDef model = ModelCache.Acquire(name, out string? why)
                ?? throw new InvalidDataException($"Missing menu model: {why}");
            try
            {
                var image = TexRegistry.Acquire("locfile", TexKind.Plain);
                try
                {
                    if (!TexRegistry.EnsureResidentSync(image) || ModelCache.FindModel(name) != model)
                        throw new InvalidDataException("No menu resources before the first frame.");
                    for (int k = 0; k < 2; k++)
                    {
                        int before = AlloyRenderer.FrameSeq;
                        long count = vk.Presents;
                        frames.Run(FramePhase.Start);
                        AreaFogCheck.VerifyClear(System.Numerics.Vector3.Zero);
                        FrameInputCheck.QueueGui(exposeClear: true);
                        frames.Run(FramePhase.PrePresent);
                        FrameInputCheck.ReadGui(log, exposeClear: true);
                        Console.WriteLine($"CX menu clear exposed black on view {k + 1}");
                        if (!ScreenOwner.Present(window.Handle)) throw new InvalidDataException("Menu presentation failed.");
                        frames.Run(FramePhase.PostPresent);
                        if (k == 0) GearSessionCheck.AwaitFace();
                        if (!GameGate.AtMainMenu || GameGate.InModule || !window.Poll() ||
                            vk.Faults != 0 || vk.HostFrameHeld || vk.Presents != count + 1 ||
                            AlloyRenderer.FrameSeq != before + 1)
                            throw new InvalidDataException("Wrong menu gate, owner or frame sequence.");
                        var again = TexRegistry.Acquire("locfile", TexKind.Plain);
                        try
                        {
                            bool sameModel = ReferenceEquals(ModelCache.FindModel(name), model);
                            if (!sameModel || again != image || !TexRegistry.Resident(again))
                                throw new InvalidDataException($"Menu resources detached at present {k + 1}: model={sameModel}, texture={image.Value} -> {again.Value}");
                        }
                        finally { TexRegistry.Release(again); }
                    }
                }
                finally { TexRegistry.Release(image); }
            }
            finally { ModelCache.Release(model); }
            GearSessionCheck.Check();
            PreMainHintCheck.Run(source, window);
            SettingsKeyCheck.Run(() => SettingsFrameCheck.Present(window, log),
                () => SettingsFrameCheck.Present(window, log, missing: true),
                () => SettingsFrameCheck.Present(window, log, peek: true));
            GearSessionCheck.HoldButton();
            Console.WriteLine("CX next menu retained its model and texture through both presentations.");
        }
        finally
        {
            CX.Ui.KnobPanelService.StandalonePanel?.ReleaseStandaloneArt();
            WindowInputs.ReleaseSession();
            try { DbFeed.ModuleEdge(log); }
            finally
            {
                ModelCache.SetSource(null);
                TexRegistry.SessionSource = null;
                TexRegistry.Drain();
                TexRegistry.Tick();
            }
        }
        GearSessionCheck.CheckWithdrawal();
    }
}
