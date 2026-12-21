using System.Numerics;
using System.Runtime.CompilerServices;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea OptionsArea(int generation, int? view = null)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { Ready: true } area || area.Generation != generation)
            throw new InvalidOperationException("Stale in-game Options area.");
        if (view.HasValue) area.RequireOptions(view.Value);
        return area;
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int OptionsOpen(int generation, int view, long owner, int kind)
    {
        try { OptionsArea(generation).OpenOptions(view, owner, kind); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int OptionsRef(int generation, int view, int slot, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = OptionsArea(generation, view).OptionsLabelRef(slot);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int OptionsLabel(int generation, int view, int slot, byte* text)
    {
        try { OptionsArea(generation, view).SetOptionsLabel(slot, Text(text)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int OptionsWindow(int generation, int view, int x, int y, int pressed, int hover, int enabledMask)
    {
        try { OptionsArea(generation, view).PlaceOptions(x, y, pressed, hover, enabledMask); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int OptionsBounds(int generation, int view, int slot, float* rect)
    {
        try
        {
            if (rect == null) throw new ArgumentNullException(nameof(rect));
            OptionsArea(generation, view).OptionsBounds(slot).CopyTo(new Span<float>(rect, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int OptionsPick(int generation, int view, int x, int y, int* hit)
    {
        try
        {
            if (hit == null) throw new ArgumentNullException(nameof(hit));
            LiveArea area = OptionsArea(generation, view);
            *hit = area.CameraPresented && _window?.Aligned == true ? area.PickOptions(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int OptionsClose(int generation, int view)
    {
        try { OptionsArea(generation, view).ReleaseOptions(); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // COptionsPanel removes Sound after importing the GUI. Save and Load
    // remain real controls even without local server authority.
    private static readonly string[] OptionsTags =
    [
        "ResumeGameButton", "GameButton", "VideoOptionsButton", "ControlsButton", "ExitButton",
        "LoadButton", "SaveButton", "SaveCharButton", "XButton", "TGuiLabel", "BuildNumber"
    ];
    private static readonly string[] ExitTags = ["OkButton", "CancelButton", "MessageLabel"];
    private DbId _optionsScene, _optionsCamera, _optionsPanel;
    private DbId[] _optionsButtons = [], _optionsLabels = [];
    private int[] _optionsRefs = [];
    private int _optionsView = -1, _optionsKind = -1, _optionsEnabled, _optionsPresents;
    private int? _optionsIssued;
    private bool _optionsPlaced, _optionsRequested;
    private Vector4 _optionsExtent;
    private Vector3 _buildNumberAnchor;
    internal DbId OptionsScene => _optionsScene;
    internal long OptionsOwner { get; private set; } = -1;

    internal void RequireOptions(int view)
    {
        if (view != _optionsView || OptionsOwner != ControlledId ||
            !SceneDb.Scenes.Valid(_optionsScene) || !SceneDb.Cameras.Valid(_optionsCamera) ||
            SceneDb.CamScene[_optionsCamera.Index] != _optionsScene || !SceneDb.Objects.Valid(_optionsPanel) ||
            SceneDb.ObjScene[_optionsPanel.Index] != _optionsScene)
            throw new InvalidOperationException("Stale in-game Options owner.");
        foreach (DbId button in _optionsButtons) Attached(button, _optionsPanel);
        for (int slot = 0; slot < _optionsLabels.Length; ++slot)
            if (slot != 8) Attached(_optionsLabels[slot], slot < _optionsButtons.Length ? _optionsButtons[slot] : _optionsPanel);

        void Attached(DbId id, DbId parent)
        {
            if (!SceneDb.Objects.Valid(id) || SceneDb.ObjScene[id.Index] != _optionsScene ||
                SceneDb.ObjAttachTo[id.Index] != parent)
                throw new InvalidOperationException("Detached in-game Options control.");
        }
    }

    internal void OpenOptions(int view, long owner, int kind)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (kind is < 0 or > 1 || view < 0 || view < _optionsView || owner != ControlledId ||
            owner == 0x7f000000 || !GuiPass.Capturing)
            throw new InvalidOperationException("Invalid in-game Options admission.");
        if (view == _optionsView)
        {
            RequireOptions(view);
            if (kind != _optionsKind) throw new InvalidOperationException("Options page changed on the same view.");
            return;
        }
        ReleaseOptions();
        try
        {
            _optionsView = view;
            OptionsOwner = owner;
            _optionsKind = kind;
            CreateOptions(kind == 1);
            RequireOptions(view);
        }
        catch { ReleaseOptions(); throw; }
    }

    private void CreateOptions(bool confirm)
    {
        string resource = confirm ? "okcancelpanel" : "options_main";
        GffStruct root = JournalGui(resource);
        string model = JournalName(root, "Obj_ResRef"), parent = JournalName(root, "Obj_Tag");
        if (root.Get("Obj_Type")?.Integer != 3 ||
            !model.Equals(confirm ? "pnl_util_ok" : "pnl_opt_gen", StringComparison.OrdinalIgnoreCase))
            throw new InvalidDataException($"Invalid {resource} panel.");
        var children = JournalChildren(root);
        string[] tags = confirm ? ExitTags : OptionsTags;
        _optionsButtons = new DbId[confirm ? 2 : 9];
        _optionsLabels = new DbId[tags.Length];
        _optionsRefs = new int[tags.Length];
        Array.Fill(_optionsRefs, -1);
        // CX reserves the front depth range for sceneGUI_PNL_UTIL_OK.
        (_optionsScene, _optionsCamera) = MapScene(model.ToUpperInvariant());
        _optionsPanel = PartyControl(model, _optionsScene);
        for (int slot = 0; slot < tags.Length; ++slot)
        {
            string tag = tags[slot];
            bool button = slot < _optionsButtons.Length;
            if (!children.TryGetValue(tag, out var source) ||
                !parent.Equals(JournalName(source, "Obj_Parent"), StringComparison.OrdinalIgnoreCase) ||
                source.Get("Obj_Type")?.Integer != (button ? slot == 8 ? 1 : 9 : 5))
                throw new InvalidDataException($"Missing {resource} control {tag}.");
            DbId control = _optionsPanel;
            if (button)
            {
                string name = JournalName(source, "Obj_ResRef");
                control = _optionsButtons[slot] = PartyControl(name, _optionsScene);
                int hook = JournalAnchor(_optionsPanel, JournalName(source, "Obj_Parent_Hook"));
                ObjectSlots.AttachAt(control, Facade.ObjectShell(control), _optionsPanel, hook, SceneDb.AttachTranslate);
                PvpOffset(control, source, "Obj_");
                SetScrollClip(control, "up");
                if (slot == 8) continue;
            }
            if (source.Get("Obj_Caption")?.Struct is not { } caption ||
                caption.Get("Obj_StrRef")?.Integer is not long reference)
                throw new InvalidDataException($"Missing {resource} caption {tag}.");
            bool prompt = confirm && !button;
            DbId text = _optionsLabels[slot] = TextObjects.Create(_optionsScene, prompt ? -1 : 1);
            ConfigureOptionsCaption(text, source, caption, control, button, prompt, slot == 10, ref _buildNumberAnchor);
            // The original Options controller overrides these after ImportLayoutData.
            _optionsRefs[slot] = confirm ? slot switch { 0 => 0x2052, 1 => 0x2053, _ => -1 } : slot switch
            {
                2 => 0x1baf, 3 => 0x28ad, 7 => 0x19a0, 10 => -1,
                _ => reference == uint.MaxValue ? -1 : checked((int)reference)
            };
            if (_optionsRefs[slot] < 0 && !prompt && slot != 10)
                SetOptionsLabel(slot, JournalName(caption, "AurString_Text"));
        }
        HitFeed.Fold();
        Vector3 lo = SceneDb.HitObjBMin[_optionsPanel.Index], hi = SceneDb.HitObjBMax[_optionsPanel.Index];
        foreach (DbId button in _optionsButtons)
        {
            lo = Vector3.Min(lo, SceneDb.HitObjBMin[button.Index]);
            hi = Vector3.Max(hi, SceneDb.HitObjBMax[button.Index]);
        }
        Vector4 box = SheetBox(lo, hi);
        _optionsExtent = new(MathF.Round(box.X), MathF.Round(box.Y), MathF.Round(box.Z), MathF.Round(box.W));
    }

    internal int OptionsLabelRef(int slot)
    {
        if ((uint)slot >= _optionsRefs.Length) throw new ArgumentOutOfRangeException(nameof(slot));
        return _optionsRefs[slot];
    }

    private static void ConfigureOptionsCaption(DbId text, GffStruct source, GffStruct caption, DbId control,
        bool button, bool prompt, bool buildNumber, ref Vector3 buildAnchor)
    {
        if (button && JournalName(source, "Obj_ResRef").Equals("ctl_btn_pre_360", StringComparison.OrdinalIgnoreCase))
            CreateStorePager(text, control, caption); // Same single centred text hook.
        else
            ConfigureDialogText(text, source, caption, control, !button, prompt);
        if (buildNumber)
        {
            buildAnchor = new(JournalNumber(source, "Obj_Label_X"), JournalNumber(source, "Obj_Label_Y"),
                JournalNumber(source, "Obj_Label_Z"));
            TextSlots.SetColorDefault(text, .4f, .4f, .4f, 1);
        }
    }

    internal void SetOptionsLabel(int slot, string value)
    {
        if ((uint)slot >= _optionsLabels.Length || _optionsLabels[slot].IsNull || string.IsNullOrWhiteSpace(value))
            throw new InvalidDataException($"Invalid Options caption {slot}.");
        DbId text = _optionsLabels[slot];
        if (slot is 9 or 10) SetFreeOptionsCaption(text, value, slot == 10 ? _buildNumberAnchor : null);
        else SetStoreText(text, value, _optionsKind == 1 && slot == 2);
    }

    private static void SetFreeOptionsCaption(DbId text, string value, Vector3? rightAnchor)
    {
        // TGuiLabel and BuildNumber have free anchors. Ask CX for the
        // unbounded line, then use that line's own size for StringGob hits.
        TextSlots.SetMaxWidth(text, 0);
        TextSlots.SetMaxHeight(text, -1e-5f);
        SetStoreText(text, value, false);
        TextSlots.RefreshDisplay(text);
        float w = TextSlots.GetLinePixelWidth(text, 0) * TextObjects.UnitPerPixel;
        float h = TextSlots.GetLinePixelHeight(text, 0) * TextObjects.UnitPerPixel;
        if (!(w > 0 && h > 0)) throw new InvalidDataException("Unmeasured Options caption.");
        TextSlots.SetMaxWidth(text, w);
        TextSlots.SetMaxHeight(text, h);
        if (rightAnchor is Vector3 anchor && TextSlots.SetPositionOffset(text, anchor - new Vector3(w, 0, 0)) == 0)
            throw new InvalidOperationException("CX refused the right-anchored build label.");
        TextSlots.RefreshDisplay(text);
        DbAnim.ComposeFor(text);
    }

    internal void PlaceOptions(int x, int y, int pressed, int hover, int enabledMask)
    {
        int count = _optionsButtons.Length;
        if (pressed < -1 || pressed >= count || hover < -1 || hover >= count ||
            enabledMask < 0 || enabledMask >= 1 << count)
            throw new InvalidDataException("Invalid Options button state.");
        for (int slot = 0; slot < _optionsLabels.Length; ++slot)
            if (slot != 8 && TextObjects.Of(_optionsLabels[slot]) is not { LineCount: > 0 })
                throw new InvalidOperationException($"Missing Options caption {slot}.");
        int c = _optionsCamera.Index;
        if (!_optionsPlaced || x != SceneDb.CamViewX[c] || y != SceneDb.CamViewY[c])
        {
            DbCamera.SetViewPort(_optionsCamera, x, y, (int)_optionsExtent.Z, (int)_optionsExtent.W);
            DbCamera.SetPosition(_optionsCamera, new(_optionsExtent.X * TextObjects.UnitPerPixel,
                -(_optionsExtent.Y + _optionsExtent.W) * TextObjects.UnitPerPixel, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[c]);
            _optionsPresents = 0;
            _optionsIssued = null;
        }
        for (int slot = 0; slot < count; ++slot)
        {
            bool enabled = (enabledMask & (1 << slot)) != 0;
            string clip = slot == 8 ? enabled && pressed == slot ? "down" : "up"
                : !enabled ? "disabled" : pressed == slot ? "down" : hover == slot ? "hilite" : "up";
            SetScrollClip(_optionsButtons[slot], clip);
            if (slot != 8 && (!_optionsPlaced || ((_optionsEnabled ^ enabledMask) & (1 << slot)) != 0))
            {
                float brightness = enabled ? 1f : .5f;
                TextSlots.SetColorDefault(_optionsLabels[slot], brightness, brightness, brightness, 1);
            }
        }
        _optionsEnabled = enabledMask;
        if (!_optionsPlaced) HitFeed.Fold();
        _optionsPlaced = true;
    }

    internal Vector4 OptionsBounds(int slot)
    {
        if (slot == 11) return new(0, 0, _optionsExtent.Z, _optionsExtent.W);
        if ((uint)slot >= _optionsLabels.Length) throw new ArgumentOutOfRangeException(nameof(slot));
        DbId control = slot < _optionsButtons.Length ? _optionsButtons[slot] : _optionsLabels[slot];
        HitFeed.Fold();
        Vector4 box = SheetBox(SceneDb.HitObjBMin[control.Index], SceneDb.HitObjBMax[control.Index]);
        box.X -= _optionsExtent.X;
        box.Y -= _optionsExtent.Y;
        return box;
    }

    internal int PickOptions(int x, int y)
    {
        if (!_optionsPlaced || _optionsPresents == 0) return -1;
        DbId hit = CastPanel(_optionsScene, _optionsCamera, x, y, out _);
        if (hit.IsNull) return -1;
        if (hit == _optionsPanel) return 11;
        int slot = Array.IndexOf(_optionsButtons, hit);
        return slot >= 0 ? slot : Array.IndexOf(_optionsLabels, hit);
    }

    internal void RequestOptionsView()
    {
        _optionsRequested = false;
        if (!_optionsPlaced) return;
        RequireOptions(_optionsView);
        RequestGuiView(_optionsScene, _optionsCamera);
        _optionsRequested = true;
    }

    internal void OptionsPresented()
    {
        if (!_optionsRequested) return;
        _optionsRequested = false;
        if (!GuiPass.Capturing || DbGui.LastIssued <= 0 || DbGui.LastWhy is not ('C' or 'd'))
            throw new InvalidOperationException($"CX refused the Options view. {DbGui.Stats()}");
        _optionsIssued = _tipScene.IsNull && !CX.Services.Dialog.DialogService.StandaloneStock ? DbGui.LastIssued : null;
        ++_optionsPresents;
    }

    private int OptionsRecipe(DbId id) => _optionsPresents > 0 ? ResidentPanelRecipe(id) : -1;

    internal object? OptionsStats => _optionsScene.IsNull ? null : new
    {
        owner = OptionsOwner, view = _optionsView, kind = _optionsKind,
        scene = _optionsScene.Value, camera = _optionsCamera.Value, panel = _optionsPanel.Value,
        model = SceneDb.ObjModel[_optionsPanel.Index]?.Name, recipe = OptionsRecipe(_optionsPanel),
        presents = _optionsPresents, issued = _optionsIssued, enabledMask = _optionsEnabled,
        x = SceneDb.CamViewX[_optionsCamera.Index], y = SceneDb.CamViewY[_optionsCamera.Index],
        buttons = _optionsButtons.Select((button, slot) => new
        {
            slot, button = button.Value, parent = SceneDb.ObjAttachTo[button.Index].Value,
            model = SceneDb.ObjModel[button.Index]?.Name, clip = DbAnim.CurrentAnimation(button),
            enabled = (_optionsEnabled & (1 << slot)) != 0, recipe = OptionsRecipe(button)
        }).ToArray(),
        labels = Enumerable.Range(0, _optionsLabels.Length).Where(slot => !_optionsLabels[slot].IsNull).Select(slot =>
        {
            DbId label = _optionsLabels[slot];
            var doc = TextObjects.Of(label)!;
            return new
            {
                slot, text = label.Value, parent = SceneDb.ObjAttachTo[label.Index].Value,
                labelRef = _optionsRefs[slot], caption = PanelTextString(EditSelect.Joined(doc)), vertices = doc.QuadVerts
            };
        }).ToArray()
    };

    internal void ReleaseOptions()
    {
        ReleaseOptionsTooltip("options");
        _optionsPlaced = _optionsRequested = false;
        foreach (DbId label in _optionsLabels)
            if (SceneDb.Objects.Valid(label)) TextObjects.Destroy(label);
        foreach (DbId button in _optionsButtons)
            if (SceneDb.Objects.Valid(button)) DestroyModelObject(button);
        if (SceneDb.Objects.Valid(_optionsPanel)) DestroyModelObject(_optionsPanel);
        if (SceneDb.Cameras.Valid(_optionsCamera)) DestroySceneCamera(_optionsCamera);
        if (SceneDb.Scenes.Valid(_optionsScene)) DestroyScene(_optionsScene);
        _optionsPanel = _optionsCamera = _optionsScene = default;
        _optionsButtons = [];
        _optionsLabels = [];
        _optionsRefs = [];
        _optionsKind = -1;
        OptionsOwner = -1;
        _optionsPresents = _optionsEnabled = 0;
        _optionsIssued = null;
        _optionsExtent = default;
        _buildNumberAnchor = default;
        // Keep the last view so a closed page cannot be readmitted by a late call.
    }
}
