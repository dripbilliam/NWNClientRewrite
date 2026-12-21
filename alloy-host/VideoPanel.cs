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
    private static LiveArea VideoArea(int generation)
    {
        RequireOwner();
        if (_ui == 0 || _area is not { Ready: true } area || area.Generation != generation)
            throw new InvalidOperationException("Stale in-game Video area.");
        return area;
    }

    private static LiveArea.VideoPanel PregameVideo(int parentView)
    {
        var menu = RequirePreMain(parentView);
        if (!menu.Options) throw new InvalidOperationException("Missing pregame Options parent.");
        return menu.Video;
    }

    private static LiveArea.VideoPanel CurrentVideo(int generation, int view)
    {
        if (_area != null) return VideoArea(generation).RequireVideo(view);
        var panel = PregameVideo(generation);
        panel.RequireVideo(view);
        return panel;
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int PreVideoOpen(int parentView, int view)
    {
        try
        {
            if (view <= 0) throw new InvalidOperationException("Invalid pregame Video view.");
            PregameVideo(parentView).OpenVideo(view, null);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int VideoOpen(int generation, int view, long owner)
    {
        try { VideoArea(generation).OpenVideo(view, owner); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int VideoRef(int generation, int view, int slot, int* result)
    {
        try
        {
            if (result == null) throw new ArgumentNullException(nameof(result));
            *result = CurrentVideo(generation, view).VideoLabelRef(slot);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int VideoLabel(int generation, int view, int slot, byte* text)
    {
        try { CurrentVideo(generation, view).SetVideoLabel(slot, Text(text)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int VideoModes(int generation, int view, int count, byte* text)
    {
        try { CurrentVideo(generation, view).SetVideoModes(count, Text(text)); return 0; }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int VideoWindow(int generation, int view, int x, int y, int top, int selected, int pressed, int hover,
                                  int pending, float sizeTime, float* metrics)
    {
        try
        {
            if (metrics == null) throw new ArgumentNullException(nameof(metrics));
            CurrentVideo(generation, view).PlaceVideo(x, y, top, selected, pressed, hover, pending, sizeTime)
                .CopyTo(new Span<float>(metrics, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int VideoRail(int generation, int view, float time, float offset, byte* up, byte* down)
    {
        try
        {
            CurrentVideo(generation, view).SetVideoRail(time, offset, Text(up), Text(down));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int VideoBounds(int generation, int view, int slot, float* rect)
    {
        try
        {
            if (rect == null) throw new ArgumentNullException(nameof(rect));
            CurrentVideo(generation, view).VideoBounds(slot).CopyTo(new Span<float>(rect, 4));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int VideoPick(int generation, int view, int x, int y, int* hit)
    {
        try
        {
            if (hit == null) throw new ArgumentNullException(nameof(hit));
            var panel = CurrentVideo(generation, view);
            bool presented = _area != null ? _area.CameraPresented : _preVideoShown;
            *hit = presented && _window?.Aligned == true ? panel.PickVideo(x, y) : -1;
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    [UnmanagedCallersOnly(CallConvs = new[] { typeof(CallConvCdecl) })]
    public static int VideoClose(int generation, int view)
    {
        try { CurrentVideo(generation, view).ReleaseVideo(); return 0; }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    private VideoPanel? _liveVideo;
    internal object? VideoStats => _liveVideo?.VideoStats;

    internal void OpenVideo(int view, long owner)
    {
        ObjectDisposedException.ThrowIf(_disposed, this);
        if (owner == 0x7f000000 || owner != ControlledId)
            throw new InvalidOperationException("Invalid Video owner.");
        _liveVideo ??= new VideoPanel(_resources);
        _liveVideo.OpenVideo(view, owner);
    }

    internal VideoPanel RequireVideo(int view)
    {
        if (_liveVideo == null || _liveVideo.VideoOwner != ControlledId)
            throw new InvalidOperationException("Stale Video owner.");
        _liveVideo.RequireVideo(view);
        return _liveVideo;
    }

    internal void RequestVideoView()
    {
        if (_liveVideo == null || _liveVideo.VideoScene.IsNull) return;
        if (_liveVideo.VideoOwner != ControlledId) throw new InvalidOperationException("Stale Video owner.");
        _liveVideo.RequestVideoView();
    }

    internal void VideoPresented() =>
        _liveVideo?.VideoPresented(_tipScene.IsNull && !CX.Services.Dialog.DialogService.StandaloneStock);

    internal void ReleaseVideo() => _liveVideo?.ReleaseVideo();

    internal sealed class VideoPanel
    {
        private readonly SessionCatalog _catalog;

        internal VideoPanel(SessionCatalog catalog) => _catalog = catalog;

        private static readonly string[] VideoButtonTags =
            ["ApplyButton", "OkButton", "CancelButton", "XButton", "IntUpButton", "IntDownButton"];
        private static readonly string[] VideoFieldTags = ["CurrRes", "CurrScale", "TGuiLabel", "NewRes"];
        private static readonly int[] VideoLabelSlots = [0, 1, 2, 6, 7, 8, 9, 18, 19];
        private readonly DbId[] _videoButtons = new DbId[6], _videoLabels = new DbId[20];
        private readonly int[] _videoRefs = new int[20];
        private readonly SheetRail _videoRail = new();
        private DbId _videoScene, _videoCamera, _videoPanel, _videoScale, _videoList;
        private DbId _videoModeScene, _videoModeCamera, _videoModes;
        private Vector4 _videoExtent;
        private System.Drawing.Rectangle _modeClip;
        internal DbId VideoScene => _videoScene;
        internal long? VideoOwner { get; private set; }
        private int _videoView = -1, _videoCount = -1, _videoSelected = -1, _videoPresents;
        private int? _videoIssued;
        private bool _videoPlaced, _videoRailReady, _videoRequested, _videoPending;
        private float _videoSpan;
        private TextDoc VideoDocument => TextObjects.Of(_videoModes) ??
            throw new InvalidOperationException("Missing CX video mode list.");

        internal void RequireVideo(int view)
        {
            if (view != _videoView || !ReferenceEquals(_catalog, TexRegistry.SessionSource) || !GuiPass.Capturing ||
                !SceneDb.Scenes.Valid(_videoScene) || !SceneDb.Cameras.Valid(_videoCamera) ||
                SceneDb.CamScene[_videoCamera.Index] != _videoScene ||
                !SceneDb.Scenes.Valid(_videoModeScene) || !SceneDb.Cameras.Valid(_videoModeCamera) ||
                SceneDb.CamScene[_videoModeCamera.Index] != _videoModeScene)
                throw new InvalidOperationException("Stale Video view.");
            Check(_videoPanel, default);
            Check(_videoScale, default);
            Check(_videoList, _videoPanel);
            Check(_videoModes, _videoList);
            for (int i = 0; i < _videoButtons.Length; i++) Check(_videoButtons[i], i < 4 ? _videoPanel : _videoScale);
            foreach (int slot in VideoLabelSlots)
                Check(_videoLabels[slot], slot < 3 ? _videoButtons[slot] : slot >= 18 ? _videoScale : _videoPanel);

            void Check(DbId id, DbId parent)
            {
                if (!SceneDb.Objects.Valid(id) || SceneDb.ObjAttachTo[id.Index] != parent ||
                    SceneDb.ObjScene[id.Index] != (id == _videoModes ? _videoModeScene : _videoScene))
                    throw new InvalidOperationException("Detached Video control.");
            }
        }

        internal void OpenVideo(int view, long? owner)
        {
            if (view < 0 || view < _videoView || !ReferenceEquals(_catalog, TexRegistry.SessionSource) || !GuiPass.Capturing)
                throw new InvalidOperationException("Invalid Video admission.");
            if (view == _videoView)
            {
                if (owner != VideoOwner) throw new InvalidOperationException("Stale Video owner.");
                RequireVideo(view);
                return;
            }
            ReleaseVideo();
            try
            {
                VideoOwner = owner;
                _videoView = view;
                var root = JournalGui(_catalog, "options_vidmodes");
                string panel = JournalName(root, "Obj_ResRef");
                if (root.Get("Obj_Type")?.Integer != 3 || !panel.Equals("pnl_con_vid_mode", StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("Missing installed Video panel.");
                (_videoScene, _videoCamera) = MapScene(panel.ToUpperInvariant());
                _videoPanel = PartyControl(panel, _videoScene);
                var children = JournalChildren(root);
                var scale = Control(children, root, "IntLabel", 9);
                string model = JournalName(scale, "Obj_ResRef");
                if (!model.Equals("ctl_btn_uiscale", StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("Invalid Video scale model.");

                // The installed IntLabel has panel-space Obj_X/Y/Z but names
                // PNL_CHR_GENM, a hook absent on PNL_CON_VID_MODE. It owns the
                // scale caption, arrows and value in this same GUI scene.
                _videoScale = PartyControl(model, _videoScene);
                MapPose(_videoScale, new(JournalNumber(scale, "Obj_X"), JournalNumber(scale, "Obj_Y"),
                    JournalNumber(scale, "Obj_Z")), Quaternion.Identity);
                SetScrollClip(_videoScale, "up");
                var nested = JournalChildren(scale);
                Array.Fill(_videoRefs, -1);
                for (int slot = 0; slot < _videoButtons.Length; slot++)
                {
                    bool arrow = slot >= 4;
                    var source = Control(arrow ? nested : children, arrow ? scale : root,
                        VideoButtonTags[slot], slot < 3 ? 9 : 1);
                    DbId button = _videoButtons[slot] = PartyControl(JournalName(source, "Obj_ResRef"), _videoScene);
                    Attach(button, source, arrow ? _videoScale : _videoPanel);
                    SetScrollClip(button, "up");
                    if (slot < 3) CreateVideoLabel(slot, source, button);
                }
                for (int i = 0; i < VideoFieldTags.Length; i++)
                    CreateVideoLabel(6 + i, Control(children, root, VideoFieldTags[i], 5), _videoPanel);
                CreateVideoLabel(18, scale, _videoScale);
                CreateVideoLabel(19, Control(nested, scale, "IntEdit", 5), _videoScale);

                var list = Control(children, root, "VideoModeList", 8);
                string listModel = JournalName(list, "Obj_ResRef");
                if (!listModel.Equals("ctl_opt_gens", StringComparison.OrdinalIgnoreCase) ||
                    list.Get("Obj_Caption")?.Struct is not { } caption)
                    throw new InvalidDataException("Missing Video mode list or caption.");
                _videoList = PartyControl(listModel, _videoScene);
                Attach(_videoList, list, _videoPanel);
                // The list box has a StringGob and rail hooks. Its viewport clips
                // partially visible lines without clipping the panel or buttons.
                (_videoModeScene, _videoModeCamera) = MapScene(listModel);
                _videoModes = TextObjects.Create(_videoModeScene, -1);
                ConfigureDialogText(_videoModes, list, caption, _videoList, false, false);
                TextSlots.SetColorSelected(_videoModes, 1, 1, 0, 1);
                HitFeed.Fold();
                var box = SheetBox(SceneDb.HitObjBMin[_videoPanel.Index], SceneDb.HitObjBMax[_videoPanel.Index]);
                _videoExtent = new(MathF.Round(box.X), MathF.Round(box.Y), MathF.Round(box.Z), MathF.Round(box.W));
                RequireVideo(view);
            }
            catch { ReleaseVideo(); throw; }

            static GffStruct Control(Dictionary<string, GffStruct> nodes, GffStruct parent, string tag, int type)
            {
                if (!nodes.TryGetValue(tag, out var node) || node.Get("Obj_Type")?.Integer != type ||
                    !JournalName(node, "Obj_Parent").TrimEnd('\r', '\n')
                        .Equals(JournalName(parent, "Obj_Tag"), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException($"Invalid installed Video control {tag}.");
                return node;
            }

            static void Attach(DbId control, GffStruct source, DbId parent)
            {
                int hook = JournalAnchor(parent, JournalName(source, "Obj_Parent_Hook"));
                ObjectSlots.AttachAt(control, Facade.ObjectShell(control), parent, hook, SceneDb.AttachTranslate);
                PvpOffset(control, source, "Obj_");
            }
        }

        private void CreateVideoLabel(int slot, GffStruct source, DbId parent)
        {
            if (source.Get("Obj_Caption")?.Struct is not { } caption ||
                caption.Get("Obj_StrRef")?.Integer is not long reference)
                throw new InvalidDataException($"Invalid Video caption {slot}.");
            // The live IntEdit value has no TLK row. GFF stores that sentinel as a DWORD.
            _videoRefs[slot] = reference == uint.MaxValue ? -1 : checked((int)reference);
            DbId text = _videoLabels[slot] = TextObjects.Create(_videoScene, 1);
            if (slot != 18)
            {
                ConfigureDialogText(text, source, caption, parent, slot >= 6, false);
                return;
            }
            // IntLabel uses a single text anchor with vertical centring.
            if (text.IsNull || TextSlots.SetFont(text, JournalName(caption, "AurString_Font")) < 0)
                throw new InvalidDataException("Missing Video scale font.");
            TextSlots.AttachToPart(text, parent, JournalAnchor(parent, "text"), 1);
            TextSlots.SetAlignment(text, JournalNumber(caption, "AurString_AlignH"));
            TextSlots.SetAlignmentVertical(text, JournalNumber(caption, "AurString_AlignV"));
            TextSlots.SetColorDefault(text, JournalNumber(caption, "AurString_ColorR"), JournalNumber(caption, "AurString_ColorG"),
                JournalNumber(caption, "AurString_ColorB"), JournalNumber(caption, "AurString_ColorA"));
            TextSlots.SetTextWrapping(text, false);
            DbAnim.ComposeFor(text);
        }

        internal int VideoLabelRef(int slot)
        {
            if ((uint)slot >= _videoRefs.Length) throw new ArgumentOutOfRangeException(nameof(slot));
            return _videoRefs[slot];
        }

        internal void SetVideoLabel(int slot, string value)
        {
            if (!VideoLabelSlots.Contains(slot) || string.IsNullOrWhiteSpace(value))
                throw new InvalidDataException($"Invalid Video label {slot}.");
            DbId label = _videoLabels[slot];
            bool floating = slot >= 6 && slot != 18;
            if (floating)
            {
                TextSlots.SetMaxWidth(label, 0);
                TextSlots.SetMaxHeight(label, -1e-5f);
            }
            SetStoreText(label, value, false);
            if (floating)
            {
                TextSlots.RefreshDisplay(label);
                float w = TextSlots.GetLinePixelWidth(label, 0), h = TextSlots.GetLinePixelHeight(label, 0);
                if (!(w > 0 && h > 0)) throw new InvalidDataException($"Unmeasured Video label {slot}.");
                TextSlots.SetMaxWidth(label, w * TextObjects.UnitPerPixel);
                TextSlots.SetMaxHeight(label, h * TextObjects.UnitPerPixel);
                TextSlots.RefreshDisplay(label);
                DbAnim.ComposeFor(label);
            }
        }

        private int VideoHeight => checked((int)MathF.Round(VideoDocument.MaxHeight / TextObjects.UnitPerPixel));
        private int VideoStep => checked((int)MathF.Round(TextSlots.GetLinePixelHeight(_videoModes, 0)));

        internal void SetVideoModes(int count, string text)
        {
            if (count < 0 || string.IsNullOrWhiteSpace(text) || text.Contains('\r'))
                throw new InvalidDataException("Invalid Video mode list.");
            byte[] payload = PanelTextBytes(text);
            var doc = VideoDocument;
            if (count == _videoCount && EditSelect.Joined(doc).SequenceEqual(payload)) return;
            if (count > 0 && (text[0] == '\n' || text[^1] == '\n' || text.Contains("\n\n", StringComparison.Ordinal) ||
                              text.Count(c => c == '\n') != count - 1))
                throw new InvalidDataException("Inconsistent Video mode count.");

            // One CGuiListBox item per monitor mode. StringGob with wrapping off
            // keeps even a newline in the current line, so feed each actual row.
            _videoCount = _videoSelected = -1;
            _videoPresents = 0;
            _videoIssued = null;
            _videoPlaced = _videoRailReady = _videoRequested = false;
            for (int start = 0; start < payload.Length;)
            {
                int end = Array.IndexOf(payload, (byte)'\n', start);
                end = end < 0 ? payload.Length : end + 1;
                var line = payload.AsSpan(start, end - start);
                if (start == 0) TextSlots.SetText(_videoModes, line);
                else TextSlots.AddLine(_videoModes, line);
                start = end;
            }
            if (doc.LineCount == 0 || count > 0 && doc.LineCount != count || !EditSelect.Joined(doc).SequenceEqual(payload))
                throw new InvalidDataException("Incomplete CX video mode list.");
            // CGuiListBox's default item height. CX measures each line and can
            // increase it to fit the actual font.
            for (int i = 0; i < doc.LineCount; i++) TextSlots.SetLinePixelHeight(_videoModes, i, 21);
            TextSlots.RefreshDisplay(_videoModes);
            TextSlots.ScrollToPixel(_videoModes, 0);
            TextObjects.ShowAsManyLines(doc);
            _videoCount = count;
        }

        internal Vector4 PlaceVideo(int x, int y, int top, int selected, int pressed, int hover, int pending, float sizeTime)
        {
            bool Mode(int slot) => slot >= 32 && slot - 32 < _videoCount;
            bool Slot(int slot) => slot is >= -1 and <= 19 || Mode(slot);
            if (_videoCount < 0 || VideoHeight <= 0 || VideoStep <= 0 || top < 0 || pending is not (0 or 1) ||
                selected != -1 && !Mode(selected) || !Slot(pressed) || !Slot(hover))
                throw new InvalidDataException("Invalid Video list or pointer state.");
            foreach (int slot in VideoLabelSlots)
                if (TextObjects.Of(_videoLabels[slot]) is not { LineCount: > 0 })
                    throw new InvalidOperationException($"Missing Video caption {slot}.");

            int c = _videoCamera.Index;
            if (!_videoPlaced || x != SceneDb.CamViewX[c] || y != SceneDb.CamViewY[c])
            {
                const float unit = TextObjects.UnitPerPixel;
                DbCamera.SetViewPort(_videoCamera, x, y, (int)_videoExtent.Z, (int)_videoExtent.W);
                DbCamera.SetPosition(_videoCamera, new(_videoExtent.X * unit, -(_videoExtent.Y + _videoExtent.W) * unit, 10));
                DbAnim.ComposeFor(SceneDb.CamObj[c]);
                Vector3 a = PanelHook(_videoList, "text0"), b = PanelHook(_videoList, "text1");
                DbCamera.SetViewPort(_videoModeCamera, checked(x + (int)MathF.Round(a.X / unit - _videoExtent.X)),
                    checked(y + (int)MathF.Round(b.Y / unit + _videoExtent.Y + _videoExtent.W)),
                    (int)MathF.Round(VideoDocument.MaxWidth / unit), VideoHeight);
                DbCamera.SetPosition(_videoModeCamera, new(a.X, b.Y, 10));
                DbAnim.ComposeFor(SceneDb.CamObj[_videoModeCamera.Index]);
                _videoPresents = 0;
                _videoIssued = null;
            }

            for (int slot = 0; slot < _videoButtons.Length; ++slot)
            {
                bool blocked = pending != 0 && slot is 0 or 1 or 4 or 5;
                // The X and both scale arrows have exactly two authored clips.
                string clip = blocked && slot < 2 ? "disabled" : !blocked && pressed == slot ? "down" :
                    slot < 3 && hover == slot ? "hilite" : "up";
                SetScrollClip(_videoButtons[slot], clip);
                if (slot < 2 && (!_videoPlaced || _videoPending != (pending != 0)))
                {
                    float brightness = blocked ? .5f : 1f;
                    TextSlots.SetColorDefault(_videoLabels[slot], brightness, brightness, brightness, 1);
                }
            }
            if (selected != _videoSelected)
            {
                if (_videoSelected >= 32) TextSlots.SetLineColor(_videoModes, _videoSelected - 32, 0);
                if (selected >= 32) TextSlots.SetLineColor(_videoModes, selected - 32, 1);
                _videoSelected = selected;
            }
            _videoPending = pending != 0;
            if (!_videoPlaced) HitFeed.Fold();
            var metrics = ScrollDocument(_videoModes, VideoDocument, top, VideoStep, VideoHeight);
            _videoSpan = _videoRail.Begin(_videoScene, _videoList, sizeTime);
            _videoPlaced = true;
            _videoRailReady = false;
            return new(metrics.X, metrics.Y, metrics.Z, _videoSpan);
        }

        internal void SetVideoRail(float time, float offset, string up, string down)
        {
            if (!_videoPlaced) throw new InvalidOperationException("Video rail has no live window.");
            _videoRail.Set(time, offset, up, down);
            _videoRailReady = true;
        }

        internal Vector4 VideoBounds(int slot)
        {
            if (slot == 10) return new(0, 0, _videoExtent.Z, _videoExtent.W);
            HitFeed.Fold();
            Vector4 box;
            if (slot is >= 12 and <= 17)
                box = _videoRail.Bounds(_videoList, slot switch { 16 => 1, 17 => 0, _ => slot - 10 });
            else if (slot == 11 || slot >= 32)
            {
                var doc = VideoDocument;
                Vector3 p = SceneDb.ObjPos[_videoModes.Index];
                box = new Vector4(p.X, -p.Y, doc.MaxWidth, doc.MaxHeight) / TextObjects.UnitPerPixel;
                if (slot >= 32)
                {
                    int line = slot - 32;
                    if (!_videoPlaced || line >= _videoCount) throw new InvalidDataException("Missing Video mode.");
                    if (line < doc.TopLine || line >= doc.TopLine + doc.VisibleLines) return default;
                    float top = -doc.SubLineScroll / TextObjects.UnitPerPixel;
                    for (int i = doc.TopLine; i < line; ++i) top += TextSlots.GetLinePixelHeight(_videoModes, i);
                    float bottom = Math.Min(box.W, top + TextSlots.GetLinePixelHeight(_videoModes, line));
                    float visible = Math.Max(0, top);
                    if (bottom <= visible) return default;
                    box.Y += visible;
                    box.W = bottom - visible;
                }
            }
            else
            {
                if ((uint)slot >= _videoLabels.Length) throw new ArgumentOutOfRangeException(nameof(slot));
                DbId id = slot < 6 ? _videoButtons[slot] : slot == 18 ? _videoScale : _videoLabels[slot];
                if (id.IsNull) throw new InvalidOperationException("Missing Video control.");
                box = SheetBox(SceneDb.HitObjBMin[id.Index], SceneDb.HitObjBMax[id.Index]);
            }
            box.X -= _videoExtent.X;
            box.Y -= _videoExtent.Y;
            return box;
        }

        internal int PickVideo(int x, int y)
        {
            if (!_videoPlaced || !_videoRailReady || _videoPresents == 0) return -1;
            DbId hit = CastPanel(_videoScene, _videoCamera, x, y, out int part);
            int rail = _videoRail.Pick(hit, part);
            if (rail >= 0) return rail == 0 ? 15 : 11 + rail;
            // A scaled pick segment can extend past the submitted list viewport.
            if (_modeClip.Contains(x, y) &&
                CastPanel(_videoModeScene, _videoModeCamera, x, y, out _, out var point) == _videoModes)
            {
                if (_videoCount == 0 || TextSlots.MoveCaretTo(_videoModes, point) == 0) return 11;
                int line = TextSlots.GetCaretLinePos(_videoModes);
                return (uint)line < (uint)_videoCount ? 32 + line : 11;
            }
            if (hit.IsNull) return -1;
            if (hit == _videoPanel) return 10;
            if (hit == _videoList) return 11;
            if (hit == _videoScale) return 18;
            int slot = Array.IndexOf(_videoButtons, hit);
            return slot >= 0 ? slot : Array.IndexOf(_videoLabels, hit);
        }

        internal void RequestVideoView()
        {
            _videoRequested = false;
            if (_videoScene.IsNull) return;
            RequireVideo(_videoView);
            if (!_videoPlaced || !_videoRailReady)
                throw new InvalidOperationException("Incomplete Video page.");
            RequestGuiView(_videoScene, _videoCamera);
            RequestGuiView(_videoModeScene, _videoModeCamera);
            var frame = RenderSnapshot.Building;
            ref readonly var modes = ref frame.Views[frame.ViewCount - 1];
            _modeClip = new(modes.X, modes.Y, modes.W, modes.H);
            _videoRequested = true;
        }

        internal void VideoPresented(bool last)
        {
            if (!_videoRequested) return;
            _videoRequested = false;
            if (!GuiPass.Capturing || DbGui.LastIssued <= 0 || DbGui.LastWhy is not ('C' or 'd'))
                throw new InvalidOperationException($"CX refused the Video view. {DbGui.Stats()}");
            _videoIssued = last ? DbGui.LastIssued : null;
            ++_videoPresents;
        }

        internal object? VideoStats
        {
            get
            {
                if (_videoScene.IsNull) return null;
                TextDoc doc = VideoDocument;
                var metrics = DocumentMetrics(doc, VideoStep, VideoHeight);
                int Recipe(DbId model) => _videoPresents > 0 ? ResidentPanelRecipe(model) : -1;
                return new
                {
                    view = _videoView, owner = VideoOwner, panel = _videoPanel.Value,
                    scene = _videoScene.Value, camera = _videoCamera.Value,
                    model = SceneDb.ObjModel[_videoPanel.Index]?.Name, recipe = Recipe(_videoPanel),
                    list = _videoList.Value, listParent = SceneDb.ObjAttachTo[_videoList.Index].Value,
                    listModel = SceneDb.ObjModel[_videoList.Index]?.Name, listRecipe = Recipe(_videoList),
                    scale = _videoScale.Value, scaleModel = SceneDb.ObjModel[_videoScale.Index]?.Name, scaleRecipe = Recipe(_videoScale),
                    presents = _videoPresents, issued = _videoIssued, count = _videoCount,
                    top = metrics.Y, step = metrics.Z, total = metrics.X, viewport = metrics.W,
                    pending = _videoPending, selected = _videoSelected, span = _videoSpan, rail = _videoRail.Stats,
                    modes = new
                    {
                        scene = _videoModeScene.Value, camera = _videoModeCamera.Value, text = _videoModes.Value,
                        parent = SceneDb.ObjAttachTo[_videoModes.Index].Value, font = TextSlots.GetFontName(_videoModes),
                        lines = doc.LineCount, first = doc.TopLine, visible = doc.VisibleLines, vertices = doc.QuadVerts,
                        caption = PanelTextString(EditSelect.Joined(doc)),
                        selected = Array.FindIndex(doc.Lines, 0, doc.LineCount, line => line.Colour == 1)
                    },
                    buttons = _videoButtons.Select((button, slot) => new
                    {
                        slot, button = button.Value, parent = SceneDb.ObjAttachTo[button.Index].Value,
                        model = SceneDb.ObjModel[button.Index]?.Name, clip = DbAnim.CurrentAnimation(button), recipe = Recipe(button)
                    }).ToArray(),
                    labels = VideoLabelSlots.Select(slot =>
                    {
                        DbId text = _videoLabels[slot];
                        var caption = TextObjects.Of(text)!;
                        return new
                        {
                            slot, text = text.Value, parent = SceneDb.ObjAttachTo[text.Index].Value,
                            labelRef = _videoRefs[slot], caption = PanelTextString(EditSelect.Joined(caption)), vertices = caption.QuadVerts,
                            font = TextSlots.GetFontName(text), atlas = caption.Font?.Atlas ?? 0
                        };
                    }).ToArray()
                };
            }
        }

        internal void ReleaseVideo()
        {
            _videoPlaced = _videoRequested = _videoRailReady = _videoPending = false;
            _videoRail.Release();
            if (SceneDb.Objects.Valid(_videoModes)) TextObjects.Destroy(_videoModes);
            foreach (DbId label in _videoLabels)
                if (SceneDb.Objects.Valid(label)) TextObjects.Destroy(label);
            foreach (DbId button in _videoButtons)
                if (SceneDb.Objects.Valid(button)) DestroyModelObject(button);
            if (SceneDb.Objects.Valid(_videoScale)) DestroyModelObject(_videoScale);
            if (SceneDb.Objects.Valid(_videoList)) DestroyModelObject(_videoList);
            if (SceneDb.Objects.Valid(_videoPanel)) DestroyModelObject(_videoPanel);
            if (SceneDb.Cameras.Valid(_videoModeCamera)) DestroySceneCamera(_videoModeCamera);
            if (SceneDb.Scenes.Valid(_videoModeScene)) DestroyScene(_videoModeScene);
            if (SceneDb.Cameras.Valid(_videoCamera)) DestroySceneCamera(_videoCamera);
            if (SceneDb.Scenes.Valid(_videoScene)) DestroyScene(_videoScene);
            Array.Clear(_videoButtons);
            Array.Clear(_videoLabels);
            _videoPanel = _videoScale = _videoList = _videoModes = default;
            _videoScene = _videoCamera = _videoModeScene = _videoModeCamera = default;
            VideoOwner = null;
            _videoSelected = _videoCount = -1;
            _modeClip = default;
            _videoExtent = default;
            _videoPresents = 0;
            _videoSpan = 0;
            _videoIssued = null;
            // Keep the last view number so retired calls cannot reopen this lease.
        }
    }
}
