using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    internal static void AttachMaterialFeed(ExtenderLog log)
    {
        MtrFeed.Attach(log);
        if (MdlParser.MaterialHint == null || MtrDef.Bytes == null || MtrDef.Answered == null ||
            MtrDef.Reread == null || MtrDef.Warm == null || TileBuild.WarmMaterials == null)
            throw new InvalidOperationException("CX MtrFeed did not attach to the session catalog.");
    }
}
