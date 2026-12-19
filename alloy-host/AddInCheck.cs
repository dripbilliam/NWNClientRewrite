using System.Runtime.InteropServices;
using CX.Alloy.Db;
using CX.Alloy.Mdl;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    // Observe the live Gob's answer against a specific installed model's own
    // animation. A lookup through that model's supers would mask a wrong owner.
    [UnmanagedCallersOnly]
    public static int CheckAddIn(int generation, long id, int index, byte* source, byte* clip, int playing)
    {
        try
        {
            var area = CurrentArea(generation, id);
            if (_ui != 0 || _vk!.Presents != 0)
                throw new InvalidOperationException("Add-in checks require an offscreen area before any presentation.");
            if (playing is < -1 or > 2) throw new ArgumentOutOfRangeException(nameof(playing));

            // FindModel only searches resident entries. Never acquire or load
            // a model to prove that the object held (or released) it.
            string expected = Text(source);
            if (playing == 2)
            {
                if (string.IsNullOrWhiteSpace(expected)) throw new ArgumentException("Expected a retired model name.");
                var retired = ModelCache.FindModel(expected);
                if (retired == null) return 0; // CX already evicted the idle entry.
                int refs = ModelCache.RefsOf(retired);
                if (refs != 0)
                    throw new InvalidOperationException($"Retired add-in '{expected}' still has {refs} references.");
                return 0;
            }

            DbId obj = area.AnimationOwner((uint)id, index);
            string name = Text(clip);
            if (string.IsNullOrWhiteSpace(name)) throw new ArgumentException("Expected an animation name.");
            nint token = DbAnim.GetAnimation(obj, name, out float time, out float length);
            string detail = $"Object {id} model {index}, '{name}': run={token != 0}, time={time}, length={length}";
            if (playing == 1 && name == "plparrys")
            {
                if (SceneDb.ObjFacade[obj.Index] == 0 || area.ActorEventOwners == 0 || area.ActorEventDeliveries == 0)
                    throw new InvalidOperationException("Active CX add-in did not reach an actor listener.");
                _log!.Info($"Add-in callback owner={id}/{index}, listeners={area.ActorEventOwners}, delivered={area.ActorEventDeliveries}. {DbAnim.EventPeriod()}");
            }
            if (playing == -1)
            {
                if (token != 0 || time != -1f || length != -1f)
                    throw new InvalidOperationException($"{detail}, expected an unresolved name.");
                return 0;
            }

            var model = ModelCache.FindModel(expected);
            if (model == null || ModelCache.RefsOf(model) <= 0)
                throw new InvalidOperationException($"{detail}, expected a live reference to '{expected}'.");
            var authored = Array.Find(model.Anims, a => string.Equals(a.Name, name, StringComparison.OrdinalIgnoreCase))
                ?? throw new InvalidOperationException($"{detail}, '{expected}' does not own that clip.");
            if (length != authored.Length || (playing == 0 ? token != 0 || time != -1f : token == 0))
                throw new InvalidOperationException(
                    $"{detail}, expected '{expected}' length={authored.Length}, playing={playing}.");
            if (playing == 0) return 0;

            // GetAnimation answers the first matching run. An older fading
            // copy of the same name must not satisfy the identity check.
            for (int i = 0; i < DbAnim.RunCount(obj); ++i)
            {
                int slot = DbAnim.RunSlot(obj, i);
                var actual = DbAnim.RunAnim(slot);
                if (!string.Equals(actual?.Name, name, StringComparison.OrdinalIgnoreCase)) continue;
                if (!ReferenceEquals(actual, authored) || DbAnim.RunTime(slot) != time)
                    throw new InvalidOperationException($"{detail}, queue entry {i} is not the '{expected}' run.");
                return 0;
            }
            throw new InvalidOperationException($"{detail}, no matching CX run for '{expected}'.");
        }
        catch (Exception error) { return Fail(error); }
    }
}
