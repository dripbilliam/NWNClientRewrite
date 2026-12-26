using System.Text.Json;
using CX.Engine;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

internal static class InstalledFieldCheck
{
    internal static void Run(JsonElement data, string label)
    {
        uint[] settings = data.GetProperty("settings_keys").Deserialize<uint[]>()!;
        uint[] debug = data.GetProperty("debug_keys").Deserialize<uint[]>()!;
        if (settings.Length != 19 || debug.Length != 13 || !settings.AsSpan(0, 13).SequenceEqual(debug) ||
            debug.Distinct().Count() != debug.Length || debug.Contains(0u))
            throw new InvalidDataException("Recheck the two window key sources.");

        // Test the original CX single-line input before supplying any field
        // callbacks. Avoid all desktop clipboard operations in this control.
        var field = new TextInput();
        field.Set(label);
        bool selected = field.Key(settings[9], SdlKeymod.Ctrl, out bool changed);
        bool left = field.Key(debug[5], SdlKeymod.Shift, out bool moved);
        bool erased = field.Key(settings[3], 0, out bool deleted);
        Console.WriteLine($"CX field control select={selected} left={left} backspace={erased} unchanged={field.Text == label}");
        if (selected || left || erased || changed || moved || deleted || field.HasSelection || field.Text != label ||
            field.Caret != field.Length)
            throw new InvalidDataException("Review stock CX text key support.");

        string? copied = null;
        int copies = 0, pastes = 0;
        var input = new WindowFieldKeys(settings.AsSpan(3, 10),
            value => { copies++; copied = value; return true; },
            () => { pastes++; return label; });
        bool Key(uint key, int mods = 0)
        {
            if (!field.Key(key, mods, out bool edited, input))
                throw new InvalidDataException($"CX declined field key {key}.");
            return edited;
        }
        if (Key(input.A, SdlKeymod.Ctrl) || !field.HasSelection ||
            Key(input.C, SdlKeymod.Ctrl) || copied != label || copies != 1 ||
            !Key(input.X, SdlKeymod.Ctrl) || field.Length != 0 || copies != 2 ||
            !Key(input.V, SdlKeymod.Ctrl) || pastes != 1 || field.Text != label)
            throw new InvalidDataException("CX field callbacks lost selection or text.");
        if (Key(input.Home) || field.Caret != 0 || Key(input.Right, SdlKeymod.Shift) || !field.HasSelection ||
            !Key(input.Delete) || field.Text != label[1..] || Key(input.End) || field.Caret != field.Length ||
            Key(input.Left) || field.Caret != field.Length - 1 || !Key(input.Backspace) ||
            field.Text != label[1..^2] + label[^1])
            throw new InvalidDataException("CX field navigation or deletion failed.");
        field.Set(label);
        if (field.Key(input.A, SdlKeymod.LCtrl | SdlKeymod.RAlt, out _, input) || field.HasSelection ||
            field.Key(settings[1], 0, out _, input) || field.Key(settings[0], 0, out _, input))
            throw new InvalidDataException("Field consumed AltGr or window-owned keys.");
        var privateKeys = WindowFieldKeys.Password(debug, label);
        if (!field.Key(privateKeys.A, SdlKeymod.Ctrl, out _, privateKeys) ||
            !field.Key(privateKeys.X, SdlKeymod.Ctrl, out _, privateKeys) ||
            !field.Key(privateKeys.V, SdlKeymod.Ctrl, out _, privateKeys) ||
            field.Text != label || copies != 2 || pastes != 1 || privateKeys.CopyText(label))
            throw new InvalidDataException("Field clipboard escaped its owner.");
        if (field.Key(input.A, SdlKeymod.Ctrl, out _) || field.HasSelection)
            throw new InvalidDataException("Window codes escaped to an unbound CX field.");
        uint[] malformed = settings[3..13];
        malformed[1] = malformed[0];
        try { _ = new WindowFieldKeys(malformed, input.CopyText, input.PasteText); throw new InvalidOperationException("Duplicate field keys accepted."); }
        catch (InvalidDataException) { }
        DebugSelector.Check(debug);
        Console.WriteLine("CX field live keys=10 clipboard=scoped AltGr=declined private=isolated unbound=clean duplicate=refused");
    }
}