using System.Numerics;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int RecordRowBase = 1_000_000;
        // Two more attachment ancestors than the in-game sheet: the chooser
        // and its CharTab page. Keep room for both under CX's attachment guard.
        private const int RecordRowChain = SheetRowChain - 2;
        private readonly List<SheetRowOwner> _recordRows = new();
        private readonly SheetRail _recordRowRail = new();
        private DbId _recordRowList, _recordRowScene, _recordRowCamera;
        private Vector4 _recordRowBox;
        private System.Drawing.Rectangle _recordRowClip;
        private int _recordCount = -1, _recordSelected = -1, _recordRowTop, _recordRowStep, _recordRowTotal;
        private bool _recordRowsMeasured, _recordRowsReady;

        private void InitializeRecordRows()
        {
            _recordRowList = PartyControl("ctl_chr_btnlstbx", _recordScene, _recordBody, "list");
            (_recordRowScene, _recordRowCamera) = MapScene("ctl_chr_btnlstbx");
            const float unit = TextObjects.UnitPerPixel;
            float lower = -(_recordBox.Y + _recordBox.W) * unit;
            SetSheetHookY(_recordRowList, "bottom", lower);
            SetSheetHookY(_recordRowList, "scrollmax", lower + DetailScrollInset * unit);
            Vector3 top = PanelHook(_recordRowList, "top"), bottom = PanelHook(_recordRowList, "bottom");
            Vector4 rect = SheetBox(bottom, top);
            _recordRowBox = new(rect.X, rect.Y, MathF.Round(rect.Z), MathF.Round(rect.W));
        }

        private void RequireRecordRows(bool complete = true)
        {
            RequireRecord(true);
            if (_recordPage is < 1 or > 3 || !SceneDb.Objects.Valid(_recordRowList) ||
                SceneDb.ObjScene[_recordRowList.Index] != _recordScene || SceneDb.ObjAttachTo[_recordRowList.Index] != _recordBody ||
                !SceneDb.Scenes.Valid(_recordRowScene) || !SceneDb.Cameras.Valid(_recordRowCamera) ||
                SceneDb.CamScene[_recordRowCamera.Index] != _recordRowScene ||
                complete && _recordCount != _recordRows.Count)
                throw new InvalidOperationException("Missing or incomplete character record list.");
        }

        internal void BeginRecordRows(int count, int selected)
        {
            RequireRecordRows(false);
            if (count < 0 || count > SceneDb.MaxObjects / 2 || selected != -1 || _recordCount >= 0)
                throw new InvalidDataException("Invalid or duplicate character record list.");
            if (count == 0)
            {
                // An undisclosed or empty list still uses the installed row's
                // native step, without allocating a placeholder entry.
                _recordRowStep = ChooserRowStep(_recordPage == 1 ? "ctl_chr_btn_skil" : "ctl_chr_btn_feat");
            }
            _recordCount = count;
        }

        internal void AddRecordRow(int page, int index, int definition, string label, string icon, string value, int lostAbilities)
        {
            RequireRecordRows(false);
            if (page != _recordPage || index != _recordRows.Count || index >= _recordCount ||
                definition < 0 && !(page == 3 && definition == -1) || lostAbilities is not (0 or 1) ||
                (page == 1 ? string.IsNullOrWhiteSpace(value) : value.Length != 0 || lostAbilities != 0) ||
                icon.Length > 16 || !System.Text.Ascii.IsValid(icon) || icon.Length != 0 && string.IsNullOrWhiteSpace(icon))
                throw new InvalidDataException("Invalid or out-of-order character record row.");
            AddSheetRowControl(_recordScene, _recordRowList, _recordRowScene, _recordRows, RecordRowChain, page,
                definition, WindowInputs.EncodeChat(label), icon, WindowInputs.EncodeChat(value), lostAbilities != 0);
            if (_recordRows.Count == _recordCount)
            {
                HitFeed.Fold();
                (_recordRowTotal, _recordRowStep) = SheetRowExtent(_recordRowList, _recordRows);
            }
        }

        internal void SetRecordDescription(int page, int index, int definition, ReadOnlySpan<byte> payload)
        {
            RequireRecordRows();
            if (page != _recordPage || (uint)index >= _recordRows.Count || _recordRows[index].Definition != definition ||
                payload.Contains((byte)0) || definition == -1 && !payload.IsEmpty)
                throw new InvalidDataException("Invalid character record selection or description.");
            // The original spell summary row has no spell. The checked row
            // changes, but the current spell description and scroll stay live.
            if (definition != -1) SetRecordDocument(payload);
            _recordSelected = index;
        }

        internal Vector4 RecordRowWindow(int top, float sizeTime)
        {
            RequireRecordRows();
            if (top < 0 || _recordRowStep <= 0) throw new InvalidOperationException("Invalid character record scroll.");
            _recordRowsReady = _recordRowsMeasured = false;
            _recordRowTop = Math.Clamp(top, 0, Math.Max(0, _recordRowTotal - (int)_recordRowBox.W));
            Vector3 bottom = PanelHook(_recordRowList, "bottom");
            DbCamera.SetPosition(_recordRowCamera, new(bottom.X, bottom.Y - _recordRowTop * TextObjects.UnitPerPixel, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[_recordRowCamera.Index]);
            float span = _recordRowRail.Begin(_recordScene, _recordRowList, sizeTime);
            _recordRowsMeasured = true;
            return new(_recordRowTotal, _recordRowTop, _recordRowStep, span);
        }

        internal void SetRecordRowRail(float time, float offset, string up, string down)
        {
            RequireRecordRows();
            if (!_recordRowsMeasured) throw new InvalidOperationException("Missing character record row scroll measurement.");
            _recordRowRail.Set(time, offset, up, down);
            _recordRowsReady = true;
        }

        private Vector4 RecordRowBounds(int slot)
        {
            RequireRecordRows();
            if (slot == 30) return _recordRowBox;
            if (slot is >= 70 and <= 75)
                return _recordRowRail.Bounds(_recordRowList, slot switch { 74 => 1, 75 => 0, _ => slot - 68 });
            int index = slot - RecordRowBase;
            if (!_recordRowsMeasured || (uint)index >= _recordRows.Count) throw new ArgumentOutOfRangeException(nameof(slot));
            int obj = _recordRows[index].Button.Index;
            Vector4 rect = SheetBox(SceneDb.HitObjBMin[obj], SceneDb.HitObjBMax[obj]);
            rect.Y -= _recordRowTop;
            return ClippedChooserRow(rect, _recordRowBox);
        }

        private int PickRecordRow(int x, int y, DbId hit, int part)
        {
            int bar = _recordRowRail.Pick(hit, part);
            if (bar >= 0) return bar == 0 ? 74 : 69 + bar;
            if (_recordRowClip.Contains(x, y))
            {
                DbId obj = CastPanel(_recordRowScene, _recordRowCamera, x, y, out _);
                if (!obj.IsNull)
                {
                    int index = _recordRows.FindIndex(row =>
                        row.Button == obj || row.Name == obj || row.Value == obj || row.Image == obj);
                    if (index < 0) throw new InvalidOperationException("Unowned character record row hit.");
                    return RecordRowBase + index;
                }
            }
            return hit == _recordRowList ? 30 : -1;
        }

        private object? RecordRosterStats() => _recordRowList.IsNull ? null : new
        {
            scene = _recordRowScene.Value, camera = _recordRowCamera.Value, list = _recordRowList.Value,
            model = SceneDb.ObjModel[_recordRowList.Index]?.Name, parent = SceneDb.ObjAttachTo[_recordRowList.Index].Value,
            count = _recordCount, selected = _recordSelected, total = _recordRowTotal, top = _recordRowTop,
            step = _recordRowStep, viewport = _recordRowBox.W, clipped = !_recordRowClip.IsEmpty, rail = _recordRowRail.Stats
        };

        private static object RecordRowStats(SheetRowOwner row, int index)
        {
            int part = row.Image.IsNull ? -1 : SheetPart(row.Image, "icon");
            return new
            {
                index, definition = row.Definition, button = row.Button.Value, parent = SceneDb.ObjAttachTo[row.Button.Index].Value,
                model = SceneDb.ObjModel[row.Button.Index]?.Name, clip = DbAnim.CurrentAnimation(row.Button),
                nameText = row.Name.Value, nameVertices = TextObjects.Of(row.Name)!.QuadVerts,
                valueText = row.Value.Value, valueVertices = TextObjects.Of(row.Value)?.QuadVerts ?? 0,
                image = row.Image.Value, recipe = part < 0 ? -1 : SceneDb.PartRecipe[part]
            };
        }

        private void ReleaseRecordRows()
        {
            _recordRowRail.Release();
            for (int i = _recordRows.Count - 1; i >= 0; --i) _recordRows[i].Release();
            _recordRows.Clear();
            if (SceneDb.Cameras.Valid(_recordRowCamera)) DestroySceneCamera(_recordRowCamera);
            if (SceneDb.Scenes.Valid(_recordRowScene)) DestroyScene(_recordRowScene);
            if (SceneDb.Objects.Valid(_recordRowList)) DestroyModelObject(_recordRowList);
            _recordRowList = _recordRowScene = _recordRowCamera = default;
            _recordRowClip = default;
            _recordCount = _recordSelected = -1;
            _recordRowTop = _recordRowStep = _recordRowTotal = 0;
            _recordRowsReady = _recordRowsMeasured = false;
        }
    }
}
