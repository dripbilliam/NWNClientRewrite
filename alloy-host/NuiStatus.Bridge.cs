#if NWNANALOG_STANDALONE
using System.Reflection;
using CX.Services.Nui;
using CX.Ui;

namespace NWNAnalog.AlloyHost;

// The command and its status slot live with the process-wide knob group.
// Bind the original report without installing the executable's NUI hooks.
internal static class NuiStatus
{
    internal static void Register()
    {
        UiCategory.Declare();
        var method = typeof(NuiService).GetMethod("Status",
            BindingFlags.Static | BindingFlags.NonPublic | BindingFlags.DeclaredOnly, Type.EmptyTypes);
        if (method == null || method.ReturnType != typeof(string))
            throw new MissingMethodException(typeof(NuiService).FullName, "Status");
        if (NuiKnobs.G.Status != null && NuiKnobs.G.Status.Method != method)
            throw new InvalidOperationException("Conflicting NUI status owner.");
        NuiKnobs.G.Status ??= method.CreateDelegate<Func<string>>();
    }
}
#endif
