using System.Text.Json;
using CX.Framework;
using CX.Ui;

namespace CX.Services.Spellbook;

internal sealed class SpellPreparationCheck
{
    internal readonly record struct Request(byte ClassIndex, byte Slot, bool Clear, byte Level = 0,
        uint SpellId = 0, byte DomainLevel = 0, byte Metamagic = 0);
    internal readonly List<Request> Requests = [];

    internal bool Prepare(byte cls, uint spell, byte slot, byte domain, byte meta)
    {
        Requests.Add(new(cls, slot, false, SpellId: spell, DomainLevel: domain, Metamagic: meta));
        return true;
    }

    internal bool Clear(byte cls, byte level, byte slot)
    {
        Requests.Add(new(cls, slot, true, level));
        return true;
    }
}

internal sealed partial class SpellbookWindow
{
    internal bool ShowsPreparedSlot(int slot) => _hits.Any(h => h.Kind == HitKind.MemSlot && h.Index == slot);

    internal (int X, int Y) PreparationHit(uint spell, int slot)
    {
        foreach (var h in _hits)
        {
            if (h.SpellId != spell || h.Y1 - h.Y0 < 2 ||
                (slot < 0 ? h.Kind != HitKind.KnownRow : h.Kind != HitKind.MemSlot || h.Index != slot)) continue;
            return ((int)((h.X0 + h.X1) / 2), (int)((h.Y0 + h.Y1) / 2));
        }
        throw new InvalidDataException($"Missing visible preparation hit for spell {spell}, slot {slot}.");
    }
}

