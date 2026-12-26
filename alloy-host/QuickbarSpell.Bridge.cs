#if NWNANALOG_STANDALONE
namespace CX.Services.Quickbar;

// Native data only. The retained version declares these in QuickbarNative.
internal readonly record struct QuickbarProperty(ushort PropertyName, ushort SubType);
internal sealed record QuickbarItem(int BaseItem, QuickbarProperty[] ActiveProperties);
internal sealed record QuickbarSpell(byte[] IconResRef, uint[] SubRadialList);

/// <summary>Borrow the current item's active properties, iprp_spells.SpellIndex and spell rows
/// from the client. Missing rows return null, missing spell indices return -1.</summary>
internal interface IQuickbarSpellSource
{
    QuickbarItem? Item(uint oid);
    int SpellIndex(ushort subType);
    QuickbarSpell? SpellAt(int spellId);
}
#endif