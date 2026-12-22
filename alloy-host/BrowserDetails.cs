using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int Details = 6, FirstCheck = 15, Description = 21, Status = 22, Title = 23;
        private const int LastCaption = 40, DetailsPanel = 63;
        private static readonly string[] DetailTags =
        [
            "CloseButton", "ConnectButton", "NextButton", "PrevButton",
            "ServerNameEdit", "ModuleEdit", "NumPlayersEdit", "MaxPlayersEdit", "MinLevelEdit", "MaxLevelEdit",
            "IPEdit", "PvPEdit", "ServerVersionEdit", "SyncEdit", "GameTypeEdit",
            "PauseCheckBox", "PasswordCheckBox", "OnePartyCheckBox", "ItemCheckBox", "LegalCharCheck", "AllowLocalBox",
            "DescEditBox"
        ];

        private DbId _descriptionScene, _descriptionCamera;
        private readonly SheetRail _descriptionRail = new();
        private System.Drawing.Rectangle _descriptionClip;
        private float _descriptionSpan;
        private bool _railReady;
        private int _enabled, _checks;
        private bool HasDescription => Role == Details || HasCreationHelp || IsScrollPopup;
        private int DescriptionSlot => Role == Details ? Description : CreationHelp;
        private int DescriptionViewport => IsScrollPopup ? 28 : HasCreationHelp ? 29 : Description;
        private int DescriptionThumb => IsScrollPopup ? 40 : HasCreationHelp ? 50 : 41;
        private DbId DescriptionBox => _controls[DescriptionSlot];
        private TextDoc DescriptionDoc => TextObjects.Of(_labels[DescriptionSlot]) ??
            throw new InvalidOperationException("Missing browser description document.");
        private int DescriptionHeight => checked((int)MathF.Round(DescriptionDoc.MaxHeight / TextObjects.UnitPerPixel));
        private int DescriptionStep => checked((int)MathF.Round(DescriptionDoc.FontHeight));

        private void CreateDetails()
        {
            GffStruct root = JournalGui(_catalog, "srv_srvdetails");
            string model = JournalName(root, "Obj_ResRef");
            if (root.Get("Obj_Type")?.Integer != 3 || !model.Equals("pnl_chr_genm", StringComparison.OrdinalIgnoreCase))
                throw new InvalidDataException("Invalid installed server details panel.");
            (_scene, _camera) = MapScene(model.ToUpperInvariant());
            _panel = PartyControl(model, _scene);
            int caption = Title;
            Children(root, _panel);
            if (caption != LastCaption || _labels[Title].IsNull || Array.IndexOf(_controls, default(DbId), 0, DetailTags.Length) >= 0)
                throw new InvalidDataException("Incomplete installed server details panel.");
            HitFeed.Fold();
            _extent = SheetBox(SceneDb.HitObjBMin[_panel.Index], SceneDb.HitObjBMax[_panel.Index]);
            _extent.Z = MathF.Ceiling(_extent.Z);
            _extent.W = MathF.Ceiling(_extent.W);

            // NWNAnalog's server status occupies the strip immediately below
            // the panel. Its contents can change without replacing the view.
            DbId status = _labels[Status] = TextObjects.Create(_scene, -1);
            if (status.IsNull || TextSlots.SetFont(status, "fnt_galahad14") < 0)
                throw new InvalidDataException("Missing server status font.");
            TextSlots.AttachToPart(status, _panel, JournalAnchor(_panel, model), 1);
            const float unit = TextObjects.UnitPerPixel;
            if (TextSlots.SetPositionOffset(status, new(_extent.X * unit, -(_extent.Y + _extent.W + 4) * unit, .1f)) == 0)
                throw new InvalidOperationException("CX refused the server status position.");
            TextSlots.SetMaxWidth(status, _extent.Z * unit);
            TextSlots.SetMaxHeight(status, 40 * unit);
            TextSlots.SetTextWrapping(status, true);
            DbAnim.ComposeFor(status);

            // The installed tree repeats LegalCharCheck at two depths.
            // Caption slots follow file order within each real parent.
            void Children(GffStruct source, DbId parent)
            {
                if (source.Get("Obj_ChildList") is not { } list) return;
                if (list.Type != Gff.FieldType.List) throw new InvalidDataException("Invalid server details child list.");
                string tag = JournalName(source, "Obj_Tag");
                foreach (GffStruct child in list.List)
                {
                    if (!tag.Equals(JournalName(child, "Obj_Parent"), StringComparison.OrdinalIgnoreCase))
                        throw new InvalidDataException("Detached server details control.");
                    string name = JournalName(child, "Obj_Tag");
                    if (child.Get("Obj_Type")?.Integer == 5)
                    {
                        int label = name.Equals("Title", StringComparison.OrdinalIgnoreCase) ? Title : ++caption;
                        if (label > LastCaption || !_labels[label].IsNull)
                            throw new InvalidDataException("Unexpected server details caption.");
                        CreateText(label, child, parent);
                        continue;
                    }
                    int slot = Array.FindIndex(DetailTags, t => t.Equals(name, StringComparison.OrdinalIgnoreCase));
                    if (slot < 0 || !_controls[slot].IsNull)
                        throw new InvalidDataException($"Unknown or repeated server details control {name}.");
                    int type = slot < 4 ? 9 : slot is >= FirstCheck and < Description ? 2 : 8;
                    if (child.Get("Obj_Type")?.Integer != type)
                        throw new InvalidDataException($"Invalid server details control {name}.");
                    DbId control = AttachBrowserControl(slot, child, parent);
                    if (type == 2) SetScrollClip(control, "uncheckedup");
                    else
                    {
                        if (type == 9) SetScrollClip(control, "up");
                        if (slot == Description)
                            (_descriptionScene, _descriptionCamera) = MapScene(JournalName(child, "Obj_ResRef"));
                        CreateText(slot, child, control);
                    }
                    Children(child, control);
                }
            }
        }

        private void RequireDetailsAttachments()
        {
            if (!SceneDb.Scenes.Valid(_descriptionScene) || !SceneDb.Cameras.Valid(_descriptionCamera) ||
                SceneDb.CamScene[_descriptionCamera.Index] != _descriptionScene)
                throw new InvalidOperationException("Stale server description viewport.");
            for (int i = 0; i < _controls.Length; ++i)
            {
                DbId control = _controls[i], text = _labels[i];
                // MaxLevelEdit belongs to MinLevelEdit in the original GUI.
                if (i <= Description && (!SceneDb.Objects.Valid(control) || SceneDb.ObjScene[control.Index] != _scene ||
                    SceneDb.ObjAttachTo[control.Index] != (i == 9 ? _controls[8] : _panel)))
                    throw new InvalidOperationException($"Detached server details control {i}.");
                if (i is >= FirstCheck and < Description) continue;
                if (TextObjects.Of(text)?.Font == null ||
                    SceneDb.ObjScene[text.Index] != (i == Description ? _descriptionScene : _scene))
                    throw new InvalidOperationException($"Detached server details text {i}.");
                DbId parent = SceneDb.ObjAttachTo[text.Index];
                if (i > Title ? parent.IsNull || Array.IndexOf(_controls, parent) < 0 :
                    parent != (i <= Description ? control : _panel))
                    throw new InvalidOperationException($"Stale server details label owner {i}.");
            }
        }

        private void DetailLabel(int slot, string value)
        {
            DbId id = _labels[slot];
            if (slot < 4 || slot >= Title)
            {
                if (string.IsNullOrWhiteSpace(value)) throw new InvalidDataException($"Missing server details caption {slot}.");
                if (slot > Title) SetFreeOptionsCaption(id, value, null);
                else SetStoreText(id, value, false);
                return;
            }
            SetDynamicField(id, value, slot is Description or Status);
        }

        private static void SetDynamicField(DbId id, string value, bool wrap)
        {
            // Dynamic fields may be genuinely empty. Keep the raw inline
            // colour tags in the document for CX to measure, wrap and draw.
            TextDoc doc = TextObjects.Of(id)!;
            if (value.Length == 0 && doc.LineCount == 0) TextSlots.SetText(id, ReadOnlySpan<byte>.Empty);
            SetStoreText(id, WindowInputs.EncodeChat(value), wrap);
        }

        internal Vector4 PlaceDetails(int x, int y, int pressed, int hover, int enabled, int checks, int scroll, float sizeTime)
        {
            RequireActive();
            if (Role != Details || _requested || pressed is < -1 or > 3 || hover is < -1 or > 3 ||
                (enabled & ~15) != 0 || (checks & ~63) != 0 || scroll < 0 ||
                DescriptionStep <= 0 || DescriptionHeight <= 0)
                throw new InvalidDataException("Invalid server details placement.");
            if (!_placed)
                for (int slot = 0; slot < _labels.Length; slot++)
                    if (!_labels[slot].IsNull && TextObjects.Of(_labels[slot]) is not { LineCount: > 0 })
                        throw new InvalidOperationException($"Missing server details publication {slot}.");

            if (PositionPanel(x, y, 44)) PositionDescription(x, y);
            for (int i = 0; i < 4; ++i)
            {
                bool active = (enabled & (1 << i)) != 0;
                SetScrollClip(_controls[i], !active ? "disabled" : pressed == i ? "down" : hover == i ? "hilite" : "up");
            }
            // The six server facts are read-only. ctl_btn_xch has no
            // separate disabled states that distinguish checked from empty.
            for (int i = FirstCheck; i < Description; ++i)
                SetScrollClip(_controls[i], (checks & (1 << (i - FirstCheck))) != 0 ? "checkedup" : "uncheckedup");
            _enabled = enabled;
            _checks = checks;
            var metrics = MeasureDescription(scroll, sizeTime);
            _placed = true;
            return metrics;
        }

        private void PositionDescription(int x, int y)
        {
            const float unit = TextObjects.UnitPerPixel;
            Vector3 top = PanelHook(DescriptionBox, "text0"), bottom = PanelHook(DescriptionBox, "text1");
            DbCamera.SetViewPort(_descriptionCamera, checked(x + (int)MathF.Round(top.X / unit - _extent.X)),
                checked(y + (int)MathF.Round(bottom.Y / unit + _extent.Y + _extent.W)),
                (int)MathF.Round(DescriptionDoc.MaxWidth / unit), DescriptionHeight);
            DbCamera.SetPosition(_descriptionCamera, new(top.X, bottom.Y, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[_descriptionCamera.Index]);
        }

        private Vector4 MeasureDescription(int scroll, float sizeTime)
        {
            var metrics = ScrollDocument(_labels[DescriptionSlot], DescriptionDoc, scroll, DescriptionStep, DescriptionHeight);
            _descriptionSpan = _descriptionRail.Begin(_scene, DescriptionBox, sizeTime);
            _railReady = false;
            return new(metrics.X, metrics.Y, metrics.Z, _descriptionSpan);
        }

        internal void SetDetailsRail(float time, float offset, string up, string down)
        {
            RequireActive();
            if (Role != Details || !_placed || _requested) throw new InvalidOperationException("Missing server details placement.");
            SetDescriptionRail(time, offset, up, down);
        }

        private void SetDescriptionRail(float time, float offset, string up, string down)
        {
            _descriptionRail.Set(time, offset, up, down);
            _railReady = true;
        }

        private Vector4 DescriptionBounds(int slot)
        {
            if (Role == FeatGroup && slot >= ChooserRowBase)
            {
                int line = slot - ChooserRowBase;
                if (!_creationHelpMeasured || line >= _featGroupCount) throw new InvalidDataException("Missing feat group row.");
                return TextRowBounds(_labels[DescriptionSlot], line, DescriptionBounds(DescriptionViewport));
            }
            if (slot != DescriptionViewport)
                return _descriptionRail.Bounds(DescriptionBox, (slot - DescriptionThumb) switch { 4 => 1, 5 => 0, var i => i + 2 });
            var doc = DescriptionDoc;
            Vector3 p = SceneDb.ObjPos[_labels[DescriptionSlot].Index];
            return new Vector4(p.X, -p.Y, doc.MaxWidth, doc.MaxHeight) / TextObjects.UnitPerPixel;
        }

        private int PickDetails(int x, int y, DbId hit, int part)
        {
            int rail = _descriptionRail.Pick(hit, part);
            if (rail >= 0) return DescriptionThumb + (rail == 0 ? 3 : rail - 1);
            if (_descriptionClip.Contains(x, y) &&
                CastPanel(_descriptionScene, _descriptionCamera, x, y, out _, out var point) == _labels[DescriptionSlot])
            {
                if (Role == FeatGroup && TextSlots.MoveCaretTo(_labels[DescriptionSlot], point) != 0)
                {
                    int line = TextSlots.GetCaretLinePos(_labels[DescriptionSlot]);
                    if ((uint)line < (uint)_featGroupCount) return ChooserRowBase + line;
                }
                return DescriptionViewport;
            }
            if (hit.IsNull) return -1;
            if (hit == _panel) return Role == Details ? DetailsPanel : Panel;
            if (hit == DescriptionBox) return DescriptionViewport;
            int slot = Array.IndexOf(_controls, hit);
            if (slot >= 0) return slot;
            slot = Array.IndexOf(_labels, hit);
            if (HasCreationHelp || slot <= Title) return slot;
            // A caption attached to a field or checkbox shares its hover.
            return Array.IndexOf(_controls, SceneDb.ObjAttachTo[hit.Index]);
        }

        private void RequestDescription()
        {
            _descriptionClip = default;
            // A genuinely empty viewport, including a page of only blank
            // lines, has no draw. CX publishes its cached glyphs for DbGui.
            if (!TextQuads.Build(DescriptionDoc)) return;
            RequestGuiView(_descriptionScene, _descriptionCamera);
            var frame = RenderSnapshot.Building;
            ref readonly var view = ref frame.Views[frame.ViewCount - 1];
            _descriptionClip = new(view.X, view.Y, view.W, view.H);
        }

        private object? DescriptionStats()
        {
            if (Role != Details) return null;
            return DescriptionReceipt();
        }

        private object DescriptionReceipt()
        {
            var doc = DescriptionDoc;
            var metrics = DocumentMetrics(doc, DescriptionStep, DescriptionHeight);
            return new
            {
                scene = _descriptionScene.Value, camera = _descriptionCamera.Value, text = _labels[DescriptionSlot].Value,
                list = DescriptionBox.Value, model = SceneDb.ObjModel[DescriptionBox.Index]?.Name, font = doc.Font?.Name,
                clipped = !_descriptionClip.IsEmpty, inputBytes = HasCreationHelp || Role is OkScroll or LevelSummary ? EditSelect.Joined(doc).Length : (int?)null,
                lines = doc.LineCount, vertices = doc.QuadVerts, runs = doc.RunCount, top = metrics.Y, total = metrics.X,
                step = metrics.Z, viewport = metrics.W, span = _descriptionSpan, rail = _descriptionRail.Stats
            };
        }
    }
}
