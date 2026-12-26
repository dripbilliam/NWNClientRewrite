using CX.Alloy.Db;
using CX.Engine;
using CX.Ui;

namespace CX.Services.Spellbook;

// The retained client's sound output, supplied only to demonstrate whether CX still uses it.
internal sealed partial class SpellbookInput
{
    internal Action<string>? Sound { get; set; }
}

internal sealed class SpellSoundCheck : IDisposable
{
    private readonly bool _ui = UiKnobs.Sounds.V;
    private readonly bool _book = SpellbookKnobs.Sounds.V;
    private readonly List<string> _events = [];

    internal void Start(SpellbookInput owner)
    {
        if (UiSound.Sink != null) throw new InvalidDataException("Unexpected replacement for the Rust UI sound path.");
        owner.Sound = _events.Add;
        UiKnobs.Sounds.SetTransient(true);
        SpellbookKnobs.Sounds.SetTransient(true);
    }

    internal unsafe void Verify()
    {
        if (!UiKnobs.Sounds.V || !SpellbookKnobs.Sounds.V || UiSound.Sink != null || EngineFn.PlayGuiSound != null ||
            _events.Count != 0)
            throw new InvalidDataException("Unexpected active spell audio path.");
        var source = TexRegistry.SessionSource ?? throw new InvalidDataException("Missing GUI sound source.");
        foreach (var cue in new[] { SpellSounds.SpellErase, SpellSounds.SpellMem, UiSound.Open, UiSound.Close })
        {
            int kind = source.StorageKind(cue, 4);
            var file = source.Read(cue, 4);
            Console.WriteLine($"CX spell wave name={cue} kind={kind} bytes={file?.Length ?? 0}");
            if (kind <= 0 || file is not { Length: > 44 }) throw new InvalidDataException($"Missing GUI cue {cue}.");
        }
        Console.WriteLine("CX spell audio control ui=True book=True game=False replacement=False requests=0");
    }

    public void Dispose()
    {
        SpellbookKnobs.Sounds.SetTransient(_book);
        UiKnobs.Sounds.SetTransient(_ui);
    }
}