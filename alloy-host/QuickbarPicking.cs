using CX.Alloy.Db;
using CX.Services.Quickbar;

namespace NWNAnalog.AlloyHost;

internal sealed partial class LiveArea
{
    // CPanelQuickBar uses a different model at four narrow columns and the right end.
    private static string QuickModel(int column) => column switch
    {
        1 or 5 or 6 or 10 => "qb_but66",
        11 => "qb_but67end",
        _ => "qb_but67"
    };

    private sealed class QuickControl
    {
        internal DbId Button, Key, Count;
        internal string? Caption, Uses;
        internal bool Enabled;
    }

    private static int PickQuickbar(DbId scene, DbId camera, DbId backing, QuickControl[] controls, int page, int px, int py)
    {
        var obj = CastPanel(scene, camera, px, py, out _);
        while (SceneDb.Objects.Valid(obj) && SceneDb.ObjScene[obj.Index] == scene)
        {
            if (obj == backing) return -2;
            for (int i = 0; i < controls.Length; ++i)
            {
                // CX StringGobs participate in HitTest as distinct scene objects.
                var slot = controls[i];
                if (slot.Button == obj || slot.Key == obj || slot.Count == obj)
                    return QuickbarLayout.Button(page, i);
            }
            obj = SceneDb.ObjAttachTo[obj.Index];
        }
        return -1;
    }
}