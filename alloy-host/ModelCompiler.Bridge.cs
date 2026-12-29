#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using System.Text;
using CX.Alloy;
using CX.Framework;

namespace NWNAnalog.AlloyHost
{
    // ModelCompile.Install registers the managed handlers. Supply the same
    // MODELCOMPILER directory to the Rust query and to its atomic file writer.
    internal sealed unsafe class ModelCompilerBinding : IDisposable
    {
        [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
        private static extern byte cxrs_model_compiler_directory(byte* path, nuint count);

        private bool _bound;

        internal ModelCompilerBinding()
        {
            string? alias = EngineLink.AliasPath("MODELCOMPILER");
            if (string.IsNullOrEmpty(alias) || !Path.IsPathFullyQualified(alias))
                throw new InvalidOperationException("Missing standalone model compiler directory.");
            byte[] utf8 = Encoding.UTF8.GetBytes(alias);
            fixed (byte* path = utf8)
                if (cxrs_model_compiler_directory(path, (nuint)utf8.Length) == 0)
                    throw new InvalidOperationException("CX refused the standalone model compiler binding.");
            _bound = true;
            try
            {
                if (ModelCompile.ResolveDir() != alias)
                    throw new InvalidDataException("CX resolved a different model compiler directory.");
            }
            catch { Dispose(); throw; }
        }

        public void Dispose()
        {
            if (!_bound) return;
            if (cxrs_model_compiler_directory(null, 0) == 0)
                throw new InvalidOperationException("CX did not release the model compiler directory.");
            _bound = false;
        }
    }
}

namespace CX.Alloy
{
    internal static class ModelCompilerExit
    {
        [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
        private static extern byte cxrs_model_compiler_cli_start();

        [ThreadStatic] private static Action<int>? _complete;

        internal static bool ReturnToHost(int code)
        {
            if (_complete == null) return false;
            _complete(code);
            return true;
        }

        internal static int Run()
        {
            if (_complete != null) throw new InvalidOperationException("Nested CX compiler startup.");
            int? result = null;
            _complete = code => result = code;
            try
            {
                cxrs_model_compiler_cli_start();
                return result ?? throw new InvalidOperationException("CX did not complete the requested compile plan.");
            }
            finally { _complete = null; }
        }
    }
}

namespace CX.Services.Chat
{
    public sealed unsafe partial class ChatService
    {
        [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
        private static extern byte cxrs_model_compiler_chat(
            delegate* unmanaged[Cdecl]<byte*, nuint, uint, uint, int, uint, int, byte*, nuint, void> ingest);

        private static void BindModelConsole(bool active)
        {
            if (cxrs_model_compiler_chat(active ? &OnRustIngest : null) == 0)
                throw new InvalidOperationException("CX refused the chat model compiler connection.");
        }
    }
}
#endif
