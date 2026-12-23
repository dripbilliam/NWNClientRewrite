using CX.Alloy.Db;
using CX.Alloy.Seam;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    private static unsafe void SetCreatureWind(DbId root, bool enabled)
    {
        nint shell = Facade.ObjectShell(root);
        if (shell == 0 || Facade.ObjectId(shell) != root)
            throw new InvalidOperationException("No live CX shell for creature wind.");
        ((delegate* unmanaged<nint, byte, float, void>)GobSlot(shell, 56))(shell, (byte)(enabled ? 1 : 0), 2.5f);
    }
}
