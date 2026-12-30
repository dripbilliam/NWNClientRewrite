#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Framework;

namespace CX.Alloy;

// The standalone process has no NWN executable exports. Scope the actual
// library addresses to CX's NWSync reader, using CX's generated ABI types.
// Each worker keeps its own SQLite handles and Zstd context, so the module
// must remain loaded for the lifetime of the process.
internal static unsafe partial class NwSyncReader
{
    private static class EngineFn
    {
        internal static ResManMallocFn ResManMalloc => global::CX.Engine.EngineFn.ResManMalloc;

        private static readonly nint Library = NativeLibrary.Load(Path.Combine(
            Path.GetDirectoryName(typeof(NwSyncReader).Assembly.Location)!, "nwnsync_store.dll"));

        private static nint Export(string symbol) => NativeLibrary.GetExport(Library, symbol);

        internal static readonly Sqlite3OpenV2Fn Sqlite3OpenV2 = (Sqlite3OpenV2Fn)Export(SymbolMap.Sqlite3OpenV2);
        internal static readonly Sqlite3CloseV2Fn Sqlite3CloseV2 = (Sqlite3CloseV2Fn)Export(SymbolMap.Sqlite3CloseV2);
        internal static readonly Sqlite3PrepareV2Fn Sqlite3PrepareV2 = (Sqlite3PrepareV2Fn)Export(SymbolMap.Sqlite3PrepareV2);
        internal static readonly Sqlite3ExecFn Sqlite3Exec = (Sqlite3ExecFn)Export(SymbolMap.Sqlite3Exec);
        internal static readonly Sqlite3BusyTimeoutFn Sqlite3BusyTimeout = (Sqlite3BusyTimeoutFn)Export(SymbolMap.Sqlite3BusyTimeout);
        internal static readonly Sqlite3BindTextFn Sqlite3BindText = (Sqlite3BindTextFn)Export(SymbolMap.Sqlite3BindText);
        internal static readonly Sqlite3BindIntFn Sqlite3BindInt = (Sqlite3BindIntFn)Export(SymbolMap.Sqlite3BindInt);
        internal static readonly Sqlite3StepFn Sqlite3Step = (Sqlite3StepFn)Export(SymbolMap.Sqlite3Step);
        internal static readonly Sqlite3ResetFn Sqlite3Reset = (Sqlite3ResetFn)Export(SymbolMap.Sqlite3Reset);
        internal static readonly Sqlite3FinalizeFn Sqlite3Finalize = (Sqlite3FinalizeFn)Export(SymbolMap.Sqlite3Finalize);
        internal static readonly Sqlite3ColumnTextFn Sqlite3ColumnText = (Sqlite3ColumnTextFn)Export(SymbolMap.Sqlite3ColumnText);
        internal static readonly Sqlite3ColumnBlobFn Sqlite3ColumnBlob = (Sqlite3ColumnBlobFn)Export(SymbolMap.Sqlite3ColumnBlob);
        internal static readonly Sqlite3ColumnBytesFn Sqlite3ColumnBytes = (Sqlite3ColumnBytesFn)Export(SymbolMap.Sqlite3ColumnBytes);
        internal static readonly Sqlite3ThreadSafeFn Sqlite3ThreadSafe = (Sqlite3ThreadSafeFn)Export(SymbolMap.Sqlite3ThreadSafe);
        internal static readonly Sqlite3ErrMsgFn Sqlite3ErrMsg = (Sqlite3ErrMsgFn)Export(SymbolMap.Sqlite3ErrMsg);
        internal static readonly ZstdCreateDCtxFn ZstdCreateDCtx = (ZstdCreateDCtxFn)Export(SymbolMap.ZstdCreateDCtx);
        internal static readonly ZstdDecompressDCtxFn ZstdDecompressDCtx = (ZstdDecompressDCtxFn)Export(SymbolMap.ZstdDecompressDCtx);

        static EngineFn()
        {
            if (Sqlite3ThreadSafe() == 0)
                throw new InvalidOperationException("CX requires thread-safe SQLite for NWSync.");
        }
    }
}
#endif
