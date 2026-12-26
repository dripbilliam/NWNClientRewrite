#if NWNANALOG_STANDALONE
using System.Numerics;
using CX.Framework;

namespace CX.Services.Spellbook;

internal sealed partial class SpellbookInput
{
    internal Action<uint, uint, Vector3, byte, byte, byte, bool>? DirectCast { get; set; }
    internal Action<long, bool>? Cursor { get; set; }
}

public sealed partial class SpellbookService
{
    // CX can choose a direct action if the target cursor is unavailable.
    // The session therefore supplies both outputs for the same player.
    internal static SpellbookInput? CastOwner =>
        _s.Ready && GameGate.InGame && _owner is { DirectCast: not null, Cursor: not null } player &&
        player == StandaloneSpellCatalog.Owner && player.PlayerOid is not (0 or TargetSnapshot.Invalid) &&
        _s.Snap.PlayerOid == player.PlayerOid && _s.Snap.CharacterKey == player.CharacterKey &&
        player.HasPlayerData() ? player : null;

    internal static bool OwnsCastSnapshot(SpellbookSnapshot snap) =>
        ReferenceEquals(snap, _s.Snap) && CastOwner != null;
}
#endif