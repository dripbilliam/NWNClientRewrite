using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy;
using CX.Framework;
using CX.Services.Nui;
using CX.Services.NuiItems;
using CX.Services.Quickbar;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ServerNuiSession
{
    internal ServerNuiSession(ExtenderLog log, Func<uint, string> text, Func<uint, bool> disclosed,
        Func<NuiItemIcons.ILookInput>? looks = null)
        : this(log, text, disclosed, looks, LiveArea.LoadNuiImage,
            static release => LiveClient.FrameArea?.SweepNuiEquipmentIcons(release)) { }

    internal void StartHeld(ExtenderLog log) => StartHeld(log, LiveClient.NuiCardSubject, LiveArea.NuiCardIcon);
}

public static unsafe partial class LiveClient
{
    private static ServerNuiSession? _nui;

    internal static InventoryAppearance? NuiItemAppearance(uint item)
    {
        if (_area?.NuiItemInventory(item) is { } owner)
            return owner.Appearances.GetValueOrDefault(item);
        return _area?.NuiWorldItemAppearance(item);
    }

    private static ServerNuiSession Nui(long connection)
    {
        RequireDevice(connection);
        return _nui ?? throw new InvalidOperationException("No server NUI session.");
    }

    internal static bool NuiCovers(float x, float y) =>
        _nui != null && _nui.Covers((int)x, (int)y);

    internal static ChatConnection? NuiAppearances() => _chat;

    internal static (string? Type, string? Body, string? Idle) NuiTrialBlank(int row) =>
        (_chat?.AppearanceCell(row, "MODELTYPE"), _chat?.AppearanceBody(row), _chat?.AppearanceIdle(row));

