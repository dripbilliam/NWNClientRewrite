using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;
using CX.Framework;
using CX.Graphics.Rhi;
using CX.Services.Quickbar;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    private static LiveArea QuickbarOwner(int generation, long owner)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { } area || generation != area.Generation || !area.HasPlayerPanel(owner))
            throw new InvalidOperationException("Stale quickbar player.");
        return area;
    }

    internal static LiveArea QuickbarArea(int generation, long owner, long view)
    {
        var area = QuickbarOwner(generation, owner);
        area.RequireQuickbar(owner, view);
        return area;
    }

    [UnmanagedCallersOnly]
    public static int QuickbarOpen(int generation, long owner, long view, int page, int width, int height, byte* font)
    {
        try
        {
            QuickbarOwner(generation, owner).OpenQuickbar(owner, view, page, width, height, Text(font));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int QuickbarOrigin(int generation, long owner, long view, int x, int y)
    {
        try { QuickbarArea(generation, owner, view).PositionQuickbar(x, y); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int QuickbarButton(int generation, long owner, long view, int index, byte* clip, byte* caption, byte* count, int enabled)
    {
        try
        {
            if (enabled is not (0 or 1)) throw new ArgumentOutOfRangeException(nameof(enabled));
            QuickbarArea(generation, owner, view).SetQuickbarButton(index, Text(clip), Text(caption), Text(count), enabled == 1);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int QuickbarBounds(int generation, long owner, long view, int index, float* rect)
    {
        try
        {
            if (rect == null) throw new ArgumentNullException(nameof(rect));
            QuickbarArea(generation, owner, view).QuickbarBounds(index).CopyTo(new Span<float>(rect, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int QuickbarPick(int generation, long owner, long view, int x, int y, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            var area = QuickbarArea(generation, owner, view);
            *result = area.CameraPresented && _window?.Aligned == true ? area.PickQuickbar(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly]
    public static int QuickbarClose(int generation, long owner, long view)
    {
        try { QuickbarArea(generation, owner, view).ReleaseQuickbar(); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // CPanelQuickBar uses a different model at four narrow columns and the right end.
    private static string QuickModel(int column) => column switch
    {
        1 or 5 or 6 or 10 => "qb_but66",
        11 => "qb_but67end",
        _ => "qb_but67"
    };

    private sealed class QuickControl
    {
        internal DbId Button, Key, Count;
        internal string? Caption, Uses;
        internal bool Enabled;
    }

    private DbId _quickScene, _quickCamera, _quickBacking;
    private readonly QuickControl[] _quickControls = Enumerable.Range(0, QuickbarLayout.Slots).Select(_ => new QuickControl()).ToArray();
    private int _quickPage = -1, _quickWidth, _quickHeight, _quickPresents;
    private long _quickOwner = -1, _quickView = -1;
    private string _quickFont = "";

    internal object? QuickbarStats => _quickScene.IsNull ? null : new
    {
        owner = _quickOwner, view = _quickView, page = _quickPage, presents = _quickPresents,
        scene = _quickScene.Value, camera = _quickCamera.Value, icons = QuickbarIconStats(),
        issued = _quickPresents > 0 && _effectScene.IsNull && !_queuePublished && !_sheetPlaced && !_journalPlaced && !_pvpPlaced && !_storePlaced && !_barterPlaced && !_popupPlaced && !_examPlaced && !_invitePlaced && !_compassRequested && _mapScene.IsNull && _tipScene.IsNull && _noteScene.IsNull ? _lastPartyIssued : null,
        buttons = _quickControls.Select((c, i) => new
        {
            index = QuickbarLayout.Button(_quickPage, i), model = SceneDb.ObjModel[c.Button.Index]?.Name,
            clip = DbAnim.CurrentAnimation(c.Button), caption = c.Caption, count = c.Uses, enabled = c.Enabled,
            keyVertices = TextObjects.Of(c.Key)?.QuadVerts, countVertices = TextObjects.Of(c.Count)?.QuadVerts
        }).ToArray()
    };

    internal void RequireQuickbar(long owner, long view)
    {
        if (owner != _quickOwner || view != _quickView || !SceneDb.Scenes.Valid(_quickScene) ||
            !SceneDb.Cameras.Valid(_quickCamera) || SceneDb.CamScene[_quickCamera.Index] != _quickScene)
            throw new InvalidOperationException("Stale quickbar owner or view.");
    }

    private QuickControl QuickSlot(int index)
    {
        if (index < 0 || index >= QuickbarLayout.Slots * QuickbarLayout.Sets || index / QuickbarLayout.Slots != _quickPage)
            throw new InvalidDataException($"Quickbar slot {index} is outside the active page.");
        var slot = _quickControls[index % QuickbarLayout.Slots];
        if (!SceneDb.Objects.Valid(slot.Button) || SceneDb.ObjScene[slot.Button.Index] != _quickScene ||
            SceneDb.ObjAttachTo[slot.Button.Index] != _quickBacking)
            throw new InvalidOperationException($"Detached quickbar slot {index}.");
        return slot;
    }

    internal DbId QuickbarButton(int index) => QuickSlot(index).Button;

    internal void OpenQuickbar(long owner, long view, int page, int width, int height, string font)
    {
        if (CustomBar != null || owner is < 0 or > uint.MaxValue || view < 0 || page is < 0 or >= QuickbarLayout.Sets ||
            width <= 0 || height <= 0 || string.IsNullOrWhiteSpace(font) || !GuiPass.Capturing)
            throw new InvalidDataException("Invalid quickbar viewport, player, page, font or GUI state.");
        if (_quickOwner == owner && _quickView > view)
            throw new InvalidOperationException("Outdated quickbar view.");
        if (_quickOwner != owner) ReleaseQuickbar();
        try
        {
            if (_quickScene.IsNull)
            {
                var input = QuickbarService.StandaloneInput ??
                    throw new InvalidOperationException("Missing CX quickbar service.");
                if (input.Active || QuickbarKnobs.Cx)
                    throw new InvalidOperationException("Stock quickbar does not own this view.");
                nint scene = CreateScene("sceneGUI_pnl_quick_bar");
                _quickScene = Facade.SceneId(scene);
                _quickCamera = CreateSceneCamera(scene, "pnl_quick_bar", false);
                DbCamera.SetViewAngle(_quickCamera, 0);
                DbCamera.SetOrientation(_quickCamera, Quaternion.Identity);
                DbCamera.SetPosition(_quickCamera, new(0, 0, 10));
                DbAnim.ComposeFor(SceneDb.CamObj[_quickCamera.Index]);
                _quickBacking = PartyControl("pnl_quick_bar", _quickScene);
                for (int i = 0; i < _quickControls.Length; ++i)
                {
                    var slot = _quickControls[i];
                    slot.Button = PartyControl(QuickModel(i), _quickScene, _quickBacking, $"slot{i + 1:00}");
                    SetScrollClip(slot.Button, "up");
                    PanelHook(slot.Button, "icon");
                }
                // CX runs its viewport, snapping and side-bar update on the
                // stock strip too. The selected bar owns this registration.
                input.Active = true;
            }
            else if (_quickView != view || _quickPage != page)
                ClearQuickbarIcons();

            if (_quickView != view || _quickPage != page || _quickFont != font)
            {
                _quickPresents = 0;
                foreach (var slot in _quickControls) slot.Caption = slot.Uses = null;
                _quickFont = font;
            }
            (_quickOwner, _quickView, _quickPage) = (owner, view, page);
            if (_quickWidth != width || _quickHeight != height)
            {
                (_quickWidth, _quickHeight) = (width, height);
                PositionQuickbar(-1, -1);
            }
        }
        catch { ReleaseQuickbar(); throw; }
    }

    internal void PositionQuickbar(int x, int y)
    {
        // CX applies the stock strip's configured alignment in logical pixels.
        var r = QuickbarService.ScreenRect(_quickWidth, _quickHeight, 1, QuickbarKnobs.Enabled.V, QuickbarKnobs.Alignment);
        bool stock = x == -1 && y == -1;
        if (!stock && (x <= -r.W || x >= _quickWidth || y <= -r.H || y >= _quickHeight))
            throw new InvalidDataException("Quickbar origin is outside the viewport.");
        DbCamera.SetViewPort(_quickCamera, stock ? r.X : x, stock ? 0 : _quickHeight - y - r.H, r.W, r.H);
    }

    internal Vector4 QuickbarBounds(int index)
    {
        int c = _quickCamera.Index;
        float left = SceneDb.CamViewX[c], bottom = _quickHeight - SceneDb.CamViewY[c];
        if (index == -1)
            return new(left, bottom - SceneDb.CamViewH[c], SceneDb.CamViewW[c], SceneDb.CamViewH[c]);
        int o = QuickbarButton(index).Index;
        HitFeed.Sync();
        Vector3 lo = SceneDb.HitObjBMin[o], hi = SceneDb.HitObjBMax[o];
        Vector4 rect = new(left + lo.X / TextObjects.UnitPerPixel, bottom - hi.Y / TextObjects.UnitPerPixel,
            (hi.X - lo.X) / TextObjects.UnitPerPixel, (hi.Y - lo.Y) / TextObjects.UnitPerPixel);
        if (!float.IsFinite(rect.LengthSquared()) || rect.Z <= 0 || rect.W <= 0)
            throw new InvalidDataException($"Empty CX quickbar bounds for slot {index}.");
        return rect;
    }

    internal int PickQuickbar(int px, int py)
    {
        var obj = CastPanel(_quickScene, _quickCamera, px, py, out _);
        while (SceneDb.Objects.Valid(obj) && SceneDb.ObjScene[obj.Index] == _quickScene)
        {
            if (obj == _quickBacking) return -2;
            for (int i = 0; i < _quickControls.Length; ++i)
            {
                // CX StringGobs participate in HitTest as distinct scene objects.
                var slot = _quickControls[i];
                if (slot.Button == obj || slot.Key == obj || slot.Count == obj)
                    return QuickbarLayout.Button(_quickPage, i);
            }
            obj = SceneDb.ObjAttachTo[obj.Index];
        }
        return -1;
    }

    internal float QuickbarIconAlpha(int index) => QuickSlot(index).Enabled ? 1f : .5f;

    internal void SetQuickbarButton(int index, string clip, string caption, string count, bool enabled)
    {
        var slot = QuickSlot(index);
        if (clip is not ("up" or "down" or "hilite"))
            throw new InvalidDataException($"Invalid quickbar animation {clip}.");
        bool changed = DbAnim.CurrentAnimation(slot.Button) != clip;
        if (changed) SetScrollClip(slot.Button, clip);
        float alpha = enabled ? 1f : .5f;
        if (slot.Caption == null || slot.Enabled != enabled)
        {
            ObjectSlots.Shift(slot.Button, Facade.ObjectShell(slot.Button), 0, Vector3.One, alpha, false, false, 0);
            slot.Enabled = enabled;
            changed = true;
        }
        if (changed || slot.Caption != caption)
            Label(ref slot.Key, caption, false);
        if (changed || slot.Uses != count)
            Label(ref slot.Count, count, true);
        slot.Caption = caption;
        slot.Uses = count;

        void Label(ref DbId text, string value, bool counter)
        {
            if (value.Length == 0)
            {
                if (SceneDb.Objects.Valid(text)) TextObjects.Destroy(text);
                text = default;
                return;
            }
            if (text.IsNull)
            {
                text = TextObjects.Create(_quickScene, 1);
                if (text.IsNull || SceneDb.ObjScene[text.Index] != _quickScene)
                    throw new InvalidOperationException("Missing quickbar text owner.");
                TextSlots.SetTextWrapping(text, false);
                TextSlots.SetAlignment(text, counter ? 1 : 0);
            }
            var doc = TextObjects.Of(text)!;
            if (doc.Font?.Name != _quickFont && TextSlots.SetFont(text, _quickFont) < 0)
                throw new InvalidDataException($"Missing quickbar font {_quickFont}.");
            var font = doc.Font ?? throw new InvalidDataException("Missing CX quickbar font.");
            Vector3 anchor = PanelHook(slot.Button, counter ? "count0" : "text");
            Vector3 corner = PanelHook(slot.Button, "count1");
            float height = counter ? anchor.Y - corner.Y : font.FontHeight;
            if (!counter) anchor.Y += font.BaselineHeight;
            TextSlots.SetPosition(text, anchor);
            TextSlots.SetMaxWidth(text, corner.X - anchor.X);
            TextSlots.SetMaxHeight(text, MathF.Max(height, font.FontHeight));
            TextSlots.SetColorDefault(text, 1, 1, 1, alpha);
            TextSlots.SetText(text, PanelTextBytes(value));
        }
    }

    internal void RequestQuickbarView()
    {
        if (_quickScene.IsNull) return;
        if ((_partyOwner >= 0 && _quickOwner != _partyOwner) || !SceneDb.Objects.Valid(_quickBacking) ||
            _quickControls.Any(c => c.Caption == null || c.Uses == null))
            throw new InvalidOperationException("Incomplete quickbar publication or changed owner.");
        CheckQuickbarIcons();
        RequestGuiView(_quickScene, _quickCamera);
    }

    internal void ReleaseQuickbar()
    {
        if (_quickScene.IsNull) return;
        if (QuickbarService.StandaloneInput is { } input) input.Active = false;
        // The band was part of chat's published frame. There is no bar tick
        // left to invalidate it after withdrawal.
        if (CX.Services.Chat.ChatService.StandaloneAreaActive)
            CX.Services.Chat.ChatService.RequestRebuild();
        ClearQuickbarIcons();
        foreach (var slot in _quickControls)
        {
            if (SceneDb.Objects.Valid(slot.Key)) TextObjects.Destroy(slot.Key);
            if (SceneDb.Objects.Valid(slot.Count)) TextObjects.Destroy(slot.Count);
            if (SceneDb.Objects.Valid(slot.Button)) DestroyModelObject(slot.Button);
            slot.Button = slot.Key = slot.Count = default;
            slot.Caption = slot.Uses = null;
        }
        if (SceneDb.Objects.Valid(_quickBacking)) DestroyModelObject(_quickBacking);
        if (SceneDb.Cameras.Valid(_quickCamera)) DestroySceneCamera(_quickCamera);
        if (SceneDb.Scenes.Valid(_quickScene)) DestroyScene(_quickScene);
        _quickScene = _quickCamera = _quickBacking = default;
        _quickOwner = _quickView = _quickPage = -1;
        _quickPresents = _quickWidth = _quickHeight = 0;
        _quickFont = "";
    }

    private void CheckQuickbar(VkBackend vk, ExtenderLog log)
    {
        const string font = "ttf fnt_default 14";
        const long owner = 0x80000042;
        if (!GuiPass.Screen(out int width, out int height) || height < 100)
            throw new InvalidOperationException("Quickbar requires an active GUI screen.");
        // Live areas already hold this catalog for the lifetime of the HUD.
        using var icons = new PlayerItemIcons(this);
        try
        {
            long baseline = Draw();
            OpenQuickbar(owner, 1, 0, width, height, font);
            var scene = _quickScene;
            var camera = _quickCamera;
            var controls = _quickControls.Select(c => c.Button).ToArray();
            var handles = controls.Append(_quickBacking).ToList();
            var models = handles.Select(id => SceneDb.ObjModel[id.Index]!).Distinct().ToArray();
            if (models.Length != 4 || SceneDb.SceneIsWorld[scene.Index] || DbScene.World() != Scene)
                throw new InvalidDataException("Invalid native quickbar model or scene ownership.");
            Fill(0, "up");
            SetQuickbarIcon(0, false, "gui_icon_0x0l", ["ir_buy"], []);
            SetQuickbarIcon(1, false, "gui_icon_2x2r", ["ihelm_001"], [0,256,770,771,1028,1029,1286,1287,1536,1536]);
            SetQuickbarIcon(1, true, "gui_icon_1x4rc", ["iwswls_b_011", "iwswls_m_011", "iwswls_t_011"], []);
            var iconHandles = _quickIcons.Where(id => !id.IsNull).ToArray();
            if (iconHandles.Length != 3 || SceneDb.ObjAttachTo[iconHandles[2].Index] != controls[1] ||
                !Enumerable.Range(SceneDb.ObjPartFirst[iconHandles[1].Index], SceneDb.ObjPartCount[iconHandles[1].Index]).Any(p => SceneDb.PartPltOwn[p]))
                throw new InvalidDataException("Lost a quickbar icon attachment or PLT owner.");
            handles.AddRange(_quickControls.Select(c => c.Key));
            handles.Add(_quickControls[0].Count);
            Draw();
            long shown = Draw();
            if (shown <= baseline || DbGui.LastIssued <= 12 || _quickControls.Any(c => !(TextObjects.Of(c.Key)?.QuadVerts > 0)) ||
                !(TextObjects.Of(_quickControls[0].Count)?.QuadVerts > 0))
                throw new InvalidDataException($"Missing quickbar labels, counts or native draws. {GuiPassVk.Stats()}");
            var rect = QuickbarBounds(-1);
            if (rect.X != (width - 800) / 2 || rect.Y != height - 36 || rect.Z != 800 || rect.W != 36)
                throw new InvalidDataException($"Unexpected stock quickbar placement {rect}.");
            int[] origins = [0, 67, 133, 200, 267, 334, 400, 466, 533, 600, 667, 733];
            for (int i = 0; i < 12; ++i)
            {
                int o = _quickControls[i].Button.Index;
                if (SceneDb.ObjAttachPart[o] != DbAnim.PartByName(_quickBacking, $"slot{i + 1:00}") ||
                    MathF.Abs(SceneDb.ObjWorld[o].Translation.X / TextObjects.UnitPerPixel - origins[i]) > .01f)
                    throw new InvalidDataException($"Wrong installed quickbar hook for slot {i}.");
            }
            CheckHits(0);
            if (!QuickbarService.SnapRectOut(out var stock) || new Vector4(stock.X, stock.Y, stock.W, stock.H) != rect ||
                QuickbarService.ExtraFrames.Length == 0 || QuickbarService.CxActive)
                throw new InvalidDataException($"CX stock tick inactive, snap {stock}, frames {QuickbarService.ExtraFrames.Length}.");
            QuickbarKnobs.Bars.Set(false);
            Draw();
            if (QuickbarService.ExtraFrames.Length != 0 || !QuickbarService.SnapRectOut(out _))
                throw new InvalidDataException("CX retained the stock band or lost its snap target.");
            QuickbarKnobs.Bars.Set(true);
            Draw();
            if (QuickbarService.ExtraFrames.Length == 0)
                throw new InvalidDataException("CX stock band did not return.");
            SetQuickbarIcon(0, false, "", [], []);
            SetQuickbarButton(0, "hilite", "F1", "", false);
            Draw();
            if (DbAnim.CurrentAnimation(controls[0]) != "hilite" || SceneDb.Objects.Valid(handles[^1]) ||
                SceneDb.ObjTint[controls[0].Index].W != .5f)
                throw new InvalidDataException("Missing native quickbar hover, disabled opacity or cleared uses.");
            OpenQuickbar(owner, 1, 1, width, height, font);
            if (iconHandles.Any(id => SceneDb.Objects.Valid(id)) || QuickbarIconCount != 0)
                throw new InvalidDataException("Native icon remained attached after page change.");
            Fill(1, "down");
            PositionQuickbar(0, 12);
            Draw();
            CheckHits(1);
            OpenQuickbar(owner, 2, 2, width, height, font);
            Fill(2, "up");
            PositionQuickbar(-1, -1);
            Draw();
            CheckHits(2);
            if (!_quickControls.Select(c => c.Button).SequenceEqual(controls))
                throw new InvalidDataException("Page changes duplicated quickbar controls.");
            bool stale = false;
            try { RequireQuickbar(owner, 1); }
            catch (InvalidOperationException) { stale = true; }
            if (!stale) throw new InvalidOperationException("Accepted an old shortcut view.");
            bool wrong = false;
            try { QuickbarButton(0); }
            catch (InvalidDataException) { wrong = true; }
            if (!wrong) throw new InvalidOperationException("Accepted an inactive quickbar page.");
            ReleaseQuickbar();
            long restored = Draw();
            if (QuickbarStats != null || SceneDb.Scenes.Valid(scene) || SceneDb.Cameras.Valid(camera) ||
                handles.Any(id => SceneDb.Objects.Valid(id)) || models.Any(m => ModelCache.RefsOf(m) != 0) ||
                restored != baseline || QuickbarService.SnapRectOut(out _) || QuickbarService.ExtraFrames.Length != 0 ||
                QuickbarService.StandaloneInput?.Active != false)
                throw new InvalidDataException($"Quickbar retirement failed: baseline {baseline}, restored {restored}.");
            log.Info($"Alloy quickbar ownership verified. Twelve mounted slots, pages 0/1/2, keys, uses, icon and native picks. GUI draws {baseline}/{shown}/{restored}.");
        }
        finally { ReleaseQuickbar(); }

        void Fill(int page, string clip)
        {
            for (int i = 0; i < 12; ++i)
                SetQuickbarButton(QuickbarLayout.Button(page, i), clip, $"F{i + 1}", i == 0 ? "3" : "", true);
        }

        void CheckHits(int page)
        {
            int checkedSlots = 0;
            for (int i = 0; i < 12; ++i)
            {
                int index = QuickbarLayout.Button(page, i);
                var slot = QuickbarBounds(index);
                int x = (int)(slot.X + slot.Z * .5f), y = height - (int)(slot.Y + slot.W * .5f);
                if (x < 0 || x >= width) continue;
                int hit = PickQuickbar(x, y);
                if (hit != index) throw new InvalidDataException($"Native quickbar pick {x},{y} expected {index}, got {hit}.");
                ++checkedSlots;
            }
            if (checkedSlots == 0 || PickQuickbar(width / 2, height / 2) != -1)
                throw new InvalidDataException("Missing quickbar hit coverage or accepted a point outside the panel.");
        }

        long Draw()
        {
            var before = GuiTotals();
            TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
            var after = GuiTotals();
            if (after.Submits != before.Submits + 1 || after.Draws <= before.Draws || !GuiPass.Capturing ||
                vk.HostFrameHeld || vk.Faults != 0 || vk.Presents != 0 || AlloyGate.Failed)
                throw new InvalidOperationException($"Quickbar submission failed. {GuiPassVk.Stats()}");
            return after.Draws - before.Draws;
        }
    }
}
