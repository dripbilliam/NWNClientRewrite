using System.Buffers.Binary;
using System.Globalization;
using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using System.Text;
using CX.Services.Nui;
using CX.Services.Radial;
#if NWNANALOG_STANDALONE
using AppearanceTable = CX.Services.Nui.NuiModelView.IAppearanceTable;
using IconSource = CX.Services.Nui.NuiItemIcons.IconSource;
#else
using AppearanceTable = CX.Services.Nui.NuiModelTarget.IAppearanceTable;
using IconSource = CX.Services.Radial.RadialIcons.IconSource;
#endif

namespace NWNAnalog.AlloyHost;

internal delegate void NuiPieceWriter(string model, string anchor, float scale, bool follow,
    string bitmap, bool isPlt, string envmap, int parentIndex, bool graft, string itemPalette,
    ReadOnlySpan<int> rows, int scope, int equipmentSlot, bool optionalAnchor, bool primary);

// The view already owns the active talk table, catalog and item rules.
// These are synchronous facts for the current CX call only.
internal sealed unsafe partial class ChatConnection : NuiItemIcons.ILookInput, AppearanceTable
{
    private readonly delegate* unmanaged<long, int, byte*, int, int*, int*, int*, byte*, uint*, int> _lookRow;
    private readonly delegate* unmanaged<long, uint*, int, uint, int, byte*, int, float*, int*, int> _hand;
    private readonly delegate* unmanaged<long, int, int, int, ushort*, byte*, byte*, int*, int*, int*, byte*, int, int*, int, int*, uint, int*, int> _lookIcon;
    private readonly delegate* unmanaged<long, int, ushort*, byte*, int, byte*, int, int*, int, int*, int> _lookWorld;
    private readonly delegate* unmanaged<long, int, byte*, byte*, int, int> _appearance;
    private readonly delegate* unmanaged<long, int, int, byte*, int, int> _appearanceResource;
    private readonly delegate* unmanaged<long, uint, int> _creatureCount;
    private readonly delegate* unmanaged<long, uint, byte*, int, int> _creatureIdle;
    private readonly delegate* unmanaged<long, uint*, nint, int, byte*, byte*, float*, int*, byte*, int*, byte*,
        int*, int*, byte*, int, int*, int*, int*, int*, int*, int*, int> _creaturePiece;

    private readonly delegate* unmanaged<long, uint*, int, ushort*, byte*, byte*, int, ushort*, nint*, int> _armor;
    private readonly delegate* unmanaged<nint, void> _releaseArmor;

    private readonly delegate* unmanaged<long, uint, int, byte*, int, int> _materialParams;

    // These are the native MaterialShaderParam records, also used by the
    // object visual data loader. CX compares them byte for byte on each copy.
    internal void NuiValues(uint id, int source, DbId model, List<DbId>? riders, ref byte[] previous)
    {
        const int stride = 108;
        Span<byte> buffer = stackalloc byte[4 * stride];
        int length;
        fixed (byte* data = buffer) length = _materialParams(View, id, source, data, buffer.Length);
        if (length < 0 || length % stride != 0 || length / stride > ushort.MaxValue)
            throw new InvalidDataException("Invalid NUI material parameter list.");
        if (length > buffer.Length)
        {
            buffer = new byte[length];
            fixed (byte* data = buffer)
                if (_materialParams(View, id, source, data, length) != length)
                    throw new InvalidOperationException("NUI material source changed during read.");
        }
        if (!NuiModelDoll.ValuesMoved(buffer[..length], ref previous)) return;
        // The native list setter resets the model and its separate riders.
        // CX's setter handles the linked grafts, filters and parameter names.
        void Set(string name, string value, string filter)
        {
            MaterialParams.Set(model, name, value, filter, null);
            if (riders != null)
                foreach (var rider in riders) MaterialParams.Set(rider, name, value, filter, null);
        }
        static string Field(ReadOnlySpan<byte> bytes)
        {
            int end = bytes.IndexOf((byte)0);
            return Encoding.Latin1.GetString(end < 0 ? bytes : bytes[..end]);
        }
        Set("", "", "");
        for (int offset = 0; offset < length; offset += stride)
        {
            ReadOnlySpan<byte> row = buffer.Slice(offset, stride);
            string value;
            switch (BinaryPrimitives.ReadInt32LittleEndian(row))
            {
                case 1:
                    value = BinaryPrimitives.ReadInt32LittleEndian(row[88..]).ToString(CultureInfo.InvariantCulture);
                    break;
                case 2:
                    // The original setter takes four space-separated %f values.
                    value = FormattableString.Invariant($"{BinaryPrimitives.ReadSingleLittleEndian(row[92..]):F6} {BinaryPrimitives.ReadSingleLittleEndian(row[96..]):F6} {BinaryPrimitives.ReadSingleLittleEndian(row[100..]):F6} {BinaryPrimitives.ReadSingleLittleEndian(row[104..]):F6}");
                    break;
                default: continue;
            }
            Set(Field(row.Slice(21, 64)), value, Field(row.Slice(4, 16)));
        }
    }

