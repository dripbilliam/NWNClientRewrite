#if NWNANALOG_STANDALONE
namespace CX.Alloy;

// EnrolDb tracks accepted walkmesh parts separately from border visual meshes.
// Read the same counter for isolated submissions and the live area receipt.
internal static unsafe partial class GrassField
{
    internal static int WalkmeshRegistrations => _bg.AabbEnrolled;
}
#endif
