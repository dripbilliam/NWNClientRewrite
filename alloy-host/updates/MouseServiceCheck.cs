using CX.Framework;
using CX.Services.Camera;
using CX.Ui;

namespace NWNAnalog.Upgrade;

internal static class MouseServiceCheck
{
    internal static void Run(ExtenderLog log, KeyNames.WindowKeys window, Action present)
    {
        var toggle = ActionCam.Key;
        var cursors = CameraModes.ByMode.Select(m => m.CursorKey).ToArray();
        if (!KnobFile.Holding || toggle.Enforced || cursors.Any(k => k.Enforced) ||
            window.Alt != window.Code("Alt") || window.Code("F") == KeyNames.Code("F"))
            throw new InvalidDataException("Missing private CX mouse bindings or physical keys.");

        var before = UiHost.Windows.ToArray();
        int writes = KnobFile.Writes;
        var reads = new List<string>();
        var owner = window with { Key = name =>
        {
            reads.Add(name);
            return window.Key(name);
        }};
        var next = owner with { };
        void CheckToggle(int expected)
        {
            for (int mode = 0; mode < cursors.Length; ++mode)
                if (MouseLookService.ToggleCodeIn(mode) != expected)
                    throw new InvalidDataException($"CX action key {toggle.V} bound {MouseLookService.ToggleCodeIn(mode)}, window sends {expected}.");
        }
        void Retired()
        {
            CheckToggle(0);
            if (!UiHost.Windows.SequenceEqual(before) || MouseLookService.ActionHeld || Crosshair.Visible)
                throw new InvalidDataException("CX retained a retired crosshair or key.");
        }

        if (!toggle.Enforce("F")) throw new InvalidDataException("CX refused a private action key.");
        try
        {
            // Fail during ActionKeyChanged after the crosshair has registered.
            try
            {
                MouseLookService.StartStandalone(log, window with { Key = _ => throw new InvalidDataException("Reader withdrawn.") });
                throw new InvalidDataException("CX accepted an unavailable key reader.");
            }
            catch (InvalidDataException e) when (e.Message == "Reader withdrawn.") { }
            Retired();

            Window? crosshair = null;
            foreach (var keys in new[] { owner, next })
            {
                MouseLookService.StartStandalone(log, keys);
                try
                {
                    var current = UiHost.Windows.Except(before).Single();
                    crosshair ??= current;
                    if (current != crosshair || current.DrawContent == null || current.Focusable ||
                        current.HitTestOverride == null || current.HitTestOverride(0, 0) ||
                        UiHost.Windows.Count != before.Length + 1 || !reads.SequenceEqual(["F"]))
                        throw new InvalidDataException("Invalid CX crosshair or initial toggle binding.");
                    CheckToggle(window.Code("F"));
                    try
                    {
                        MouseLookService.StartStandalone(log, next);
                        throw new InvalidDataException("Duplicate CX mouse admission accepted.");
                    }
                    catch (InvalidOperationException e) when (e.Message == "CX MouseLook is already attached.") { }
                    try
                    {
                        MouseLookService.StopStandalone(keys with { });
                        throw new InvalidDataException("An equal but stale window retired CX MouseLook.");
                    }
                    catch (InvalidOperationException e) when (e.Message == "Stale CX MouseLook owner.") { }

                    if (!toggle.Enforce("Mouse4")) throw new InvalidDataException("CX refused Mouse4.");
                    CheckToggle(-4);
                    if (!toggle.Enforce("F5")) throw new InvalidDataException("CX refused F5.");
                    CheckToggle(window.Code("F5"));
                    for (int i = 0; i < cursors.Length; ++i)
                    {
                        reads.Clear();
                        if (!cursors[i].Enforce($"F{i + 6}") ||
                            !reads.SequenceEqual(cursors.Take(i + 1).Select(k => k.V)))
                            throw new InvalidDataException("Cursor keys did not use the active window.");
                    }
                    present();
                    if (MouseLookService.ActionHeld || Crosshair.Visible || !UiHost.Windows.Contains(current))
                        throw new InvalidDataException("CX captured input with the camera inactive.");
                }
                finally { MouseLookService.StopStandalone(keys); }
                MouseLookService.StopStandalone(keys);
                reads.Clear();
                foreach (var key in cursors) key.Release();
                if (!toggle.Enforce("F") || reads.Count != 0)
                    throw new InvalidDataException("Retired window accessed during a settings change.");
                Retired();
            }
        }
        finally
        {
            foreach (var key in cursors) key.Release();
            toggle.Release();
        }
        Retired();
        if (reads.Count != 0 || KnobFile.Writes != writes)
            throw new InvalidDataException("CX mouse checks retained callbacks or wrote settings.");
        Console.WriteLine("CX mouse service owners=2 crosshair=reused toggle=F,Mouse4,F5 cursors=3 rollback=clean stale=refused writes=0");
    }
}