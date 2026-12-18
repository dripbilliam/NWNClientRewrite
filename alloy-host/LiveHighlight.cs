using System.Numerics;
using System.Runtime.InteropServices;
using CX.Alloy.Db;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int Highlight(int generation, long id, int enabled, double red, double green, double blue)
    {
        try
        {
            if (enabled is not (0 or 1)) throw new ArgumentOutOfRangeException(nameof(enabled));
            CurrentArea(generation, id).Highlight((uint)id, enabled != 0, new((float)red, (float)green, (float)blue));
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }
}

internal sealed partial class LiveArea
{
    internal void Highlight(uint id, bool enabled, Vector3 colour)
    {
        if (!_props.TryGetValue(id, out var root) && _actors.TryGetValue(id, out var actor) && actor.Posed)
            root = actor.Root;
        if (!SceneDb.Objects.Valid(root) || SceneDb.ObjScene[root.Index] != Scene ||
            _unposed.Contains(root) || !float.IsFinite(colour.LengthSquared()))
            throw new InvalidOperationException($"Invalid Alloy highlight owner {id} in area {Generation}.");
        if (enabled) DbScene.AddHighlight(Scene, root, colour);
        else DbScene.RemoveHighlight(Scene, root);
    }
}
