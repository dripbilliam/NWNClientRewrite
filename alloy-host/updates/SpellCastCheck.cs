using CX.Ui;
using CX.Framework;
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
        if (CheckContextOpen(door: command != "self", self: command == "self") != expected)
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
        uint selfSpell = _s.Book.CheckLeafHit(self: true).Id;
        var caster = _s.Snap.Classes.Single();
        byte ci = caster.MultiClassIdx;
        var slots = player.Classes[ci].Memorized[0];
        if (!SpellbookNative.CastReady || _s.Snap.Target.Valid || doorId == player.PlayerOid ||
            !slots.Any(s => s?.SpellId == spell && s.Readied != 0) ||
            !slots.Any(s => s?.SpellId == selfSpell && s.Readied != 0))
            throw new InvalidDataException("Expected two prepared wizard spells and no current target.");

        void Cursor(int count)
        {
            if (output.Cursors.Count != count || output.Cursors[^1].Sla)
                throw new InvalidDataException("Missing or duplicated CX spell target cursor.");
            RustHost.SpellUnpackId(output.Cursors[^1].Packed, out var id, out var index, out var domain,
                out var meta, out bool spontaneous);
            if (id != spell || index != ci || domain != 0 || meta != 0 || spontaneous)
                throw new InvalidDataException("Lost the original packed wizard cursor.");
        }

        void Sent(int casts, int cursors)
        {
            if (output.Casts.Count != casts || output.Cursors.Count != cursors)
                throw new InvalidDataException($"Unexpected requests. Direct {output.Casts.Count}, cursors {output.Cursors.Count}.");
        }

        if (_previousSnapshot is { } previous)
        {
            if (previous.PlayerOid != player.PlayerOid || previous == _s.Snap)
                throw new InvalidDataException("Reentry must replace the same player's snapshot.");
            SpellbookNative.CastSpell(previous, spell, ci, 0, 0, false, forceSelf: true);
            _previousSnapshot = null;
        }
        SpellbookNative.CastSpell(_s.Snap, spell, ci, 0, 3, false, forceSelf: true);
        Sent(0, 0);
        var cursor = player.Cursor;
        player.Cursor = null;
        try
        {
            SelectCast(spell, "cast");
            Sent(0, 0);
        }
        finally { player.Cursor = cursor; }
        SelectCast(spell, "cast");
        Sent(0, 1);
        Cursor(1);
        SelectCast(selfSpell, "self");
        Sent(1, 1);
        if (output.Casts[0] != new SpellCastCheck.Direct(selfSpell, player.PlayerOid, player.PlayerPos, ci, 0, 0, false))
            throw new InvalidDataException("Incorrect self cast.");
        player.HoveredOid = doorId;
        if (!SpellbookNative.FillSnapshot(_s.Snap) || _s.Snap.Target.Oid != doorId ||
            _s.Snap.Target.Kind != SpellTargetKind.Door || _s.Snap.Target.Pos != door.Position)
            throw new InvalidDataException("Missing real door target.");
        SelectCast(spell, "cast");
        Sent(2, 1);
        if (output.Casts[1] != new SpellCastCheck.Direct(spell, doorId, door.Position, ci, 0, 0, false))
            throw new InvalidDataException("Incorrect selected door cast.");

        var costs = player.MetaCosts;
        player.MetaCosts = [];
        try
        {
            if (SpellbookNative.FillSnapshot(_s.Snap) || SpellbookNative.CastReady)
                throw new InvalidDataException("Malformed caster retained a live action connection.");
            SpellbookNative.CastSpell(_s.Snap, spell, ci, 0, 0, false);
            Sent(2, 1);
        }
        finally { player.MetaCosts = costs; }
        player.HoveredOid = TargetSnapshot.Invalid;
        if (!SpellbookNative.FillSnapshot(_s.Snap) || _s.Snap.Target.Valid)
            throw new InvalidDataException("CX retained the hovered door.");
        SelectCast(spell, "cast");
        Sent(2, 2);
        Cursor(2);
        Console.WriteLine($"CX spell cast spell={spell} self={selfSpell} door={doorId} direct=2 cursor=2 packed=exact missing=refused invalid=refused");
    }

    // Deliberately hold the old snapshot across one reentry with the same player ID.
    private static SpellbookSnapshot? _previousSnapshot;
    internal static void RememberCastOwner() => _previousSnapshot = _s.Snap;

    internal static void CheckCastRelease(SpellCastCheck output, bool reentry)
    {
        var snap = _previousSnapshot ?? throw new InvalidDataException("Missing previous spell owner.");
        var cast = output.Casts[0];
        SpellbookNative.CastSpell(snap, cast.Spell, cast.Class, 0, 0, false, forceSelf: true);
        if (SpellbookNative.CastReady || output.Casts.Count != 2 || output.Cursors.Count != 2)
            throw new InvalidDataException("Retained spell action after retirement.");
        if (reentry) _previousSnapshot = null;
    }
}