public sealed partial class SpellbookService
{
    internal static void CheckPreparation(SpellPreparationCheck output, (byte Level, byte Slot, uint Spell) withdrawn, bool afterRedraw)
    {
        var (level, slot, spell) = withdrawn;
        var snap = _s.Snap;
        var cv = snap.Classes.Single();
        byte cls = cv.MultiClassIdx;
        var raw = _owner!.Classes[cls].Memorized[level];
        if (!KnobFile.Holding || _s.Book.SelectedLevel != level || !cv.MemorizesSpells)
            throw new InvalidDataException("Expected a full prepared level in an isolated profile.");
        const string name = "installed-wizard";
        var clear = new SpellPreparationCheck.Request(cls, slot, true, level);
        var prepare = new SpellPreparationCheck.Request(cls, slot, false, SpellId: spell);

        void Click(int index, int button)
        {
            var (x, y) = _s.Book.PreparationHit(spell, index);
            if (UiHost.HitTest(x, y) != _s.BookWin || !UiHost.DispatchMouseButton(true, button, x, y) ||
                !UiHost.DispatchMouseButton(false, button, x, y) || UiHost.HasPointerGrab)
                throw new InvalidDataException($"Failed spell preparation press at {x},{y}.");
        }

        if (!afterRedraw)
        {
            var original = raw[slot] ?? throw new InvalidDataException("No prepared spell to remove.");
            if (original.SpellId != spell || raw.Any(s => s == null) || !cv.Memorized[level][slot].Readied ||
                SpellbookStore.ListMemLoadouts(snap.CharacterKey, cv.ClassId).Count != 0)
                throw new InvalidDataException("Expected a full level and an unused private profile.");
            _s.Book.OnSaveMemLoadout!(cv, name);
            var saved = new CxLoadoutEntry[SpellbookStore.MaxLoadoutEntries];
            int n = SpellbookStore.LoadMemLoadout(snap.CharacterKey, cv.ClassId, name, saved);
            if (n != cv.Memorized.Sum(rows => rows.Count(m => !m.IsEmpty)) ||
                saved.Take(n).Count(s => s.Level == level && s.SpellId == spell) != 2)
                throw new InvalidDataException("The CX loadout lost a prepared spell.");
            _s.Book.OnApplyMemLoadout!(cv, name);
            Click(-1, 1);
            if (output.Requests.Count != 0)
                throw new InvalidDataException("Full spell level or unchanged loadout sent a request.");

            Click(slot, 3);
            HoverSpellAction("forget");
            if (!StandaloneKey(WindowInput.Return) || _s.CtxMenu.Open || !_s.Book.Open ||
                UiHost.AnySuppressChords || !ReferenceEquals(raw[slot], original) || cv.Memorized[level][slot].IsEmpty)
                throw new InvalidDataException("Forget did not close cleanly or changed server data.");

            if (!SpellbookNative.MemReady || !output.Requests.SequenceEqual([clear]))
                throw new InvalidDataException("Forget did not deliver exactly the selected slot.");
            // This exact withdrawal was captured from the installed Chapter 1 session.
            raw[slot] = null;
            return;
        }

        // DrawBook must have taken the new snapshot and redrawn the physical rows.
        try
        {
            if (raw[slot] != null || _s.Book.ShowsPreparedSlot(slot) || !cv.Memorized[level][slot].IsEmpty ||
                snap.ReadySpells.Single(s => s.SpellId == spell).UsesLeft != 1 ||
                cv.Memorized[level].Count(m => m.SpellId == spell) != 1)
                throw new InvalidDataException("The CX book did not receive the physical slot change.");
            var entries = new CxLoadoutEntry[SpellbookStore.MaxLoadoutEntries];
            int count = SpellbookStore.LoadMemLoadout(snap.CharacterKey, cv.ClassId, name, entries);
            if (count == 0) throw new InvalidDataException("The loadout disappeared before apply.");
            if (_previousSnapshot is { } old)
            {
                var retired = old.Classes.Single();
                if (old.PlayerOid != snap.PlayerOid || old == snap || retired == cv ||
                    SpellbookNative.ApplyMemLoadout(retired, old, entries.AsSpan(0, count)) != 0 ||
                    SpellbookNative.ApplyMemLoadout(retired, snap, entries.AsSpan(0, count)) != 0 ||
                    SpellbookNative.ApplyMemLoadout(cv, old, entries.AsSpan(0, count)) != 0)
                    throw new InvalidDataException("A retired loadout crossed player sessions.");
            }

            var player = _owner!;
            player.Memorize = null;
            try
            {
                if (SpellbookNative.MemReady || SpellbookNative.SendUnmemorize(cls, level, slot) ||
                    SpellbookNative.ApplyMemLoadout(cv, snap, entries.AsSpan(0, count)) != 0)
                    throw new InvalidDataException("Part of a loadout survived callback withdrawal.");
            }
            finally { player.Memorize = output.Prepare; }
            if (SpellbookNative.SendMemorize(cls, spell, slot, 0, 3))
                throw new InvalidDataException("CX accepted multiple metamagic bits.");

            int refused = 0;
            player.Memorize = (_, _, _, _, _) => { refused++; return false; };
            player.Unmemorize = (_, _, _) => { refused++; return false; };
            try
            {
                if (SpellbookNative.SendMemorize(cls, spell, slot, 0, 0) ||
                    SpellbookNative.SendUnmemorize(cls, level, slot) || refused != 2)
                    throw new InvalidDataException("The CX sender lost a queue refusal.");
            }
            finally { player.Memorize = output.Prepare; player.Unmemorize = output.Clear; }
            if (!output.Requests.SequenceEqual([clear])) throw new InvalidDataException("Unexpected spell request.");

            // Exercise two independent choices against the same disclosed empty slot.
            Click(-1, 1);
            if (!output.Requests.SequenceEqual([clear, prepare]))
                throw new InvalidDataException("The known spell missed its empty slot.");
            _s.Book.OnApplyMemLoadout!(cv, name);
            if (!output.Requests.SequenceEqual([clear, prepare, prepare]) ||
                raw[slot] != null || !cv.Memorized[level][slot].IsEmpty)
                throw new InvalidDataException("The CX loadout changed a different slot or mutated server data.");
            Console.WriteLine("CX spell prepare requests=" + JsonSerializer.Serialize(output.Requests,
                new JsonSerializerOptions { PropertyNamingPolicy = JsonNamingPolicy.CamelCase }));
        }
        finally
        {
            SpellbookStore.DeleteMemLoadout(snap.CharacterKey, cv.ClassId, name);
            if (SpellbookStore.ListMemLoadouts(snap.CharacterKey, cv.ClassId).Count != 0)
                throw new InvalidDataException("Could not release the private loadout.");
        }
    }

    internal static void CheckPreparationRelease(SpellPreparationCheck output, bool reentry)
    {
        var clear = output.Requests[0];
        var prepare = output.Requests[1];
        if (SpellbookNative.MemReady ||
            SpellbookNative.SendMemorize(prepare.ClassIndex, prepare.SpellId, prepare.Slot, 0, 0) ||
            SpellbookNative.SendUnmemorize(clear.ClassIndex, clear.Level, clear.Slot) ||
            output.Requests.Count != 3)
            throw new InvalidDataException("Spell preparation survived player release.");
        Console.WriteLine($"CX spell prepare reentry={reentry} forget=1 click=1 loadout=1 refused=2 released=True");
    }
}