using CX.Alloy.Db;
using CX.Engine;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace CX.Services.Spellbook;

internal sealed unsafe class SpellSoundCheck : IDisposable
{
    private readonly bool _ui = UiKnobs.Sounds.V;
    private readonly bool _book = SpellbookKnobs.Sounds.V;
    private readonly bool _stock = UiKnobs.StockWindowSounds.V;
    private UiSoundBinding? _device;

    internal void Start()
    {
        if (UiSound.Sink != null || EngineFn.PlayGuiSound != null)
            throw new InvalidDataException("Unexpected replacement or game UI sound output.");
        var attach = LiveClient.InstalledUiAudio ?? throw new InvalidDataException("No area UI audio device.");
        _device = attach();
        try { using var duplicate = attach(); throw new InvalidDataException("Duplicate UI audio device."); }
        catch (InvalidOperationException) { }

        UiKnobs.StockWindowSounds.SetTransient(false);
        UiKnobs.Sounds.SetTransient(true);
        SpellbookKnobs.Sounds.SetTransient(false);
        SpellbookNative.PlaySound(SpellSounds.SpellErase);
        SpellbookKnobs.Sounds.SetTransient(true);
        UiKnobs.Sounds.SetTransient(false);
        SpellbookNative.PlaySound(SpellSounds.SpellErase);
        UiKnobs.Sounds.SetTransient(true);
    }

    internal void Verify()
    {
        if (!UiKnobs.Sounds.V || !SpellbookKnobs.Sounds.V || UiSound.Sink != null)
            throw new InvalidDataException("Unexpected spell sound settings.");
        var source = TexRegistry.SessionSource ?? throw new InvalidDataException("Missing GUI sound source.");
        foreach (var cue in new[] { SpellSounds.SpellErase, SpellSounds.SpellMem, UiSound.Open, UiSound.Close })
        {
            int kind = source.StorageKind(cue, 4);
            var file = source.Read(cue, 4);
            Console.WriteLine($"CX spell wave name={cue} kind={kind} bytes={file?.Length ?? 0}");
            if (kind <= 0 || file is not { Length: > 44 }) throw new InvalidDataException($"Missing GUI cue {cue}.");
        }
        foreach (bool stock in new[] { false, true })
        {
            UiKnobs.StockWindowSounds.SetTransient(stock);
            SpellbookNative.PlaySound(UiSound.Open);
            SpellbookNative.PlaySound(UiSound.Close);
        }
        _device!.Check();
    }

    public void Dispose()
    {
        try
        {
            if (_device == null) return;
            _device.Dispose();
            _device.Check();
            _device = null;
            SpellbookNative.PlaySound(SpellSounds.SpellErase);
            Console.WriteLine("CX spell audio released, disabled UI and book exercised, no managed replacement");
        }
        finally
        {
            UiKnobs.StockWindowSounds.SetTransient(_stock);
            SpellbookKnobs.Sounds.SetTransient(_book);
            UiKnobs.Sounds.SetTransient(_ui);
        }
    }
}