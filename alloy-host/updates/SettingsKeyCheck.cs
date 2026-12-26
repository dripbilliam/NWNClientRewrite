using System.Text.Json;
using CX.Engine;
using CX.Framework;
using CX.Ui;

namespace NWNAnalog.Upgrade;

internal static class SettingsKeyCheck
{
    private static Window? _window;

    internal static void Install(ExtenderLog log, HookService hooks)
    {
        int count = UiHost.Windows.Count;
        _ = General.G;
        new KnobPanelService().Initialize(log, hooks);
        if (UiHost.Windows.Count != count + 1 || UiHost.Windows[count] is not
            { Focusable: false, OnKey: not null, OnText: not null } window)
            throw new InvalidDataException("Missing CX settings window.");
        _window = window;
    }

    internal static void Run()
    {
        using var doc = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_NOTE_INPUTS")!));
        var data = doc.RootElement;
        uint[] keys = data.GetProperty("settings_keys").Deserialize<uint[]>()!;
        uint f = data.GetProperty("settings_find").GetUInt32();
        uint slash = data.GetProperty("settings_slash").GetUInt32();
        var window = _window ?? throw new InvalidDataException("No settings owner.");
        try
        {
            KnobPanelService.Open();
            if (!window.WantsKeyboard || !window.SuppressChords || !UiHost.DispatchKey(f, SdlKeymod.Ctrl) ||
                !UiHost.DispatchKey(keys[0], 0))
                throw new InvalidDataException("Settings did not receive the menu keyboard.");
            bool first = KnobPanelService.IsOpen;
            if (!first || !UiHost.DispatchKey(slash, 0) || !UiHost.DispatchKey(keys[0], 0) ||
                !UiHost.DispatchKey(keys[0], 0) || !KnobPanelService.IsOpen)
                throw new InvalidDataException("Recheck stock settings key handling.");
            Console.WriteLine($"CX settings control menu=live find={f} slash={slash} escape={keys[0]} stillOpen=True");
        }
        finally { KnobPanelService.Close(); }
        if (window.WantsKeyboard || window.SuppressChords || KnobPanelService.IsOpen)
            throw new InvalidDataException("Settings retained the menu keyboard.");
    }

    internal static void Release()
    {
        KnobPanelService.Close();
        if (_window != null) UiHost.Unregister(_window);
        WindowSnap.Unregister(WindowSnap.Order.Settings);
        _window = null;
    }
}