    internal static (int Rows, string? Model, string? Idle) NuiTrialAppearance(int row)
    {
        if (_chat == null) return (-1, null, null);
        // CX's hostile.policy names the maximum row. This trial uses the
        // installed table, so a parsed row and an available one differ.
        var absent = NuiModelTarget.Parse("app:65535");
        if (absent.Kind != TargetKind.Appearance || absent.Row != NuiModelTarget.MaxRow ||
#if NWNANALOG_STANDALONE
            NuiModelTarget.AppearanceKnown(absent.Row) || NuiModelTarget.AppearanceCell(absent.Row, "RACE") != null)
#else
            NuiModelTarget.AppearanceKnown(absent.Row, _chat) || _chat.AppearanceCell(absent.Row, "RACE") != null)
#endif
            throw new InvalidDataException("CX accepted an unavailable appearance row.");
        return (_chat.AppearanceRows(), _chat.AppearanceCell(row, "RACE"), _chat.AppearanceIdle(row));
    }

    internal static bool NuiTrialWorn(uint item) => item != NuiModelDoll.InvalidId &&
        _area?.Inventory?.Input.Worn.Contains(item) == true;

    private static object? NuiReceipt() => !LiveArea.IsPrivateMenuTrial() || _nui == null ? null : new
    {
        windows = _nui.Count, documents = _nui.Probe == null ? null : _nui.TrialDocuments(),
        messages = _nui.Applied, pending = _nui.Pending, jui = _nui.Resources,
        submitted = _nui.Submitted, live = NuiFlush.StandaloneLive, widgets = NuiService.Activity.Drawn,
        commands = NuiFlush.StandaloneCommands, probe = NuiTrialProbe?.Receipt()
    };

    [UnmanagedCallersOnly]
    public static int ReceiveNui(long connection, byte* buffer, int length)
    {
        try
        {
            if (buffer == null || length <= 0) throw new InvalidDataException("Missing server NUI input.");
            Nui(connection).Receive(new ReadOnlySpan<byte>(buffer, length));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NuiUpdate(long connection, int generation)
    {
        try
        {
            var session = Nui(connection);
#if NWNANALOG_STANDALONE
            // Continue admitted documents across a loading cover. Do not
            // resolve an incoming JUI against the previous area's catalog.
            session.CatalogGeneration = _area is { Ready: true } area && area.Generation == generation
                ? generation : null;
            session.Update(session.CatalogGeneration.HasValue ? _resources : null);
#endif
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NuiDebug(long connection, int enabled, int* count)
    {
        try
        {
            if (count == null) throw new ArgumentNullException(nameof(count));
            *count = Nui(connection).PollBindDiagnostics(InputBit(enabled));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    private static bool CanDrainNui(ServerNuiSession session)
    {
#if NWNANALOG_STANDALONE
        return _area is { Ready: true } area && session.CatalogGeneration == area.Generation;
#else
        return _area != null;
#endif
    }

    [UnmanagedCallersOnly]
    public static int ReadNuiEvent(long connection, nint context, delegate* unmanaged<nint, byte*, void> emit)
    {
        try
        {
            if (context == 0 || emit == null) throw new ArgumentNullException(nameof(emit));
            var session = Nui(connection);
            if (!CanDrainNui(session) || _resources == null) return 0;
            session.Drain(_resources);
            if (session.Next() is { } reply)
                fixed (byte* p = Encoding.UTF8.GetBytes(reply + "\0")) emit(context, p);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NuiPointer(long connection, int x, int y, int button, int down, int scroll, int* covered)
    {
        try
        {
            if (covered == null) throw new ArgumentNullException(nameof(covered));
            var session = Nui(connection);
            if (button == Nuklear.Left && session.Pending != 0 && CanDrainNui(session) && _resources != null)
                session.Drain(_resources);
            *covered = session.Pointer(x, y, button, InputBit(down), scroll) ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NuiWindowPointer(long connection, int x, int y, int modifiers)
    {
        try
        {
            if ((uint)modifiers > 7) throw new ArgumentOutOfRangeException(nameof(modifiers));
            Nui(connection).WindowPointer(x, y, WindowFieldKeys.Modifiers(
                (modifiers & 1) != 0, (modifiers & 2) != 0, (modifiers & 4) != 0));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NuiCursor(long connection, int x, int y, int requested, int target, int* selected)
    {
        try
        {
            if (selected == null) throw new ArgumentNullException(nameof(selected));
            _ = Nui(connection);
            int held = HeldImageService.HoldsCursor ? HeldImageService.HeldCursor : UiInputService.NoCursor;
            *selected = UiInputService.CursorFor(requested, UiHost.HitTest(x, y) != null, InputBit(target), held);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NuiEscape(long connection, int modifiers, int modal, int cutscene, int typing, int* consumed)
    {
        try
        {
            if (consumed == null) throw new ArgumentNullException(nameof(consumed));
            var session = Nui(connection);
            var under = new UiInputService.EscUnder(InputBit(modal), InputBit(cutscene),
                session.Owner.Live.Context, session.Editing, InputBit(typing));
            int mods = QuickbarService.StandaloneModifiers((modifiers & 1) != 0, (modifiers & 2) != 0, (modifiers & 4) != 0);
            // Ordinary Escape still belongs to the existing foreground keyboard route.
            *consumed = ItemDragService.Dragging && UiInputService.PumpKeyDown(0x1B, mods, under) ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NuiEditing(long connection, int* editing)
    {
        try
        {
            if (editing == null) throw new ArgumentNullException(nameof(editing));
            *editing = Nui(connection).Editing ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NuiMenuKey(long connection, int key, int modifiers, int* consumed)
    {
        try
        {
            if (consumed == null) throw new ArgumentNullException(nameof(consumed));
            Nui(connection);
            int mods = QuickbarService.StandaloneModifiers((modifiers & 1) != 0, (modifiers & 2) != 0, (modifiers & 4) != 0);
            *consumed = ItemMenuService.IsOpen && UiHost.DispatchKeyPumpSwallow(checked((uint)key), mods) ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int NuiKey(long connection, int key, int down, int unicode, int modifiers, int* consumed)
    {
        try
        {
            if (consumed == null) throw new ArgumentNullException(nameof(consumed));
            *consumed = Nui(connection).Key(key, InputBit(down), unicode, modifiers) ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
