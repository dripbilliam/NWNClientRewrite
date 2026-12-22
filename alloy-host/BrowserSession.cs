using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // A browser dialog can be the only CX scene (from a browser tab) or a
    // modal in the already-open Multiplayer catalog. Never open two catalogs.
    private static LiveArea.BrowserPanel? _preBrowser, _preNotice;
    private static bool _preBrowserShown, _preNoticeShown;
    private static int _preBrowserRetired, _preNoticeRetired;

    private static void RequirePregame(int view)
    {
        RequireOwner();
        if (view <= 0 || (_preMain?.View ?? _preBrowser?.View) != view ||
            _area != null || GameGate.InModule || _ui == 0 || _resources == null ||
            !ReferenceEquals(_resources, TexRegistry.SessionSource))
            throw new InvalidOperationException("Stale pregame menu owner.");
    }

    private static LiveArea.BrowserPanel RequireBrowser(int view, bool presented = false, bool allowLevel = false)
    {
        if (allowLevel && (_levelPanel?.View == view || _levelNotice?.View == view))
        {
            var level = RequireLevel(view);
            if (presented && !BrowserPresented(level)) throw new InvalidOperationException("Unpresented level-up window.");
            return level;
        }
        if (_loginPanel?.View == view) return RequireLogin(view, presented);
        RequirePregame(_preMain?.View ?? _preBrowser?.View ?? -1);
        var panel = _preNotice?.View == view ? _preNotice : _preBrowser;
        if (panel == null || panel.View != view || presented && !BrowserPresented(panel))
            throw new InvalidOperationException("Stale browser dialog owner.");
        return panel;
    }

    private static bool BrowserPresented(LiveArea.BrowserPanel panel) =>
        _window?.Aligned == true && (_loginPanel != null ? panel == _loginPanel && _loginShown :
                                     panel == _levelPanel || panel == _levelNotice ? panel == (_levelNotice ?? _levelPanel) && LevelCanPick :
                                     panel == _preNotice ? _preNoticeShown : _preBrowserShown);

    private static void DropNotice()
    {
        _preNoticeShown = false;
        var notice = _preNotice;
        _preNotice = null;
        if (notice == null) return;
        _preNoticeRetired = notice.View;
        notice.Dispose();
    }

    private static void DropBrowser()
    {
        _preBrowserShown = false;
        var dialog = _preBrowser;
        _preBrowser = null;
        if (dialog != null) _preBrowserRetired = dialog.View;
        try { DropNotice(); }
        finally { dialog?.Dispose(); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreBrowserOpen(int parentView, int view, int role)
    {
        try
        {
            if (view <= parentView || view <= Math.Max(_preBrowserRetired, _preNoticeRetired) || role is not (>= 2 and <= 4 or 14 or 18 or 26 or 27 or 32))
                throw new InvalidOperationException("Stale browser dialog admission.");
            if (_levelPanel?.View == parentView)
            {
                OpenLevelNotice(parentView, view, role);
                return 0;
            }
            if (_preBrowser != null)
            {
                // Each nested dialog belongs to its own admitted parent.
                if ((RequireBrowser(parentView).Role, role) is not ((3, 4) or (13, 14) or (25, 26 or 27) or (28, 26) or (31, 32) or (34, 18)) || _preNotice != null)
                    throw new InvalidOperationException("Invalid browser notice owner.");
                _preBrowserShown = false;
                if (role is 18 or 32) _preBrowser.BlurEditors();
                _preNotice = new LiveArea.BrowserPanel(_resources!, view, role);
                return 0;
            }
            var menu = RequirePreMain(parentView);
            if (!menu.Multiplayer || role is 14 or 18 or 26 or 27 or 32) throw new InvalidOperationException("Invalid browser dialog owner.");
            _preMainShown = false;
            menu.CutHint();
            _preBrowser = new LiveArea.BrowserPanel(_resources!, view, role);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreBrowserRef(int view, int slot, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = RequireBrowser(view, allowLevel: true).Reference(slot);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreBrowserLabel(int view, int slot, byte* text)
    {
        try { RequireBrowser(view, allowLevel: true).Label(slot, Text(text)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreBrowserPlace(int view, int x, int y, int pressed, int hover, int focus, int checkedState, int pending)
    {
        try { RequireBrowser(view, allowLevel: true).Place(x, y, pressed, hover, focus, checkedState, InputBit(pending)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreInformationVoice(int view, int selected)
    {
        try { RequireBrowser(view).InformationVoice(selected); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreAppearancePlace(int view, int x, int y, int pressed, int hover, int enabled,
        int board, int skin, int hair, int tattoo1, int tattoo2)
    {
        try
        {
            RequireBrowser(view).PlaceAppearance(x, y, pressed, hover, enabled, board, skin, hair, tattoo1, tattoo2);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreAppearanceColor(int view, int x, int y, float* output)
    {
        try
        {
            if (output == null) throw new ArgumentNullException(nameof(output));
            RequireBrowser(view, true).AppearanceColor(x, y).CopyTo(new Span<float>(output, 2));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreDetailsPlace(int view, int x, int y, int pressed, int hover, int enabled, int checks,
                                      int scroll, float sizeTime, float* metrics)
    {
        try
        {
            if (metrics == null) throw new ArgumentNullException(nameof(metrics));
            RequireBrowser(view).PlaceDetails(x, y, pressed, hover, enabled, checks, scroll, sizeTime)
                .CopyTo(new Span<float>(metrics, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreDetailsRail(int view, float time, float offset, byte* up, byte* down)
    {
        try { RequireBrowser(view).SetDetailsRail(time, offset, Text(up), Text(down)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreDomainsPlace(int view, int x, int y, int pressed, int hover, int enabled,
        int oneId, int twoId, int availableIndex, int chosenIndex)
    {
        try
        {
            RequireBrowser(view, allowLevel: true).Place(x, y, pressed, hover, -1, enabled, false,
                domains: (oneId, twoId, availableIndex, chosenIndex));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreSpellsPlace(int view, int x, int y, int pressed, int hover, int enabled, int availableSelected,
        int knownSelected, int busy, int level, int empty, int cannotLearn)
    {
        try
        {
            RequireBrowser(view, allowLevel: true).Place(x, y, pressed, hover, -1, enabled, InputBit(busy),
                feats: (availableSelected, knownSelected), spells: (level, InputBit(empty), InputBit(cannotLearn)));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreFeatsPlace(int view, int x, int y, int pressed, int hover, int enabled, int availableSelected, int knownSelected, int busy)
    {
        try
        {
            RequireBrowser(view, allowLevel: true).Place(x, y, pressed, hover, -1, enabled, InputBit(busy), feats: (availableSelected, knownSelected));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreSkillsPlace(int view, int x, int y, int pressed, int hover, int enabled, int selected, int busy)
    {
        try { RequireBrowser(view, allowLevel: true).Place(x, y, pressed, hover, -1, enabled, InputBit(busy), skill: selected); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreRadioPlace(int view, int x, int y, int pressed, int hover, int enabled, int selected)
    {
        try { RequireBrowser(view, allowLevel: true).Place(x, y, pressed, hover, -1, enabled, false, selected); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreCreationPlace(int view, int x, int y, int pressed, int hover, int enabled, int encouraged)
    {
        try { RequireBrowser(view).PlaceCreation(x, y, pressed, hover, enabled, encouraged); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreListPlace(int view, int x, int y, int pressed, int hover, int enabled, int checks, int sort, int pages)
    {
        try
        {
            var panel = RequireBrowser(view);
            if (panel.IsChooser) panel.PlaceChooser(x, y, pressed, hover, enabled, checks, sort, pages);
            else panel.PlaceList(x, y, pressed, hover, enabled, checks, sort, pages);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreLobbyInfo(int view, byte* font, byte* data, int length)
    {
        try
        {
            if (length < 0 || data == null && length != 0) throw new ArgumentOutOfRangeException(nameof(length));
            RequireBrowser(view).SetLobbyInfo(Text(font), new ReadOnlySpan<byte>(data, length));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreRecordBegin(int view, int page, int enabled, byte* title, byte* portrait)
    {
        try { RequireBrowser(view, allowLevel: true).BeginRecord(page, enabled, Text(title), Text(portrait)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreRecordField(int view, byte* hook, byte* text)
    {
        try { RequireBrowser(view, allowLevel: true).AddRecordField(Text(hook), Text(text)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreRecordDetails(int view, byte* font, byte* data, int length)
    {
        try
        {
            if (length < 0 || data == null && length != 0) throw new ArgumentOutOfRangeException(nameof(length));
            RequireBrowser(view, allowLevel: true).AddRecordDetails(Text(font), new ReadOnlySpan<byte>(data, length));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreRecordRow(int view, int page, int index, int definition, byte* label, byte* icon, byte* value, int lostAbilities)
    {
        try
        {
            RequireBrowser(view, allowLevel: true).AddRecordRow(page, index, definition, Text(label), Text(icon), Text(value), lostAbilities);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreRecordDescription(int view, int page, int index, int definition, byte* payload, int length)
    {
        try
        {
            if (length < 0 || payload == null && length != 0) throw new ArgumentOutOfRangeException(nameof(length));
            RequireBrowser(view, allowLevel: true).SetRecordDescription(page, index, definition, new ReadOnlySpan<byte>(payload, length));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PrePortraitBegin(int view, int count, int selected, int choices, int range, int step, int columns)
    {
        try { RequireBrowser(view).BeginPortraits(count, selected, choices, range, step, columns); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreListBegin(int view, int list, int count, int selected)
    {
        try
        {
            var panel = RequireBrowser(view, allowLevel: true);
            if (panel.HasRecord && list == 2) panel.BeginRecordRows(count, selected);
            else if (panel.IsChooser && list == 3) panel.BeginLobbyPlayers(count, selected);
            else panel.BeginListRows(list, count, selected);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreListRow(int view, int list, int index, int flags, byte* first, byte* second, byte* third,
                                  byte* fourth, byte* fifth, byte* sixth)
    {
        try
        {
            RequireBrowser(view, allowLevel: true).ListRow(list, index, flags, Text(first), Text(second), Text(third),
                                         Text(fourth), Text(fifth), Text(sixth));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreListWindow(int view, int list, int top, float sizeTime, float* metrics)
    {
        try
        {
            if (metrics == null) throw new ArgumentNullException(nameof(metrics));
            var panel = RequireBrowser(view, allowLevel: true);
            var range = list switch
            {
                1 when panel.HasRecord => panel.RecordWindow(top, sizeTime),
                1 when panel.HasCreationHelp => panel.CreationHelpWindow(top, sizeTime),
                2 when panel.HasRecord => panel.RecordRowWindow(top, sizeTime),
                3 when panel.IsChooser => panel.LobbyPlayersWindow(top, sizeTime),
                4 when panel.IsChooser => panel.LobbyInfoWindow(top, sizeTime),
                _ => panel.ListWindow(list, top, sizeTime)
            };
            range.CopyTo(new Span<float>(metrics, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreListRail(int view, int list, float time, float offset, byte* up, byte* down)
    {
        try
        {
            var panel = RequireBrowser(view, allowLevel: true);
            if (panel.HasRecord && list == 1) panel.SetRecordRail(time, offset, Text(up), Text(down));
            else if (panel.HasCreationHelp && list == 1) panel.SetCreationHelpRail(time, offset, Text(up), Text(down));
            else if (panel.HasRecord && list == 2) panel.SetRecordRowRail(time, offset, Text(up), Text(down));
            else if (panel.IsChooser && list == 3) panel.SetLobbyRail(time, offset, Text(up), Text(down));
            else panel.SetListRail(list, time, offset, Text(up), Text(down));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreBrowserBounds(int view, int slot, float* rect)
    {
        try
        {
            if (rect == null) throw new ArgumentNullException(nameof(rect));
            RequireBrowser(view, allowLevel: true).Bounds(slot).CopyTo(new Span<float>(rect, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreBrowserPick(int view, int x, int y, int* hit)
    {
        try
        {
            if (hit == null) throw new ArgumentNullException(nameof(hit));
            var dialog = RequireBrowser(view, allowLevel: true);
            *hit = BrowserPresented(dialog) ? dialog.Pick(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreBrowserInput(int view, byte* action, byte* text, int value, int mods,
        nint context, delegate* unmanaged<nint, byte*, void> clipboard)
    {
        try
        {
            if (clipboard == null || context == 0) throw new ArgumentNullException(nameof(clipboard));
            string? refusal = RequireBrowser(view, true, allowLevel: true).Input(Text(action), Text(text), value, mods, out string? copy);
            if (refusal != null)
            {
                // Only the admission verdict crosses the boundary on a rejected edit.
                _error = refusal;
                return 2;
            }
            if (copy != null)
                fixed (byte* data = Encoding.UTF8.GetBytes(copy + "\0")) clipboard(context, data);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreBrowserPointer(int view, int x, int y, byte* mode)
    {
        try
        {
            string action = Text(mode);
            RequireBrowser(view, action != "up", allowLevel: true).Pointer(x, y, action);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreBrowserText(int view, int slot, byte* output, int capacity, int* length)
    {
        try
        {
            if (length == null) throw new ArgumentNullException(nameof(length));
            string result = RequireBrowser(view, true, allowLevel: true).Content(slot);
            *length = checked(Encoding.UTF8.GetByteCount(result) + 1);
            if (output != null)
            {
                if (capacity < *length) throw new InvalidOperationException("browser dialog changed during read.");
                Write(output, capacity, result);
            }
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreBrowserClose(int view)
    {
        try
        {
            if (_levelNotice?.View == view) { RequireOwner(); DropLevelNotice(); return 0; }
            if (_levelPanel?.View == view) { RequireOwner(); DropLevel(); return 0; }
            var panel = RequireBrowser(view);
            if (panel == _loginPanel) { DropLogin(); return 0; }
            if (panel == _preNotice) { DropNotice(); return 0; }
            if (_preMain == null) throw new InvalidOperationException("Release the standalone browser catalog.");
            DropBrowser();
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}
