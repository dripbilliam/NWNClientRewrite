using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea ActionQueueArea(int generation, long owner, long? view = null)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { } area || area.Generation != generation || !area.HasPlayerPanel(owner))
            throw new InvalidOperationException("Stale action queue player.");
        if (view.HasValue) area.RequireActionQueue(owner, view.Value);
        return area;
    }

    [UnmanagedCallersOnly]
    public static int ActionQueueArt(int generation, long owner, byte** icons, int count)
    {
        try
        {
            var area = ActionQueueArea(generation, owner);
            if (count < 0 || (count > 0 && icons == null)) throw new ArgumentOutOfRangeException(nameof(count));
            var names = new string[count];
            for (int i = 0; i < count; ++i) names[i] = Text(icons[i]);
            area.BindActionArt(names);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int ActionQueueOpen(int generation, long owner, long view, int width, int height, int count)
    {
        try
        {
            ActionQueueArea(generation, owner).OpenActionQueue(owner, view, width, height, count);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int ActionQueueButton(int generation, long owner, long view, int index, long serial,
                                        byte* clip, byte* icon, int pending)
    {
        try
        {
            if (pending is not (0 or 1)) throw new ArgumentOutOfRangeException(nameof(pending));
            ActionQueueArea(generation, owner, view).SetQueuedAction(index, serial, Text(clip), Text(icon), pending == 1);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int ActionQueueBounds(int generation, long owner, long view, int index, float* rect)
    {
        try
        {
            if (rect == null) throw new ArgumentNullException(nameof(rect));
            ActionQueueArea(generation, owner, view).QueuedActionBounds(index).CopyTo(new Span<float>(rect, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int ActionQueuePick(int generation, long owner, long view, int x, int y, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            var area = ActionQueueArea(generation, owner, view);
            *result = area.CameraPresented && _window?.Aligned == true ? area.PickQueuedAction(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int ActionQueueClose(int generation, long owner, long view)
    {
        try { ActionQueueArea(generation, owner, view).CloseActionQueue(); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private sealed class QueueControl
    {
        internal DbId Button, Icon;
        internal long Serial = -1;
        internal string Image = "";
        internal bool Pending;
    }

    // The static action table belongs to the current HUD. The live icon
    // instance still gets its own CX reference through ObjectTex.Replace.
    private TexId[] _actionArt = [];

    internal void BindActionArt(string[] icons)
    {
        AdmitActionQueue();
        var textures = new TexId[icons.Length];
        try
        {
            for (int i = 0; i < icons.Length; ++i)
            {
                string name = icons[i];
                if (name.Length is 0 or > 16 || !System.Text.Ascii.IsValid(name))
                    throw new InvalidDataException($"Invalid action icon {name}.");
                textures[i] = TexRegistry.Acquire(name, TexKind.Plain);
                if (textures[i].IsNull) throw new InvalidDataException($"CX refused action icon {name}.");
            }
        }
        catch
        {
            foreach (var texture in textures) if (!texture.IsNull) TexRegistry.Release(texture);
            throw;
        }
        ReleaseActionArt();
        _actionArt = textures;
    }

    private void ReleaseActionArt()
    {
        foreach (var texture in _actionArt) TexRegistry.Release(texture);
        _actionArt = [];
    }

    private readonly List<QueueControl> _queueControls = [];
    private DbId _queueScene, _queueCamera, _queuePanel;
    private long _queueOwner = -1, _queueView = -1;
    private int _queuePresents;
    private int? _queueIssued;

    private bool _queuePublished;

    internal void MouseQueue(uint player, out byte panel, out byte current, out int queued)
    {
        panel = current = 0;
        queued = 0;
        if (!HasPlayerPanel(player) || _queueScene.IsNull || !SceneDb.Objects.Valid(_queuePanel)) return;
        panel = 1;
        if (!_queuePublished || _queueOwner != player) return;
        current = QueueSlot(0).Serial >= 0 ? (byte)1 : (byte)0;
        queued = _queueControls.Count - 1;
    }

#if NWNANALOG_STANDALONE
    internal bool TargetButtonsCurrent(uint player, ReadOnlySpan<TargetQueueButton> buttons)
    {
        if (!_queuePublished || _queueOwner != player || buttons.Length > _queueControls.Count) return false;
        for (int i = 0; i < buttons.Length; ++i)
            if (buttons[i].Serial < 0 || QueueSlot(i).Serial != buttons[i].Serial) return false;
        return true;
    }
#endif

    internal object? ActionQueueStats => !_queuePublished ? null : new
    {
        scene = _queueScene.Value, camera = _queueCamera.Value, owner = _queueOwner, view = _queueView,
        presents = _queuePresents, issued = _queueIssued,
        buttons = _queueControls.Select(c => new
        {
            serial = c.Serial, button = c.Button.Value, clip = DbAnim.CurrentAnimation(c.Button),
            icon = c.Icon.IsNull ? "" : TexRegistry.ResrefOf(QueueImage(c.Icon)),
            pending = c.Pending, alpha = SceneDb.ObjTint[c.Button.Index].W,
            iconAlpha = c.Icon.IsNull ? (float?)null : SceneDb.ObjTint[c.Icon.Index].W
        }).ToArray()
    };

    internal void RequireActionQueue(long owner, long view)
    {
        if (!_queuePublished || _queueOwner != owner || _queueView != view || !SceneDb.Scenes.Valid(_queueScene) ||
            !SceneDb.Cameras.Valid(_queueCamera) || SceneDb.CamScene[_queueCamera.Index] != _queueScene ||
            !SceneDb.Objects.Valid(_queuePanel) || SceneDb.ObjScene[_queuePanel.Index] != _queueScene)
            throw new InvalidOperationException("Stale action queue owner or view.");
    }

    // Current is a permanent hook on the player's installed panel. Open
    // that control with the HUD, before it has a replicated action. Empty
    // panels are never submitted to GuiPass or eligible for native picking.
    private void AdmitActionQueue()
    {
        if (!_queueScene.IsNull) return;
        try
        {
            (_queueScene, _queueCamera) = MapScene("pnl_actionqueue");
            _queuePanel = PartyControl("pnl_actionqueue", _queueScene);
            AddQueueControl();
        }
        catch { ReleaseActionQueue(); throw; }
    }

    private void AddQueueControl()
    {
        int i = _queueControls.Count;
        var slot = new QueueControl();
        slot.Button = PartyControl("ctl_actionqueue", _queueScene, QueueParent(i),
            i switch { 0 => "current", 1 => "queue", _ => "nextlink" });
        _queueControls.Add(slot);
        SetScrollClip(slot.Button, "up");
    }

    internal void CloseActionQueue()
    {
        TrimActionQueue(1);
        var current = _queueControls[0];
        if (!current.Icon.IsNull) DestroyModelObject(current.Icon);
        current.Icon = default;
        current.Serial = -1;
        current.Image = "";
        current.Pending = false;
        _queuePublished = false;
        _queuePresents = 0;
        _queueIssued = null;
    }

    internal void OpenActionQueue(long owner, long view, int width, int height, int count)
    {
        if (!HasPlayerPanel(owner) || view < 0 || count <= 0 || count >= SceneDb.MaxObjects ||
            width <= 0 || height <= 0 || !GuiPass.Capturing || _queueScene.IsNull)
            throw new InvalidDataException("Invalid action queue player, viewport, count or GUI state.");
        if (_queueOwner == owner && view <= _queueView)
            throw new InvalidOperationException("Outdated action queue publication.");
        (_queueOwner, _queueView) = (owner, view);
        try
        {
            int camera = _queueCamera.Index;
            if (!_queuePublished || SceneDb.CamViewW[camera] != width || SceneDb.CamViewH[camera] != height)
            {
                DbCamera.SetViewPort(_queueCamera, 0, 0, width, height);
                DbCamera.SetPosition(_queueCamera, new Vector3(0, -height * TextObjects.UnitPerPixel, 10));
                DbAnim.ComposeFor(SceneDb.CamObj[camera]);
            }
            _queuePresents = 0;
            _queueIssued = null;
            TrimActionQueue(count);
            while (_queueControls.Count < count) AddQueueControl();
            _queuePublished = true;
            foreach (var slot in _queueControls) slot.Serial = -1;
        }
        catch { ReleaseActionQueue(); throw; }
    }

    // Only the queued buttons form a chain. Current and Queue both attach to the panel.
    private DbId QueueParent(int index) => index < 2 ? _queuePanel : _queueControls[index - 1].Button;

    private QueueControl QueueSlot(int index)
    {
        if ((uint)index >= _queueControls.Count) throw new ArgumentOutOfRangeException(nameof(index));
        var slot = _queueControls[index];
        if (!Attached(slot.Button, QueueParent(index)) || (!slot.Icon.IsNull && !Attached(slot.Icon, slot.Button)))
            throw new InvalidOperationException($"Detached action queue slot {index}.");
        return slot;

        bool Attached(DbId child, DbId parent) => SceneDb.Objects.Valid(child) &&
            SceneDb.ObjScene[child.Index] == _queueScene && SceneDb.ObjAttachTo[child.Index] == parent;
    }

    private static TexId QueueImage(DbId icon)
    {
        int o = icon.Index, first = SceneDb.ObjPartFirst[o];
        for (int p = first; p < first + SceneDb.ObjPartCount[o]; ++p)
            if (SceneDb.PartTexId[p * 4] != 0) return SceneDb.PartTex(p, 0);
        throw new InvalidDataException("Unbound action queue icon.");
    }

    internal void SetQueuedAction(int index, long serial, string clip, string icon, bool pending)
    {
        var slot = QueueSlot(index);
        if (serial < 0 || (slot.Serial >= 0 && slot.Serial != serial) ||
            (slot.Serial < 0 && _queueControls.Any(c => c.Serial == serial)))
            throw new InvalidDataException($"Stale or duplicate queued action {serial} at {index}.");
        if (clip is not ("up" or "down" or "hilite") || icon.Length > 16 ||
            (icon.Length > 0 && string.IsNullOrWhiteSpace(icon)))
            throw new InvalidDataException($"Invalid action animation or image at {index}.");
        if (DbAnim.CurrentAnimation(slot.Button) != clip) SetScrollClip(slot.Button, clip);
        bool changed = slot.Image != icon;
        if (changed)
        {
            DbId replacement = default;
            if (icon.Length > 0)
            {
                replacement = PartyControl("gui_icon_1x1l", _queueScene, slot.Button, "icon");
                try
                {
                    if (ObjectTex.Replace(replacement, "gui_replace01", icon, kind: TexKind.Plain) <= 0 ||
                        !TexRegistry.ResrefOf(QueueImage(replacement)).Equals(icon, StringComparison.OrdinalIgnoreCase))
                        throw new InvalidDataException($"CX refused action image {icon}.");
                }
                catch { DestroyModelObject(replacement); throw; }
            }
            if (!slot.Icon.IsNull) DestroyModelObject(slot.Icon);
            slot.Icon = replacement;
            slot.Image = icon;
        }
        if (changed || slot.Serial < 0 || slot.Pending != pending)
        {
            float alpha = pending ? .5f : 1f;
            TintMap(slot.Button, alpha);
            if (!slot.Icon.IsNull) TintMap(slot.Icon, alpha);
        }
        slot.Pending = pending;
        slot.Serial = serial;
    }

    internal Vector4 QueuedActionBounds(int index)
    {
        int o = QueueSlot(index).Button.Index;
        HitFeed.Sync();
        Vector3 lo = SceneDb.HitObjBMin[o], hi = SceneDb.HitObjBMax[o];
        Vector3 eye = DbCamera.PosOf(_queueCamera);
        Vector4 rect = new((lo.X - eye.X) / TextObjects.UnitPerPixel,
            SceneDb.CamViewH[_queueCamera.Index] - (hi.Y - eye.Y) / TextObjects.UnitPerPixel,
            (hi.X - lo.X) / TextObjects.UnitPerPixel, (hi.Y - lo.Y) / TextObjects.UnitPerPixel);
        if (!float.IsFinite(rect.LengthSquared()) || rect.Z <= 0 || rect.W <= 0)
            throw new InvalidDataException($"Invalid CX action button bounds at {index}.");
        return rect;
    }

    internal int PickQueuedAction(int x, int y)
    {
        if (_queuePresents == 0) return -1;
        DbId obj = CastPanel(_queueScene, _queueCamera, x, y, out _);
        if (obj.IsNull) return -1;
        return _queueControls.FindIndex(c => c.Button == obj || c.Icon == obj);
    }

    private void RequestActionQueueView()
    {
        if (!_queuePublished) return;
        RequireActionQueue(_partyOwner, _queueView);
        for (int i = 0; i < _queueControls.Count; i++)
        {
            var slot = QueueSlot(i);
            if (slot.Serial < 0) throw new InvalidOperationException($"Incomplete queued action {i}.");
            if (slot.Icon.IsNull) continue;
            var image = QueueImage(slot.Icon);
            TexRegistry.ExpectKind(image, TexKind.Plain);
            if (!TexRegistry.Resident(image) || !TexRegistry.ResrefOf(image).Equals(slot.Image, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException($"Missing or stale queued action image {slot.Image}.");
        }
        RequestGuiView(_queueScene, _queueCamera);
    }

    private void TrimActionQueue(int count)
    {
        while (_queueControls.Count > count)
        {
            var slot = _queueControls[^1];
            if (SceneDb.Objects.Valid(slot.Icon)) DestroyModelObject(slot.Icon);
            if (SceneDb.Objects.Valid(slot.Button)) DestroyModelObject(slot.Button);
            _queueControls.RemoveAt(_queueControls.Count - 1);
        }
    }

    internal void ReleaseActionQueue()
    {
        // Retain the last owner/view stamp so a delayed open cannot revive a retired queue.
        _queuePublished = false;
        TrimActionQueue(0);
        if (SceneDb.Objects.Valid(_queuePanel)) DestroyModelObject(_queuePanel);
        if (SceneDb.Cameras.Valid(_queueCamera)) DestroySceneCamera(_queueCamera);
        if (SceneDb.Scenes.Valid(_queueScene)) DestroyScene(_queueScene);
        _queueScene = _queuePanel = _queueCamera = default;
        _queuePresents = 0;
        _queueIssued = null;
    }
}
