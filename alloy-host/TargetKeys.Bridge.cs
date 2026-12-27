#if NWNANALOG_STANDALONE
using CX.Framework;

namespace CX.Services.Camera;

public sealed unsafe partial class TabTargetService
{
    // The key callbacks belong to one area. A later window can use identical
    // delegates without granting a stale owner permission to release it.
    private static KeyNames.WindowKeys? _targetKeys;

    internal static void BindWindowKeys(KeyNames.WindowKeys keys)
    {
        ArgumentNullException.ThrowIfNull(keys);
        if (_targetKeys != null) throw new InvalidOperationException("CX target keys already bound.");
        _targetKeys = keys;
        try { KeysChanged(); }
        catch
        {
            ReleaseWindowKeys(keys);
            throw;
        }
    }

    internal static void ReleaseWindowKeys(KeyNames.WindowKeys keys)
    {
        if (_targetKeys == null) return;
        if (!ReferenceEquals(_targetKeys, keys)) throw new InvalidOperationException("Stale CX target keys.");
        _targetKeys = null;
        KeysChanged();
    }
}
#endif