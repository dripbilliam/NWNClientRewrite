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
            Click(-1, 1);
            _s.Book.OnApplyMemLoadout!(cv, name);
            if (SpellbookNative.MemReady || output.Requests.Count != 0)
                throw new InvalidDataException("Preparation control unexpectedly reached an output.");
            Console.WriteLine($"CX spell prepare control spell={spell} slot={slot} redrawn=True ready=False requests=0");
        }
        finally
        {
            SpellbookStore.DeleteMemLoadout(snap.CharacterKey, cv.ClassId, name);
            if (SpellbookStore.ListMemLoadouts(snap.CharacterKey, cv.ClassId).Count != 0)
                throw new InvalidDataException("Could not restore the current spellbook.");
        }
    }
}