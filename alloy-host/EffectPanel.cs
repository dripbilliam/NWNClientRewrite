using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea EffectArea(int generation, long owner, long? view = null)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { } area || area.Generation != generation || !area.HasPlayerPanel(owner))
            throw new InvalidOperationException("Stale player effect panel.");
        if (view.HasValue) area.RequireEffectView(owner, view.Value);
        return area;
    }

    [UnmanagedCallersOnly]
    public static int EffectOpen(int generation, long owner, long view, int width, int height, int count)
    {
        try { EffectArea(generation, owner).OpenEffects(owner, view, width, height, count); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int EffectButton(int generation, long owner, long view, int index, int effectId,
                                   long serial, byte* resource, int flashing)
    {
        try
        {
            if (flashing is not (0 or 1)) throw new ArgumentOutOfRangeException(nameof(flashing));
            EffectArea(generation, owner, view).SetEffectButton(index, effectId, serial, Text(resource), flashing == 1);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int EffectBounds(int generation, long owner, long view, int index, float* rect)
    {
        try
        {
            if (rect == null) throw new ArgumentNullException(nameof(rect));
            EffectArea(generation, owner, view).EffectBounds(index).CopyTo(new Span<float>(rect, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int EffectPick(int generation, long owner, long view, int x, int y, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            var area = EffectArea(generation, owner, view);
            *result = area.CameraPresented && _window?.Aligned == true ? area.PickEffect(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int EffectClose(int generation, long owner, long view)
    {
        try { EffectArea(generation, owner, view).ReleaseEffects(); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private const string FlashClip = "flashing";
    private sealed record EffectControl(int Id, long Serial, string Image, DbId Button);
    private readonly List<EffectControl> _effects = [];
    private DbId _effectScene, _effectCamera, _effectPanel;
    private long _effectOwner = -1, _effectView = -1;
    private int _effectCount, _effectRows, _effectPresents;
    private int? _effectIssued;

    internal object? EffectBarStats => _effectScene.IsNull || _effectRows != _effectCount ? null : new
    {
        owner = _effectOwner, view = _effectView, scene = _effectScene.Value, camera = _effectCamera.Value,
        presents = _effectPresents, issued = _effectIssued,
        buttons = _effects.Select(c =>
        {
            int p = EffectImagePart(c.Button);
            DbAnim.GetAnimation(c.Button, FlashClip, out float time, out float length);
            return new
            {
                id = c.Id, serial = c.Serial, button = c.Button.Value, parent = SceneDb.ObjAttachTo[c.Button.Index].Value,
                icon = TexRegistry.ResrefOf(SceneDb.PartTex(p, 0)), alpha = SceneDb.PartAlpha[p],
                clip = DbAnim.CurrentAnimation(c.Button), runs = DbAnim.RunCount(c.Button), time, length
            };
        }).ToArray()
    };

    internal void RequireEffectView(long owner, long view)
    {
        if (owner != _effectOwner || view != _effectView || !SceneDb.Scenes.Valid(_effectScene) ||
            !SceneDb.Cameras.Valid(_effectCamera) || SceneDb.CamScene[_effectCamera.Index] != _effectScene ||
            !SceneDb.Objects.Valid(_effectPanel) || SceneDb.ObjScene[_effectPanel.Index] != _effectScene)
            throw new InvalidOperationException("Stale player effect view.");
    }

    internal void OpenEffects(long owner, long view, int width, int height, int count)
    {
        if (!HasPlayerPanel(owner) || view < 0 || width <= 0 || height <= 0 ||
            count <= 0 || count >= SceneDb.MaxObjects || !GuiPass.Capturing)
            throw new InvalidDataException("Invalid effect panel owner, size, count or GUI state.");
        if (owner == _effectOwner && view <= _effectView)
            throw new InvalidOperationException("Outdated effect panel publication.");
        if (owner != _effectOwner) ReleaseEffects();
        (_effectOwner, _effectView) = (owner, view);
        try
        {
            if (_effectScene.IsNull)
            {
                (_effectScene, _effectCamera) = MapScene("pnl_ig_plr_state");
                _effectPanel = PartyControl("pnl_ig_plr_state", _effectScene);
            }
            // The panel starts against the party bar's left edge. The model's
            // Queue and NextLink hooks carry the controls leftward from there.
            float edge = SceneDb.CamViewX[_partyCamera.Index];
            DbCamera.SetViewPort(_effectCamera, 0, 0, width, height);
            DbCamera.SetPosition(_effectCamera, new Vector3(-edge * TextObjects.UnitPerPixel,
                -height * TextObjects.UnitPerPixel, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[_effectCamera.Index]);
            _effectCount = count;
            _effectRows = _effectPresents = 0;
            _effectIssued = null;
        }
        catch { ReleaseEffects(); throw; }
    }

    private static int EffectImagePart(DbId button)
    {
        int o = button.Index, first = SceneDb.ObjPartFirst[o];
        for (int p = first; p < first + SceneDb.ObjPartCount[o]; ++p)
            if (SceneDb.PartTexId[p * 4] != 0) return p;
        throw new InvalidDataException("Effect control has no CX image override.");
    }

    private static void SetFlashing(DbId button, bool flashing)
    {
        if (flashing == (DbAnim.CurrentAnimation(button) == FlashClip)) return;
        if (flashing)
        {
            if (DbAnim.PlayAnimation(button, FlashClip, 1, RunFlags.Loop | RunFlags.NoFadeIn, 0) == 0)
                throw new InvalidDataException("CX refused the effect flashing animation.");
            return;
        }
        // Ending a run alone leaves its last sampled opacity. Let CX apply
        // the authored first frame before releasing the stationary sample.
        if (DbAnim.PlayAnimation(button, FlashClip, 0, RunFlags.NoFadeIn | RunFlags.NoReuse, 0) == 0)
            throw new InvalidDataException("CX refused the steady effect pose.");
        DbAnim.AnimateObject(button, 0);
        if (DbAnim.PlayAnimation(button, FlashClip, 0, RunFlags.EndOnly, 0) == 0)
            throw new InvalidDataException("CX failed to end the steady effect sample.");
    }

    internal void SetEffectButton(int index, int id, long serial, string image, bool flashing)
    {
        if ((uint)index >= _effectCount || index > _effectRows || (uint)id > ushort.MaxValue || serial < 0 ||
            string.IsNullOrWhiteSpace(image) || image.Length > 16 || !System.Text.Ascii.IsValid(image))
            throw new InvalidDataException($"Invalid player effect {id} at {index}.");
        if (index < _effectRows)
        {
            var prior = _effects[index];
            if (prior.Id == id && prior.Serial == serial && prior.Image == image &&
                (DbAnim.CurrentAnimation(prior.Button) == FlashClip) == flashing) return;
            throw new InvalidOperationException("An effect change requires a new view.");
        }

        DbId parent = index == 0 ? _effectPanel : _effects[index - 1].Button;
        string hook = index == 0 ? "queue" : "nextlink";
        int old = _effects.FindIndex(c => c.Id == id);
        if (old >= 0 && old < index) throw new InvalidDataException($"Duplicate effect {id}.");
        // Keep the new prefix in attachment order. A moved live effect keeps
        // its actual run and time. A reused effect ID gets a fresh control.
        if (old >= 0 && _effects[old].Serial == serial && _effects[old].Image == image)
        {
            var slot = _effects[old];
            int part = DbAnim.PartByName(parent, hook);
            if (part < 0 || !SceneDb.Objects.Valid(slot.Button) || SceneDb.ObjScene[slot.Button.Index] != _effectScene)
                throw new InvalidOperationException($"Missing effect {id} or parent hook {hook}.");
            if (SceneDb.ObjAttachTo[slot.Button.Index] != parent || SceneDb.ObjAttachPart[slot.Button.Index] != part)
            {
                ObjectSlots.AttachAt(slot.Button, Facade.ObjectShell(slot.Button), parent, part, ObjectSlots.Mode(0));
                DbAnim.ComposeFor(slot.Button);
            }
            _effects.RemoveAt(old);
            _effects.Insert(index, slot);
        }
        else
        {
            DbId button = PartyControl("ctl_ig_plreffect", _effectScene, parent, hook);
            _effects.Insert(index, new EffectControl(id, serial, image, button));
            if (ObjectTex.Replace(button, "gui_replace01", image, kind: TexKind.Plain) <= 0 ||
                !TexRegistry.ResrefOf(SceneDb.PartTex(EffectImagePart(button), 0)).Equals(image, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException($"CX refused effect image {image}.");
        }
        SetFlashing(_effects[index].Button, flashing);
        if (++_effectRows == _effectCount) TrimEffects(_effectRows);
    }

    internal Vector4 EffectBounds(int index)
    {
        if (_effectRows != _effectCount || (uint)index >= _effectRows)
            throw new ArgumentOutOfRangeException(nameof(index));
        int o = _effects[index].Button.Index;
        HitFeed.Sync();
        Vector3 lo = SceneDb.HitObjBMin[o], hi = SceneDb.HitObjBMax[o], eye = DbCamera.PosOf(_effectCamera);
        Vector4 rect = new((lo.X - eye.X) / TextObjects.UnitPerPixel,
            SceneDb.CamViewH[_effectCamera.Index] - (hi.Y - eye.Y) / TextObjects.UnitPerPixel,
            (hi.X - lo.X) / TextObjects.UnitPerPixel, (hi.Y - lo.Y) / TextObjects.UnitPerPixel);
        if (!float.IsFinite(rect.LengthSquared()) || rect.Z <= 0 || rect.W <= 0)
            throw new InvalidDataException($"Invalid CX effect bounds at {index}.");
        return rect;
    }

    internal int PickEffect(int x, int y)
    {
        if (_effectPresents == 0) return -1;
        DbId hit = CastPanel(_effectScene, _effectCamera, x, y, out _);
        return hit.IsNull ? -1 : _effects.FindIndex(c => c.Button == hit);
    }

    private void AdvanceEffects(long owner, float delta)
    {
        if (_effectScene.IsNull) return;
        RequireEffectView(owner, _effectView);
        if (_effectRows != _effectCount) throw new InvalidOperationException("Incomplete effect panel.");
        StepScene(SceneDb.SceneFacade[_effectScene.Index], delta);
    }

    private void RequestEffectView()
    {
        if (_effectScene.IsNull) return;
        RequireEffectView(_partyOwner, _effectView);
        if (_effectRows != _effectCount) throw new InvalidOperationException("Incomplete effect panel.");
        DbId parent = _effectPanel;
        foreach (var slot in _effects)
        {
            if (!SceneDb.Objects.Valid(slot.Button) || SceneDb.ObjScene[slot.Button.Index] != _effectScene ||
                SceneDb.ObjAttachTo[slot.Button.Index] != parent)
                throw new InvalidOperationException($"Detached effect {slot.Id}.");
            var image = SceneDb.PartTex(EffectImagePart(slot.Button), 0);
            TexRegistry.ExpectKind(image, TexKind.Plain);
            if (!TexRegistry.Resident(image) || !TexRegistry.ResrefOf(image).Equals(slot.Image, StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException($"Missing or stale effect image {slot.Image}.");
            parent = slot.Button;
        }
        RequestGuiView(_effectScene, _effectCamera);
    }

    private void TrimEffects(int count)
    {
        while (_effects.Count > count)
        {
            var slot = _effects[^1];
            if (SceneDb.Objects.Valid(slot.Button)) DestroyModelObject(slot.Button);
            _effects.RemoveAt(_effects.Count - 1);
        }
    }

    internal void ReleaseEffects()
    {
        TrimEffects(0);
        if (SceneDb.Objects.Valid(_effectPanel)) DestroyModelObject(_effectPanel);
        if (SceneDb.Cameras.Valid(_effectCamera)) DestroySceneCamera(_effectCamera);
        if (SceneDb.Scenes.Valid(_effectScene)) DestroyScene(_effectScene);
        _effectPanel = _effectScene = _effectCamera = default;
        _effectPresents = _effectCount = _effectRows = 0;
        _effectIssued = null;
    }
}
