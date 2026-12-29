using System.Runtime.InteropServices;
using System.Text;

namespace CX.Alloy.Db;

internal sealed unsafe partial class SessionCatalog
{
    internal static SessionCatalog? CompilerSource =>
        Mdl.ModelCache.Source is SessionCatalog catalog && ReferenceEquals(catalog, TexRegistry.SessionSource)
            ? catalog : null;

    private delegate* unmanaged<int, nint, delegate* unmanaged<nint, byte*, int, int>, int> _names;

    // ResourceCatalog owns enumeration and precedence. Borrow its names only for
    // the synchronous CX request, with no second index or retained Godot values.
    internal List<string> ResourceNames(ushort type)
    {
        if (_thread != Environment.CurrentManagedThreadId)
            throw new InvalidOperationException("Resource enumeration outside the active session thread.");
        ObjectDisposedException.ThrowIf(_names == null, this);
        var names = new List<string>();
        var owner = GCHandle.Alloc(names);
        try
        {
            int count = _names(type, GCHandle.ToIntPtr(owner), &ReceiveName);
            if (count != names.Count)
                throw new InvalidDataException($"Cannot enumerate type {type} in the active catalog.");
            return names;
        }
        finally { owner.Free(); }
    }

    [UnmanagedCallersOnly]
    private static int ReceiveName(nint owner, byte* name, int length)
    {
        if (name == null || length <= 0) return 0;
        try
        {
            var names = (List<string>)GCHandle.FromIntPtr(owner).Target!;
            names.Add(Encoding.UTF8.GetString(name, length));
            return 1;
        }
        catch { return 0; }
    }
}
