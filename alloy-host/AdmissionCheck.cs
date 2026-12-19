using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Framework;
using CX.Graphics.Rhi;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int CheckAdmission(long id, int step)
    {
        try
        {
            RequireOwner();
            if (_ui != 0 || _window != null || _area is not { Ready: true, Count: 2 } area)
                throw new InvalidOperationException("Expected an offscreen admission check.");
            area.CheckAdmission(_vk!, _log!, checked((uint)id), step);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    // Observe the object the live presenter published. Never construct, move
    // or release the subject here. The database owns the record and its slot.
    private DbId _observedProp;
    private int _observedSlot, _observedEnrollment;

    internal void CheckAdmission(VkBackend vk, ExtenderLog log, uint id, int step)
    {
        static void Require(bool ok, string why)
        {
            if (!ok) throw new InvalidDataException("Alloy scene admission failed. " + why);
        }
        Require(step is >= 0 and <= 3, "step");
        if (step == 0)
        {
            SetLighting(0, false, false, new(.65f), new(.35f), Vector3.UnitZ, new(1, 1, 2));
            SetFog(Vector3.Zero, 0, 40, 60, .5f, 80);
            SceneDb.SceneFocus[Scene.Index] = new(10, 5, 0);
            PresentTarget.Ensure(640, 360);
        }
        bool live = _props.TryGetValue(id, out var root);
        Require(live == (step != 3) && PropCount == (live ? 1 : 0), $"step {step}, live={live}");
        var dirty = live ? SceneDb.Objects.DirtyAt(root.Index) : default;
        if (step == 0)
        {
            Require(SceneDb.Objects.Valid(root) && SceneDb.ObjModel[root.Index]?.Name == "auditfar" &&
                (dirty & Dirty.Created) != 0, $"new record {root.Value} {dirty}");
            _observedProp = root;
        }
        else if (step < 3)
        {
            Require(root == _observedProp && (dirty & (Dirty.Created | Dirty.Tree)) == 0 &&
                ((dirty & Dirty.Xform) != 0) == (step == 2), $"replaced or incorrectly marked {dirty}");
        }
        else Require(!SceneDb.Objects.Valid(_observedProp), "removed object still valid");

        PrepareProps();
        Animate(.05f);
        var pixels = TilePixelCheck.ReadFrame(this, vk, new(10, 5, 18), Quaternion.Identity, 40);
        int x = step == 3 ? -1 : step == 2 ? 15 : 5;
        if (live)
        {
            int p = DbAnim.PartByName(root, "floor");
            Require(p >= 0 && SceneDb.PartObj[p] == root && ResidentPropParts() == 1, "missing mesh");
            int slot = SceneDb.PartSlot[p];
            Require(AlloyRenderer.DbSlot(slot) && SceneDb.PartWorld[p].Translation == new Vector3(x, 3, 2),
                $"step {step}, slot {slot}, world {SceneDb.PartWorld[p].Translation}");
            if (step == 0)
            {
                _observedSlot = slot;
                _observedEnrollment = AlloyRenderer.SlotEnrollGen(slot);
            }
            else Require(slot == _observedSlot && AlloyRenderer.SlotEnrollGen(slot) == _observedEnrollment &&
                DbFeed.LastSeated == 0 && DbFeed.LastRewritten == (step == 2 ? 1 : 0),
                $"step {step}, slot {slot}, new {DbFeed.LastSeated}, rewritten {DbFeed.LastRewritten}");
        }
        else Require(!AlloyRenderer.DbSlot(_observedSlot) || AlloyRenderer.SlotEnrollGen(_observedSlot) != _observedEnrollment,
            "old slot still enrolled");
        foreach (int sample in new[] { 5, 15 })
        {
            int mid = 320 + (int)Math.Round((sample - 10) * 30.91), blue = 0;
            for (int row = 232; row < 252; ++row)
            for (int col = mid - 10; col < mid + 10; ++col)
            {
                int b = (row * 640 + col) * 4;
                if (pixels[b] > Math.Max(pixels[b+1], pixels[b+2]) + 45) ++blue;
            }
            log.Info($"Admission {step} id={id} obj={_observedProp.Value} slot={_observedSlot} enrollment={_observedEnrollment} dirty={dirty} rewrites={DbFeed.LastRewritten} x={sample} blue={blue}/400");
            Require(sample == x ? blue >= 380 : blue < 20, $"step {step} sample {sample} blue {blue}");
        }
        File.WriteAllBytes(Path.Combine(Path.GetDirectoryName(typeof(LiveArea).Assembly.Location)!,
            "host-data", $"admission-{step}.bgra"), pixels);
    }
}
