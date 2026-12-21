using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private DbId _recordScene, _recordCamera, _recordPanel, _recordTitle, _recordFooter, _recordBody;
        private readonly DbId[] _recordTabs = new DbId[4], _recordIcons = new DbId[SheetAbilities.Length];
        private readonly Dictionary<string, DbId> _recordFields = new(StringComparer.Ordinal);
        private readonly List<int> _recordPortrait = new();
        private DbId _recordList, _recordText, _recordTextScene, _recordTextCamera;
        private readonly SheetRail _recordRail = new();
        private Vector4 _recordBox, _recordTextBox;

        private void MeasureChooserPage()
        {
            // The MDL header can report the default 10-unit cube. Use the
            // installed page's CX hit geometry, as for the outer chooser.
            DbId page = PartyControl("pmod_details800", _scene, _listPage, "Pages");
            try
            {
                HitFeed.Fold();
                Vector4 size = SheetBox(SceneDb.HitObjBMin[page.Index], SceneDb.HitObjBMax[page.Index]);
                Vector3 origin = PanelHook(_listPage, "Pages");
                _recordBox = new(origin.X / TextObjects.UnitPerPixel, -origin.Y / TextObjects.UnitPerPixel,
                    MathF.Round(size.Z), MathF.Round(size.W));
            }
            finally { DestroyModelObject(page); }
        }
        private System.Drawing.Rectangle _recordClip, _recordTextClip;
        private int _recordPage = -1, _recordEnabled;
        private bool _recordMeasured, _recordReady;
        private DbId RecordParent => HasCreationRecord ? _panel : _listPage;

        internal void BeginRecord(int page, int enabled, string title, string portrait)
        {
            RequireActive();
            if (!HasRecord || _requested || page is < -1 or > 3 || HasCreationRecord && page < 0 || (enabled & ~15) != 0 ||
                page != 0 && portrait.Length != 0 ||
                page < 0 && (enabled != 0 || title.Length != 0 || portrait.Length != 0) ||
                portrait.Length > 16 || !System.Text.Ascii.IsValid(portrait) ||
                portrait.Length != 0 && string.IsNullOrWhiteSpace(portrait))
                throw new InvalidDataException("Invalid character chooser record.");
            if (IsChooser) ReleaseLobbyPage();
            ReleaseRecord();
            _presents = _issued = 0;
            if (page < 0) return;
            try
            {
                _recordPage = page;
                _recordEnabled = enabled;
                // PRE_PLAYMOD supplies a fixed details page. Creation attaches the same
                // sheet directly, with its authored width and resizebar position.
                const float unit = TextObjects.UnitPerPixel;
                string hook = HasCreationRecord ? "charactersheet" : "Pages";
                Vector3 origin = PanelHook(RecordParent, hook);
                (_recordScene, _recordCamera) = MapScene("pnl_chrsht2");
                _recordPanel = PartyControl("pnl_chrsht2", _scene, RecordParent, hook);
                ObjectSlots.JoinScene(_recordPanel, Facade.ObjectShell(_recordPanel), _recordScene,
                    SceneDb.SceneFacade[_recordScene.Index]);
                if (HasCreationRecord)
                {
                    HitFeed.Fold();
                    Vector4 header = SheetBox(SceneDb.HitObjBMin[_recordPanel.Index], SceneDb.HitObjBMax[_recordPanel.Index]);
                    float height = (origin.Y - PanelHook(_recordPanel, "resizebar").Y) / unit;
                    if (!float.IsFinite(height) || height <= header.W)
                        throw new InvalidDataException("Invalid character creation sheet height.");
                    _recordBox = new(origin.X / unit, -origin.Y / unit, MathF.Round(header.Z), MathF.Round(height));
                }
                else SetSheetHookY(_recordPanel, "resizebar", origin.Y - _recordBox.W * unit);
                _recordFooter = PartyControl("ctl_chrsht_nosiz", _recordScene, _recordPanel, "resizebar");
                _recordTitle = SheetLabel(_recordScene, _recordPanel, WindowInputs.EncodeChat(title), "title", 1, 1, 1);
                for (int i = 0; i < _recordTabs.Length; ++i)
                {
                    _recordTabs[i] = PartyControl("ctl_chr_btn_tab" + (5 + i), _recordScene,
                        i == 0 ? _recordPanel : _recordTabs[i - 1], i == 0 ? "tabs" : "next");
                    SetRecordTab(i, enabled, -1);
                }
                if (page != 0)
                {
                    _recordBody = PartyControl("pnl_chrsht_skil2", _recordScene, _recordPanel, "pages");
                    InitializeRecordRows();
                    CreateRecordDocument("ctl_chrsht_desc", "description", "fnt_galahad14", ReadOnlySpan<byte>.Empty);
                    return;
                }
                _recordBody = PartyControl("pnl_chrsht_char2", _recordScene, _recordPanel, "pages");
                if (portrait.Length != 0)
                {
                    int changed = ObjectTex.Replace(_recordBody, "gui_replace01", portrait, kind: TexKind.Plain);
                    int first = SceneDb.ObjPartFirst[_recordBody.Index];
                    for (int part = first; part < first + SceneDb.ObjPartCount[_recordBody.Index]; ++part)
                        if (portrait.Equals(SheetImage(part), StringComparison.OrdinalIgnoreCase))
                            _recordPortrait.Add(part);
                    if (changed <= 0 || _recordPortrait.Count != changed)
                        throw new InvalidDataException("Missing character record portrait binding.");
                }
                AddSheetIcons(_recordScene, _recordBody, _recordIcons);
                HitFeed.Fold();
            }
            catch { ReleaseRecord(); throw; }
        }

        private void SetRecordTab(int index, int enabled, int pressed)
        {
            DbId tab = _recordTabs[index];
            bool active = (enabled & (1 << index)) != 0;
            // A lookup miss can resolve the supermodel's "default" instead.
            string clip = !active && string.Equals(ModelCache.FindAnimation(SceneDb.ObjModel[tab.Index]!, "disabled", out _)?.Name,
                "disabled", StringComparison.OrdinalIgnoreCase)
                ? "disabled" : CheckClip(index == _recordPage, active && pressed == 16 + index, false);
            if (DbAnim.CurrentAnimation(tab) != clip) SetScrollClip(tab, clip);
        }

        private void RequireRecord(bool document)
        {
            RequireActive();
            if (!HasRecord || _requested || _recordPage < 0 || !View(_recordScene, _recordCamera) ||
                !Child(_recordPanel, _recordScene, RecordParent) || !Child(_recordBody, _recordScene, _recordPanel) ||
                !Child(_recordTitle, _recordScene, _recordPanel) || !Child(_recordFooter, _recordScene, _recordPanel) ||
                document && (!View(_recordTextScene, _recordTextCamera) ||
                    !Child(_recordList, _recordScene, _recordBody) || !Child(_recordText, _recordTextScene, _recordList)))
                throw new InvalidOperationException("Missing or stale character chooser record.");
            for (int i = 0; i < _recordTabs.Length; ++i)
                if (!Child(_recordTabs[i], _recordScene, i == 0 ? _recordPanel : _recordTabs[i - 1]))
                    throw new InvalidOperationException("Detached character chooser tab.");

            static bool View(DbId scene, DbId camera) => SceneDb.Scenes.Valid(scene) && SceneDb.Cameras.Valid(camera) &&
                SceneDb.CamScene[camera.Index] == scene;
            static bool Child(DbId child, DbId scene, DbId parent) => SceneDb.Objects.Valid(child) &&
                SceneDb.ObjScene[child.Index] == scene && SceneDb.ObjAttachTo[child.Index] == parent;
        }

        internal void AddRecordField(string hook, string value)
        {
            RequireRecord(false);
            if (_recordPage != 0 || !_recordList.IsNull || !SheetFieldNames.Contains(hook) || _recordFields.ContainsKey(hook))
                throw new InvalidDataException("Invalid or duplicate character record field.");
            _recordFields.Add(hook, SheetLabel(_recordScene, _recordBody, WindowInputs.EncodeChat(value), hook, 1, 1, 1));
        }

        internal void AddRecordDetails(string font, ReadOnlySpan<byte> payload)
        {
            RequireRecord(false);
            if (_recordPage != 0 || !_recordList.IsNull || font is not (TextFonts.Default or TextFonts.DialogLarge) || payload.Contains((byte)0))
                throw new InvalidDataException("Invalid or duplicate chooser details.");
            try { CreateRecordDocument("ctl_chrsht_lstbx", "list", font, payload); }
            catch { ReleaseRecord(); throw; }
        }

        private int RecordStep => _recordPage == 0 ? DetailLinePixels : 14;

        private void CreateRecordDocument(string model, string hook, string font, ReadOnlySpan<byte> payload)
        {
            const float unit = TextObjects.UnitPerPixel;
            _recordList = PartyControl(model, _recordScene, _recordBody, hook);
            if (_recordPage == 0)
            {
                // The fixed statistics list reaches the page bottom. The separate
                // description on Skills/Feats/Spells keeps its authored corners.
                float bottom = -(_recordBox.Y + _recordBox.W) * unit;
                SetSheetHookY(_recordList, "text1", bottom);
                SetSheetHookY(_recordList, "scrollmax", bottom + DetailScrollInset * unit);
            }
            (_recordTextScene, _recordTextCamera) = MapScene(model);
            _recordText = TextObjects.Create(_recordTextScene, -1);
            _recordTextBox = AttachChooserDocument(_recordText, _recordList, font);
            SetRecordDocument(payload);
            HitFeed.Fold();
        }

        private static Vector4 AttachChooserDocument(DbId text, DbId panel, string font)
        {
            const float unit = TextObjects.UnitPerPixel;
            if (text.IsNull || TextSlots.SetFont(text, font) < 0 ||
                TextSlots.AttachCornersToObjects(text, panel, "text0", "text1") == 0 ||
                TextObjects.Of(text) is not { MaxWidth: > 0, MaxHeight: > 0 } doc)
                throw new InvalidDataException("Missing character chooser document attachment or font.");
            Vector3 top = PanelHook(panel, "text0");
            TextSlots.SetAlignment(text, 0);
            TextSlots.SetAlignmentVertical(text, 0);
            TextSlots.SetColorDefault(text, 1, 1, 1, 1);
            TextSlots.SetTextWrapping(text, true);
            return new(top.X / unit, -top.Y / unit, MathF.Round(doc.MaxWidth / unit), MathF.Round(doc.MaxHeight / unit));
        }

        private void SetRecordDocument(ReadOnlySpan<byte> payload)
        {
            _recordReady = _recordMeasured = false;
            SetChooserDocument(_recordText, payload, _recordPage == 0);
        }

        private static void SetChooserDocument(DbId text, ReadOnlySpan<byte> payload, bool statistics)
        {
            TextDoc doc = TextObjects.Of(text)!;
            TextSlots.SetText(text, payload);
            if (!EditSelect.Joined(doc).SequenceEqual(payload))
                throw new InvalidDataException("Incomplete character chooser document.");
            if (statistics)
                for (int i = 0; i < doc.LineCount; ++i) TextSlots.SetLinePixelHeight(text, i, DetailLinePixels);
            TextSlots.RefreshDisplay(text);
            TextSlots.ScrollToPixel(text, 0);
            TextObjects.ShowAsManyLines(doc);
            DbAnim.ComposeFor(text);
        }

        internal Vector4 RecordWindow(int top, float sizeTime)
        {
            RequireRecord(true);
            _recordReady = _recordMeasured = false;
            Vector4 result = ScrollDocument(_recordText, TextObjects.Of(_recordText)!, top, RecordStep, (int)_recordTextBox.W);
            result.W = _recordRail.Begin(_recordScene, _recordList, sizeTime);
            _recordMeasured = true;
            return result;
        }

        internal void SetRecordRail(float time, float offset, string up, string down)
        {
            RequireRecord(true);
            if (!_recordMeasured) throw new InvalidOperationException("Missing character record scroll measurement.");
            _recordRail.Set(time, offset, up, down);
            _recordReady = true;
        }

        private void PlaceRecord(int x, int y, int page, int pressed, int enabled)
        {
            if ((page == 0) != (_recordPage >= 0) || (enabled & ~_recordEnabled) != 0)
                throw new InvalidDataException("Mismatched character chooser record state.");
            if (page != 0) return;
            RequireRecord(true);
            for (int i = 0; i < _recordTabs.Length; ++i) SetRecordTab(i, enabled, pressed);
            PositionChooserCamera(_recordCamera, _recordBox, x, y, false);
            PositionChooserCamera(_recordTextCamera, _recordTextBox, x, y, false);
            if (_recordPage != 0)
            {
                RequireRecordRows();
                PositionChooserCamera(_recordRowCamera, _recordRowBox, x, y, true);
                SetSheetRowClips(_recordRows, _recordSelected, pressed >= RecordRowBase ? pressed - RecordRowBase : -1);
            }

        }

        private void PositionChooserCamera(DbId camera, Vector4 box, int x, int y, bool scrollRows)
        {
            const float unit = TextObjects.UnitPerPixel;
            DbCamera.SetViewPort(camera, checked(x + (int)MathF.Round(box.X - _extent.X)),
                checked(y + (int)MathF.Round(_extent.Y + _extent.W - box.Y - box.W)),
                checked((int)MathF.Round(box.Z)), checked((int)MathF.Round(box.W)));
            if (scrollRows) return; // The row window supplies the scrolled camera origin.
            DbCamera.SetPosition(camera, new(box.X * unit, -(box.Y + box.W) * unit, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[camera.Index]);
        }

        private void RequestRecordView()
        {
            if (IsChooser && _chooserPage != 0) return;
            RequireRecord(true);
            if (!_recordReady) throw new InvalidOperationException("Missing character record scroll state.");
            _recordClip = SubmitChooserView(_recordScene, _recordCamera);
            _recordTextClip = TextQuads.Build(TextObjects.Of(_recordText)!) ? SubmitChooserView(_recordTextScene, _recordTextCamera) : default;
            if (_recordPage != 0)
            {
                RequireRecordRows();
                if (!_recordRowsReady) throw new InvalidOperationException("Missing character record list scroll state.");
                _recordRowClip = _recordRows.Count != 0 ? SubmitChooserView(_recordRowScene, _recordRowCamera) : default;
            }
        }

        private static System.Drawing.Rectangle SubmitChooserView(DbId scene, DbId camera)
        {
            RequestGuiView(scene, camera);
            var frame = RenderSnapshot.Building;
            ref readonly var view = ref frame.Views[frame.ViewCount - 1];
            return new(view.X, view.Y, view.W, view.H);
        }

        private Vector4 RecordBounds(int slot)
        {
            RequireRecord(slot >= 29);
            if (slot is >= 16 and <= 19)
            {
                int tab = _recordTabs[slot - 16].Index;
                return SheetBox(SceneDb.HitObjBMin[tab], SceneDb.HitObjBMax[tab]);
            }
            if (slot == 29) return _recordTextBox;
            return _recordRail.Bounds(_recordList, slot switch { 54 => 1, 55 => 0, _ => slot - 48 });
        }

        private int PickRecord(int x, int y)
        {
            if (_recordPage < 0 || !_recordClip.Contains(x, y)) return -1;
            DbId hit = CastPanel(_recordScene, _recordCamera, x, y, out int part);
            if (_recordPage > 0)
            {
                int row = PickRecordRow(x, y, hit, part);
                if (row >= 0) return row;
            }
            int rail = _recordRail.Pick(hit, part);
            if (rail >= 0) return rail == 0 ? 54 : 49 + rail;
            if (_recordTextClip.Contains(x, y) && CastPanel(_recordTextScene, _recordTextCamera, x, y, out _) == _recordText)
                return 29;
            if (hit == _recordList) return 29;
            int tab = Array.IndexOf(_recordTabs, hit);
            return tab >= 0 ? 16 + tab : -1;
        }

        private object? RecordStats => _recordPanel.IsNull ? null : new
        {
            page = _recordPage, scene = _recordScene.Value, camera = _recordCamera.Value,
            panel = _recordPanel.Value, model = SceneDb.ObjModel[_recordPanel.Index]?.Name,
            parent = SceneDb.ObjAttachTo[_recordPanel.Index].Value, footer = _recordFooter.Value,
            title = _recordTitle.Value, titleVertices = TextObjects.Of(_recordTitle)!.QuadVerts,
            body = _recordBody.Value, bodyModel = SceneDb.ObjModel[_recordBody.Index]?.Name,
            portrait = _recordPortrait.Select(part => new { part, recipe = SceneDb.PartRecipe[part] }).ToArray(),
            tabs = _recordTabs.Select((id, index) => new
            {
                slot = 16 + index, button = id.Value, parent = SceneDb.ObjAttachTo[id.Index].Value,
                model = SceneDb.ObjModel[id.Index]?.Name, clip = DbAnim.CurrentAnimation(id)
            }).ToArray(),
            icons = _recordIcons.Where(id => !id.IsNull).Select(id => new
            {
                id = id.Value, model = SceneDb.ObjModel[id.Index]?.Name,
                recipe = SceneDb.PartRecipe[SheetPart(id, "icon")]
            }).ToArray(),
            fields = _recordFields.Select(row => new
            {
                hook = row.Key, text = row.Value.Value, vertices = TextObjects.Of(row.Value)!.QuadVerts
            }).ToArray(),
            details = RecordDocumentStats(), roster = RecordRosterStats(), rows = _recordRows.Select(RecordRowStats).ToArray()
        };

        private object? RecordDocumentStats()
        {
            if (_recordText.IsNull) return null;
            TextDoc doc = TextObjects.Of(_recordText)!;
            Vector4 metrics = DocumentMetrics(doc, RecordStep, (int)_recordTextBox.W);
            return new
            {
                scene = _recordTextScene.Value, camera = _recordTextCamera.Value, list = _recordList.Value,
                text = _recordText.Value, font = doc.Font?.Name, lines = doc.LineCount, vertices = doc.QuadVerts,
                inputBytes = EditSelect.Joined(doc).Length, model = SceneDb.ObjModel[_recordList.Index]?.Name,
                total = metrics.X, top = metrics.Y, step = metrics.Z, viewport = metrics.W,
                rail = _recordRail.Stats, clipped = !_recordTextClip.IsEmpty
            };
        }

        private void ReleaseRecord()
        {
            ReleaseRecordRows();
            _recordRail.Release();
            if (SceneDb.Objects.Valid(_recordText)) TextObjects.Destroy(_recordText);
            if (SceneDb.Cameras.Valid(_recordTextCamera)) DestroySceneCamera(_recordTextCamera);
            if (SceneDb.Scenes.Valid(_recordTextScene)) DestroyScene(_recordTextScene);
            if (SceneDb.Objects.Valid(_recordList)) DestroyModelObject(_recordList);
            _recordTextScene = _recordTextCamera = _recordText = _recordList = default;
            foreach (var text in _recordFields.Values) TextObjects.Destroy(text);
            _recordFields.Clear();
            _recordPortrait.Clear();
            if (SceneDb.Objects.Valid(_recordTitle)) TextObjects.Destroy(_recordTitle);
            _recordTitle = default;
            for (int i = _recordIcons.Length - 1; i >= 0; --i) Retire(ref _recordIcons[i]);
            Retire(ref _recordBody);
            for (int i = _recordTabs.Length - 1; i >= 0; --i) Retire(ref _recordTabs[i]);
            Retire(ref _recordFooter);
            Retire(ref _recordPanel);
            if (SceneDb.Cameras.Valid(_recordCamera)) DestroySceneCamera(_recordCamera);
            if (SceneDb.Scenes.Valid(_recordScene)) DestroyScene(_recordScene);
            _recordScene = _recordCamera = default;
            _recordTextClip = _recordClip = default;
            _recordMeasured = _recordReady = false;
            _recordPage = -1;
            _recordEnabled = 0;

            static void Retire(ref DbId id)
            {
                if (SceneDb.Objects.Valid(id)) DestroyModelObject(id);
                id = default;
            }
        }
    }
}
