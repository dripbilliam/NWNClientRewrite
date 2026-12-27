using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class SessionInputCheck
{
    private static void Check(bool module, bool world, bool game, bool menu, bool options)
    {
        UiHostService.RefreshGateForDbFrame();
        if (GameGate.InModule != module || GameGate.InWorld != world || GameGate.InGame != game ||
            GameGate.AtMainMenu != menu || GameGate.OptionsOpen != options || GameGate.InGameGui != 0)
            throw new InvalidDataException("Unexpected CX session gates after a second native refresh.");
    }

    internal static void Run(DbId scene)
    {
        if (DbScene.World() != scene || !SceneDb.Scenes.Valid(scene))
            throw new InvalidDataException("Expected the admitted CX world.");
        WindowInputs.PublishSession(false, mainMenu: true);
        Check(false, false, false, true, false);
        WindowInputs.PublishSession(false);
        Check(false, false, false, false, false);
        try { WindowInputs.PublishSession(true, mainMenu: true); throw new InvalidDataException("Accepted overlapping sessions."); }
        catch (ArgumentException) { }
        try { WindowInputs.PublishSession(true, optionsShown: true); throw new InvalidDataException("Accepted options without menu."); }
        catch (ArgumentException) { }

        WindowInputs.PublishSession(true, modal: true, hudHidden: true);
        Check(true, false, false, false, false);
        FrameRegistry.Global.Run(FramePhase.Start);
        if (!AlloyGate.Alloy) throw new InvalidDataException($"Missing world frame after module entry: {AlloyGate.Reason}");
        WindowInputs.PublishSession(true);
        Check(true, true, true, false, false);
        WindowInputs.PublishSession(true, hudHidden: true);
        Check(true, true, false, false, false);
        WindowInputs.PublishSession(true, modal: true, optionsShown: true);
        Check(true, false, false, false, true);
        WindowInputs.PublishSession(true, modal: true);
        Check(true, false, false, false, false);
        WindowInputs.PublishSession(true);
        Check(true, true, true, false, false);

        int previous = ServerPolicy.Session;
        WindowInputs.ReleaseSession();
        if (ServerPolicy.Session != previous + 1)
            throw new InvalidDataException("An unconnected module lost its CX policy release.");
        Check(false, false, false, false, false);
        FrameRegistry.Global.Run(FramePhase.Start);
        if (AlloyGate.Stand != AlloyStand.Idle || DbScene.World() != scene)
            throw new InvalidDataException("The world gate outlived the session or lost its database scene.");
        Console.WriteLine($"CX module owner {scene.Value} idle -> Alloy -> idle, panel transitions and repeated refresh passed");
    }
}
