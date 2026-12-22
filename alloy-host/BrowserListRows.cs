using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        // The server columns share one clipped camera and one scrollbar.
        // The two Internet-only text areas each have their own camera and rail.
        private sealed class RowList(int list)
        {
            internal readonly int First = list == 0 ? 28 : 33 + list;
            internal readonly int Step = list == 0 ? 20 : 21; // 8c3990 overrides CGuiListBox's default.
            internal readonly DbId[] Columns = new DbId[list == 0 ? 6 : 1];
            internal readonly SheetRail Rail = new();
            internal DbId Scene, Camera, Highlight;
            internal System.Drawing.Rectangle Clip;
            internal int Count = -1, Next, Selected = -1;
            internal bool Measured, Ready;
            internal float Span;
            internal DbId Selection => First == 28 && Measured && Selected >= 0
                ? TextSlots.GetAttachedModel(Columns[0], Selected) : default;
            internal TextDoc Document => TextObjects.Of(Columns[0]) ??
                throw new InvalidOperationException("Missing server browser list document.");
        }

        private RowList[] _rowLists = [];

        private RowList RowsFor(int list)
        {
            if ((uint)list >= (uint)_rowLists.Length)
                throw new InvalidOperationException("Missing browser list on this page.");
            return _rowLists[list];
        }

        private void InitializeListRows()
        {
            _rowLists = Role == Internet ? [new(0), new(1), new(2)] : [new(0)];
            foreach (var rows in _rowLists)
            {
                (rows.Scene, rows.Camera) = MapScene(JournalName(_listSources[rows.First], "Obj_ResRef"));
                for (int i = 0; i < rows.Columns.Length; ++i)
                {
                    int slot = rows.First + i;
                    var source = _listSources[slot];
                    if (source.Get("Obj_Caption")?.Struct is not { } caption)
                        throw new InvalidDataException($"Missing server list caption {slot}.");
                    DbId id = rows.Columns[i] = TextObjects.Create(rows.Scene, -1);
                    ConfigureDialogText(id, source, caption, _controls[slot], false, slot == 35);
                    if (slot == 34) TextSlots.SetColorSelected(id, 1, 1, 0, 1);
                    if (slot >= 34) continue;
                    TextSlots.SetColorDefault(id, .6f, .85f, 1, 1);
                    TextSlots.SetIndexedColor(id, 1, 1, .25f, .25f, 1);
                    TextSlots.SetIndexedColor(id, 2, .7f, .7f, .7f, .7f);
                }
            }
            HitFeed.Fold();
        }

        private void RequireListRows()
        {
            if (_rowLists.Length != (Role == Internet ? 3 : 1))
                throw new InvalidOperationException("Incomplete server browser lists.");
            foreach (var rows in _rowLists)
            {
                if (!SceneDb.Scenes.Valid(rows.Scene) || !SceneDb.Cameras.Valid(rows.Camera) ||
                    SceneDb.CamScene[rows.Camera.Index] != rows.Scene)
                    throw new InvalidOperationException("Stale browser list camera.");
                for (int i = 0; i < rows.Columns.Length; ++i)
                {
                    DbId column = rows.Columns[i];
                    if (TextObjects.Of(column)?.Font == null || SceneDb.ObjScene[column.Index] != rows.Scene ||
                        SceneDb.ObjAttachTo[column.Index] != _controls[rows.First + i])
                        throw new InvalidOperationException("Detached server browser column.");
                }
                if (!rows.Highlight.IsNull && (!SceneDb.Objects.Valid(rows.Highlight) ||
                    !SceneDb.ObjScene[rows.Highlight.Index].IsNull))
                    throw new InvalidOperationException("Stale server list selection model.");
                if (rows.First == 28 && rows.Measured && rows.Selected >= 0 &&
                    (rows.Highlight.IsNull || rows.Selection != rows.Highlight))
                    throw new InvalidOperationException("Detached server list selection.");
            }
        }

        private static void DetachSelection(RowList rows)
        {
            if (!rows.Highlight.IsNull && rows.Selected >= 0)
                TextSlots.AttachModel(rows.Columns[0], default, rows.Selected);
        }

        internal void BeginListRows(int list, int count, int selected)
        {
            RequireActive();
            if (Role == FeatGroup) { BeginFeatGroup(list, count, selected); return; }
            if (UsesFeatRows) { BeginFeatList(list, count, selected); return; }
            if (IsChooser || UsesChoiceRows) { BeginChooserRows(list, count, selected); return; }
            var rows = RowsFor(list);
            // Row slots 100..299 belong to servers, starting at 300 to game types.
            if (_requested || count < 0 || list == 0 && count > 200 || selected < -1 ||
                selected >= count || list == 2 && selected != -1)
                throw new InvalidDataException("Invalid server browser list admission.");
            DetachSelection(rows);
            foreach (DbId column in rows.Columns) TextObjects.DeleteText(TextObjects.Of(column)!);
            rows.Count = count;
            rows.Selected = selected;
            rows.Next = 0;
            rows.Ready = rows.Measured = false;
            rows.Clip = default;
            _presents = _issued = 0;
        }

        internal void ListRow(int list, int index, int flags, string first, string second, string third,
                              string fourth, string fifth, string sixth)
        {
            RequireActive();
            if (IsPortrait)
            {
                if (list != 0 || second.Length != 0 || third.Length != 0 || fourth.Length != 0 || fifth.Length != 0 || sixth.Length != 0)
                    throw new InvalidDataException("Unknown portrait grid fields.");
                SetPortraitCell(index, flags, first);
                return;
            }
            if (Role == FeatGroup)
            {
                if (list != 0 || flags != 1 || second.Length != 0 || third.Length != 0 || fourth.Length != 0 || fifth.Length != 0 || sixth.Length != 0)
                    throw new InvalidDataException("Invalid CG_FEATS_POPUP row fields.");
                AddFeatGroupRow(index, first);
                return;
            }
            if (UsesFeatRows)
            {
                if (third.Length != 0 || fourth.Length != 0 || fifth.Length != 0 || sixth.Length != 0)
                    throw new InvalidDataException("Unknown CG_FEATS row fields.");
                AddFeatRow(list, index, flags, first, second);
                return;
            }
            if (IsChooser || UsesChoiceRows)
            {
                if (list is not (0 or 3) || UsesChoiceRows && (list != 0 || !IsSkillChoice && third.Length != 0) ||
                    (IsAssociate || IsInformation) && (flags != 1 || second.Length != 0) ||
                    fourth.Length != 0 || fifth.Length != 0 || sixth.Length != 0)
                    throw new InvalidDataException("Unknown character list fields.");
                if (list == 3) AddLobbyPlayer(index, flags, first, second, third);
                else AddChooserRow(index, flags, first, second, third);
                return;
            }
            var rows = RowsFor(list);
            if (_requested || index != rows.Next || index >= rows.Count || (flags & ~3) != 0 ||
                list != 0 && ((flags & 2) != 0 || second.Length != 0 || third.Length != 0 || fourth.Length != 0 ||
                              fifth.Length != 0 || sixth.Length != 0))
                throw new InvalidDataException("Invalid or out-of-order browser list row.");

            // The browser service already supplies the actual sorted page. Publish
            // each cell once, including blank values, in that same order.
            for (int i = 0; i < rows.Columns.Length; ++i)
            {
                DbId column = rows.Columns[i];
                string value = i switch { 0 => first, 1 => second, 2 => third, 3 => fourth, 4 => fifth, _ => sixth };
                // Only the first two server columns display incoming names.
                // The service retains the original row and endpoint for actions.
                TextSlots.AddLine(column, list == 0 && i < 2 ? WindowInputs.EncodeChat(value) : PanelTextBytes(value));
                if (list == 2) continue; // CX may wrap one filter over several lines.
                if (TextSlots.GetTextLineCount(column) != index + 1)
                    throw new InvalidDataException("Incomplete browser list cell.");
                if (list == 0)
                {
                    TextSlots.SetLineState(column, index, flags);
                    TextSlots.SetLineColor(column, index, (flags & 1) == 0 ? 2 : (flags & 2) != 0 ? 1 : 0);
                }
                else TextSlots.SetLineColor(column, index, index == rows.Selected ? 1 : 0);
            }
            ++rows.Next;
        }

        private Vector4 ListViewport(RowList rows)
        {
            DbId model = _controls[rows.First];
            string anchor = rows.First == 28 ? "viewport" : "text";
            Vector3 a = PanelHook(model, anchor + "0"), b = PanelHook(model, anchor + "1");
            return SheetBox(Vector3.Min(a, b), Vector3.Max(a, b));
        }

        internal Vector4 ListWindow(int list, int top, float sizeTime)
        {
            RequireActive();
            if (IsScrollPopup && list == 0) return ScrollPopupWindow(top, sizeTime);
            if (IsPortrait) return PortraitWindow(list, top, sizeTime);
            if (UsesFeatRows) return FeatWindow(list, top, sizeTime);
            if (IsInformation && list == 1) return WindowBiography(top, sizeTime);
            if (IsChooser || UsesChoiceRows) return ChooserWindow(list, top, sizeTime);
            var rows = RowsFor(list);
            if (_requested || rows.Count != rows.Next || top < 0)
                throw new InvalidOperationException("Incomplete browser list or invalid scroll position.");
            rows.Ready = false;
            int height = checked((int)MathF.Round(ListViewport(rows).W));
            if (height <= 0) throw new InvalidDataException("Empty server browser viewport.");
            if (!rows.Measured)
            {
                foreach (DbId column in rows.Columns)
                {
                    for (int line = 0; line < TextSlots.GetTextLineCount(column); ++line)
                        TextSlots.SetLinePixelHeight(column, line, rows.Step);
                    TextSlots.RefreshDisplay(column);
                }
                if (list == 0 && rows.Selected >= 0)
                {
                    // One model belongs to the page. StringGob draws it at the
                    // selected line's pen, never as a separate scene member.
                    if (rows.Highlight.IsNull)
                    {
                        rows.Highlight = PartyControl(Role == Internet ? "ctl_srv_hilit" : "ctl_srv_hilit3", rows.Scene);
                        ObjectSlots.JoinScene(rows.Highlight, Facade.ObjectShell(rows.Highlight), default, 0);
                    }
                    TextSlots.AttachModel(rows.Columns[0], rows.Highlight, rows.Selected);
                    if (TextSlots.GetAttachedModel(rows.Columns[0], rows.Selected) != rows.Highlight)
                        throw new InvalidOperationException("CX refused the server list selection.");
                }
                rows.Measured = true;
            }
            Vector4 metrics = ScrollDocument(rows.Columns[0], rows.Document, top, rows.Step, height);
            for (int i = 1; i < rows.Columns.Length; ++i)
            {
                DbId column = rows.Columns[i];
                ScrollDocument(column, TextObjects.Of(column)!, top, rows.Step, height);
            }
            rows.Span = rows.Rail.Begin(_scene, _controls[rows.First], sizeTime);
            return new(metrics.X, metrics.Y, metrics.Z, rows.Span);
        }

        internal void SetListRail(int list, float time, float offset, string up, string down)
        {
            RequireActive();
            if (IsScrollPopup && list == 0)
            {
                if (!_creationHelpMeasured || _requested) throw new InvalidOperationException("Missing popup scroll measurement.");
                SetDescriptionRail(time, offset, up, down);
                return;
            }
            if (UsesFeatRows) { SetFeatRail(list, time, offset, up, down); return; }
            if (IsInformation && list == 1) { RailBiography(time, offset, up, down); return; }
            if (IsChooser || UsesChoiceRows || IsPortrait) { SetChooserRail(list, time, offset, up, down); return; }
            var rows = RowsFor(list);
            if (_requested || !rows.Measured) throw new InvalidOperationException("Missing browser list layout.");
            rows.Rail.Set(time, offset, up, down);
            rows.Ready = true;
        }

        private void PlaceListRows(int x, int y)
        {
            foreach (var rows in _rowLists)
            {
                Vector4 box = ListViewport(rows);
                DbCamera.SetViewPort(rows.Camera, checked(x + (int)MathF.Round(box.X - _extent.X)),
                    checked(y + (int)MathF.Round(_extent.Y + _extent.W - box.Y - box.W)),
                    checked((int)MathF.Round(box.Z)), checked((int)MathF.Round(box.W)));
                DbCamera.SetPosition(rows.Camera, new(box.X * TextObjects.UnitPerPixel,
                    -(box.Y + box.W) * TextObjects.UnitPerPixel, 10));
                DbAnim.ComposeFor(SceneDb.CamObj[rows.Camera.Index]);
            }
        }

        private Vector4 ListRowBounds(int slot)
        {
            if (slot is 28 or 34 or 35) return ListViewport(RowsFor(slot == 28 ? 0 : slot - 33));
            if (slot is >= 29 and <= 33)
            {
                DbId label = RowsFor(0).Columns[slot - 28];
                var doc = TextObjects.Of(label)!;
                Vector3 p = SceneDb.ObjPos[label.Index];
                return new Vector4(p.X, -p.Y, doc.MaxWidth, doc.MaxHeight) / TextObjects.UnitPerPixel;
            }
            if (slot is >= 40 and < 58)
            {
                var rows = RowsFor((slot - 40) / 6);
                int index = ((slot - 40) % 6) switch { 4 => 1, 5 => 0, int n => n + 2 };
                return rows.Rail.Bounds(_controls[rows.First], index);
            }
            if (slot < 100) throw new ArgumentOutOfRangeException(nameof(slot));

            var list = RowsFor(slot >= 300 ? 1 : 0);
            int line = slot - (slot >= 300 ? 300 : 100);
            if (!list.Measured || line >= list.Count) throw new InvalidDataException("Missing browser row.");
            return TextRowBounds(list.Columns[0], line, ListViewport(list));
        }

        internal static Vector4 TextRowBounds(DbId column, int line, Vector4 box)
        {
            TextDoc text = TextObjects.Of(column)!;
            if (line < text.TopLine || line >= text.TopLine + text.VisibleLines) return default;
            float y = (-SceneDb.ObjPos[column.Index].Y + (text.MaxHeight - text.VisibleHeight) * text.AlignV
                       - text.SubLineScroll) / TextObjects.UnitPerPixel;
            for (int i = text.TopLine; i < line; ++i) y += TextSlots.GetLinePixelHeight(column, i);
            float bottom = Math.Min(box.Y + box.W, y + TextSlots.GetLinePixelHeight(column, line));
            box.Y = Math.Max(box.Y, y);
            box.W = bottom - box.Y;
            return box.W > 0 ? box : default;
        }

        private int PickListRow(int x, int y, DbId hit, int part)
        {
            for (int list = 0; list < _rowLists.Length; ++list)
            {
                var rows = _rowLists[list];
                int rail = rows.Rail.Pick(hit, part);
                if (rail >= 0) return 40 + 6 * list + (rail == 0 ? 4 : rail - 1);
                if (!rows.Clip.Contains(x, y)) continue;
                DbId label = CastPanel(rows.Scene, rows.Camera, x, y, out _, out var point);
                int column = Array.IndexOf(rows.Columns, label);
                if (column < 0) continue;
                if (list != 2 && TextSlots.MoveCaretTo(label, point) != 0)
                {
                    int line = TextSlots.GetCaretLinePos(label);
                    if ((uint)line < (uint)rows.Count) return (list == 0 ? 100 : 300) + line;
                }
                return rows.First + column;
            }
            if (!hit.IsNull)
                for (int slot = 28; slot <= 35; ++slot)
                    if (hit == _controls[slot]) return slot;
            return -1;
        }

        private void RequestListRows()
        {
            foreach (var rows in _rowLists)
            {
                if (!rows.Ready) throw new InvalidOperationException("Missing server list publication.");
                rows.Clip = default;
                bool draw = false;
                foreach (DbId column in rows.Columns)
                {
                    TextDoc text = TextObjects.Of(column)!;
                    if (TextQuads.Build(text) || text.AttachedCount > 0) draw = true;
                }
                if (!draw) continue;
                RequestGuiView(rows.Scene, rows.Camera);
                var frame = RenderSnapshot.Building;
                ref readonly var view = ref frame.Views[frame.ViewCount - 1];
                rows.Clip = new(view.X, view.Y, view.W, view.H);
            }
        }

        private object? ListRowsStats => _rowLists.Length == 0 ? null : _rowLists.Select((rows, list) =>
        {
            var metrics = DocumentMetrics(rows.Document, rows.Step, (int)MathF.Round(ListViewport(rows).W));
            DbId selection = rows.Selection;
            return new
            {
                list, scene = rows.Scene.Value, camera = rows.Camera.Value, count = rows.Count, selected = rows.Selected,
                top = metrics.Y, step = metrics.Z, total = metrics.X, viewport = metrics.W,
                span = rows.Span, rail = rows.Rail.Stats, highlight = selection.Value,
                highlightModel = selection.IsNull ? null : SceneDb.ObjModel[selection.Index]?.Name,
                retainedHighlight = rows.Highlight.Value,
                attached = rows.Clip.IsEmpty ? 0 : rows.Document.AttachedCount,
                clipped = !rows.Clip.IsEmpty,
                columns = rows.Columns.Select((column, index) =>
                {
                    TextDoc text = TextObjects.Of(column)!;
                    return new
                    {
                        slot = rows.First + index, text = column.Value, parent = SceneDb.ObjAttachTo[column.Index].Value,
                        font = TextSlots.GetFontName(column), lines = text.LineCount, first = text.TopLine,
                        visible = text.VisibleLines, vertices = text.QuadVerts
                    };
                }).ToArray()
            };
        }).ToArray();

        private void ReleaseListRows()
        {
            foreach (var rows in _rowLists)
            {
                rows.Rail.Release();
                DetachSelection(rows);
                if (SceneDb.Objects.Valid(rows.Highlight)) DestroyModelObject(rows.Highlight);
                foreach (DbId column in rows.Columns)
                    if (SceneDb.Objects.Valid(column)) TextObjects.Destroy(column);
                if (SceneDb.Cameras.Valid(rows.Camera)) DestroySceneCamera(rows.Camera);
                if (SceneDb.Scenes.Valid(rows.Scene)) DestroyScene(rows.Scene);
            }
            _rowLists = [];
        }
    }
}
