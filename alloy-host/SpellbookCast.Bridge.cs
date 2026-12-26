#if NWNANALOG_STANDALONE
using System.Numerics;

namespace CX.Services.Spellbook;

internal sealed partial class SpellbookInput
{
    internal Action<uint, uint, Vector3, byte, byte, byte, bool>? DirectCast { get; set; }
    internal Action<long, bool>? Cursor { get; set; }
}
#endif