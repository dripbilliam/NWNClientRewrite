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
    }
}