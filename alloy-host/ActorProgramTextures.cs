using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed class ActorProgramTextures
{
    // Only generation-checked Gob identities survive until the next
    // presentation. CX owns acquisition and can reject a texture later,
    // or restore/release the object before the worker finishes.
    private readonly HashSet<DbId> _pending = new();
    internal IReadOnlySet<DbId> Pending => _pending;

    internal int Replace(DbId obj, string resref)
    {
        if (!SceneDb.Objects.Valid(obj)) throw new InvalidOperationException("Retired programmed texture owner.");
        if (string.IsNullOrWhiteSpace(resref) || resref.AsSpan().IndexOfAny('.', '/', '\\') >= 0)
            throw new InvalidDataException("Invalid programmed texture.");
        // CX traverses the grafts of the original Gob itself. A material
        // may reserve slot zero, so only CX can decide which parts change.
        if (DbAnim.Grafted(obj.Index)) return 0;
        using var request = WorkTrace.Begin("resource.texture.program", resource: resref, value: obj.Value);
        int count = ObjectTex.Replace(obj, null, resref);
        TexRegistry.CheckCatalogAccess();
        if (count > 0) _pending.Add(obj);
        return count;
    }

    internal static void Restore(DbId obj, string appearance, bool plt, string? itemPalette = null)
    {
        if (!SceneDb.Objects.Valid(obj)) throw new InvalidOperationException("Retired programmed texture owner.");
        if (plt && string.IsNullOrWhiteSpace(appearance))
            throw new InvalidDataException("Missing appearance palette.");
        // Restore resets to the mesh defaults. Replay the character's own
        // appearance inputs in admission order, including graft bitmaps.
        if (!DbAnim.Grafted(obj.Index))
        {
            using var restore = WorkTrace.Begin("resource.texture.restore", value: obj.Value);
            ObjectTex.Restore(obj);
        }
        if (appearance.Length != 0) LiveArea.ApplyBitmap(obj, appearance, plt);
        if (!string.IsNullOrEmpty(itemPalette)) LiveArea.ItemPaletteSlots(obj, itemPalette);
        TexRegistry.CheckCatalogAccess();
    }

    private readonly struct ProgramTextureCheck : IPartSlots
    {
        public int At(int p, int slot)
        {
            int raw = SceneDb.PartTexId[p * PartSlots.Slots + slot];
            if (raw == 0) return 0;
            var tex = new TexId((uint)raw);
            if (TexRegistry.StateOf(tex) != TexState.Resident)
                throw new InvalidDataException($"CX programmed texture '{TexRegistry.ResrefOf(tex)}' is {TexRegistry.StateOf(tex)} on part {p}.");
            return 0;
        }

        public void Done(DbId obj, int changed) { }
    }

    internal void Check()
    {
        var check = default(ProgramTextureCheck);
        foreach (var obj in _pending)
            PartSlots.ForEach(obj, 0, grafts: true, ref check);
        _pending.Clear();
    }
}
