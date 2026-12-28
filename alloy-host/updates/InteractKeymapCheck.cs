using System.Text.Json;
using CX.Framework;
using CX.Services.Interact;
using CX.Ui;

namespace NWNAnalog.Upgrade;

internal sealed class InteractKeymapCheck(JsonElement notes) : IWindowKeymap
{
    private int[] _input = notes.GetProperty("game_keys").EnumerateArray().Select(x => x.GetInt32()).ToArray();
    private bool _missing, _negative;
    private int _texts, _reads;

    public int[] ReadKeymap()
    {
        ++_reads;
        return _input;
    }

    public bool ReadKeymapCell(string row, string column, out int value)
    {
        if (column != "ActionStrRef") throw new InvalidDataException("Unexpected keymap column.");
        var cell = notes.GetProperty("game_cells").GetProperty(row);
        value = _negative ? -1 : cell[1].GetInt32();
        return !_missing && cell[0].GetInt32() != 0;
    }

    public string? KeymapText(uint strref)
    {
        ++_texts;
        return notes.GetProperty("game_text").GetProperty(strref.ToString()).GetString();
    }

    internal void Run(KeyNames.WindowKeys window)
    {
        int w = window.Code("W");
        var installed = _input;
        var expected = notes.GetProperty("game_text").GetProperty("52976").GetString();
        if (w <= 0 || installed[101] != w || string.IsNullOrEmpty(expected) || GameKeymap.Action(w, this) != expected)
            throw new InvalidDataException("Installed W binding did not reach GameKeymap.");
        var world = InteractWorldDouble.Install();
        try
        {
            InteractInput.Use(new InteractKeyCheck(world, window, this));
            var warning = KnobPanel.KeyClash(InteractKnobs.DoorKey, "W", window);
            if (warning != $"W already does {expected} in the game's Key Mapping.")
                throw new InvalidDataException($"Missing W warning ({warning}).");
            int reads = _reads;
            InteractKnobs.LootKey.Set("W");
            string? prior = KnobPanel.KeyClash(InteractKnobs.DoorKey, "W", window);
            if (prior == null || !prior.Contains(InteractKnobs.LootKey.Label) || _reads != reads)
                throw new InvalidDataException("A game action preempted a CX key holder.");
            InteractInput.Use(null);
            if (InteractInput.GameKeyAction(w) != null || _reads != reads)
                throw new InvalidDataException("Retired Interact read the key table.");
        }
        finally { InteractWorldDouble.Restore(); }

        int texts = _texts;
        _missing = true;
        if (GameKeymap.Action(w, this) != null) throw new InvalidDataException("Missing cell resolved.");
        _missing = false;
        _negative = true;
        if (GameKeymap.Action(w, this) != null || _texts != texts) throw new InvalidDataException("Invalid reference read.");
        _negative = false;
        _input = [.. installed[..106], 101, 36, 101, 109, 101 | 0x200, 90];
        if (GameKeymap.Action(w, this) != null) throw new InvalidDataException("Fixed or modified key matched.");
        _input = [.. installed[..106], .. new int[511 * 2], 101, 90];
        if (GameKeymap.Action(w, this) != expected) throw new InvalidDataException("Last key description lost.");
        _input = [.. installed[..106], .. new int[512 * 2], 101, 90];
        if (GameKeymap.Action(w, this) != null) throw new InvalidDataException("Looked past CX walk limit.");
        _input = installed[..105];
        try { GameKeymap.Action(w, this); throw new InvalidDataException("Truncated slots accepted."); }
        catch (ArgumentException) { }
        _input = installed;
        Console.WriteLine($"CX Interact keymap W={expected} warning=shown priority=CX modifiers=ignored cells=checked walk=512 detached=true");
    }
}
