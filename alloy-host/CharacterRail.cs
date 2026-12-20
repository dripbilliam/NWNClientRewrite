using System.Numerics;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private static Vector4 SheetBox(Vector3 lo, Vector3 hi, bool line = false)
    {
        var rect = new Vector4(lo.X, -hi.Y, hi.X - lo.X, hi.Y - lo.Y) / TextObjects.UnitPerPixel;
        if (!float.IsFinite(rect.LengthSquared()) || rect.W <= 0 || !line && rect.Z <= 0)
            throw new InvalidDataException($"Empty CX character sheet control: {rect}.");
        return rect;
    }

    // Each list owns its own CX controls. The original scrollbar uses the same
    // hooks and animation inputs on the statistics, skill and feat pages.
    private sealed class SheetRail
    {
        private DbId _bar, _up, _down;

        internal object? Stats => _bar.IsNull ? null : new
        {
            bar = _bar.Value, parent = SceneDb.ObjAttachTo[_bar.Index].Value,
            thumbPart = ScrollPart(_bar, "thumb"), up = _up.Value, down = _down.Value,
            upClip = DbAnim.CurrentAnimation(_up), downClip = DbAnim.CurrentAnimation(_down)
        };

        private float Span => SheetBox(PanelHook(_bar, "max"), PanelHook(_bar, "min"), true).W;

        internal Vector4 Bounds(DbId list, int index)
        {
            HitFeed.Sync();
            (Vector3 lo, Vector3 hi) = index switch
            {
                0 => (PanelHook(list, "scrollmax"), PanelHook(list, "scrollmin")),
                1 when !_up.IsNull && !_down.IsNull =>
                    (Vector3.Min(SceneDb.HitObjBMin[_up.Index], SceneDb.HitObjBMin[_down.Index]),
                     Vector3.Max(SceneDb.HitObjBMax[_up.Index], SceneDb.HitObjBMax[_down.Index])),
                2 when !_bar.IsNull => ThumbBounds(_bar),
                3 when !_up.IsNull => (SceneDb.HitObjBMin[_up.Index], SceneDb.HitObjBMax[_up.Index]),
                4 when !_down.IsNull => (SceneDb.HitObjBMin[_down.Index], SceneDb.HitObjBMax[_down.Index]),
                5 when !_bar.IsNull => (PanelHook(_bar, "max"), PanelHook(_bar, "min")),
                _ => throw new InvalidDataException($"Missing CX character scrollbar control {index}.")
            };
            return SheetBox(lo, hi, index is 0 or 5);
        }

        internal float Begin(DbId scene, DbId list, float time)
        {
            if (!float.IsFinite(time) || time < 0) throw new InvalidDataException("Invalid character scrollbar size.");
            try
            {
                bool admitting = _up.IsNull || _down.IsNull;
                if (_bar.IsNull) _bar = PartyControl("scrollbar_simple", scene, list, "scrollmin");
                SetScrollClip(_bar, "size", time);
                if (_up.IsNull) _up = PartyControl("pb_scrl_up", scene, _bar, "up");
                if (_down.IsNull) _down = PartyControl("pb_scrl_down", scene, _bar, "down");
                DbAnim.ComposeFor(_up);
                DbAnim.ComposeFor(_down);
                if (admitting) HitFeed.Fold();
                return Span;
            }
            catch { Release(); throw; }
        }

        internal void Set(float time, float offset, string up, string down)
        {
            if (!SceneDb.Objects.Valid(_bar) || !SceneDb.Objects.Valid(_up) || !SceneDb.Objects.Valid(_down) ||
                !float.IsFinite(offset) || offset < 0 || offset > Span ||
                up is not ("up" or "down") || down is not ("up" or "down"))
                throw new InvalidDataException("Invalid character scrollbar input.");
            SetScrollClip(_bar, "thumbsize", time);
            SetScrollClip(_up, up);
            SetScrollClip(_down, down);
            SetScrollOffset(_bar, offset);
        }

        internal int Pick(DbId hit, int part)
        {
            if (hit.IsNull) return -1;
            if (hit == _up) return 2;
            if (hit == _down) return 3;
            if (hit != _bar) return -1;
            if ((uint)part >= SceneDb.MaxParts || SceneDb.PartObj[part] != hit)
                throw new InvalidOperationException("Missing CX character scrollbar hit part.");
            return SceneDb.PartParent[part] == ScrollPart(_bar, "thumb") ? 1 : 0;
        }

        internal void Release()
        {
            if (SceneDb.Objects.Valid(_down)) DestroyModelObject(_down);
            if (SceneDb.Objects.Valid(_up)) DestroyModelObject(_up);
            if (SceneDb.Objects.Valid(_bar)) DestroyModelObject(_bar);
            _bar = _up = _down = default;
        }
    }
}
