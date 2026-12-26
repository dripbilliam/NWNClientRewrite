using CX.Ui;
using System.Numerics;

namespace CX.Services.Spellbook;

// Per-session observations only. The isolated world does not send a spell.
internal sealed class SpellCastCheck
{
    internal readonly record struct Direct(uint Spell, uint Target, Vector3 Position,
        byte Class, byte Domain, byte Meta, bool Spontaneous);
    internal readonly List<Direct> Casts = [];
    internal readonly List<(long Packed, bool Sla)> Cursors = [];

    internal void Record(uint spell, uint target, Vector3 position, byte cls, byte domain, byte meta, bool spontaneous)
        => Casts.Add(new(spell, target, position, cls, domain, meta, spontaneous));
    internal void Target(long packed, bool sla) => Cursors.Add((packed, sla));
}

public sealed partial class SpellbookService
{
    private static void SelectCast(uint expected, string command)
    {
        if (CheckContextOpen(door: true) != expected)
            throw new InvalidDataException("Lost the installed cast row.");
        HoverSpellAction(command);
        if (!StandaloneKey(WindowInput.Return) || _s.CtxMenu.Open || !_s.Book.Open ||
            UiHost.HasPointerGrab || UiHost.AnySuppressChords)
            throw new InvalidDataException($"Could not activate {command} through the spellbook.");
    }

    internal static void CheckCastRoutes(SpellCastCheck output, uint doorId)
    {
        var player = _owner!;
        var door = player.Lookup!(doorId) ?? throw new InvalidDataException("Missing Chapter 1 door.");
        uint spell = _s.Book.CheckLeafHit(door: true).Id;
        if (_s.Snap.Target.Valid || doorId == player.PlayerOid || !player.Classes.Any(c => c.Known.Any(row => row.Contains(spell))))
            throw new InvalidDataException("Unexpected starting spell or target.");
        SelectCast(spell, "cast");
        SelectCast(spell, "self");
        player.HoveredOid = doorId;
        if (!SpellbookNative.FillSnapshot(_s.Snap) || _s.Snap.Target.Oid != doorId ||
            _s.Snap.Target.Kind != SpellTargetKind.Door || _s.Snap.Target.Pos != door.Position)
            throw new InvalidDataException("Missing real door target.");
        SelectCast(spell, "cast");
        player.HoveredOid = TargetSnapshot.Invalid;
        if (!SpellbookNative.FillSnapshot(_s.Snap) || _s.Snap.Target.Valid)
            throw new InvalidDataException("CX retained the hovered door.");
        SelectCast(spell, "cast");
        Console.WriteLine($"CX spell cast control spell={spell} target={doorId} ready={SpellbookNative.CastReady} direct={output.Casts.Count} cursor={output.Cursors.Count}");
        if (SpellbookNative.CastReady || output.Casts.Count != 0 || output.Cursors.Count != 0)
            throw new InvalidDataException("Recheck original spell command delivery.");
    }
}