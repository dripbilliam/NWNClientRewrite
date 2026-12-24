using System.Numerics;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class KeysPanel
    {
        private const string KeyRowModel = "ctl_opt_btn_key";
        private const int KeyHeading = 1, KeyDisabled = 2, KeyCapture = 4;

        private sealed class KeyRow
        {
            internal DbId Button, Name, Binding;
            internal int Flags;

            internal void Release()
            {
                if (SceneDb.Objects.Valid(Binding)) TextObjects.Destroy(Binding);
                if (SceneDb.Objects.Valid(Name)) TextObjects.Destroy(Name);
                if (SceneDb.Objects.Valid(Button)) DestroyModelObject(Button);
            }
        }

        private readonly List<KeyRow> _keyRows = [];
        private readonly SheetRail _keysRail = new();
        private DbId _keysRowScene, _keysRowCamera;
        private System.Drawing.Rectangle _rowClip;
        private int _keysCount, _keysHeight, _keysStep, _keysTotal, _keysTop;
        private float _keysSpan;
        private bool _keysRailReady;

        internal void OpenKeysPage(int page, int count)
        {
            // Keymap.2da exposes actions 37..108 and the client adds one heading
            // plus the 36 hotbar slots. The entire chain fits CX's attach guard.
            if (page is < 0 or > 3 || count < 0 || count > SheetRowChain)
                throw new ArgumentException("Invalid Controls page or row count.");
            ReleaseKeyRows();
            try
            {
                (_keysRowScene, _keysRowCamera) = MapScene(KeyRowModel);
                _keysPage = page;
                _keysCount = count;
                // Read the real next hook, even on a page with no bindings.
                var model = ModelCache.Acquire(KeyRowModel) ?? throw new InvalidDataException("Missing Controls row MDL.");
                try
                {
                    int next = model.Find("next");
                    if (next < 0) throw new InvalidDataException("Missing Controls next hook.");
                    _keysStep = checked((int)MathF.Round(-DbAnim.RestWorld(model, next).Translation.Y / TextObjects.UnitPerPixel));
                    if (_keysStep <= 0) throw new InvalidDataException("Invalid Controls row step.");
                }
                finally { ModelCache.Release(model); }
            }
            catch { ReleaseKeyRows(); throw; }
        }

        private static string KeysRadioPose(bool selected, bool pressed)
            => selected ? (pressed ? "checkeddown" : "checkedup") : (pressed ? "uncheckeddown" : "uncheckedup");

        private DbId MakeKeyText(DbId parent, string hook, float horizontal, float vertical)
        {
            DbId id = TextObjects.Create(_keysRowScene, 1);
            if (id.IsNull) throw new InvalidOperationException("CX refused a Controls row caption.");
            try
            {
                TextSlots.AttachToPart(id, parent, JournalAnchor(parent, hook), 1);
                if (TextSlots.SetFont(id, "fnt_galahad14") < 0) throw new InvalidDataException("Missing Controls row font.");
                TextSlots.SetAlignment(id, horizontal);
                TextSlots.SetAlignmentVertical(id, vertical);
                TextSlots.SetTextWrapping(id, false);
                DbAnim.ComposeFor(id);
                return id;
            }
            catch { TextObjects.Destroy(id); throw; }
        }

        private void AddKeyRow(int index, int flags)
        {
            var row = new KeyRow { Flags = flags };
            try
            {
                bool afterHeading = index > 0 && _keyRows[index - 1].Button.IsNull;
                int previous = index - (afterHeading ? 2 : 1);
                DbId parent = previous < 0 ? _keysList : _keyRows[previous].Button;
                string hook = previous < 0 ? "listitem" : "next";
                if ((flags & KeyHeading) != 0)
                {
                    // The hotbar heading is a caption in its own line, never a
                    // selectable binding or a fabricated key model.
                    if (afterHeading) throw new InvalidDataException("Adjacent Controls headings.");
                    row.Name = MakeKeyText(parent, hook, 0, .5f);
                    if (TextSlots.SetPositionOffset(row.Name, new(0, .5f * _keysStep * TextObjects.UnitPerPixel, 0)) == 0)
                        throw new InvalidOperationException("Missing hotbar heading anchor.");
                    DbAnim.ComposeFor(row.Name);
                }
                else
                {
                    row.Button = PartyControl(KeyRowModel, _keysRowScene);
                    ObjectSlots.AttachAt(row.Button, Facade.ObjectShell(row.Button), parent, JournalAnchor(parent, hook),
                        SceneDb.AttachTranslate);
                    // A model attached through ObjectSlots does not initialize the
                    // translate offset. Supply it even on ordinary rows, since a
                    // reused slot can previously have held a positioned label.
                    var offset = afterHeading ? new Vector3(0, -_keysStep * TextObjects.UnitPerPixel, 0) : Vector3.Zero;
                    if (TextSlots.SetPositionOffset(row.Button, offset) == 0)
                        throw new InvalidOperationException("CX refused the Controls row offset.");
                    // The first row inherits its list's scene when attached.
                    // Its camera must clip only the row chain, leaving the rail fixed.
                    if (parent == _keysList)
                        ObjectSlots.JoinScene(row.Button, Facade.ObjectShell(row.Button), _keysRowScene,
                            SceneDb.SceneFacade[_keysRowScene.Index]);
                    DbAnim.ComposeFor(row.Button);
                    SetScrollClip(row.Button, "uncheckedup");
                    row.Name = MakeKeyText(row.Button, "text", 0, .5f);
                    row.Binding = MakeKeyText(row.Button, "label", 1, 1);
                }
                _keyRows.Add(row);
            }
            catch { row.Release(); throw; }
        }

        internal void SetKeysRow(int index, int flags, string name, string binding)
        {
            bool heading = (flags & KeyHeading) != 0;
            if (_keysPage < 0 || (uint)index >= _keysCount || index > _keyRows.Count || (flags & ~7) != 0 ||
                string.IsNullOrWhiteSpace(name) || (heading && binding.Length != 0))
                throw new InvalidDataException($"Invalid Controls row {index}.");
            if (index == _keyRows.Count) AddKeyRow(index, flags);
            KeyRow row = _keyRows[index];
            if (heading != row.Button.IsNull) throw new InvalidOperationException("Controls row kind changed on the same page.");
            if (!heading)
            {
                // The right/bottom caption has an unbounded, single hook.
                // Let StringGob align it and measure the space left for the action.
                SetStoreText(row.Binding, binding, false);
                float width = PanelHook(row.Button, "label").X - PanelHook(row.Button, "text").X -
                    (TextSlots.GetLinePixelWidth(row.Binding, 0) + 8) * TextObjects.UnitPerPixel;
                if (!(width > 0)) throw new InvalidDataException("Controls binding occupies the entire action field.");
                TextSlots.SetMaxWidth(row.Name, width);
            }
            SetStoreText(row.Name, name, false);
            TextSlots.RefreshDisplay(row.Name);
            bool capturing = (flags & KeyCapture) != 0;
            Vector3 tint = (flags & KeyDisabled) != 0 ? new(.6f) : Vector3.One;
            Vector3 action = capturing ? new(.8f, .1f, .1f) : tint;
            TextSlots.SetColorDefault(row.Name, action.X, action.Y, action.Z, 1);
            if (!heading) TextSlots.SetColorDefault(row.Binding, tint.X, tint.Y, tint.Z, 1);
            row.Flags = flags;
        }

        private void RequireKeyRows()
        {
            if (_keysPage < 0 || _keyRows.Count != _keysCount ||
                !SceneDb.Scenes.Valid(_keysRowScene) || !SceneDb.Cameras.Valid(_keysRowCamera) ||
                SceneDb.CamScene[_keysRowCamera.Index] != _keysRowScene)
                throw new InvalidOperationException("Incomplete Controls list.");
            DbId parent = _keysList;
            foreach (KeyRow row in _keyRows)
            {
                if (row.Button.IsNull) Attached(row.Name, parent);
                else
                {
                    Attached(row.Button, parent);
                    Attached(row.Name, row.Button);
                    Attached(row.Binding, row.Button);
                    parent = row.Button;
                }
            }
            void Attached(DbId id, DbId target)
            {
                if (!SceneDb.Objects.Valid(id) || SceneDb.ObjScene[id.Index] != _keysRowScene ||
                    SceneDb.ObjAttachTo[id.Index] != target)
                    throw new InvalidOperationException("Detached Controls row.");
            }
        }

        private Vector4 PlaceKeyRows(int x, int y, int top, int selected, int pressed, float sizeTime)
        {
            for (int i = 0; i < _keyRows.Count; ++i)
            {
                KeyRow row = _keyRows[i];
                if (row.Button.IsNull) continue;
                string clip = (row.Flags & KeyDisabled) != 0 ? "disabled" : KeysRadioPose(selected == 32 + i, pressed == 32 + i);
                if (DbAnim.CurrentAnimation(row.Button) != clip) SetScrollClip(row.Button, clip);
            }
            const float unit = TextObjects.UnitPerPixel;
            Vector4 box = KeysBounds(11);
            Vector3 bottom = PanelHook(_keysList, "bottom");
            _keysHeight = checked((int)MathF.Round(box.W));
            if (_keysHeight <= 0 || !(box.Z > 0)) throw new InvalidDataException("Empty Controls row viewport.");
            int left = checked(x + (int)MathF.Round(box.X));
            int lower = checked(y + (int)_keysExtent.W - (int)MathF.Round(box.Y + box.W));
            DbCamera.SetViewPort(_keysRowCamera, left, lower, (int)MathF.Round(box.Z), _keysHeight);
            int inset = checked((int)MathF.Round((PanelHook(_keysList, "top").Y - PanelHook(_keysList, "listitem").Y) / unit));
            _keysTotal = Math.Max(_keysHeight, checked(inset + _keysStep * _keyRows.Count));
            _keysTop = Math.Clamp(top, 0, _keysTotal - _keysHeight);
            DbCamera.SetPosition(_keysRowCamera, new(bottom.X, bottom.Y - _keysTop * unit, 10));
            DbAnim.ComposeFor(SceneDb.CamObj[_keysRowCamera.Index]);
            _keysSpan = _keysRail.Begin(_keysScene, _keysList, sizeTime);
            return new(_keysTotal, _keysTop, _keysStep, _keysSpan);
        }

        internal void SetKeysRail(float time, float offset, string up, string down)
        {
            if (!_keysPlaced) throw new InvalidOperationException("Controls rail has no live window.");
            _keysRail.Set(time, offset, up, down);
            _keysRailReady = true;
        }

        private Vector4 KeyRowBounds(int index)
        {
            if ((uint)index >= _keyRows.Count || !_keysPlaced)
                throw new InvalidDataException($"Missing Controls row {index}.");
            KeyRow row = _keyRows[index];
            Vector4 rect;
            if (row.Button.IsNull)
            {
                Vector3 at = SceneDb.ObjPos[row.Name.Index];
                rect = new Vector4(at.X / TextObjects.UnitPerPixel, -at.Y / TextObjects.UnitPerPixel - _keysStep * .5f,
                                   TextSlots.GetLinePixelWidth(row.Name, 0), _keysStep);
            }
            else rect = SheetBox(SceneDb.HitObjBMin[row.Button.Index], SceneDb.HitObjBMax[row.Button.Index]);
            rect.Y -= _keysTop;
            return rect;
        }

        // CX Tooltip.Hover compares keys by reference. The row survives caption
        // updates and pointer motion, but never belongs to a second page.
        internal object? KeyRowIdentity(int slot) =>
            slot >= 32 && slot - 32 < _keyRows.Count ? _keyRows[slot - 32] : null;

        private int PickKeyRow(int x, int y)
        {
            // Use CX's submitted clip. A valid camera ray alone can extend
            // above the list into the tabs at non-unit window scales.
            if (!_rowClip.Contains(x, y)) return -1;
            DbId obj = CastPanel(_keysRowScene, _keysRowCamera, x, y, out _);
            if (obj.IsNull) return -1;
            for (int i = 0; i < _keyRows.Count; ++i)
            {
                var row = _keyRows[i];
                if (obj == row.Button || obj == row.Name || obj == row.Binding) return 32 + i;
            }
            throw new InvalidOperationException($"Unowned Controls row hit {obj}.");
        }

        private object KeyRowStats(KeyRow row, int index)
        {
            var name = TextObjects.Of(row.Name)!;
            var binding = row.Binding.IsNull ? null : TextObjects.Of(row.Binding);
            DbId control = row.Button.IsNull ? row.Name : row.Button;
            return new
            {
                index, slot = index + 32, flags = row.Flags, button = row.Button.Value,
                parent = SceneDb.ObjAttachTo[control.Index].Value, model = SceneDb.ObjModel[control.Index]?.Name,
                clip = row.Button.IsNull ? "" : DbAnim.CurrentAnimation(row.Button), recipe = KeysRecipe(row.Button),
                name = PanelTextString(EditSelect.Joined(name)), nameText = row.Name.Value, nameVertices = name.QuadVerts,
                binding = binding == null ? "" : PanelTextString(EditSelect.Joined(binding)),
                bindingText = row.Binding.Value, bindingVertices = binding?.QuadVerts ?? 0
            };
        }

        private void ReleaseKeyRows()
        {
            _clearHint();
            _keysPlaced = _keysRailReady = _keysRequested = false;
            _keysRail.Release();
            for (int i = _keyRows.Count - 1; i >= 0; --i) _keyRows[i].Release();
            _keyRows.Clear();
            if (SceneDb.Cameras.Valid(_keysRowCamera)) DestroySceneCamera(_keysRowCamera);
            if (SceneDb.Scenes.Valid(_keysRowScene)) DestroyScene(_keysRowScene);
            _keysRowScene = _keysRowCamera = default;
            _rowClip = default;
            _keysHeight = _keysTop = _keysTotal = _keysStep = _keysCount = _keysPresents = 0;
            _keysPage = -1;
            _keysIssued = null;
            _keysSpan = 0;
        }
    }
}
