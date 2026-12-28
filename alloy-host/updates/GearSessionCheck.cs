using CX.Alloy;
using CX.Framework;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class GearSessionCheck
{
    private static Window? _gear;
    private static int _resumes;

    internal static void Install(ExtenderLog log, HookService hooks)
    {
        int before = UiHost.Windows.Count;
        UiHostService.InstallStandalone(log, hooks, static () =>
        {
            ++_resumes;
            LiveClient.RequestOptionsResume();
        });
        _gear = UiHost.Windows[before];
        try
        {
            UiHostService.InstallStandalone(log, hooks, static () => ++_resumes);
            throw new InvalidDataException("Duplicate settings gear accepted.");
        }
        catch (InvalidOperationException e) when (e.Message == "Invalid standalone UI host lifetime.") { }
        if (!UiHostService.StandaloneActive || UiHost.Windows.Count != before + 1 ||
            _gear.Focusable || !_gear.AboveScreenFade || _gear.OnMouseMotion == null || _gear.OnMouseButton == null)
            throw new InvalidDataException("Missing gear window or pointer callbacks.");
    }

    internal static void Options(Action present)
    {
        if (!GameGate.InModule || GameGate.OptionsOpen || UiHostService.GearVisible)
            throw new InvalidDataException("Unexpected gear before Options.");
        WindowInputs.PublishSession(true, modal: true, optionsShown: true);
        try
        {
            present();
            AwaitFace();
            present();
            Check(true);
            HoldButton();
        }
        finally { WindowInputs.PublishSession(true); }
        CheckWithdrawal();
        present();
        if (UiHostService.GearVisible || UiHostService.StandaloneGearHovered || UiHostService.StandaloneGearVertices != 0)
            throw new InvalidDataException("Gear still active in the world.");
    }

    internal static void AwaitFace()
    {
        // Only the original DrawGear asks the worker for a cold face.
        float px = MenuGear.FaceFor(Metrics.GameUiScale);
        if (!SpinWait.SpinUntil(() => TextRig.BakedIconFace(px) != null, 5000))
            throw new InvalidDataException($"No baked CX gear face at {px}px.");
    }

    private static unsafe int Pointer(int x, int y, int button, bool down)
    {
        int flags = -1;
        if (LiveClient.MenuPointer(x, y, button, down ? 1 : 0, 1, 0, 1, &flags) != 0)
            throw new InvalidDataException("Menu pointer failed.");
        return flags;
    }

    internal static void HoldButton()
    {
        var (left, top, w, h) = UiHostService.GearRect;
        int x = (int)(left + w / 2), y = (int)(top + h / 2);
        Pointer(x, y, 0, false);
        if (Pointer(x, y, 3, true) != 1 || !UiHost.HasPointerGrab || !UiHostService.StandaloneGearHovered ||
            KnobPanelService.IsOpen)
            throw new InvalidDataException("Missing interrupted gear press.");
    }

    internal static void CheckWithdrawal()
    {
        if (UiHost.HasPointerGrab || UiHostService.StandaloneGearHovered || UiHostService.GearVisible ||
            UiHostService.StandaloneGearVertices != 0)
            throw new InvalidDataException("Gear retained a press after withdrawal.");
        Console.WriteLine("CX gear interrupted right=held withdrawal=cleared");
    }

    internal static void Check(bool options = false)
    {
        if (GameGate.OptionsOpen != options || GameGate.AtMainMenu == options ||
            !GuiPass.Capturing || !TextRig.Ready || KnobPanelService.IsOpen || UiHost.HasPointerGrab)
            throw new InvalidDataException("Unexpected gear surface.");
        var (left, top, w, h) = UiHostService.GearRect;
        int x = (int)(left + w / 2), y = (int)(top + h / 2);
        int floats = UiHostService.StandaloneGearVertices;
        if (_gear == null || !UiHostService.GearVisible || floats <= 0 || floats % VertexBatch.Floats != 0 ||
            UiHostService.Windows(_gear.DrawBand).VertN < floats || UiHost.HitTest(x, y) != _gear ||
            !UiMenuInput.MenuWindowAt(x, y))
            throw new InvalidDataException($"Missing gear submission or hit. Rect={UiHostService.GearRect}, floats={floats}.");
        Pointer(x, y, 0, false);
        if (!UiHostService.StandaloneGearHovered) throw new InvalidDataException("Missing gear hover.");
        int before = _resumes;
        try
        {
            if (Pointer(x, y, 1, true) != 1 ||
                !KnobPanelService.IsOpen || !UiHost.HasPointerGrab || _resumes != before)
                throw new InvalidDataException("Gear press lost the panel or resumed early.");
            if (Pointer(x, y, 1, false) != (options ? 3 : 1) ||
                UiHost.HasPointerGrab || !KnobPanelService.IsOpen || _resumes != before + (options ? 1 : 0))
                throw new InvalidDataException("Wrong gear release or resume count.");
        }
        finally { KnobPanelService.Close(); }
        // With the panel closed the same release must not request a resume.
        int paired = _resumes;
        if (Pointer(x, y, 1, false) != 1) throw new InvalidDataException("Invalid unpaired release.");
        Pointer(1, 1, 0, false);
        if (_resumes != paired || UiHostService.StandaloneGearHovered || KnobPanelService.IsOpen)
            throw new InvalidDataException("Stale gear action after panel close.");
        Console.WriteLine($"CX gear options={options} vertices={floats / VertexBatch.Floats} hit=live hover=cleared open=press resumes={paired - before} stale=quiet");
    }

    internal static void Release()
    {
        UiHostService.ReleaseStandalone();
        int prior = _resumes;
        UiHostService.ResumeFromOptions();
        if (_gear == null || UiHost.Windows.Contains(_gear) || UiHostService.StandaloneActive ||
            UiHostService.StandaloneGearHovered || UiHostService.StandaloneGearVertices != 0 ||
            UiHostService.GearRect != default || _resumes != prior)
            throw new InvalidDataException("Gear survived the device release.");
        _gear = null;
        Console.WriteLine("CX gear detached window=gone callback=quiet bounds=cleared");
    }
}
