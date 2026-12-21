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
    private static LiveArea KeysArea(int generation)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { Ready: true } area || area.Generation != generation)
            throw new InvalidOperationException("Stale in-game Keys area.");
        return area;
    }

    private static LiveArea.KeysPanel PregameKeys(int parentView)
    {
        var menu = RequirePreMain(parentView);
        if (!menu.Options) throw new InvalidOperationException("Missing pregame Options parent.");
        return menu.Keys;
    }

    // In a module the first key is the area generation. Before login it is
    // the live Options view. In both cases the second key is the Controls lease.
    private static LiveArea.KeysPanel CurrentKeys(int generation, int view)
    {
        if (_area != null) return KeysArea(generation).RequireKeys(view);
        var panel = PregameKeys(generation);
        panel.RequireKeys(view);
        return panel;
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreKeysOpen(int parentView, int view)
    {
        try
        {
            if (view <= 0) throw new InvalidOperationException("Invalid pregame Controls view.");
            PregameKeys(parentView).OpenKeys(view, null);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int KeysOpen(int generation, int view, long owner)
    {
        try { KeysArea(generation).OpenKeys(view, owner); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int KeysRef(int generation, int view, int slot, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = CurrentKeys(generation, view).KeysLabelRef(slot);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int KeysLabel(int generation, int view, int slot, byte* text)
    {
        try { CurrentKeys(generation, view).SetKeysLabel(slot, Text(text)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int KeysPage(int generation, int view, int page, int count)
    {
        try { CurrentKeys(generation, view).OpenKeysPage(page, count); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int KeysRow(int generation, int view, int index, int flags, byte* name, byte* binding)
    {
        try { CurrentKeys(generation, view).SetKeysRow(index, flags, Text(name), Text(binding)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int KeysWindow(int generation, int view, int x, int y, int top, int selected, int pressed, int hover,
                                 float sizeTime, float* metrics)
    {
        try
        {
            if (metrics == null) throw new ArgumentNullException(nameof(metrics));
            CurrentKeys(generation, view).PlaceKeys(x, y, top, selected, pressed, hover, sizeTime).CopyTo(new Span<float>(metrics, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int KeysRail(int generation, int view, float time, float offset, byte* up, byte* down)
    {
        try
        {
            CurrentKeys(generation, view).SetKeysRail(time, offset, Text(up), Text(down));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int KeysBounds(int generation, int view, int slot, float* rect)
    {
        try
        {
            if (rect == null) throw new ArgumentNullException(nameof(rect));
            CurrentKeys(generation, view).KeysBounds(slot).CopyTo(new Span<float>(rect, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int KeysPick(int generation, int view, int x, int y, int* hit)
    {
        try
        {
            if (hit == null) throw new ArgumentNullException(nameof(hit));
            var panel = CurrentKeys(generation, view);
            bool presented = _area != null ? _area.CameraPresented : _preKeysShown;
            *hit = presented && _window?.Aligned == true ? panel.PickKeys(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int KeysClose(int generation, int view)
    {
        try { CurrentKeys(generation, view).ReleaseKeys(); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // Only the in-game owner needs the controlled actor and party tooltip.
    private KeysPanel? _liveKeys;
    internal DbId KeysScene => _liveKeys?.KeysScene ?? default;
    internal long KeysOwner => _liveKeys?.KeysOwner ?? -1;
    internal object? KeysStats => _liveKeys?.KeysStats;

    internal void OpenKeys(int view, long owner)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (owner == 0x7f000000 || owner != ControlledId)
            throw new InvalidOperationException("Invalid Controls owner.");
        _liveKeys ??= new KeysPanel(_resources, () => ReleaseOptionsTooltip("bindings"));
        _liveKeys.OpenKeys(view, owner);
    }

    internal KeysPanel RequireKeys(int view)
    {
        if (_liveKeys == null || _liveKeys.KeysOwner != ControlledId)
            throw new InvalidOperationException("Stale Controls owner.");
        _liveKeys.RequireKeys(view);
        return _liveKeys;
    }

    internal void RequestKeysView()
    {
        if (KeysScene.IsNull) return;
        if (KeysOwner != ControlledId) throw new InvalidOperationException("Stale Controls owner.");
        _liveKeys!.RequestKeysView();
    }

    internal void KeysPresented() =>
        _liveKeys?.KeysPresented(_tipScene.IsNull && !CX.Services.Dialog.DialogService.StandaloneStock);

    internal void ReleaseKeys() => _liveKeys?.ReleaseKeys();

    internal sealed partial class KeysPanel
    {
        private readonly SessionCatalog _catalog;
        private readonly Action _clearHint;

        internal KeysPanel(SessionCatalog catalog, Action clearHint)
        {
            _catalog = catalog;
            _clearHint = clearHint;
        }

        private static readonly string[] KeysTags =
            ["tab0", "tab1", "tab2", "tab3", "CloseButton", "CancelButton", "DefaultButton", "XButton", "TGuiLabel"];
        private readonly DbId[] _keysButtons = new DbId[8], _keysLabels = new DbId[10];
        private readonly int[] _keysRefs = new int[10];
        private DbId _keysScene, _keysCamera, _keysPanel, _keysBody, _keysList;
        private Vector4 _keysExtent;
        private int _keysView = -1, _keysPage = -1, _keysPresents;
        private int? _keysIssued;
        private bool _keysPlaced, _keysRequested;
        internal DbId KeysScene => _keysScene;
        internal long? KeysOwner { get; private set; }

        internal void RequireKeys(int view)
        {
            if (view != _keysView || !ReferenceEquals(_catalog, TexRegistry.SessionSource) || !GuiPass.Capturing ||
                !SceneDb.Scenes.Valid(_keysScene) ||
                !SceneDb.Cameras.Valid(_keysCamera) || SceneDb.CamScene[_keysCamera.Index] != _keysScene ||
                !SceneDb.Objects.Valid(_keysPanel) || SceneDb.ObjScene[_keysPanel.Index] != _keysScene)
                throw new InvalidOperationException("Stale Controls view.");
            Attached(_keysBody, _keysPanel);
            Attached(_keysList, _keysBody);
            for (int i = 0; i < _keysButtons.Length; ++i)
            {
                Attached(_keysButtons[i], i is >= 4 and <= 6 ? _keysBody : _keysPanel);
                if (i != 7) Attached(_keysLabels[i], _keysButtons[i]);
            }
            Attached(_keysLabels[8], _keysPanel);
            if (!_keysLabels[9].IsNull) Attached(_keysLabels[9], _keysPanel);

            void Attached(DbId obj, DbId parent)
            {
                if (!SceneDb.Objects.Valid(obj) || SceneDb.ObjScene[obj.Index] != _keysScene ||
                    SceneDb.ObjAttachTo[obj.Index] != parent)
                    throw new InvalidOperationException("Detached Controls object.");
            }
        }

        internal void OpenKeys(int view, long? owner)
        {
            if (view < 0 || view < _keysView || !ReferenceEquals(_catalog, TexRegistry.SessionSource) || !GuiPass.Capturing)
                throw new InvalidOperationException("Invalid Controls admission.");
            if (view == _keysView)
            {
                if (owner != KeysOwner) throw new InvalidOperationException("Stale Controls owner.");
                RequireKeys(view);
                return;
            }
            ReleaseKeys();
            try
            {
                _keysView = view;
                KeysOwner = owner;
                GffStruct panel = JournalGui(_catalog, "options_key_pnl"), body = JournalGui(_catalog, "options_key_page");
                string main = JournalName(panel, "Obj_ResRef"), page = JournalName(body, "Obj_ResRef");
                if (panel.Get("Obj_Type")?.Integer != 3 || body.Get("Obj_Type")?.Integer != 3 ||
                    !main.Equals("pnl_opt_key", StringComparison.OrdinalIgnoreCase) ||
                    !page.Equals("pnl_opt_key_page", StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("Missing Controls panel or page.");
                (_keysScene, _keysCamera) = MapScene(main.ToUpperInvariant());
                _keysPanel = PartyControl(main, _keysScene);
                _keysBody = PartyControl(page, _keysScene, _keysPanel, "pages");
                var header = JournalChildren(panel);
                var content = JournalChildren(body);
                Array.Fill(_keysRefs, -1);
                for (int slot = 0; slot < KeysTags.Length; ++slot)
                {
                    bool footer = slot is >= 4 and <= 6;
                    string tag = KeysTags[slot];
                    if (!(footer ? content : header).TryGetValue(tag, out var source) ||
                        !JournalName(footer ? body : panel, "Obj_Tag").Equals(JournalName(source, "Obj_Parent"), StringComparison.OrdinalIgnoreCase) ||
                        source.Get("Obj_Type")?.Integer != (slot == 7 ? 1 : slot == 8 ? 5 : 9))
                        throw new InvalidDataException($"Missing Controls element {tag}.");
                    DbId parent = footer ? _keysBody : _keysPanel;
                    if (slot < 8)
                    {
                        DbId button = _keysButtons[slot] = PartyControl(JournalName(source, "Obj_ResRef"), _keysScene);
                        AttachControl(button, source, parent);
                        SetScrollClip(button, slot < 4 ? "uncheckedup" : "up");
                        if (slot == 7) continue;
                        parent = button;
                    }
                    if (source.Get("Obj_Caption")?.Struct is not { } caption ||
                        caption.Get("Obj_StrRef")?.Integer is not long reference || reference is < 0 or > int.MaxValue)
                        throw new InvalidDataException($"Invalid Controls caption {tag}.");
                    _keysRefs[slot] = (int)reference;
                    DbId text = _keysLabels[slot] = TextObjects.Create(_keysScene, 1);
                    ConfigureDialogText(text, source, caption, parent, slot == 8, false);
                }

                if (!content.TryGetValue("ButtonList", out var list) || list.Get("Obj_Type")?.Integer != 8 ||
                    !JournalName(body, "Obj_Tag").Equals(JournalName(list, "Obj_Parent"), StringComparison.OrdinalIgnoreCase) ||
                    !JournalName(list, "Obj_ResRef").Equals("ctl_opt_key_lst", StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("Missing Controls list.");
                _keysList = PartyControl(JournalName(list, "Obj_ResRef"), _keysScene);
                AttachControl(_keysList, list, _keysBody);
                HitFeed.Fold();
                Vector4 rect = SheetBox(Vector3.Min(SceneDb.HitObjBMin[_keysPanel.Index], SceneDb.HitObjBMin[_keysBody.Index]),
                                        Vector3.Max(SceneDb.HitObjBMax[_keysPanel.Index], SceneDb.HitObjBMax[_keysBody.Index]));
                _keysExtent = new(MathF.Round(rect.X), MathF.Round(rect.Y), MathF.Round(rect.Z), MathF.Round(rect.W));
                RequireKeys(view);
            }
            catch { ReleaseKeys(); throw; }

            static void AttachControl(DbId id, GffStruct control, DbId parent)
            {
                int hook = JournalAnchor(parent, JournalName(control, "Obj_Parent_Hook"));
                ObjectSlots.AttachAt(id, Facade.ObjectShell(id), parent, hook, SceneDb.AttachTranslate);
                PvpOffset(id, control, "Obj_");
            }
        }

        internal int KeysLabelRef(int slot)
        {
            if ((uint)slot >= _keysRefs.Length) throw new ArgumentOutOfRangeException(nameof(slot));
            return _keysRefs[slot];
        }

        internal void SetKeysLabel(int slot, string value)
        {
            if (slot == 9)
            {
                if (value.Length == 0)
                {
                    if (!_keysLabels[9].IsNull) TextObjects.Destroy(_keysLabels[9]);
                    _keysLabels[9] = default;
                    return;
                }
                if (_keysLabels[9].IsNull)
                {
                    DbId notice = _keysLabels[9] = TextObjects.Create(_keysScene, -1);
                    if (notice.IsNull || TextSlots.SetFont(notice, "fnt_galahad14") < 0)
                        throw new InvalidDataException("Missing Controls error font.");
                    TextSlots.AttachToPart(notice, _keysPanel, JournalAnchor(_keysPanel, "pnl_opt_key"), 1);
                    const float unit = TextObjects.UnitPerPixel;
                    if (TextSlots.SetPositionOffset(notice, new((_keysExtent.X + 4) * unit,
                        -(_keysExtent.Y + _keysExtent.W + 4) * unit, .1f)) == 0)
                        throw new InvalidOperationException("CX refused the Controls notice.");
                    TextSlots.SetTextWrapping(notice, true);
                    TextSlots.SetMaxWidth(notice, (_keysExtent.Z - 8) * unit);
                }
                SetStoreText(_keysLabels[9], value, true);
                return;
            }

            if ((uint)slot > 8 || slot == 7 || string.IsNullOrWhiteSpace(value))
                throw new InvalidDataException($"Invalid Controls label {slot}.");
            DbId label = _keysLabels[slot];
            if (slot == 8)
            {
                TextSlots.SetMaxWidth(label, 0);
                TextSlots.SetMaxHeight(label, -1e-5f);
            }
            SetStoreText(label, value, false);
            if (slot == 8)
            {
                // The title uses its authored origin and the CX line's measured hit size.
                TextSlots.RefreshDisplay(label);
                TextSlots.SetMaxWidth(label, TextSlots.GetLinePixelWidth(label, 0) * TextObjects.UnitPerPixel);
                TextSlots.SetMaxHeight(label, TextSlots.GetLinePixelHeight(label, 0) * TextObjects.UnitPerPixel);
                TextSlots.RefreshDisplay(label);
            }
        }

        internal Vector4 PlaceKeys(int x, int y, int top, int selected, int pressed, int hover, float sizeTime)
        {
            RequireKeyRows();
            bool Row(int slot) => slot >= 32 && slot - 32 < _keyRows.Count;
            bool Slot(int slot) => slot is >= -1 and <= 16 || Row(slot);
            if (top < 0 || !Slot(pressed) || !Slot(hover) || selected != -1 && !Row(selected))
                throw new InvalidDataException("Invalid Controls pointer state.");
            for (int i = 0; i <= 8; ++i)
                if (i != 7 && TextObjects.Of(_keysLabels[i]) is not { LineCount: > 0 })
                    throw new InvalidOperationException($"Missing Controls caption {i}.");

            int extra = _keysLabels[9].IsNull ? 0 :
                4 + checked((int)MathF.Ceiling(TextObjects.Of(_keysLabels[9])!.TotalHeight / TextObjects.UnitPerPixel));
            int bottom = checked(y - extra), height = checked((int)_keysExtent.W + extra);
            int c = _keysCamera.Index;
            if (!_keysPlaced || x != SceneDb.CamViewX[c] || bottom != SceneDb.CamViewY[c] || height != SceneDb.CamViewH[c])
            {
                DbCamera.SetViewPort(_keysCamera, x, bottom, (int)_keysExtent.Z, height);
                DbCamera.SetPosition(_keysCamera, new(_keysExtent.X * TextObjects.UnitPerPixel,
                    -(_keysExtent.Y + height) * TextObjects.UnitPerPixel, 10));
                DbAnim.ComposeFor(SceneDb.CamObj[c]);
                _keysPresents = 0;
                _keysIssued = null;
            }
            for (int slot = 0; slot < _keysButtons.Length; ++slot)
            {
                string pose = slot < 4 ? KeysRadioPose(slot == _keysPage, slot == pressed)
                    : slot == pressed ? "down" : slot != 7 && slot == hover ? "hilite" : "up";
                if (DbAnim.CurrentAnimation(_keysButtons[slot]) != pose) SetScrollClip(_keysButtons[slot], pose);
            }
            var metrics = PlaceKeyRows(x, y, top, selected, pressed, sizeTime);
            _keysPlaced = true;
            return metrics;
        }

        internal Vector4 KeysBounds(int slot)
        {
            if (slot == 10) return new(0, 0, _keysExtent.Z, _keysExtent.W);
            HitFeed.Fold();
            Vector4 rect;
            if (slot == 11)
                rect = SheetBox(PanelHook(_keysList, "bottom"), PanelHook(_keysList, "top"));
            else if (slot is >= 12 and <= 17)
                rect = _keysRail.Bounds(_keysList, slot switch { 16 => 1, 17 => 0, _ => slot - 10 });
            else if (slot >= 32)
                rect = KeyRowBounds(slot - 32);
            else
            {
                if ((uint)slot >= 10) throw new ArgumentOutOfRangeException(nameof(slot));
                DbId obj = slot < 8 ? _keysButtons[slot] : _keysLabels[slot];
                if (obj.IsNull) throw new InvalidOperationException("Missing Controls caption.");
                if (slot == 9)
                {
                    var doc = TextObjects.Of(obj)!;
                    Vector3 p = SceneDb.ObjPos[obj.Index];
                    rect = new Vector4(p.X, -p.Y, doc.MaxWidth, doc.TotalHeight) / TextObjects.UnitPerPixel;
                }
                else rect = SheetBox(SceneDb.HitObjBMin[obj.Index], SceneDb.HitObjBMax[obj.Index]);
            }
            rect.X -= _keysExtent.X;
            rect.Y -= _keysExtent.Y;
            return rect;
        }

        internal int PickKeys(int x, int y)
        {
            if (!_keysPlaced || !_keysRailReady || _keysPresents == 0) return -1;
            DbId hit = CastPanel(_keysScene, _keysCamera, x, y, out int part);
            int rail = _keysRail.Pick(hit, part);
            if (rail >= 0) return rail == 0 ? 15 : 11 + rail;
            int row = PickKeyRow(x, y);
            if (row >= 0) return row;
            if (hit.IsNull) return -1;
            if (hit == _keysPanel || hit == _keysBody) return 10;
            if (hit == _keysList) return 11;
            int slot = Array.IndexOf(_keysButtons, hit);
            return slot >= 0 ? slot : Array.IndexOf(_keysLabels, hit);
        }

        internal void RequestKeysView()
        {
            _keysRequested = false;
            if (_keysScene.IsNull) return;
            RequireKeys(_keysView);
            RequireKeyRows();
            if (!_keysPlaced || !_keysRailReady)
                throw new InvalidOperationException("Incomplete Controls page.");
            RequestGuiView(_keysScene, _keysCamera);
            if (_keyRows.Count != 0)
            {
                RequestGuiView(_keysRowScene, _keysRowCamera);
                var frame = RenderSnapshot.Building;
                ref readonly var rows = ref frame.Views[frame.ViewCount - 1];
                _rowClip = new(rows.X, rows.Y, rows.W, rows.H);
            }
            _keysRequested = true;
        }

        internal void KeysPresented(bool last)
        {
            if (!_keysRequested) return;
            _keysRequested = false;
            if (!GuiPass.Capturing || DbGui.LastIssued <= 0 || DbGui.LastWhy is not ('C' or 'd'))
                throw new InvalidOperationException($"CX refused the Controls view. {DbGui.Stats()}");
            // LastIssued belongs only to the last submitted view. Here that is
            // normally the clipped list, except when a tooltip or dialog follows.
            _keysIssued = last ? DbGui.LastIssued : null;
            ++_keysPresents;
        }

        private int KeysRecipe(DbId id) => _keysPresents > 0 && !id.IsNull ? ResidentPanelRecipe(id) : -1;

        internal object? KeysStats => _keysScene.IsNull ? null : new
        {
            owner = KeysOwner, view = _keysView, page = _keysPage, count = _keyRows.Count,
            scene = _keysScene.Value, camera = _keysCamera.Value, panel = _keysPanel.Value,
            model = SceneDb.ObjModel[_keysPanel.Index]?.Name, recipe = KeysRecipe(_keysPanel),
            body = _keysBody.Value, bodyModel = SceneDb.ObjModel[_keysBody.Index]?.Name,
            bodyParent = SceneDb.ObjAttachTo[_keysBody.Index].Value, bodyRecipe = KeysRecipe(_keysBody),
            list = _keysList.Value, listParent = SceneDb.ObjAttachTo[_keysList.Index].Value,
            listModel = SceneDb.ObjModel[_keysList.Index]?.Name, rowScene = _keysRowScene.Value, rowCamera = _keysRowCamera.Value,
            presents = _keysPresents, issued = _keysIssued, top = _keysTop, total = _keysTotal, viewport = _keysHeight,
            span = _keysSpan, step = _keysStep, rail = _keysRail.Stats,
            buttons = _keysButtons.Select((button, slot) => new
            {
                slot, button = button.Value, parent = SceneDb.ObjAttachTo[button.Index].Value,
                model = SceneDb.ObjModel[button.Index]?.Name, clip = DbAnim.CurrentAnimation(button), recipe = KeysRecipe(button)
            }).ToArray(),
            labels = Enumerable.Range(0, _keysLabels.Length).Where(slot => !_keysLabels[slot].IsNull).Select(slot =>
            {
                DbId text = _keysLabels[slot];
                var doc = TextObjects.Of(text)!;
                return new
                {
                    slot, text = text.Value, parent = SceneDb.ObjAttachTo[text.Index].Value,
                    labelRef = _keysRefs[slot], caption = PanelTextString(EditSelect.Joined(doc)), vertices = doc.QuadVerts,
                    font = TextSlots.GetFontName(text), atlas = doc.Font?.Atlas ?? 0
                };
            }).ToArray(),
            rows = _keyRows.Select(KeyRowStats).ToArray()
        };

        internal void ReleaseKeys()
        {
            _clearHint();
            ReleaseKeyRows();
            foreach (DbId label in _keysLabels)
                if (SceneDb.Objects.Valid(label)) TextObjects.Destroy(label);
            foreach (DbId button in _keysButtons)
                if (SceneDb.Objects.Valid(button)) DestroyModelObject(button);
            if (SceneDb.Objects.Valid(_keysList)) DestroyModelObject(_keysList);
            if (SceneDb.Objects.Valid(_keysBody)) DestroyModelObject(_keysBody);
            if (SceneDb.Objects.Valid(_keysPanel)) DestroyModelObject(_keysPanel);
            if (SceneDb.Cameras.Valid(_keysCamera)) DestroySceneCamera(_keysCamera);
            if (SceneDb.Scenes.Valid(_keysScene)) DestroyScene(_keysScene);
            Array.Clear(_keysButtons);
            Array.Clear(_keysLabels);
            _keysScene = _keysCamera = _keysPanel = _keysBody = _keysList = default;
            _keysExtent = default;
            KeysOwner = null;
            // Preserve the last view as a high-water mark after closing this lease.
        }
    }
}
