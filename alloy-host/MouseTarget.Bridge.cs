#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Services.Spellbook;

namespace CX.Services.Camera;

public sealed unsafe partial class MouseLookService
{
    // Pairs are the current action's ordered (object type, cursor) entries.
    // No borrowed pointer may survive the synchronous activation call.
    [StructLayout(LayoutKind.Sequential)]
    internal struct WindowAction
    {
        public int Serial;
        public uint Player, Hovered;
        public int HoveredKind, SpellId;
        public ushort TargetType;
        public byte Hostile;
        public int PairCount;
        public int* Pairs;

        internal static WindowAction Borrow(int serial, uint player, uint hovered, int kind, int spell,
                                            int* pairs, int words, SpellbookInput? source)
        {
            if (serial <= 0 || player is 0 or TargetSnapshot.Invalid || kind is < 0 or > 255 ||
                (hovered is 0 or TargetSnapshot.Invalid) != (kind == 0) || spell < -1 ||
                words < 0 || (words & 1) != 0 || words != 0 && pairs == null)
                throw new InvalidDataException("Invalid CX target action.");
            for (int i = 0; i < words; i += 2)
                if (pairs[i] is < 1 or > 255 || pairs[i + 1] is < 0 or > ushort.MaxValue)
                    throw new InvalidDataException("Invalid CX target cursor pair.");
            var action = new WindowAction
            {
                Serial = serial, Player = player, Hovered = hovered, HoveredKind = kind, SpellId = spell,
                PairCount = words / 2, Pairs = words == 0 ? null : pairs
            };
            if (spell >= 0)
            {
                if (source == null || source.PlayerOid != player || StandaloneSpellCatalog.Owner != source ||
                    SpellbookNative.GetSpellInfo((uint)spell) is not { } row)
                    throw new InvalidDataException("Missing or stale CX target spell.");
                action.TargetType = row.TargetType;
                action.Hostile = (byte)(row.Hostile ? 1 : 0);
            }
            return action;
        }
    }
}
#endif