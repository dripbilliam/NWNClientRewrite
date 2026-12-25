using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics.Rhi;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int PartyPanel(int generation, long owner, int x, int y, int width, int height,
                                 byte* portrait, byte* clip, double sample)
    {
        try
        {
            RequireOwner();
            if (_ui == 0 || _area is not { } area || area.Generation != generation)
                throw new InvalidOperationException("Stale party panel session.");
            area.UpdatePartyPanel(owner, x, y, width, height, Text(portrait), Text(clip), (float)sample);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int PartyButton(int generation, long owner, byte* model, byte* hook, byte* clip)
    {
        try
        {
            RequireOwner();
            if (_ui == 0 || _area is not { } area || area.Generation != generation || !area.HasPlayerPanel(owner))
                throw new InvalidOperationException("Stale party button owner.");
            area.SetPartyButton(Text(model), Text(hook), Text(clip));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int PartyAnchor(int generation, long owner, byte* hook, float* position)
    {
        try
        {
            RequireOwner();
            if (_ui == 0 || _area is not { } area || area.Generation != generation || owner is < 0 or > uint.MaxValue)
                throw new InvalidOperationException("Stale party layout owner.");
            if (position == null) throw new ArgumentNullException(nameof(position));
            area.PartyAnchor(owner, Text(hook)).CopyTo(new Span<float>(position, 3));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int PartyBounds(int generation, long owner, byte* model, float* result)
    {
        try
        {
            RequireOwner();
            if (_ui == 0 || _area is not { } area || area.Generation != generation || !area.HasPlayerPanel(owner))
                throw new InvalidOperationException("Stale party bounds owner.");
            if (result == null) throw new ArgumentNullException(nameof(result));
            area.PartyBounds(Text(model)).CopyTo(new Span<float>(result, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int PickParty(int generation, long owner, int x, int y, byte* dst, int capacity)
    {
        try
        {
            RequireOwner();
            string name = _ui != 0 && _area is { CameraPresented: true, WorldShown: true } area &&
                          area.Generation == generation && area.HasPresentedPanel(owner) &&
                          _window?.Aligned == true ? area.PickPartyModel(x, y) : "";
            Write(dst, capacity, name);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int CheckPartyPanel(int generation, int screenW, int screenH, int x, int y, int width, int height, int step,
                                      byte* portrait, byte* clip, double sample)
    {
        try
        {
            RequireOwner();
            if (_ui != 0 || _window != null || _area is not { Ready: true } area || step is < 0 or > 2)
                throw new InvalidOperationException("Party input checks require the offscreen area.");
            if (area.Generation != generation) throw new InvalidOperationException("Rejected stale party area.");
            area.CheckPartyPanelInputs(_vk!, _log!, screenW, screenH, x, y, width, height, step,
                                       Text(portrait), Text(clip), (float)sample);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // A panel has a real CX scene without InitBSP, its own orthographic
    // camera and controls from the active module's model catalog.
    private DbId _partyScene, _partyCamera, _partyBacking, _partyPortrait, _partyHealth;

    private readonly Dictionary<string, DbId> _partyButtons = new(StringComparer.Ordinal);
    private long _partyOwner = -1;
    private string _partyImage = "", _partyClip = "";
    private float _partySample;
    private int _partyPresents;
    // A texture wait can leave the previous surface visible after the CX
    // cameras or controls have moved. Only a submitted layout accepts hits.
    private bool _partyLayoutPresented;
    private int? _lastPartyIssued;

    internal object? PartyStats => _partyScene.IsNull || _partyImage.Length == 0 ? null : new
    {
        owner = _partyOwner, scene = _partyScene.Value, camera = _partyCamera.Value,
        x = SceneDb.CamViewX[_partyCamera.Index], y = SceneDb.CamViewY[_partyCamera.Index],
        width = SceneDb.CamViewW[_partyCamera.Index], height = SceneDb.CamViewH[_partyCamera.Index],
        portrait = _partyImage, health = DbAnim.CurrentAnimation(_partyHealth),
        visibleHealth = SceneDb.ObjVisible[_partyHealth.Index], presents = _partyPresents,
        actionIcons = _actionArt.Length, capture = GuiPass.Capturing, issued = !_sheetPlaced && !_journalPlaced && !_pvpPlaced && !_storePlaced && !_barterPlaced && !DmTreePlaced && !_popupPlaced && !_examPlaced && !_invitePlaced && !_compassRequested && _tipScene.IsNull && _members.Count == 0 && _mapScene.IsNull && _quickScene.IsNull && _effectScene.IsNull && !_queuePublished ? _lastPartyIssued : null,
        tooltip = PartyTipStats(), vk = GuiPassVk.Stats(), members = MemberStats(), leader = _leaderEntry,
        memberScene = _memberScene.Value, scroll = PartyScrollStats,
        buttons = _partyButtons.ToDictionary(p => p.Key, p => DbAnim.CurrentAnimation(p.Value))
    };

    internal void UpdatePartyPanel(long owner, int x, int y, int width, int height,
                                   string portrait, string clip, float sample)
    {
        if (owner == -1)
        {
            RetirePartyPanel();
            return;
        }
        if (owner is < 0 or > uint.MaxValue || width <= 0 || height <= 0 || portrait.Length == 0 ||
            !float.IsFinite(sample) || sample < 0 || !GuiPass.Capturing)
            throw new InvalidDataException("Invalid live party panel input or unavailable CX GUI.");
        if (_partyOwner != owner) RetirePartyPanel();
        try
        {
            int c = _partyCamera.Index;
            if (_partyScene.IsNull || x != SceneDb.CamViewX[c] || y != SceneDb.CamViewY[c] ||
                width != SceneDb.CamViewW[c] || height != SceneDb.CamViewH[c])
                PlacePartyPanel(x, y, width, height);
            SetPartyStatus(portrait, clip, sample);
            _partyOwner = owner;
        }
        catch
        {
            RetirePartyPanel();
            throw;
        }
    }

    internal bool HasPlayerPanel(long owner) => owner >= 0 && owner == _partyOwner && !_partyScene.IsNull;

    internal bool HasPresentedPanel(long owner) => HasPlayerPanel(owner) && _partyLayoutPresented;

    internal void SetPartyButton(string model, string hook, string clip)
    {
        if (clip.Length == 0)
        {
            if (_partyButtons.Remove(model, out var old))
            {
                _partyLayoutPresented = false;
                DestroyModelObject(old);
            }
            return;
        }
        if (!_partyButtons.TryGetValue(model, out var button))
        {
            button = PartyControl(model, _partyScene, _partyBacking, hook);
            _partyButtons.Add(model, button);
            _partyLayoutPresented = false;
        }
        // The level-up badge is a static model attached only while available.
        if (model == "ctl_btn_pb_lvlup" || DbAnim.CurrentAnimation(button) == clip) return;
        DbAnim.GetAnimation(button, clip, out _, out float end);
        if (end < 0 || DbAnim.PlayAnimation(button, clip, 0, RunFlags.NoFadeIn | RunFlags.NoReuse, end) == 0)
            throw new InvalidDataException($"CX refused party action {model}/{clip}.");
        DbAnim.AnimateObject(button, 0);
    }

    // The member list needs its attachment points before it can admit UI input.
    // The same panel receives its portrait and view only after that admission.
    internal Vector3 PartyAnchor(long owner, string hook)
    {
        if (_partyOwner != owner) RetirePartyPanel();
        AdmitPartyPanel();
        _partyOwner = owner;
        return PanelHook(hook == "nextlink" ? MemberRoot() : _partyBacking, hook);
    }

    internal Vector4 PartyBounds(string model)
    {
        if (!SceneDb.Scenes.Valid(_partyScene) || !SceneDb.Cameras.Valid(_partyCamera) ||
            SceneDb.CamScene[_partyCamera.Index] != _partyScene || !SceneDb.Objects.Valid(_partyBacking) ||
            SceneDb.ObjScene[_partyBacking.Index] != _partyScene)
            throw new InvalidOperationException("Missing CX party scene or camera.");
        if (model is "track" or "thumb" or "scrollbar_simple" or "pb_scrl_up" or "pb_scrl_down")
            return PartyScrollBounds(model);
        DbId control = model == "pb_portrait" ? _partyPortrait : _partyButtons.GetValueOrDefault(model);
        int o = control.Index;
        if (!SceneDb.Objects.Valid(control) || SceneDb.ObjScene[o] != _partyScene ||
            SceneDb.ObjAttachTo[o] != _partyBacking || SceneDb.ObjModel[o]?.Name != model)
            throw new InvalidOperationException($"Missing attached CX party control {model}.");
        if (DbCamera.ViewAngleOf(_partyCamera) != 0f ||
            DbCamera.RotOf(_partyCamera) != Quaternion.Identity)
            throw new InvalidOperationException("Party bounds require the orthographic panel camera.");

        // On HUD restore a new button can reuse a slot already in the dirty list.
        // Fold checks the per-object marks even when the list length has not changed.
        HitFeed.Fold();
        return PanelBounds(SceneDb.HitObjBMin[o], SceneDb.HitObjBMax[o], model);
    }

    private Vector4 PanelBounds(Vector3 lo, Vector3 hi, string model)
    {
        Vector3 eye = DbCamera.PosOf(_partyCamera);
        Vector4 rect = new((lo.X - eye.X) * 100f, SceneDb.CamViewH[_partyCamera.Index] - (hi.Y - eye.Y) * 100f,
                           (hi.X - lo.X) * 100f, (hi.Y - lo.Y) * 100f);
        if (!float.IsFinite(rect.LengthSquared()) || rect.Z < 0f || (model != "track" && rect.Z == 0f) || rect.W <= 0f)
            throw new InvalidDataException($"Empty or invalid CX party bounds for {model}.");
        return rect;
    }

    private static DbId CastPanel(DbId scene, DbId camera, int px, int py, out int part, DbId ignore = default)
        => CastPanel(scene, camera, px, py, out part, out _, ignore);

    private static DbId CastPanel(DbId scene, DbId camera, int px, int py, out int part, out Vector3 point,
        DbId ignore = default, DbId notice = default)
    {
        part = -1;
        point = default;
        if (!SceneDb.Scenes.Valid(scene) || !SceneDb.Cameras.Valid(camera)) return default;
        SeamFrame.Viewport(out float vx, out float vy, out float vw, out float vh);
        GuiUpscale.Ask(camera, vx, vy, vw, vh, SeamFrame.GuiScale, out var up);
        if (!DbCamera.PickSegment(camera, px, py, vx, vy, vw, vh, in up, out var from, out var to))
            return default;
        // A null-info CX pick with the actual part retained for scrollbar input.
        HitFeed.Sync();
        var query = HitQuery.Pick(scene, from, to);
        if (!notice.IsNull) { query.Ignore = [ignore, notice]; query.IgnoreCount = 2; }
        else if (!ignore.IsNull) { query.Ignore = [ignore]; query.IgnoreCount = 1; }
        if (!HitTest.Cast(in query, out var hit) || !SceneDb.Objects.Valid(hit.Obj) ||
            SceneDb.ObjScene[hit.Obj.Index] != scene) return default;
        part = hit.Part;
        point = hit.Point;
        return hit.Obj;
    }

    internal string PickPartyModel(int px, int py)
    {
        DbId obj = CastPanel(_partyScene, _partyCamera, px, py, out int part);
        if (!obj.IsNull && obj == _leaderIcon) return "pb_portrait";
        if (!obj.IsNull && PickPartyScroll(obj, part) is string scroll) return scroll;
        return MemberPick(px, py) ?? (obj.IsNull ? "" : SceneDb.ObjModel[obj.Index]?.Name ?? "");
    }

    internal void CheckPartyOwner(long controlled)
    {
        if (_partyScene.IsNull || _partyImage.Length == 0) return;
        if (_partyOwner != controlled || !GuiPass.Capturing)
            throw new InvalidOperationException("Party view no longer belongs to the controlled player.");
        CheckPartyPortrait(_partyImage, requireRecipe: false);
        CheckStatisticsImages(requireRecipe: false);
        foreach (var row in _members)
            if (row.Image.Length > 0) CheckPartyPortrait(row.Image, false, row.Portrait);
    }

    internal void PartyPresented()
    {
        if (_partyScene.IsNull || _partyImage.Length == 0) return;
        if (!GuiPass.Capturing || DbGui.LastIssued <= 0 || DbGui.LastWhy is not ('C' or 'd'))
            throw new InvalidOperationException($"CX refused the live party view. {DbGui.Stats()} {GuiPass.Stats()}");
        // Conversation and level-up windows are submitted after the HUD.
        _lastPartyIssued = CX.Services.Dialog.DialogService.StandaloneStock || LiveClient.LevelActive ? null : DbGui.LastIssued;
        ++_partyPresents;
        _partyLayoutPresented = true;
        CustomBar?.Presented();
        if (!_quickScene.IsNull) ++_quickPresents;
        if (!_effectScene.IsNull)
        {
            ++_effectPresents;
            _effectIssued = !_queuePublished && !_sheetPlaced && !_journalPlaced && !_pvpPlaced && !_storePlaced && !_barterPlaced && !DmTreePlaced && !_popupPlaced && !_examPlaced && !_invitePlaced && !_compassRequested && _mapScene.IsNull && _noteScene.IsNull && _tipScene.IsNull
                ? _lastPartyIssued : null;
        }
        if (_queuePublished)
        {
            ++_queuePresents;
            // LastIssued belongs only to the last stock GUI view in this presentation.
            _queueIssued = !_sheetPlaced && !_journalPlaced && !_pvpPlaced && !_storePlaced && !_barterPlaced && !DmTreePlaced && !_popupPlaced && !_examPlaced && !_invitePlaced && !_compassRequested && _mapScene.IsNull && _noteScene.IsNull && _tipScene.IsNull
                ? _lastPartyIssued : null;
        }
        if (_sheetPlaced)
        {
            CheckStatisticsImages(requireRecipe: true);
            ++_sheetPresents;
            _sheetIssued = !_journalPlaced && !_pvpPlaced && !_storePlaced && !_barterPlaced && !DmTreePlaced && !_popupPlaced && !_examPlaced && !_invitePlaced && !_compassRequested && _mapScene.IsNull && _noteScene.IsNull && _tipScene.IsNull
                ? _lastPartyIssued : null;
        }
        if (_journalPlaced)
        {
            ++_journalPresents;
            _journalIssued = !_pvpPlaced && !_storePlaced && !_barterPlaced && !DmTreePlaced && !_popupPlaced && !_examPlaced && !_invitePlaced && !_compassRequested && _mapScene.IsNull && _noteScene.IsNull && _tipScene.IsNull
                ? _lastPartyIssued : null;
        }
        if (_pvpPlaced)
        {
            ++_pvpPresents;
            _pvpIssued = !_storePlaced && !_barterPlaced && !DmTreePlaced && !_popupPlaced && !_examPlaced && !_invitePlaced && !_compassRequested && _mapScene.IsNull && _noteScene.IsNull && _tipScene.IsNull
                ? _lastPartyIssued : null;
        }
        if (_invitePlaced)
        {
            ++_invitePresents;
            _inviteIssued = !DmTreePlaced && !_popupPlaced && !_examPlaced && _tipScene.IsNull ? _lastPartyIssued : null;
        }
        if (_storePlaced)
        {
            ++_storePresents;
            _storeIssued = !_barterPlaced && !_invitePlaced && !_examPlaced && !DmTreePlaced && !_popupPlaced && _tipScene.IsNull ? _lastPartyIssued : null;
        }
        if (_barterPlaced)
        {
            ++_barterPresents;
            _barterIssued = !_invitePlaced && !_examPlaced && !DmTreePlaced && !_popupPlaced && _tipScene.IsNull ? _lastPartyIssued : null;
        }
        if (_examPlaced)
        {
            ++_examPresents;
            _examIssued = !DmTreePlaced && !_popupPlaced && _tipScene.IsNull ? _lastPartyIssued : null;
        }
        _dmCreator?.Presented();
        _dmChooser?.Presented();
        if (_popupPlaced)
        {
            ++_popupPresents;
            _popupIssued = _tipScene.IsNull ? _lastPartyIssued : null;
        }
        if (!_mapScene.IsNull)
        {
            ++_mapPresents;
            MapDragPresented();
        }
    }

    private static unsafe DbId PartyControl(string name, DbId scene, DbId parent = default, string? hook = null)
    {
        nint shell;
        byte[] key = System.Text.Encoding.UTF8.GetBytes(name + "\0");
        fixed (byte* model = key) shell = LiveClient.NewAurObject((nint)model, 0, 0);
        if (shell == 0) throw new InvalidDataException($"CX refused party control {name}.");
        var obj = Facade.ObjectId(shell);
        if (!SceneDb.Objects.Valid(obj)) throw new InvalidDataException($"Invalid CX control {name}.");
        try
        {
            if (SceneDb.ObjModel[obj.Index] == null || SceneDb.ObjPartCount[obj.Index] == 0)
                throw new InvalidDataException($"Missing party model or parts for {name}.");
            SceneDb.ObjFlags[obj.Index] |= ObjFlag.Gui;
            if (parent.IsNull)
                ObjectSlots.JoinScene(obj, shell, scene, SceneDb.SceneFacade[scene.Index]);
            else
            {
                int part = DbAnim.PartByName(parent, hook!);
                if (part < 0) throw new InvalidDataException($"Missing party anchor {hook}.");
                ObjectSlots.AttachAt(obj, shell, parent, part, ObjectSlots.Mode(0));
            }
            if (SceneDb.ObjScene[obj.Index] != scene)
                throw new InvalidDataException($"Party control {name} joined the wrong scene.");
            DbAnim.ComposeFor(obj);
            return obj;
        }
        catch
        {
            DestroyModelObject(obj);
            throw;
        }
    }

    private void SetPartyStatus(string portrait, string clip, float sample)
    {
        // The game's portrait selection admits DDS and TGA only. Auto also accepts PLT.
        if (_partyImage != portrait)
        {
            if (ObjectTex.Replace(_partyPortrait, "gui_replace01", portrait, kind: TexKind.Plain) <= 0)
                throw new InvalidDataException($"CX refused the party portrait {portrait}.");
            _partyImage = portrait;
        }
        // A redacted HP row leaves the portrait active without disclosing the last value.
        bool visible = clip.Length != 0;
        if (SceneDb.ObjVisible[_partyHealth.Index] != visible)
        {
            SceneDb.ObjVisible[_partyHealth.Index] = visible;
            SceneDb.Touch(_partyHealth, Dirty.Visible);
        }
        if (_partyClip == clip && _partySample == sample) return;
        if (visible)
        {
            if (DbAnim.PlayAnimation(_partyHealth, clip, 0, RunFlags.NoFadeIn | RunFlags.NoReuse, sample) == 0)
                throw new InvalidDataException($"CX refused the party health clip {clip}.");
            DbAnim.AnimateObject(_partyHealth, 0);
        }
        _partyClip = clip;
        _partySample = sample;
    }

    private void AdmitPartyPanel()
    {
        if (!_partyScene.IsNull) return;
        nint panel = CreateScene("sceneGUI_pnl_party_bar");
        _partyScene = Facade.SceneId(panel);
        try
        {
            _partyCamera = CreateSceneCamera(panel, "pnl_party_bar", false);
            DbCamera.SetViewAngle(_partyCamera, 0);
            DbCamera.SetOrientation(_partyCamera, Quaternion.Identity);
            _partyBacking = PartyControl("pnl_party_bar", _partyScene);
            _partyPortrait = PartyControl("pb_portrait", _partyScene, _partyBacking, "portrait");
            _partyHealth = PartyControl("ctl_playr_health", _partyScene, _partyBacking, "health");
        }
        catch
        {
            RetirePartyPanel();
            throw;
        }
    }

    private void PlacePartyPanel(int x, int y, int width, int height)
    {
        AdmitPartyPanel();
        _partyLayoutPresented = false;
        // The panel origin is the upper left. One Aurora GUI unit spans 100 logical pixels.
        DbCamera.SetViewPort(_partyCamera, x, y, width, height);
        DbCamera.SetPosition(_partyCamera, new Vector3(0, -height / 100f, 10));
        DbAnim.ComposeFor(SceneDb.CamObj[_partyCamera.Index]);
    }

    private void RetirePartyPanel()
    {
        if (_partyScene.IsNull) return;
        ReleasePartyTip();
        ReleaseCompass();
        ReleaseMapPanel();
        ReleaseEditPopup();
        _dmCreator?.Release();
        _dmChooser?.Release();
        ReleaseExamine();
        ReleaseInvite();
        ReleaseBarter();
        ReleaseStore();
        ReleasePvp();
        ReleaseJournal();
        ReleaseSheet();
        ReleaseActionQueue();
        ReleaseActionArt();
        ReleaseEffects();
        ReleaseQuickbar();
        CloseCustomBar();
        EndBarTrial();
        ReleasePartyScroll();
        ReleaseMembers();
        foreach (var button in _partyButtons.Values) DestroyModelObject(button);
        _partyButtons.Clear();
        if (SceneDb.Objects.Valid(_partyHealth)) DestroyModelObject(_partyHealth);
        if (SceneDb.Objects.Valid(_partyPortrait)) DestroyModelObject(_partyPortrait);
        if (SceneDb.Objects.Valid(_partyBacking)) DestroyModelObject(_partyBacking);
        if (SceneDb.Cameras.Valid(_partyCamera)) DestroySceneCamera(_partyCamera);
        DestroyScene(_partyScene);
        _partyHealth = _partyPortrait = _partyBacking = _partyCamera = _partyScene = default;
        _partyOwner = -1;
        _partyImage = _partyClip = "";
        _partySample = 0;
        _partyPresents = 0;
        _partyLayoutPresented = false;
        _lastPartyIssued = null;
    }

    // Submit the panel after the perspective view. The regular CX frame
    // boundary draws both, and owns layer ordering and the single present.
    internal unsafe void RequestPartyView()
    {
        if (_partyScene.IsNull || _partyImage.Length == 0) return;
        if (!SceneDb.Scenes.Valid(_partyScene) || !SceneDb.Cameras.Valid(_partyCamera) ||
            !SceneDb.Objects.Valid(_partyBacking) || SceneDb.ObjScene[_partyBacking.Index] != _partyScene ||
            !SceneDb.Objects.Valid(_partyPortrait) || !SceneDb.Objects.Valid(_partyHealth))
            throw new InvalidOperationException("Party panel lost a native owner.");
        RequestGuiView(_partyScene, _partyCamera);
        var frame = RenderSnapshot.Building;
        ref var gui = ref frame.Views[frame.ViewCount - 1];
        int c = _partyCamera.Index;
        SeamFrame.Viewport(out float vx, out float vy, out float vw, out float vh);
        GuiUpscale.Ask(_partyCamera, vx, vy, vw, vh, SeamFrame.GuiScale, out var up);
        if (gui.X != (int)(up.Valid ? up.X : SceneDb.CamViewX[c]) || gui.Y != (int)(up.Valid ? up.Y : SceneDb.CamViewY[c]) ||
            gui.W != (int)(up.Valid ? up.W : SceneDb.CamViewW[c]) || gui.H != (int)(up.Valid ? up.H : SceneDb.CamViewH[c]) ||
            gui.CamPos != DbCamera.PosOf(_partyCamera))
            throw new InvalidOperationException("CX party panel view differs from its camera.");
        if (_members.Count > 0) RequestGuiView(_memberScene, _memberCamera);
        RequestQuickbarView();
        RequestEffectView();
        RequestActionQueueView();
        RequestSheetView();
        RequestJournalView();
        RequestPvpView();
        RequestCompassView();
        RequestMapView();
        RequestNoteView();
        RequestStoreView();
        RequestBarterView();
        RequestInviteView();
        RequestExamineView();
        RequestDmTrees();
        RequestEditPopupView();
        RequestPartyTipView();
    }

    // Replace reports a matching slot before CX has resolved its resource. Check
    // the result after the registry settles and before requesting a frame.
    private int CheckPartyPortrait(string portrait, bool requireRecipe, DbId member = default)
    {
        int picture = (member.IsNull ? _partyPortrait : member).Index;
        int first = SceneDb.ObjPartFirst[picture], matched = 0;
        for (int p = first; p < first + SceneDb.ObjPartCount[picture]; ++p)
        {
            if (SceneDb.PartTexId[p * 4] == 0) continue;
            if (requireRecipe && SceneDb.PartRecipe[p] < 0)
                throw new InvalidDataException($"No CX portrait recipe for {portrait}.");
            var tex = SceneDb.PartTex(p, 0);
            if (TexRegistry.ResrefOf(tex) != portrait)
                throw new InvalidDataException($"Stale CX portrait {portrait}.");
            if (!requireRecipe && TexRegistry.StateOf(tex) == TexState.Failed)
                throw new InvalidDataException($"Missing CX portrait raster {portrait}.");
            // The registry can share a previously acquired slot by resref.
            TexRegistry.ExpectKind(tex, TexKind.Plain);
            if (!TexRegistry.Resident(tex))
                throw new InvalidDataException($"Nonresident CX portrait {portrait}.");
            ++matched;
        }
        if (matched == 0) throw new InvalidDataException($"No bound CX portrait {portrait}.");
        return matched;
    }

    private void CheckPartyStatus(string portrait, string clip, float sample, ExtenderLog log)
    {
        void Attached(DbId child, string hook)
        {
            int o = child.Index, part = DbAnim.PartByName(_partyBacking, hook);
            if (part < 0 || SceneDb.ObjAttachTo[o] != _partyBacking || SceneDb.ObjAttachPart[o] != part ||
                SceneDb.ObjScene[o] != _partyScene ||
                Vector3.Distance(SceneDb.ObjWorld[o].Translation, SceneDb.PartWorld[part].Translation) > .0001f)
                throw new InvalidDataException($"Party control detached from {hook}.");
        }
        Attached(_partyPortrait, "portrait");
        Attached(_partyHealth, "health");
        int matched = CheckPartyPortrait(portrait, requireRecipe: true);
        DbAnim.GetAnimation(_partyHealth, clip, out float time, out float duration);
        int health = _partyHealth.Index, dynamicParts = 0;
        int first = SceneDb.ObjPartFirst[health];
        for (int p = first; p < first + SceneDb.ObjPartCount[health]; ++p)
        {
            int recipe = SceneDb.PartRecipe[p], range = DbAnim.DynRange(p);
            if (recipe >= 0 && range >= 0 && DrawRecipe.Range(recipe) == range) ++dynamicParts;
        }
        log.Info($"Party controls portrait={portrait} matches={matched} health={clip} time={time}/{duration} dynamic={dynamicParts}");
        if (DbAnim.CurrentAnimation(_partyHealth) != clip || DbAnim.RunCount(_partyHealth) != 1 ||
            Math.Abs(time - sample) > .0001f || dynamicParts == 0)
            throw new InvalidDataException($"CX health pose missing at {clip}/{sample}.");
    }

    // DbGui records the list. Only the Vulkan counters also see refused
    // submissions, unavailable vertex layouts and stand-in textures.
    private static (long Submits, long Draws) GuiTotals()
    {
        string status = GuiPassVk.Stats();
        if (status.Length == 0) return default;
        var counts = System.Text.RegularExpressions.Regex.Match(status, @"^gui vk: (\d+) submits, (\d+) draws");
        if (!counts.Success || status.Contains("REFUSED") || status.Contains("skipped") ||
            status.Contains("no vertex layout") || status.Contains("stand-in texture"))
            throw new InvalidDataException($"Invalid CX GUI submission. {status}");
        return (long.Parse(counts.Groups[1].Value), long.Parse(counts.Groups[2].Value));
    }

    internal void CheckPartyPanelInputs(VkBackend vk, ExtenderLog log, int screenW, int screenH,
                                       int x, int y, int width, int height, int step,
                                       string portrait, string clip, float sample)
    {
        if (screenW is < 1 or > 4096 || screenH is < 1 or > 4096 || width <= 0 || height <= 0 ||
            x < 0 || y < 0 || x > screenW - width || y > screenH - height)
            throw new InvalidDataException("Invalid party viewport.");
        if (string.IsNullOrEmpty(portrait) || string.IsNullOrEmpty(clip) || !float.IsFinite(sample) || sample < 0)
            throw new InvalidDataException("Invalid party status input.");
        if (_partyScene.IsNull != (step == 0))
            throw new InvalidOperationException("Unexpected party panel lifetime before resize.");
        if (!GuiPass.Armed || !GuiPass.Capturing || AlloyGate.Failed ||
            FrameRegistry.Global.Names(FramePhase.PrePresent).Count(n => n == "GuiPass.flush") != 1)
            throw new InvalidOperationException("Party check requires one active CX GUI pass.");
        PresentTarget.Ensure(screenW, screenH);
        if (step == 0) AdmitPartyPanel();
        DbId panel = _partyScene, camera = _partyCamera, body = _partyBacking;
        DbId eye = SceneDb.CamObj[camera.Index], picture = _partyPortrait, health = _partyHealth;
        var portraitModel = SceneDb.ObjModel[picture.Index]!;
        var healthModel = SceneDb.ObjModel[health.Index]!;
        var model = SceneDb.ObjModel[body.Index]!;
        int before = AlloyRenderer.FrameSeq;
        try
        {
            PlacePartyPanel(x, y, width, height);
            SetPartyStatus(portrait, clip, sample);
            var members = DbScene.Members(panel);
            if (_partyScene != panel || _partyCamera != camera || members.IndexOf(eye) < 0 ||
                members.IndexOf(picture) < 0 || members.IndexOf(health) < 0 || picture != _partyPortrait ||
                health != _partyHealth || ModelCache.RefsOf(portraitModel) != 1 || ModelCache.RefsOf(healthModel) != 1 ||
                members.IndexOf(body) < 0 || DbScene.World() != Scene || WorldShaderInputs.CameraOwner?.Id != Camera ||
                SceneDb.SceneIsWorld[panel.Index] || SceneDb.CamScene[camera.Index] != panel ||
                DbCamera.ViewAngleOf(camera) != 0 || SceneDb.ObjScene[body.Index] != panel ||
                _partyBacking != body || DbAnim.PartByName(body, "portrait") < 0 ||
                DbAnim.PartByName(body, "health") < 0 || ModelCache.RefsOf(model) != 1)
                throw new InvalidDataException("Invalid native party scene, control or model attachments.");
            var prior = GuiTotals();
            TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40,
                checkTextures: () => CheckPartyPortrait(portrait, requireRecipe: false));
            log.Info(GuiPass.Stats());
            log.Info(DbGui.Stats());
            var totals = GuiTotals();
            log.Info($"Party input {screenW}x{screenH} rect={x},{y},{width},{height}: {model.Name}, " +
                $"parts={SceneDb.ObjPartCount[body.Index]}, camera={camera.Value}, scene={panel.Value}, " +
                $"GUI capture={GuiPass.Capturing}, DbGui={DbGui.LastWhy}, issued={DbGui.LastIssued}.");
            if (AlloyRenderer.FrameSeq != before + 1 || vk.HostFrameHeld || vk.Presents != 0 || vk.Faults != 0 ||
                AlloyGate.Failed || !GuiPass.Capturing || !GuiPass.Screen(out int sw, out int sh) ||
                sw != screenW || sh != screenH || DbGui.LastWhy is not ('C' or 'd') || DbGui.LastIssued <= 0 ||
                PresentTarget.Composed || totals.Submits != prior.Submits + 1 ||
                totals.Draws - prior.Draws != DbGui.LastIssued || (step > 0 && DbGui.LastIssued < 4))
                throw new InvalidDataException($"Missing native GUI panel submission. {GuiPass.Stats()}");
            CheckPartyStatus(portrait, clip, sample, log);
            SeamFrame.Viewport(out float vx, out float vy, out float vw, out float vh);
            GuiUpscale.Ask(camera, vx, vy, vw, vh, SeamFrame.GuiScale, out var up);
            if (vw != screenW || vh != screenH || SeamFrame.GuiScale != 1 ||
                !DbCamera.PickSegment(camera, x, y + height - 1, vx, vy, vw, vh, in up, out var first, out _) ||
                !DbCamera.PickSegment(camera, x + width - 1, y, vx, vy, vw, vh, in up, out _, out _) ||
                DbCamera.PickSegment(camera, x - 1, y, vx, vy, vw, vh, in up, out _, out _) ||
                DbCamera.PickSegment(camera, x + width, y, vx, vy, vw, vh, in up, out _, out _) ||
                Math.Abs(first.X - .005f) > .0001f || Math.Abs(first.Y + .005f) > .0001f)
                throw new InvalidDataException("CX party camera missed the authored top-left origin or viewport edges.");
            if (step == 1)
            {
                CheckMapNote(vk, log);
                CheckBarSwitch(vk, log);
                CheckCustomQuickbar(vk, log);
                CheckInventory(vk, log);
                CheckSettingsBackground();
                CheckCompass(vk, log, screenW);
                CheckHudInputs();
            }
            if (step == 2)
            {
                int complete = DbGui.LastIssued;
                int redacted = HealthFrame("", 0);
                int restored = HealthFrame(clip, sample);
                if (redacted <= 0 || redacted >= complete || restored != complete)
                    throw new InvalidDataException("Unexpected native draws when withholding and restoring health.");
                CheckPartyStatus(portrait, clip, sample, log);
                log.Info($"Party health disclosure verified. CX draws {complete}, {redacted}, {restored}.");
                CheckPartyActions(complete);
                CheckPartyFont(complete);
                CheckPartyMembers(vk, log);
                CheckPartyScroll(vk, log);
                CheckMapPanel(vk, log);
                CheckCompassRetirement(vk, screenW);
            }
        }
        catch
        {
            CheckRetirement();
            if (AlloyRenderer.FrameSeq == before)
                log.Info($"Party input rejected before frame and released portrait={portrait} clip={clip}.");
            throw;
        }
        if (step != 2) return;
        CheckRetirement();
        log.Info("Party panel inputs and release verified. CX GUI draws submitted.");

        // Compare the actual Vulkan output of the installed CX panel over
        // two different tiles. No desktop or transparent host-window capture.
        void CheckSettingsBackground()
        {
            // The live area keeps the catalog until the panel releases its skin.
            // Here the inventory and bar have already released their owners.
            using var icons = new PlayerItemIcons(this);
            var settings = KnobPanelService.StandalonePanel ?? throw new InvalidOperationException("Missing CX settings panel.");
            if (settings.Open || !Theme.IsNative) throw new InvalidOperationException("Expected the closed native panel.");
            byte[] Frame(float eyeX) => TilePixelCheck.ReadFrame(this, vk, new(eyeX, 5, 10), Quaternion.Identity, 40);

            var left = Frame(5);
            var right = Frame(15);
            try
            {
                KnobPanelService.Open();
                Frame(5);
                var first = Frame(5);
                var second = Frame(15);
                if (!SpellbookCheck.SettingsBackdrop())
                    throw new InvalidOperationException("Missing native settings submission.");
                int changed = 0, visible = 0, diff = 0, through = 0;
                int x0 = (int)settings.X + 12, x1 = (int)(settings.X + settings.W) - 12;
                int y0 = (int)settings.List.Y + 12, y1 = (int)(settings.Y + settings.H) - 12;
                if (x0 < 0 || y0 < 0 || x1 > screenW || y1 > screenH || x0 >= x1 || y0 >= y1)
                    throw new InvalidDataException("CX settings did not fit its viewport.");
                for (int py = y0; py < y1; py += 3)
                for (int px = x0; px < x1; px += 3)
                {
                    int i = (py * screenW + px) * 4;
                    for (int c = i; c < i + 3; ++c)
                    {
                        int background = Math.Abs(left[c] - right[c]);
                        if (background < 48) continue;
                        ++changed;
                        int foreground = Math.Abs(first[c] - second[c]);
                        if (foreground > 12) ++visible;
                        diff += background;
                        through += foreground;
                    }
                }
                log.Info($"CX settings background {x0},{y0}..{x1},{y1}: {visible}/{changed} samples changed, delta {through}/{diff}.");
                if (changed < 5000 || visible > changed / 100)
                    throw new InvalidDataException($"CX settings background changed with the world: {visible}/{changed}, delta {through}/{diff}.");
            }
            finally
            {
                KnobPanelService.Close();
                settings.ReleaseStandaloneArt();
            }
            Frame(10);
            if (settings.Open || KnobPanelService.StandaloneVertices != 0 || vk.Faults != 0)
                throw new InvalidDataException("CX settings survived dismissal.");
        }

        // Exercise the real label owner and the installed party font separately
        // from model controls. A failed SetFont cannot count as a text draw.
        void CheckHudInputs()
        {
            const float scale = 1.25f;
            const string text = "€ “CX”";
            byte[] bytes = PanelTextBytes(text);
            if (bytes[0] != 128 || Native.Codepoint(bytes[0]) != '€' || PanelTextString(bytes) != text)
                throw new InvalidDataException("HUD input and baked code page disagree.");
            int logicalW = (int)(screenW / scale), logicalH = (int)(screenH / scale);
            PlacePartyPanel(logicalW - width, 0, width, logicalH);
            try
            {
                TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40, guiScale: scale);
                var box = PartyBounds("pb_portrait");
                int px = (int)((logicalW - width + box.X + box.Z / 2) * scale);
                int py = (int)((logicalH - box.Y - box.W / 2) * scale);
                if (SeamFrame.GuiScale != scale || TextFontBake.GuiScale() != scale || DbAnim.GuiScaleNow() != scale ||
                    PickPartyModel(px, py) != "pb_portrait" || PickPartyModel((int)((logicalW - width) * scale) - 1, py) != "")
                    throw new InvalidDataException("Scaled CX panel, animation, font or portrait hit mismatch.");
                log.Info($"CX HUD scale {scale}, native portrait hit {px},{py}, CP1252 byte 128 verified.");
            }
            finally
            {
                PlacePartyPanel(x, y, width, height);
                TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            }
        }

        void CheckPartyFont(int baseline)
        {
            const string name = "ttf fnt_default 14";
            var font = TextFontLoad.ParseName(name);
            var bytes = TexRegistry.ReadResourceBytes(font.Resref, TextFontLoad.ResTtf, out string? reason);
            var text = TextObjects.Create(panel, 1);
            if (text.IsNull || SceneDb.ObjScene[text.Index] != panel)
                throw new InvalidOperationException("CX could not admit the party label.");
            try
            {
                TextSlots.SetPosition(text, new Vector3(.02f, -2.1f, 0));
                TextSlots.SetMaxWidth(text, width * TextObjects.UnitPerPixel);
                TextSlots.SetMaxHeight(text, 24 * TextObjects.UnitPerPixel);
                if (TextSlots.SetFont(text, "ttf fnt_nohud 14") >= 0 || TextObjects.Of(text)?.Font != null)
                    throw new InvalidOperationException("CX accepted a missing party font.");
                int slot = TextSlots.SetFont(text, name);
                log.Info($"Party label {name} catalog bytes={bytes?.Length ?? 0} reason={reason} font slot={slot}.");
                if (slot < 0 || bytes is not { Length: > 0 })
                    throw new InvalidOperationException("CX refused the installed party TTF.");
                TextSlots.SetText(text, "Map"u8);
                HealthFrame(clip, sample); // The first present uploads the atlas.
                int drawn = HealthFrame(clip, sample);
                var doc = TextObjects.Of(text)!;
                int first = doc.QuadVerts;
                uint atlas = doc.Font!.Atlas;
                if (first <= 0 || atlas == 0 || TextAtlas.VkImage((int)atlas).IsNull || drawn <= baseline)
                    throw new InvalidOperationException($"Missing CX party text submission {first}/{atlas}/{drawn}.");
                TextSlots.SetText(text, "Inventory"u8);
                int updated = HealthFrame(clip, sample);
                if (doc.QuadVerts <= first || updated <= baseline || doc.Font.Atlas != atlas)
                    throw new InvalidOperationException("CX party label did not update in place.");
                log.Info($"Party text drawing verified. Atlas {atlas}, vertices {first} to {doc.QuadVerts}, draws {baseline} to {updated}.");
            }
            finally { TextObjects.Destroy(text); }
            if (SceneDb.Objects.Valid(text) || DbScene.Members(panel).IndexOf(text) >= 0 ||
                HealthFrame(clip, sample) != baseline)
                throw new InvalidOperationException("CX retained the party label.");
        }

        void CheckPartyActions(int baseline)
        {
            foreach (string state in new[] { "up", "hilite", "down", "disabled", "up" })
            {
                SetPartyButton("pb_but_map", "mapbutton", state);
                int drawn = HealthFrame(clip, sample);
                string map = PickPartyModel(x + 21, y + height - 118);
                string face = PickPartyModel(x + 44, y + height - 54);
                DbId action = _partyButtons["pb_but_map"];
                DbAnim.GetAnimation(action, state, out float time, out float length);
                var mb = PartyBounds("pb_but_map");
                var pb = PartyBounds("pb_portrait");
                log.Info($"Party action {state} at {time}/{length}, draws={drawn}, hits={map}/{face}, bounds={mb}/{pb}.");
                if (mb.X > 21.5f || mb.X + mb.Z < 21.5f || mb.Y > 117.5f || mb.Y + mb.W < 117.5f ||
                    pb.X > 44.5f || pb.X + pb.Z < 44.5f || pb.Y > 53.5f || pb.Y + pb.W < 53.5f)
                    throw new InvalidDataException("CX bounds disagree with party hits.");
                if (state != DbAnim.CurrentAnimation(action) || length < 0 || Math.Abs(time - length) > .0001f ||
                    map != "pb_but_map" || face != "pb_portrait" || PickPartyModel(x - 1, y + height - 118) != "" ||
                    (state != "up" && drawn <= baseline))
                    throw new InvalidDataException("CX party button playback or picking failed.");
            }
            SetPartyButton("ctl_btn_pb_lvlup", "portrait", "up");
            DbId level = _partyButtons["ctl_btn_pb_lvlup"];
            HealthFrame(clip, sample);
            int raised = HealthFrame(clip, sample);
            if (raised <= baseline + 2 || SceneDb.ObjAttachTo[level.Index] != _partyBacking)
                throw new InvalidDataException("CX level-up model did not join the player panel.");
            SetPartyButton("ctl_btn_pb_lvlup", "portrait", "");
            SetPartyButton("pb_but_map", "mapbutton", "");
            if (SceneDb.Objects.Valid(level) || HealthFrame(clip, sample) != baseline ||
                PickPartyModel(x + 21, y + height - 118) == "pb_but_map")
                throw new InvalidDataException("CX retained a removed party action.");
        }

        int HealthFrame(string status, float time)
        {
            SetPartyStatus(portrait, status, time);
            var start = GuiTotals();
            TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            var end = GuiTotals();
            if (SceneDb.ObjVisible[health.Index] != (status.Length > 0) || !GuiPass.Capturing ||
                end.Submits != start.Submits + 1 || end.Draws - start.Draws != DbGui.LastIssued ||
                vk.HostFrameHeld || vk.Presents != 0 || vk.Faults != 0 || AlloyGate.Failed)
                throw new InvalidDataException("CX health disclosure submission failed.");
            return DbGui.LastIssued;
        }

        void CheckRetirement()
        {
            RetirePartyPanel();
            if (WorldShaderInputs.CameraOwner?.Id != Camera || SceneDb.Scenes.Valid(panel) ||
                SceneDb.Cameras.Valid(camera) || SceneDb.Objects.Valid(eye) ||
                SceneDb.Objects.Valid(picture) || SceneDb.Objects.Valid(health) ||
                ModelCache.RefsOf(portraitModel) != 0 || ModelCache.RefsOf(healthModel) != 0 ||
                SceneDb.Objects.Valid(body) || ModelCache.RefsOf(model) != 0 || DbScene.World() != Scene)
                throw new InvalidDataException("CX party panel retained scene, camera, control or model.");
        }
    }
}
