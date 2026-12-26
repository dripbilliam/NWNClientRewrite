namespace CX.Services.Nui;

// Test assembly only. Observe the pending queue before and after GuiPass.
internal static unsafe partial class NuiModelView
{
    internal static bool HasPendingStandin(uint texture)
    {
        lock (_s.Jobs)
            return _s.Jobs.Exists(job => job.Op == TexOp.Standin && job.Tex == texture);
    }
}