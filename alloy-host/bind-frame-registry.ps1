# Exceptions must not unwind through Rust. Keep the first failure on the
# current thread until FrameRun returns, restoring any enclosing walk first.
Write-CxResourceBinding '../Framework/FrameRegistry.cs' 'CB5089AFA24FF5559AEA94300BFBAE17B1DC04B825730F9F49685A9385D4F2DE' ([ordered]@{
    'private static Action[]? _activeCallbacks;' = 'private static Action[]? _activeCallbacks;

    [ThreadStatic]
    private static Exception? _callbackFailure;'
    'private static void DispatchManaged(nuint slot) => _activeCallbacks![(int)slot]();' = 'private static void DispatchManaged(nuint slot)
    {
        if (_callbackFailure != null) return;
        try { _activeCallbacks![(int)slot](); }
        catch (Exception error) { _callbackFailure = error; }
    }'
    '_activeCallbacks = _managedArr;' = 'Exception? previousFailure = _callbackFailure;
        Exception? failure;
        _activeCallbacks = _managedArr;
        _callbackFailure = null;'
    '_activeCallbacks = prev;
        }' = 'failure = _callbackFailure;
            _callbackFailure = previousFailure;
            _activeCallbacks = prev;
        }
        if (failure != null) System.Runtime.ExceptionServices.ExceptionDispatchInfo.Throw(failure);'
})
