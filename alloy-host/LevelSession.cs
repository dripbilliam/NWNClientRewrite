using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Inventory;
using CX.Services.Spellbook;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Each in-game level-up stage borrows the current area catalog. It has
    // no pregame owner and cannot admit a second browser or notice.
    private static LiveArea.BrowserPanel? _levelPanel;
    private static LiveArea? _levelArea;
    private static uint _levelActor;
    private static DbId _levelRoot;
    private static int _levelRetired;
    private static bool _levelShown;
    private static bool LevelCovered => LoadingActive || _loginPanel != null || _area?.OptionsActive == true;

    private static LiveArea.BrowserPanel RequireLevel(int view)
    {
        RequireOwner();
        if (_levelPanel is not { } panel || panel.View != view || _area == null || _area != _levelArea ||
            !_area.Ready || !GameGate.InModule || _resources == null || _ui == 0 ||
            !ReferenceEquals(_resources, TexRegistry.SessionSource) || !GuiPass.Capturing)
            throw new InvalidOperationException("Stale level-up window.");
        return panel;
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int LevelOpen(int view, int generation, long actor, int role)
    {
        try
        {
            var area = CurrentArea(generation, actor);
            if (_ui == 0 || !GameGate.InModule || _resources == null || !GuiPass.Capturing ||
                !ReferenceEquals(_resources, TexRegistry.SessionSource) || !LiveArea.BrowserPanel.IsLevelRole(role) ||
                _levelPanel != null || view <= _levelRetired || view <= (_loginPanel?.View ?? _loginRetired) ||
                view <= _preMainRetired || view <= _preBrowserRetired || view <= _preNoticeRetired)
                throw new InvalidOperationException("Invalid level-up admission.");
            if (area.LevelRoot((uint)actor).IsNull) throw new InvalidOperationException("Missing controlled level-up actor.");
            var panel = new LiveArea.BrowserPanel(_resources, view, role, levelUp: true);
            try
            {
                // CloseGUIsForLevelup runs on entry, before the Class choice.
                if (role == LiveArea.BrowserPanel.ClassChoice)
                {
                    if (_spells != null) SpellbookService.CloseAllModals();
                    if (area.Inventory != null) InventoryService.OnSetVisible(show: false, notify: true);
                }
            }
            catch { panel.Dispose(); throw; }
            _levelPanel = panel;
            _levelArea = area;
            _levelActor = (uint)actor;
            _levelRoot = default;
            _levelShown = false;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    internal static bool LevelActive => _levelPanel != null && !_levelRoot.IsNull;
    private static bool LevelCanPick => _levelShown && !LevelCovered && LevelActive &&
        _levelArea!.LevelRoot(_levelActor) == _levelRoot;

    // Keyboard commands have no hit query. Require the same presented
    // actor and window as a pointer event before admitting either input.
    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int LevelPresented(int view, int* shown)
    {
        try
        {
            if (shown == null) throw new ArgumentNullException(nameof(shown));
            *shown = BrowserPresented(RequireLevel(view)) ? 1 : 0;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    internal static void RequestLevelView(LiveArea area)
    {
        // The level-up ticket survives a modal or a rebuild of the player's
        // equipment. Only a new presentation may admit the new root for hits.
        _levelRoot = default;
        if (_levelPanel == null || LevelCovered || area != _levelArea) return;
        DbId root = area.LevelRoot(_levelActor);
        if (root.IsNull) return;
        RequireLevel(_levelPanel.View).RequestView();
        _levelRoot = root;
    }

    private static void DropLevel()
    {
        if (_levelPanel == null) return;
        var panel = _levelPanel;
        _levelPanel = null;
        _levelArea = null;
        _levelActor = 0;
        _levelRoot = default;
        _levelShown = false;
        _levelRetired = panel.View;
        panel.Dispose();
    }
}

internal sealed partial class LiveArea
{
    internal DbId LevelRoot(uint actor) =>
        actor == _playerId &&
        _actors.TryGetValue(actor, out var body) && !body.IsItem && body.Posed && !body.AdmissionOpen &&
        !_incompleteActors.Contains(actor) && _poseOwners.TryGetValue(body.Root, out var owner) && ReferenceEquals(body, owner) &&
        SceneDb.Objects.Valid(body.Root) && SceneDb.ObjScene[body.Root.Index] == Scene ? body.Root : default;
}
