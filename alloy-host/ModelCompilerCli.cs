#if NWNANALOG_STANDALONE
using System.Runtime.InteropServices;
using CX.Alloy;
using CX.Alloy.Db;
using CX.Alloy.Mdl;
using CX.Framework;

namespace NWNAnalog.AlloyHost;

public static unsafe partial class LiveClient
{
    [DllImport("cxrs", CallingConvention = CallingConvention.Cdecl)]
    private static extern byte cxrs_model_compiler_cli_start();

    // Dedicated headless process only. CX parses its original argv, uses
    // the live catalog for fresh reads and owns the process exit code.
    [UnmanagedCallersOnly]
    public static int CompileCatalog(delegate* unmanaged<byte*, int, byte**, int> read,
        delegate* unmanaged<byte*, int, int> kind,
        delegate* unmanaged<byte*, int, nint, delegate* unmanaged<nint, byte*, int, byte*, void>, long> locate,
        delegate* unmanaged<byte*, int, TextureFile*, byte*, int, int> file,
        delegate* unmanaged<int, nint, delegate* unmanaged<nint, byte*, int, int>, int> names)
    {
        try
        {
            if (_owner != 0 || _resources != null || _vk != null || _area != null ||
                TexRegistry.SessionSource != null || ModelCache.Source != null ||
                Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_COMPILER") != "1")
                throw new InvalidOperationException("The model compiler requires a dedicated headless process.");
            Environment.SetEnvironmentVariable("CX_MANAGED", typeof(LiveClient).Assembly.Location);
            var log = new ExtenderLog();
            RustHost.Attach(log);
            RustHost.RequireStandaloneRecords();
            if (!ModelCompile.HeadlessActive)
                throw new InvalidDataException("CX did not receive a headless model compile request.");
            Program.ConfigureDirectories(profile: Environment.GetEnvironmentVariable("NWNANALOG_ALLOY_PROFILE"));
            using var hooks = new HookService(log);
            ModelCompile.Attach(log);
            ModelCompile.Install(log, hooks);
            using var binding = new ModelCompilerBinding();
            using var source = new SessionCatalog(read, kind, locate, file, names);
            TexRegistry.SessionSource = source;
            try
            {
                ShaderResource.Attach();
                ModelCache.Attach(log);
                TexRegistry.Attach(log);
                AttachMaterialFeed(log);
                source.InstallModels();
                cxrs_model_compiler_cli_start();
                throw new InvalidOperationException("CX did not start the requested model compiler.");
            }
            finally
            {
                try { if (ReferenceEquals(ModelCache.Source, source)) ModelCache.SetSource(null); }
                finally { TexRegistry.SessionSource = null; }
            }
        }
        catch (Exception error) { return Fail(error); }
    }
}
#endif