    internal int NuiArmor(uint? id, int appearance, NuiModelGear.Dressing? dress, out nint pieces)
    {
        uint actor = id.GetValueOrDefault();
        bool armor = dress?.Armor == true, cloak = dress?.Cloak == true;
        if ((id.HasValue && !armor && !cloak) ||
            (armor && (dress!.ArmorParts.Length != 19 || dress.ArmorColors.Length != 6 ||
                       dress.ArmorPartColors.Length != 114)) ||
            (cloak && dress!.CloakColors.Length != 6))
            throw new InvalidDataException("Invalid CX armor or cloak fields.");
        nint value = 0;
        int count;
        fixed (ushort* words = armor ? dress!.ArmorParts : null)
        fixed (byte* colors = armor ? dress!.ArmorColors : null)
        fixed (byte* partColors = armor ? dress!.ArmorPartColors : null)
        fixed (ushort* cloakColors = cloak ? dress!.CloakColors : null)
            count = _armor(View, id.HasValue ? &actor : null, appearance, words, colors, partColors, cloak ? dress!.CloakModel : -1, cloakColors, &value);
        pieces = value;
        return count;
    }

    internal void ReleaseNuiArmor(nint pieces) => _releaseArmor(pieces);

    internal int NuiCreatureCount(uint id)
    {
        int count = _creatureCount(View, id);
        if (count < 0) throw new InvalidOperationException("Invalid NUI creature admission.");
        return count;
    }

    internal string? NuiCreatureIdle(uint id)
    {
        const int capacity = 128;
        byte* name = stackalloc byte[capacity];
        int length = _creatureIdle(View, id, name, capacity);
        if (length == -1) return null;
        if (length <= 0 || length > capacity)
            throw new InvalidOperationException("Invalid NUI creature idle input.");
        return Encoding.UTF8.GetString(name, length);
    }

    internal void NuiCreaturePiece(uint? id, nint dressed, int index, NuiPieceWriter write)
    {
        ArgumentNullException.ThrowIfNull(write);
        ArgumentOutOfRangeException.ThrowIfNegative(index);
        const int capacity = 128;
        byte* model = stackalloc byte[capacity];
        byte* anchor = stackalloc byte[capacity];
        byte* bitmap = stackalloc byte[capacity];
        byte* envmap = stackalloc byte[capacity];
        byte* palette = stackalloc byte[capacity];
        int* rows = stackalloc int[RadialIcons.PltRows];
        float scale;
        int follow, isPlt, parent, graft, count, scope, slot, optionalAnchor, primary;
        uint actor = id.GetValueOrDefault();
        if (_creaturePiece(View, id.HasValue ? &actor : null, dressed, index, model, anchor, &scale, &follow, bitmap, &isPlt, envmap,
                &parent, &graft, palette, capacity, rows, &count, &scope, &slot, &optionalAnchor, &primary) != 1 ||
            (count != 0 && count != RadialIcons.PltRows))
            throw new InvalidOperationException("Invalid or retired NUI creature piece.");
        // The read has returned before the viewport consumes any fields.
        write(Marshal.PtrToStringUTF8((nint)model)!, Marshal.PtrToStringUTF8((nint)anchor)!, scale,
            follow != 0, Marshal.PtrToStringUTF8((nint)bitmap)!, isPlt != 0,
            Marshal.PtrToStringUTF8((nint)envmap)!, parent, graft != 0,
            Marshal.PtrToStringUTF8((nint)palette)!, new ReadOnlySpan<int>(rows, count), scope, slot, optionalAnchor != 0, primary != 0);
    }

