using System;
using System.Collections.Generic;
using System.Diagnostics;
using System.Globalization;
using System.IO;
using System.Runtime.ExceptionServices;
using System.Runtime.InteropServices;
using System.Text;
using System.Threading;
using Microsoft.Win32.SafeHandles;

internal sealed class BackupControl : IDisposable
{
    private readonly CancellationTokenSource cancellation = new CancellationTokenSource();
    private readonly ManualResetEventSlim running = new ManualResetEventSlim(true);
    private int speed = 8;

    internal int Speed { get { return Volatile.Read(ref speed); } set { Volatile.Write(ref speed, value); } }
    internal bool Paused { get { return !running.IsSet; } }
    internal bool Canceled { get { return cancellation.IsCancellationRequested; } }
    internal void Pause() { running.Reset(); }
    internal void Resume() { running.Set(); }
    internal void Cancel() { cancellation.Cancel(); }
    internal void Check()
    {
        cancellation.Token.ThrowIfCancellationRequested();
        running.Wait(cancellation.Token);
    }

    internal void Pace(int milliseconds)
    {
        if (cancellation.Token.WaitHandle.WaitOne(milliseconds)) cancellation.Token.ThrowIfCancellationRequested();
        Check();
    }

    public void Dispose()
    {
        running.Dispose();
        cancellation.Dispose();
    }
}

internal sealed class BackupProgress
{
    internal bool Scanning;
    internal string File = "";
    internal int FilesCopied;
    internal int TotalFiles;
    internal long BytesCopied;
    internal long TotalBytes;
    internal long FileBytesCopied;
    internal long FileBytes;
}

internal sealed class DocumentsBackup
{
    private const int MiB = 1024 * 1024;
    private const int ChunkSize = 256 * 1024;
    private const int EntryDelayMs = 8;
    private const int BackgroundBegin = 0x00010000;
    private const int BackgroundEnd = 0x00020000;
    private const FileAttributes CopiedAttributes = FileAttributes.ReadOnly | FileAttributes.Hidden
        | FileAttributes.System | FileAttributes.Archive | FileAttributes.NotContentIndexed;

    [DllImport("kernel32.dll")]
    private static extern IntPtr GetCurrentThread();

