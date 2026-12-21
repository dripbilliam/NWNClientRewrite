using System.Numerics;
using CX.Alloy.Db;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    internal sealed partial class BrowserPanel
    {
        private const int Feats = 25, FeatRemaining = 5, FeatAvailable = 7, FeatKnown = 9, FeatHeader = 10;
        // A list index can span the full feat WORD domain.
        private const int FeatStride = 100_000;
        private const string FeatRowModel = "ctl_cg_btn_feat";
        private static readonly string?[] FeatTags =
        [
            "OkButton", "CancelButton", "RecommendButton", "ResetButton", "Title", "RemainLabel",
            "TGuiLabel", "AvailBox", null, "KnownBox", null, null
        ];
        private bool UsesFeatRows => Role is Feats or Spells;

        private sealed class FeatList(int side)
        {
            internal readonly List<ChooserRow> Rows = new();
            internal readonly SheetRail Rail = new();
            internal readonly int First = (1 + 3 * side) * FeatStride;
            internal readonly int Thumb = 40 + 10 * side;
            internal DbId Box, Scene, Camera;
            internal string Font = "";
            internal int Count = -1, Selected = -1, Top, Step;
            internal bool Measured, Ready;
            internal System.Drawing.Rectangle Clip;

            internal void Clear()
            {
                Ready = Measured = false;
                Clip = default;
                for (int i = Rows.Count - 1; i >= 0; --i) Rows[i].Release();
                Rows.Clear();
                Top = 0;
                Count = Selected = -1;
            }

            internal void Release()
            {
                Clear();
                Rail.Release();
                if (SceneDb.Cameras.Valid(Camera)) DestroySceneCamera(Camera);
                if (SceneDb.Scenes.Valid(Scene)) DestroyScene(Scene);
            }

            internal object Stats => new
            {
                list = Box.Value, model = SceneDb.ObjModel[Box.Index]?.Name, scene = Scene.Value, camera = Camera.Value,
                count = Count, selected = Selected, top = Top, step = Step, total = Rows.Count * Step,
                viewport = MathF.Round(ChooserViewport(Box).W), clipped = !Clip.IsEmpty, rail = Rail.Stats,
                rows = Rows.Select(ChoiceRowStats).ToArray()
            };
        }

        private readonly FeatList[] _feats;

        private void CreateFeatList(int slot, GffStruct source)
        {
            int side = slot == FeatAvailable ? 0 : 1;
            var list = _feats[side];
            if (source.Get("Obj_Caption")?.Struct is not { } caption)
                throw new InvalidDataException("Missing character creation list caption.");
            list.Box = _controls[slot];
            list.Font = JournalName(caption, "AurString_Font");
            if (IsSpells) CreateSpellListControls(side, source, list.Box);
            else
            {
                if (!JournalChildren(source).TryGetValue(side == 0 ? "AvailTitle" : "KnownTitle", out var title) ||
                    title.Get("Obj_Type")?.Integer != 5 ||
                    !JournalName(source, "Obj_Tag").Equals(JournalName(title, "Obj_Parent"), StringComparison.OrdinalIgnoreCase))
                    throw new InvalidDataException("Invalid CG_FEATS list caption.");
                CreateText(FeatHeader + side, title, list.Box);
            }
            (list.Scene, list.Camera) = MapScene(FeatRowModel);
            _ = JournalAnchor(list.Box, "listitem");
            _ = ChooserViewport(list.Box);
            list.Step = ChooserRowStep(FeatRowModel);
        }

        private FeatList RequireFeatList(int side, bool complete = true)
        {
            if (!UsesFeatRows || (uint)side >= _feats.Length) throw new ArgumentOutOfRangeException(nameof(side));
            FeatList list = _feats[side];
            if (!SceneDb.Scenes.Valid(list.Scene) || !SceneDb.Cameras.Valid(list.Camera) ||
                SceneDb.CamScene[list.Camera.Index] != list.Scene || !SceneDb.Objects.Valid(list.Box) ||
                complete && list.Count != list.Rows.Count)
                throw new InvalidOperationException("Stale or incomplete CG_FEATS list.");
            return list;
        }

        private void BeginFeatList(int side, int count, int selected)
        {
            var list = RequireFeatList(side, false);
            if (_requested || count < 0 || count > ushort.MaxValue || selected < -1 || selected >= count)
                throw new InvalidDataException("Invalid feat list publication.");
            list.Clear();
            list.Count = count;
            list.Selected = selected;
            _presents = _issued = 0;
        }

        private void AddFeatRow(int side, int index, int flags, string name, string icon)
        {
            var list = RequireFeatList(side, false);
            if (_requested || index != list.Rows.Count || index >= list.Count || flags is not (0 or 1))
                throw new InvalidDataException("Invalid feat row.");
            AddChooserControl(FeatRowModel, list.Box, list.Scene, list.Rows, SheetRowChain,
                flags == 1, name, "", "", icon, list);
        }

        private void AttachFeatControls(ChooserRow row, FeatList list)
        {
            row.Arrow = PartyControl(list == _feats[0] ? "ctl_cg_btn_right" : "ctl_cg_btn_left",
                list.Scene, row.Button, "addremovebutton");
            SetScrollClip(row.Arrow, "up");
            AttachRowHelp(row, list.Scene);
        }

        private static void AttachRowHelp(ChooserRow row, DbId scene)
        {
            row.Info = PartyControl("ctl_cg_btn_help", scene, row.Button, "helpbutton");
            SetScrollClip(row.Info, "up");
            ShowNoteObject(row.Info, false);
        }

        private static void PoseRowHelp(ChooserRow row, bool visible, bool held)
        {
            ShowNoteObject(row.Info, visible);
            SetArrowPose(row.Info, held);
        }

        private static void PoseFeatControls(ChooserRow row, int slot, int pressed, int hover, bool busy)
        {
            int arrow = slot + FeatStride, info = arrow + FeatStride;
            PoseRowHelp(row, !busy && (hover == slot || hover == arrow || hover == info), !busy && pressed == info);
            SetArrowPose(row.Arrow, !busy && row.Enabled && pressed == arrow);
        }

        private Vector4 FeatWindow(int side, int top, float sizeTime)
        {
            var list = RequireFeatList(side);
            if (_requested || top < 0) throw new InvalidDataException("Invalid feat list scroll.");
            list.Measured = list.Ready = false;
            var range = ScrollChooserList(list.Box, list.Camera, list.Rail, list.Count, list.Step, top, sizeTime, out list.Top);
            list.Measured = true;
            return range;
        }

        private void SetFeatRail(int side, float time, float offset, string up, string down)
        {
            var list = RequireFeatList(side);
            if (_requested || !list.Measured) throw new InvalidOperationException("Missing feat list scroll measurement.");
            list.Rail.Set(time, offset, up, down);
            list.Ready = true;
        }

        private void PlaceFeatLists(int x, int y, int pressed, int hover, int available, int known, bool busy)
        {
            for (int i = 0; i < _feats.Length; ++i)
            {
                var list = RequireFeatList(i);
                int selected = i == 0 ? available : known;
                if (selected < -1 || selected >= list.Count) throw new InvalidDataException("Invalid feat selection.");
                list.Selected = selected;
                PositionChooserCamera(list.Camera, ChooserViewport(list.Box), x, y, true);
                PoseChooserRows(list.Rows, list.Box, list.Scene, SheetRowChain, selected, pressed, hover, busy, list.First);
            }
        }

        private void RequestFeatLists()
        {
            for (int i = 0; i < _feats.Length; ++i)
            {
                var list = RequireFeatList(i);
                if (!list.Ready) throw new InvalidOperationException("Missing feat list placement.");
                list.Clip = list.Count == 0 ? default : SubmitChooserView(list.Scene, list.Camera);
            }
        }

        private bool IsFeatSlot(int slot)
        {
            int block = slot / FeatStride - 1;
            return (uint)block < 6 && slot % FeatStride < _feats[block / 3].Rows.Count;
        }

        private Vector4 FeatBounds(int slot)
        {
            foreach (var list in _feats)
            {
                if (slot == (list == _feats[0] ? 28 : 29)) return ChooserViewport(list.Box);
                int rail = slot - list.Thumb;
                if ((uint)rail < 6)
                    return list.Rail.Bounds(list.Box, rail switch { 4 => 1, 5 => 0, _ => rail + 2 });
                int relative = slot - list.First;
                if ((uint)relative >= 3 * FeatStride || !IsFeatSlot(slot) || !list.Measured) continue;
                var row = list.Rows[relative % FeatStride];
                DbId obj = (relative / FeatStride) switch { 1 => row.Arrow, 2 => row.Info, _ => row.Button };
                return ChooserControlBounds(obj, list.Top, ChooserViewport(list.Box));
            }
            throw new ArgumentOutOfRangeException(nameof(slot));
        }

        private int PickFeatLists(int x, int y, DbId hit, int part)
        {
            for (int side = 0; side < _feats.Length; ++side)
            {
                var list = RequireFeatList(side);
                int rail = list.Rail.Pick(hit, part);
                if (rail >= 0) return list.Thumb + (rail == 0 ? 4 : rail - 1);
                if (list.Clip.Contains(x, y))
                {
                    DbId rowHit = CastPanel(list.Scene, list.Camera, x, y, out _);
                    if (!rowHit.IsNull)
                    {
                        for (int i = 0; i < list.Rows.Count; ++i)
                        {
                            var row = list.Rows[i];
                            int slot = list.First + i;
                            if (rowHit == row.Arrow) return slot + FeatStride;
                            if (rowHit == row.Info) return slot + 2 * FeatStride;
                            if (rowHit == row.Button || rowHit == row.Name || rowHit == row.Image) return slot;
                        }
                        throw new InvalidOperationException("Unowned CG_FEATS row hit.");
                    }
                }
                if (hit == list.Box) return 28 + side;
            }
            return -1;
        }

        private object FeatStats() => new
        {
            remaining = ReadNumber(_labels[FeatRemaining]), available = _feats[0].Stats, known = _feats[1].Stats
        };
    }
}
