#if NWNANALOG_STANDALONE
using CX.Framework;
using System.Runtime.InteropServices;

namespace CX.Services.Inventory
{
    internal sealed partial class InventoryInput
    {
        // Null until the first container disclosure. Invalid is an explicit empty view.
        internal uint? ContainerId { get; set; }
        internal bool ContainerMode => ContainerId is uint id && id != InventoryModel.Invalid;

        internal bool CanWarmup() =>
            HasPlayerRepository && ContainerId.HasValue && _control is { } facts &&
            RustHost.InventoryCanWarmup(Repository, PlayerId, ContainerMode, Status != null,
                facts.Associate, facts.AllInteract);
    }
}

namespace CX.Framework
{
    public static unsafe partial class RustHost
    {
        [DllImport(Lib, CallingConvention = CallingConvention.Cdecl)]
        private static extern int cxrs_inv_repository_can_warmup(InventoryRepository view, uint owner,
            uint player, byte container, byte message, int associate, int allInteract);

        internal static bool InventoryCanWarmup(InventoryRepository view, uint player, bool container,
            bool message, int associate, int allInteract) =>
            cxrs_inv_repository_can_warmup(view, view.Owner, player, (byte)(container ? 1 : 0),
                (byte)(message ? 1 : 0), associate, allInteract) switch
            {
                1 => true,
                0 => false,
                _ => throw new InvalidDataException("CX rejected inventory warm-up inputs.")
            };
    }
}
#endif