    public string? AppearanceIdle(int row) => AppearanceResource(row, body: false);
    public string? AppearanceBody(int row) => AppearanceResource(row, body: true);

    private string? AppearanceResource(int row, bool body)
    {
        if (row < 0) return null;
        const int capacity = 128;
        byte* name = stackalloc byte[capacity];
        int length = _appearanceResource(View, row, body ? 1 : 0, name, capacity);
        if (length == -1) return null;
        if (length <= 0 || length > capacity)
            throw new InvalidOperationException("Invalid NUI appearance resource input.");
        return Encoding.UTF8.GetString(name, length);
    }

    public int AppearanceRows()
    {
        int count = _appearance(View, -1, null, null, 0);
        if (count < -1) throw new InvalidOperationException("Lost active NUI appearance table owner.");
        return count;
    }

    public string? AppearanceCell(int row, string column)
    {
        if (row < 0 || string.IsNullOrEmpty(column) || column.Contains('\0')) return null;
        byte* local = stackalloc byte[128];
        fixed (byte* name = Encoding.UTF8.GetBytes(column + '\0'))
        {
            int length = _appearance(View, row, name, local, 128);
            if (length == -1) return null;
            if (length < 0) throw new InvalidOperationException("Lost active NUI appearance table owner.");
            if (length <= 128) return Encoding.UTF8.GetString(local, length);
            byte[] data = new byte[length];
            fixed (byte* p = data)
                if (_appearance(View, row, name, p, length) != length)
                    throw new InvalidOperationException("Appearance cell changed during read.");
            return Encoding.UTF8.GetString(data);
        }
    }

    public NuiItemIcons.IKnownItem? Item(uint clientId) => LiveClient.NuiItemAppearance(clientId);

    public NuiItemIcons.LookRow Row(int baseItem)
    {
        const int capacity = 256;
        byte* resource = stackalloc byte[capacity];
        byte* itemClass = stackalloc byte[capacity];
        int effects, cloaks, modelType;
        uint equipSlots;
        int known = _lookRow(View, baseItem, resource, capacity, &effects, &cloaks, &modelType, itemClass, &equipSlots);
        if (known is not (0 or 1) || effects < -1 || cloaks < -1 || modelType is < -1 or > 255)
            throw new InvalidOperationException("Lost active NUI appearance tables.");
        string name = known == 0 ? "" : Marshal.PtrToStringUTF8((nint)resource)!;
        string prefix = known == 0 ? "" : Marshal.PtrToStringUTF8((nint)itemClass)!;
        return new(known != 0, name, effects, cloaks, modelType, prefix, equipSlots);
    }

    private int ReadItemPalette(int baseItem, ReadOnlySpan<ushort> models, ReadOnlySpan<byte> colors,
        Span<int> rows, bool needName, out string? specialName, out bool layered)
    {
        if (models.Length != 19 || colors.Length != 6)
            throw new ArgumentException("Incomplete NUI item model inputs.");
        specialName = null;
        layered = false;
        const int capacity = RadialIcons.ResRefLen + 1;
        byte* special = stackalloc byte[capacity];
        int count, available;
        fixed (ushort* m = models)
        fixed (byte* c = colors)
        fixed (int* p = rows)
            available = _lookWorld(View, baseItem, m, c, needName ? 1 : 0, special, capacity,
                p, rows.Length, &count);
        if (available == 0) return -1;
        if (available != 1 || (count != 0 && count != RadialIcons.PltRows))
            throw new InvalidOperationException("Invalid NUI world item inputs.");
        if (needName && special[0] != 0) specialName = Marshal.PtrToStringUTF8((nint)special);
        layered = count != 0 && Row(baseItem).ModelType == 1;
        return count;
    }

