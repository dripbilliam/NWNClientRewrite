using System.Runtime.InteropServices;
using CX.Alloy;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [UnmanagedCallersOnly]
    public static int ParticleOptions(int generation, int enabled, int shadows)
    {
        try
        {
            RequireOwner();
            if (_area == null || generation != _area.Generation)
                throw new InvalidOperationException("Particle preferences target an inactive area.");
            ApplyParticleOptions(enabled, shadows);
            return 0;
        }
        catch (Exception error) { return Fail(error); }
    }

    internal static void ApplyParticleOptions(int enabled, int shadows)
    {
        if (enabled is not (0 or 1) || shadows is < -1 or > 1)
            throw new ArgumentException("Invalid particle preference.");
        // Only edit the player's preference. CX owns server holds and simulation.
        if (Particles.Enabled.Own != (enabled != 0)) Particles.Enabled.Set(enabled != 0);
        if (shadows >= 0 && Particles.Shadows.Own != (shadows != 0)) Particles.Shadows.Set(shadows != 0);
    }
}