    [DllImport("kernel32.dll")]
    private static extern bool SetThreadPriority(IntPtr thread, int priority);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern SafeFileHandle CreateFile(string path, uint access, FileShare share, IntPtr security,
        FileMode mode, uint flags, IntPtr template);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode, SetLastError = true)]
    private static extern uint GetFinalPathNameByHandle(SafeFileHandle file, StringBuilder path, int capacity, int flags);

    private readonly BackupControl control;
    private readonly IProgress<BackupProgress> progress;
    private readonly bool includeNWSync;
    private readonly bool windowsCopy;
    private readonly bool showWindowsProgress;
    private readonly IntPtr owner;
    private readonly byte[] buffer = new byte[ChunkSize];
    private readonly Stopwatch clock = Stopwatch.StartNew();
    private readonly List<DirectoryInfo> directories = new List<DirectoryInfo>();
    private readonly List<FileInfo> files = new List<FileInfo>();
    private long nextReport;
    private long bytesCopied;
    private long totalBytes;
    private int filesCopied;
    private int skippedLinks;
    private bool excludedNWSync;
    private string sourceRoot, excludedBundle, excludedData, pending;
    private StreamWriter log;

    private DocumentsBackup(BackupControl control, IProgress<BackupProgress> progress,
        bool includeNWSync, bool windowsCopy, IntPtr owner, bool showWindowsProgress)
    {
        this.control = control;
        this.progress = progress;
        this.includeNWSync = includeNWSync;
        this.windowsCopy = windowsCopy;
        this.owner = owner;
        this.showWindowsProgress = showWindowsProgress;
    }

    internal static string Copy(string profile, BackupControl control, IProgress<BackupProgress> progress = null,
        bool includeNWSync = true, string dataDirectory = null)
    {
        return new DocumentsBackup(control, progress, includeNWSync, false, IntPtr.Zero, false)
            .RunLocked(profile, dataDirectory);
    }

    internal static string CopyWithWindows(string profile, BackupControl control, IProgress<BackupProgress> progress,
        bool includeNWSync, IntPtr owner, bool showProgress = true, string dataDirectory = null)
    {
        string result = null;
        Exception failure = null;
        var worker = new Thread(() =>
        {
            try
            {
                result = new DocumentsBackup(control, progress, includeNWSync, true, owner, showProgress).RunLocked(profile, dataDirectory);
            }
            catch (Exception error) { failure = error; }
        });
        worker.SetApartmentState(ApartmentState.STA);
        worker.IsBackground = true;
        worker.Start();
        worker.Join();
        if (failure != null) ExceptionDispatchInfo.Capture(failure).Throw();
        return result;
    }

    private string RunLocked(string profile, string dataDirectory)
    {
        using (var gate = new Mutex(false, @"Local\NWNAnalog.DocumentsBackup"))
        {
            try
            {
                if (!gate.WaitOne(0)) throw new IOException("An NWN Documents backup is already running.");
            }
            catch (AbandonedMutexException) { /* The previous launcher stopped and this thread now owns the mutex. */ }
            var thread = GetCurrentThread();
            bool background = !windowsCopy && SetThreadPriority(thread, BackgroundBegin);
            try { return Run(profile, dataDirectory); }
            finally
            {
                if (background) SetThreadPriority(thread, BackgroundEnd);
                gate.ReleaseMutex();
            }
        }
    }

    private string Run(string profile, string dataDirectory)
    {
        control.Check();
        var selected = Launcher.FullFolder(profile);
        if (!Directory.Exists(ExtendedPath(selected))) throw new IOException("Choose an existing NWN Documents folder.");
        var source = ResolveDirectory(selected);
        sourceRoot = ExtendedPath(source);
        var bundle = ResolveDirectory(Launcher.FullFolder(Launcher.Bundle));
        if (SamePath(source, Path.GetPathRoot(source)) || SamePath(source, bundle))
            throw new IOException("Choose the NWN Documents folder itself.");

        var selectedData = Launcher.FullFolder(dataDirectory ?? Path.Combine(bundle, "Data"));
        if (Directory.Exists(ExtendedPath(selectedData)) && IsLink(File.GetAttributes(ExtendedPath(selectedData))))
            throw new IOException("Use a regular Data folder for backups.");
        var data = ResolveProspectiveDirectory(selectedData);
        if (SamePath(source, data) || Beneath(source, data))
            throw new IOException("The app Data folder cannot contain the NWN Documents folder.");
        var backupRoot = Path.Combine(data, "Backups");
        foreach (var directory in new[] { data, backupRoot })
        {
            var path = ExtendedPath(directory);
            Directory.CreateDirectory(path);
            if (IsLink(File.GetAttributes(path)))
                throw new IOException("Use a regular Data\\Backups folder for backups.");
        }
        if (Beneath(bundle, source)) excludedBundle = ExtendedPath(bundle);
        if (Beneath(data, source)) excludedData = ExtendedPath(data);

        var name = "NWN-Documents-" + DateTime.Now.ToString("yyyyMMdd-HHmmss", CultureInfo.InvariantCulture)
            + "-" + Guid.NewGuid().ToString("N").Substring(0, 8);
        var complete = Path.Combine(backupRoot, name);
        pending = ExtendedPath(complete) + ".partial";
        var logPath = complete + ".log";
        Directory.CreateDirectory(pending);
        using (var output = new FileStream(ExtendedPath(logPath), FileMode.CreateNew, FileAccess.Write, FileShare.Read, 16 * 1024))
        using (log = new StreamWriter(output, new UTF8Encoding(false)))
        {
            try
            {
                Scan(new DirectoryInfo(sourceRoot));
                CreateDirectories();
                if (windowsCopy) CopyWindowsFiles();
                else CopyThrottledFiles();
                PreserveDirectoryMetadata();
                control.Check();
                RecordStatus("Copied");
                log.Flush();
                Directory.Move(pending, ExtendedPath(complete));
                return complete + (skippedLinks == 0 ? "" : "\nSkipped " + skippedLinks + " linked or cloud entries.")
                    + (excludedNWSync ? "\nNWSync cache excluded." : "");
            }
            catch (OperationCanceledException)
            {
                RecordStatus("Canceled");
                throw;
            }
            catch (Exception error)
            {
                RecordStatus("Incomplete. " + error.Message);
                throw new IOException("The backup is incomplete.\n\n" + error.Message + "\n\nCopy log\n" + logPath, error);
            }
        }
    }

    private void Scan(DirectoryInfo source)
    {
        directories.Add(source);
        foreach (var entry in source.EnumerateFileSystemInfos())
        {
            CheckEntry();
            var attributes = entry.Attributes;
            var entryPath = ExtendedPath(entry.FullName);
            if (SamePath(entryPath, excludedBundle) || SamePath(entryPath, excludedData)) continue;
            if (!includeNWSync && (attributes & FileAttributes.Directory) != 0 && SamePath(Relative(entry), "nwsync"))
            {
                excludedNWSync = true;
                log.WriteLine("Excluded " + Relative(entry) + " by backup selection.");
                continue;
            }
            if (IsLink(attributes) || (attributes & FileAttributes.Offline) != 0)
            {
                skippedLinks++;
                log.WriteLine("Skipped " + Relative(entry));
                continue;
            }
            if ((attributes & FileAttributes.Directory) != 0)
            {
                Scan((DirectoryInfo)entry);
            }
            else
            {
                var file = (FileInfo)entry;
                files.Add(file);
                totalBytes += file.Length;
                ReportProgress();
            }
        }
    }

    private void CheckEntry()
    {
        // Pace directory work too, so many small files cannot bypass the byte limit.
        if (windowsCopy) control.Check();
        else control.Pace(EntryDelayMs);
    }

    private void CreateDirectories()
    {
        foreach (var directory in directories)
        {
            CheckEntry();
            VerifyDirectory(directory);
            Directory.CreateDirectory(Path.Combine(pending, Relative(directory)));
        }
    }

    private void CopyWindowsFiles()
    {
        DocumentsShellBackup.Copy(files, file => Path.Combine(pending, Relative(file)),
            file =>
            {
                VerifyDirectory(file.Directory);
                var attributes = File.GetAttributes(ExtendedPath(file.FullName));
                var current = new FileInfo(ExtendedPath(file.FullName));
                if (IsLink(attributes) || (attributes & (FileAttributes.Offline | FileAttributes.Directory)) != 0
                    || current.Length != file.Length || current.LastWriteTimeUtc != file.LastWriteTimeUtc)
                    throw new IOException("A source file changed while preparing the backup. Close the original game and try again.\n" + Relative(file));
                log.WriteLine("Copying " + Relative(file));
                ReportProgress(Relative(file), 0, file.Length, true);
            },
            file =>
            {
                var target = Path.Combine(pending, Relative(file));
                var current = new FileInfo(ExtendedPath(file.FullName));
                if (current.Length != file.Length || current.LastWriteTimeUtc != file.LastWriteTimeUtc)
                    throw new IOException("A source file changed during the backup. Close the original game and try again.\n" + Relative(file));
                CopyMetadata(file, target);
                bytesCopied += file.Length;
                filesCopied++;
                ReportProgress(Relative(file), file.Length, file.Length, true);
            }, control, owner, showWindowsProgress);
    }

    private void VerifyDirectory(DirectoryInfo directory)
    {
        // Explorer receives only scanned loose files. Do not let a changed
        // ancestor turn an approved loose path into access through a link.
        var path = ExtendedPath(directory.FullName);
        while (!SamePath(path, sourceRoot))
        {
            var attributes = File.GetAttributes(path);
            if (IsLink(attributes) || (attributes & FileAttributes.Offline) != 0 || (attributes & FileAttributes.Directory) == 0)
                throw new IOException("A source directory changed while preparing the backup.\n" + Relative(directory));
            path = Path.GetDirectoryName(path);
        }
    }

    private void CopyThrottledFiles()
    {
        foreach (var file in files)
        {
            control.Pace(EntryDelayMs);
            string relative = Relative(file);
            string target = Path.Combine(pending, relative);
            long copied = 0;
            log.WriteLine("Copying " + relative);
            ReportProgress(relative, 0, file.Length, true);
            using (var input = new FileStream(ExtendedPath(file.FullName), FileMode.Open, FileAccess.Read, FileShare.Read, ChunkSize))
            using (var output = new FileStream(target, FileMode.CreateNew, FileAccess.Write, FileShare.None, ChunkSize))
            {
                if (input.Length != file.Length)
                    throw new IOException("A source file changed while preparing the backup. Close the original game and try again.\n" + relative);
                while (true)
                {
                    control.Check();
                    int count = input.Read(buffer, 0, buffer.Length);
                    if (count == 0) break;
                    // One bounded chunk, with no catch-up burst after a disk stall or pause.
                    control.Pace((int)Math.Ceiling(count * 1000.0 / (control.Speed * MiB)));
                    output.Write(buffer, 0, count);
                    copied += count;
                    bytesCopied += count;
                    ReportProgress(relative, copied, file.Length);
                }
            }
            CopyMetadata(file, target);
            filesCopied++;
            ReportProgress(relative, copied, file.Length, true);
        }
    }

    private void PreserveDirectoryMetadata()
    {
        for (int index = directories.Count - 1; index >= 0; --index)
        {
            CheckEntry();
            var directory = directories[index];
            CopyMetadata(directory, Path.Combine(pending, Relative(directory)));
        }
    }

    private string Relative(FileSystemInfo entry)
    {
        return ExtendedPath(entry.FullName).Substring(sourceRoot.Length).TrimStart('\\');
    }

    private static void CopyMetadata(FileSystemInfo source, string destination)
    {
        if (source is DirectoryInfo)
        {
            Directory.SetCreationTimeUtc(destination, source.CreationTimeUtc);
            Directory.SetLastAccessTimeUtc(destination, source.LastAccessTimeUtc);
            Directory.SetLastWriteTimeUtc(destination, source.LastWriteTimeUtc);
        }
        else
        {
            File.SetCreationTimeUtc(destination, source.CreationTimeUtc);
            File.SetLastAccessTimeUtc(destination, source.LastAccessTimeUtc);
            File.SetLastWriteTimeUtc(destination, source.LastWriteTimeUtc);
        }
        var attributes = source.Attributes & CopiedAttributes;
        File.SetAttributes(destination, attributes == 0 ? FileAttributes.Normal : attributes);
    }

    private void ReportProgress(string file = "", long copied = 0, long size = 0, bool force = false)
    {
        if (progress == null || (!force && clock.ElapsedMilliseconds < nextReport)) return;
        nextReport = clock.ElapsedMilliseconds + 250;
        progress.Report(new BackupProgress {
            Scanning = file.Length == 0, File = file, FilesCopied = filesCopied, TotalFiles = files.Count,
            BytesCopied = bytesCopied, TotalBytes = totalBytes, FileBytesCopied = copied, FileBytes = size,
        });
    }

    private void RecordStatus(string status)
    {
        try
        {
            log.WriteLine("{0}\r\n{1} files, {2} bytes copied. {3} linked or cloud entries skipped.",
                status, filesCopied, bytesCopied, skippedLinks);
        }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    private static bool IsLink(FileAttributes attributes)
    {
        return (attributes & FileAttributes.ReparsePoint) != 0;
    }

    private static bool SamePath(string left, string right)
    {
        return string.Equals(left, right, StringComparison.OrdinalIgnoreCase);
    }

    private static bool Beneath(string candidate, string root)
    {
        return candidate.StartsWith(root.TrimEnd('\\') + "\\", StringComparison.OrdinalIgnoreCase);
    }

    private static string ExtendedPath(string absolute)
    {
        if (absolute.StartsWith(@"\\?\")) return absolute;
        return absolute.StartsWith(@"\\") ? @"\\?\UNC\" + absolute.Substring(2) : @"\\?\" + absolute;
    }

    // A new Data directory can be under an existing directory alias. Resolve
    // its existing parent before testing source containment or creating anything.
    private static string ResolveProspectiveDirectory(string directory)
    {
        if (Directory.Exists(ExtendedPath(directory))) return ResolveDirectory(directory);
        if (File.Exists(ExtendedPath(directory))) throw new IOException("The app Data path is an existing file.");
        string parent = Path.GetDirectoryName(directory);
        if (string.IsNullOrEmpty(parent) || SamePath(parent, directory))
            throw new IOException("The app Data drive is unavailable.");
        return Path.Combine(ResolveProspectiveDirectory(parent), Path.GetFileName(directory));
    }

    // Resolve directory aliases before testing containment so junctions cannot put the copy inside itself.
    private static string ResolveDirectory(string directory)
    {
        const uint backupSemantics = 0x02000000;
        using (var handle = CreateFile(ExtendedPath(directory), 0, FileShare.ReadWrite | FileShare.Delete, IntPtr.Zero,
            FileMode.Open, backupSemantics, IntPtr.Zero))
        {
            if (handle.IsInvalid) throw new IOException("Could not open the folder.\n" + directory);
            var resolved = new StringBuilder(32768);
            uint length = GetFinalPathNameByHandle(handle, resolved, resolved.Capacity, 0);
            if (length == 0 || length >= resolved.Capacity)
                throw new IOException("Could not resolve the folder.\n" + directory);
            var value = resolved.ToString();
            if (value.StartsWith(@"\\?\UNC\", StringComparison.OrdinalIgnoreCase)) value = @"\\" + value.Substring(8);
            else if (value.StartsWith(@"\\?\")) value = value.Substring(4);
            return Launcher.FullFolder(value);
        }
    }
}