    internal (string Anchor, float Scale, int[] Rows, bool Layered, bool OccupiesBoth) NuiHand(
        uint? actorId, int appearance, uint slot, int baseItem, ReadOnlySpan<ushort> models, ReadOnlySpan<byte> colors)
    {
        const int capacity = 128;
        byte* anchor = stackalloc byte[capacity];
        float scale;
        int both;
        uint actor = actorId.GetValueOrDefault();
        if (_hand(View, actorId.HasValue ? &actor : null, appearance, slot, baseItem, anchor, capacity, &scale, &both) != 1 ||
            both is not (0 or 1) || scale <= 0 || !float.IsFinite(scale))
            throw new InvalidOperationException("Invalid NUI creature equipment inputs.");
        Span<int> rows = stackalloc int[RadialIcons.PltRows];
        int count = ReadItemPalette(baseItem, models, colors, rows, false, out _, out bool layered);
        if (count < 0) throw new InvalidOperationException("Missing NUI equipment item inputs.");
        return (Marshal.PtrToStringUTF8((nint)anchor)!, scale, rows[..count].ToArray(), layered, both != 0);
    }

    public NuiModelView.IViewport? OpenItem(int baseItem, ReadOnlySpan<ushort> models,
        ReadOnlySpan<byte> colors, ReadOnlySpan<string> names, int width, int height)
    {
        if (names.Length > 3) throw new ArgumentException("Incomplete NUI item model inputs.");
        Span<int> rows = stackalloc int[RadialIcons.PltRows];
        int count = ReadItemPalette(baseItem, models, colors, rows, names.IsEmpty, out var special, out bool layered);
        if (count < 0) return null;
        // CX has named the ordinary parts. Only a ground model without
        // named parts needs the game's special armour or cloak resource.
        if (names.IsEmpty)
        {
            if (special == null) return null;
            names = new[] { special };
        }
        return LiveArea.OpenNuiItemViewport(names, rows[..count], layered, width, height);
    }

    public IconSource? Make(int baseItem, byte gender, byte effect, ReadOnlySpan<ushort> models,
        ReadOnlySpan<byte> colors, ReadOnlySpan<byte> partColors)
    {
        if (models.Length != 19 || colors.Length != 6 || partColors.Length != 114)
            throw new ArgumentException("Incomplete appearance fields.");
        return ReadIcon(0, baseItem, gender, effect, models, colors, partColors, out _);
    }

    internal IconSource? WorldItemIcon(uint item, byte gender, out bool rotate)
    {
        ArgumentOutOfRangeException.ThrowIfZero(item);
        return ReadIcon(item, -1, gender, 0, default, default, default, out rotate);
    }

    private IconSource? ReadIcon(uint item, int baseItem, byte gender, byte effect,
        ReadOnlySpan<ushort> models, ReadOnlySpan<byte> colors, ReadOnlySpan<byte> partColors, out bool rotate)
    {
        rotate = false;
        int canRotate = 0;
        const int max = RadialIcons.MaxLayers, stride = RadialIcons.ResRefLen + 1, capacity = max * RadialIcons.PltRows;
        byte* names = stackalloc byte[max * stride];
        int* rows = stackalloc int[capacity];
        int kind, width, height, count, layers;
        fixed (ushort* m = models)
        fixed (byte* c = colors, p = partColors)
            layers = _lookIcon(View, baseItem, gender, effect, m, c, p, &kind, &width, &height,
                names, max, rows, capacity, &count, item, &canRotate);
        if (layers == 0) return null;
        if ((uint)layers > max || (uint)count > capacity || width <= 0 || height <= 0 || canRotate is not (0 or 1))
            throw new InvalidOperationException("Invalid NUI item appearance inputs.");
        rotate = canRotate != 0;
        var resources = new string[layers];
        for (int i = 0; i < layers; ++i)
        {
            ReadOnlySpan<byte> text = new(names + i * stride, stride);
            int n = text.IndexOf((byte)0);
            if (n <= 0 || !Ascii.IsValid(text[..n])) throw new InvalidDataException("Invalid appearance resref.");
            resources[i] = Encoding.ASCII.GetString(text[..n]);
        }
        return new((IconKind)kind, width, height, resources, new ReadOnlySpan<int>(rows, count).ToArray());
    }
}
