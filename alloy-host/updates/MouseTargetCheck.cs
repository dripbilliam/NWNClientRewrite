using System.Text.Json;
using CX.Services.Camera;
using CX.Services.Spellbook;

namespace NWNAnalog.Upgrade;

internal static unsafe class MouseTargetCheck
{
    internal static void Run(SpellbookInput player, uint door, int[] fields)
    {
        if (sizeof(MouseLookService.WindowAction) != 40 || player.Lookup?.Invoke(door) is not { } hover)
            throw new InvalidDataException("Missing installed mouse target or action layout.");
        using var file = JsonDocument.Parse(File.ReadAllBytes(Environment.GetEnvironmentVariable("NWNANALOG_SPELL_INPUTS")!));
        int serial = 0, dual = 0, hostile = 0, ground = 0;
        foreach (var prompt in file.RootElement.GetProperty("mouseActions").EnumerateArray())
        {
            int spell = prompt[0].GetInt32();
            int[] values = prompt[1].Deserialize<int[]>()!;
            fixed (int* pairs = values)
            {
                var action = MouseLookService.WindowAction.Borrow(++serial, player.PlayerOid, door,
                    hover.Type, spell, pairs, values.Length, player);
                if (action.Player != player.PlayerOid || action.Hovered != door || action.HoveredKind != hover.Type ||
                    action.Serial != serial || action.SpellId != spell || action.Pairs != pairs ||
                    action.PairCount * 2 != values.Length || action.TargetType != fields[spell * 16 + 1] ||
                    (action.Hostile != 0) != (fields[spell * 16 + 4] != 0))
                    throw new InvalidDataException("Changed CX action or spell fields.");
                if (action.Hostile != 0) ++hostile;
                if ((action.TargetType & 3) == 3)
                {
                    if (values.Length < 4 || values[0] != 5 || values[2] != 5)
                        throw new InvalidDataException("Lost repeated self and creature entries.");
                    ++dual;
                }
                int j = 0;
                int[] kinds = [5, 5, 2, 6, 10, 9, 7];
                for (int i = 0; i < kinds.Length; ++i)
                    if ((action.TargetType & (1 << i)) != 0)
                    {
                        if (values[j++] != kinds[i] || values[j++] != 29)
                            throw new InvalidDataException("Incorrect spell cursor pair.");
                        if (kinds[i] == 2) ++ground;
                    }
                if (j != values.Length) throw new InvalidDataException("Extra spell cursor pair.");
            }
        }
        if (dual == 0 || hostile == 0 || ground == 0) throw new InvalidDataException("Incomplete spell target coverage.");

        int* kit = stackalloc int[] { 2,55,5,55,10,55,9,55 };
        var item = MouseLookService.WindowAction.Borrow(1, player.PlayerOid, TargetSnapshot.Invalid, 0, -1, kit, 8, null);
        if (item.PairCount != 4 || item.Pairs != kit || item.TargetType != 0 || item.Hostile != 0 || item.SpellId != -1)
            throw new InvalidDataException("Nonspell prompt inherited stale spell flags.");
        int rejected = 0;
        void Refuse(int kind, int spell, int[] values, SpellbookInput? source)
        {
            fixed (int* pairs = values)
            {
                try { MouseLookService.WindowAction.Borrow(1, player.PlayerOid, door, kind, spell, pairs, values.Length, source); }
                catch (InvalidDataException) { ++rejected; return; }
            }
            throw new InvalidDataException("Admitted invalid target facts.");
        }
        Refuse(0, -1, [5,17], null);
        Refuse(hover.Type, -1, [5], null);
        Refuse(hover.Type, -1, [-1,17], null);
        Refuse(hover.Type, -1, [5,-1], null);
        Refuse(hover.Type, fields.Length / 16, [5,29], player);
        Refuse(hover.Type, 0, [5,29], null);
        Refuse(hover.Type, 0, [5,29], new SpellbookInput { PlayerOid = player.PlayerOid });
        Console.WriteLine($"CX mouse actions rows={serial} duplicate={dual} hostile={hostile} ground={ground} rejected={rejected}");
    }
}