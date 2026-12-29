#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using System.Text;
using System.Text.Json;
using CX.Services.Inventory;

namespace NWNAnalog.AlloyHost;

// Only the item disclosure and the public window delegate cross this boundary.
// InventoryWindow still decodes colour tokens and owns stacks, suppression and draw.
internal sealed partial class InventoryConnection
{
    [DllImport("nwn_inventory_tooltip", CallingConvention = CallingConvention.Cdecl)]
    private static extern unsafe nuint nwn_inventory_tooltip(byte* name, nuint nameLength,
        int mode, byte* text, nuint textLength, byte* result, nuint capacity);

    internal static (string Name, int Mode, byte[] Text, byte[] NameBytes) ItemText(string fields)
    {
        using var doc = JsonDocument.Parse(fields);
        var row = doc.RootElement;
        return (row.GetProperty("name").GetString() ?? throw new InvalidDataException("Missing item name."),
            row.GetProperty("field2b8").GetInt32(),
            row.GetProperty("field2c0").GetBytesFromBase64(),
            row.GetProperty("nameBytes").GetBytesFromBase64());
    }

    private InventoryWindow? _tooltipOwner;

    internal void AttachItemText()
    {
        var owner = Window;
        owner.TipOf = ReadItemText;
        _tooltipOwner = owner;
    }

    internal void ReleaseItemText()
    {
        if (_tooltipOwner != null) _tooltipOwner.TipOf = null;
        _tooltipOwner = null;
    }

    private unsafe string ReadItemText(uint id)
    {
        if (_tooltipOwner == null || !Input.Items.TryGetValue(id, out var row)) return "";
        var name = row.TooltipName ?? throw new InvalidDataException("Missing inventory name bytes.");
        // Already wire bytes, including inline colour payloads outside the session code page.
        var text = row.OverrideText ?? [];
        // Same byte capacity as CX.Framework.RustHost.InvItemTooltip.
        Span<byte> result = stackalloc byte[4096];
        fixed (byte* n = name, t = text, r = result)
        {
            nuint count = nwn_inventory_tooltip(n, (nuint)name.Length, row.OverrideMode,
                t, (nuint)text.Length, r, (nuint)result.Length);
            if (count > (nuint)result.Length) throw new InvalidDataException("Invalid CX item tooltip length.");
            return Encoding.Latin1.GetString(result[..(int)count]);
        }
    }
}
#endif
