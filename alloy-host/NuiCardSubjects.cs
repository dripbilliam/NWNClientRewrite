using System.Globalization;
using System.Text;
using CX.Services.Chat;
using CX.Services.Panels;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // CX passes the client object id. Only read the current connection's
    // disclosed records, never a subject retained from a previous hover.
    internal static PanelSubject NuiCardSubject(uint item)
    {
        if (_nui == null || _deviceConnection < 0 || _area is not { } area || _chat is not { } chat ||
            !ChatService.StandaloneAreaActive) return default;
        RequireOwner();
        if (area.Inventory is { } player && player.Input.Items.TryGetValue(item, out var record) ||
            area.AssociateInventory is { } associate && associate.Input.Items.TryGetValue(item, out record))
            return new(record.Name, record.StackSize.ToString(CultureInfo.InvariantCulture));
        return area.NuiWorldCardSubject(item, chat);
    }
}

internal sealed partial class LiveArea
{
    // Card icons, like server NUI images, require the actual disclosed
    // layer sources. The regular inventory already owns its own layers.
    internal static bool NuiCardIcon(uint item)
    {
        if (LiveClient.FrameArea is not { } area) return false;
        if (area._readingNuiImage) throw new InvalidOperationException("Nested card image lookup.");
        area._readingNuiImage = true;
        try
        {
#if NWNANALOG_STANDALONE
            // ItemArtwork.ForHandle reads the current source after disclosure.
            return area.NuiItemDisclosed(item, LiveClient.NuiAppearances());
#else
            return area.NuiItemDisclosed(item, LiveClient.NuiAppearances()) &&
                CX.Services.Radial.RadialIcons.FindStandaloneItem(item) != null;
#endif
        }
        finally { area._readingNuiImage = false; }
    }

    // Use the same live ground/gear admission as NuiItemDisclosed, without
    // publishing an icon or retaining the appearance for a text lookup.
    internal unsafe PanelSubject NuiWorldCardSubject(uint item, ChatConnection chat)
    {
        Span<byte> buffer = stackalloc byte[256];
        int length = 0, stack = 0;
        for (int attempt = 0; attempt < 2; ++attempt)
        {
            NuiWorldItemInput input;
            fixed (byte* name = buffer)
                if (!chat.TryNuiWorldItem(item, out input, name, buffer.Length, &length, &stack)) return default;
            if (AdmittedNuiItemSource(item, input, chat) == null) return default;
            if (length <= buffer.Length)
                return new(Encoding.UTF8.GetString(buffer[..length]), stack.ToString(CultureInfo.InvariantCulture));
            if (attempt == 0) buffer = new byte[length];
        }
        throw new InvalidOperationException("NUI item name changed during read.");
    }
}
