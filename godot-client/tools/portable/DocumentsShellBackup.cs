using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using System.Runtime.InteropServices;
using System.Text;

internal static class DocumentsShellBackup
{
    private const uint RenameOnCollision = 0x0008;
    private const uint Silent = 0x0004;
    private const uint NoConfirmNewDirectory = 0x0200;
    private const uint NoErrorUi = 0x0400;
    private const uint NoCopySecurityAttributes = 0x0800;
    private const uint NoConnectedElements = 0x2000;
    private const uint EarlyFailure = 0x00100000;
    private const uint NoCopyHooks = 0x00800000;
    private const int Cancelled = unchecked((int)0x800704c7);
    private const int CopyEngineCancelled = unchecked((int)0x80270000);
    private const int Failure = unchecked((int)0x80004005);
    private const uint FileSystemPath = 0x80058000;
    private static readonly Guid FileOperationClass = new Guid("3AD05575-8857-4850-9277-11B85BDB8E09");

    [DllImport("shell32.dll", CharSet = CharSet.Unicode, ExactSpelling = true)]
    private static extern int SHCreateItemFromParsingName(string path, IntPtr bindContext,
        ref Guid interfaceId, [MarshalAs(UnmanagedType.Interface)] out IDocumentsShellItem item);

    [DllImport("kernel32.dll", CharSet = CharSet.Unicode)]
    private static extern uint GetLongPathName(string path, StringBuilder expanded, int capacity);

    internal static void Copy(List<FileInfo> files, Func<FileInfo, string> destination,
        Action<FileInfo> beforeCopy, Action<FileInfo> afterCopy, BackupControl control,
        IntPtr owner, bool showProgress)
    {
        if (files.Count == 0) return;
        control.Check();
        var operation = (IFileOperation)Activator.CreateInstance(Type.GetTypeFromCLSID(FileOperationClass));
        var sink = new CopyProgressSink(destination, beforeCopy, afterCopy, control);
        uint cookie = 0;
        bool subscribed = false;
        try
        {
            var flags = RenameOnCollision | NoConfirmNewDirectory | NoCopySecurityAttributes
                | NoConnectedElements | NoErrorUi | EarlyFailure | NoCopyHooks;
            if (!showProgress) flags |= Silent;
            Check(operation.SetOperationFlags(flags), "Windows copy settings");
            if (owner != IntPtr.Zero) Check(operation.SetOwnerWindow(owner), "Windows copy window owner");
            Check(operation.Advise(sink, out cookie), "Windows copy progress");
            subscribed = true;

            foreach (var file in files)
            {
                control.Check();
                var target = destination(file);
                if (File.Exists(target) || Directory.Exists(target))
                    throw new IOException("A backup destination already exists.\n" + target);
                QueueFile(operation, file.FullName, target);
                sink.Add(file);
            }

            int performed = operation.PerformOperations();
            bool aborted;
            Check(operation.GetAnyOperationsAborted(out aborted), "Windows copy status");
            if (sink.Error != null) throw sink.Error;
            if (control.Canceled || IsCancelled(performed) || IsCancelled(sink.FinishedResult))
                throw new OperationCanceledException();
            Check(performed, "Windows copy");
            Check(sink.FinishedResult, "Windows copy completion");
            if (aborted) throw new OperationCanceledException();
            if (sink.Pending != 0) throw new IOException("Windows did not confirm every backup file.");
        }
        finally
        {
            if (subscribed) operation.Unadvise(cookie);
            Marshal.ReleaseComObject(operation);
        }
    }

    private static void QueueFile(IFileOperation operation, string source, string destination)
    {
        IDocumentsShellItem sourceItem = null, folderItem = null;
        try
        {
            sourceItem = ShellItem(source);
            folderItem = ShellItem(Path.GetDirectoryName(destination));
            // Passing names explicitly still uses the ordinary Explorer operation.
            // Collision renaming is safer than replacing an unexpected destination.
            Check(operation.CopyItem(sourceItem, folderItem, Path.GetFileName(destination), null),
                "Queue Windows copy for " + source);
        }
        finally
        {
            if (folderItem != null) Marshal.ReleaseComObject(folderItem);
            if (sourceItem != null) Marshal.ReleaseComObject(sourceItem);
        }
    }

    private static IDocumentsShellItem ShellItem(string path)
    {
        var iid = typeof(IDocumentsShellItem).GUID;
        string shellPath = ShellPath(path);
        IDocumentsShellItem item;
        int result = SHCreateItemFromParsingName(shellPath, IntPtr.Zero, ref iid, out item);
        if (result < 0 && shellPath != path)
            result = SHCreateItemFromParsingName(path, IntPtr.Zero, ref iid, out item);
        Check(result, "Open Windows copy path " + shellPath);
        return item;
    }

    private static string ShellPath(string path)
    {
        if (path.StartsWith(@"\\?\UNC\", StringComparison.OrdinalIgnoreCase)) return @"\\" + path.Substring(8);
        return path.StartsWith(@"\\?\", StringComparison.Ordinal) ? path.Substring(4) : path;
    }

    private static string ItemPath(IDocumentsShellItem item)
    {
        IntPtr text;
        Check(item.GetDisplayName(FileSystemPath, out text), "Identify Windows copy item");
        try { return ShellPath(Marshal.PtrToStringUni(text)); }
        finally { Marshal.FreeCoTaskMem(text); }
    }

    private static string ExpandShellPath(string path)
    {
        // Explorer may report DOS aliases when an admitted path exceeds MAX_PATH.
        // Expand only on a mismatch. The expanded spelling must still match.
        uint capacity = GetLongPathName(path, null, 0);
        if (capacity == 0 || capacity > 32768) return path;
        var result = new StringBuilder((int)capacity);
        uint length = GetLongPathName(path, result, result.Capacity);
        return length == 0 || length >= capacity ? path : ShellPath(result.ToString());
    }

    private static bool IsCancelled(int result) { return result == Cancelled || result == CopyEngineCancelled; }

    private static void Check(int result, string action)
    {
        if (result >= 0) return;
        if (IsCancelled(result)) throw new OperationCanceledException();
        throw new IOException(action + " failed (0x" + result.ToString("X8", CultureInfo.InvariantCulture) + ").",
            Marshal.GetExceptionForHR(result, new IntPtr(-1)));
    }

    [ComVisible(true)]
    [ClassInterface(ClassInterfaceType.None)]
    private sealed class CopyProgressSink : IDocumentsCopyProgressSink
    {
        private readonly Dictionary<string, FileInfo> pending = new Dictionary<string, FileInfo>(StringComparer.OrdinalIgnoreCase);
        private readonly Func<FileInfo, string> destination;
        private readonly Action<FileInfo> beforeCopy;
        private readonly Action<FileInfo> afterCopy;
        private readonly BackupControl control;
        internal Exception Error { get; private set; }
        internal int FinishedResult { get; private set; }
        internal int Pending { get { return pending.Count; } }

        internal CopyProgressSink(Func<FileInfo, string> destination, Action<FileInfo> beforeCopy,
            Action<FileInfo> afterCopy, BackupControl control)
        {
            this.destination = destination;
            this.beforeCopy = beforeCopy;
            this.afterCopy = afterCopy;
            this.control = control;
        }

        internal void Add(FileInfo file) { pending.Add(ShellPath(file.FullName), file); }

        public int StartOperations() { return CheckProgress(); }
        public int FinishOperations(int result) { FinishedResult = result; return 0; }

        private FileInfo FindPending(IDocumentsShellItem item, out string path)
        {
            path = ItemPath(item);
            FileInfo file;
            if (pending.TryGetValue(path, out file)) return file;
            path = ExpandShellPath(path);
            if (pending.TryGetValue(path, out file)) return file;
            throw new IOException("Windows reported a file outside the approved backup list.\n" + path);
        }

        public int PreCopyItem(uint flags, IDocumentsShellItem item, IDocumentsShellItem folder, string name)
        {
            int status = CheckProgress();
            if (status < 0) return status;
            try
            {
                string path;
                beforeCopy(FindPending(item, out path));
                return CheckProgress();
            }
            catch (Exception error) { return RecordError(error); }
        }

        public int PostCopyItem(uint flags, IDocumentsShellItem item, IDocumentsShellItem folder, string name,
            int result, IDocumentsShellItem created)
        {
            int status = CheckProgress();
            if (status < 0) return status;
            try
            {
                string source;
                var file = FindPending(item, out source);
                Check(result, "Copy " + file.FullName);
                var target = destination(file);
                string expected = ShellPath(target);
                string actual = created == null ? null : ItemPath(created);
                if (actual != null && !string.Equals(actual, expected, StringComparison.OrdinalIgnoreCase))
                    actual = ExpandShellPath(actual);
                if (!string.Equals(actual, expected, StringComparison.OrdinalIgnoreCase)
                    || !File.Exists(target) || (File.GetAttributes(target) & FileAttributes.ReparsePoint) != 0
                    || new FileInfo(target).Length != file.Length)
                    throw new IOException("Windows skipped, renamed or incompletely copied a backup file.\n" + file.FullName);
                afterCopy(file);
                pending.Remove(source);
                return CheckProgress();
            }
            catch (Exception error) { return RecordError(error); }
        }

        private int RecordError(Exception error)
        {
            if (error is OperationCanceledException) return Cancelled;
            Error = Error ?? error;
            return Failure;
        }

        private int CheckProgress() { return control.Canceled ? Cancelled : Error != null ? Failure : 0; }
        public int UpdateProgress(uint total, uint completed) { return CheckProgress(); }
        public int ResetTimer() { return CheckProgress(); }
        public int PauseTimer() { return 0; }
        public int ResumeTimer() { return CheckProgress(); }
        public int PreRenameItem(uint flags, IDocumentsShellItem item, string name) { return Failure; }
        public int PostRenameItem(uint flags, IDocumentsShellItem item, string name, int result, IDocumentsShellItem created) { return Failure; }
        public int PreMoveItem(uint flags, IDocumentsShellItem item, IDocumentsShellItem folder, string name) { return Failure; }
        public int PostMoveItem(uint flags, IDocumentsShellItem item, IDocumentsShellItem folder, string name, int result, IDocumentsShellItem created) { return Failure; }
        public int PreDeleteItem(uint flags, IDocumentsShellItem item) { return Failure; }
        public int PostDeleteItem(uint flags, IDocumentsShellItem item, int result, IDocumentsShellItem created) { return Failure; }
        public int PreNewItem(uint flags, IDocumentsShellItem folder, string name) { return Failure; }
        public int PostNewItem(uint flags, IDocumentsShellItem folder, string name, string template, uint attributes, int result, IDocumentsShellItem created) { return Failure; }
    }

    [ComImport]
    [Guid("947AAB5F-0A5C-4C13-B4D6-4BF7836FC9F8")]
    [InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
    private interface IFileOperation
    {
        [PreserveSig] int Advise([MarshalAs(UnmanagedType.Interface)] IDocumentsCopyProgressSink sink, out uint cookie);
        [PreserveSig] int Unadvise(uint cookie);
        [PreserveSig] int SetOperationFlags(uint flags);
        [PreserveSig] int SetProgressMessage([MarshalAs(UnmanagedType.LPWStr)] string message);
        [PreserveSig] int SetProgressDialog(IntPtr dialog);
        [PreserveSig] int SetProperties(IntPtr properties);
        [PreserveSig] int SetOwnerWindow(IntPtr hwnd);
        [PreserveSig] int ApplyPropertiesToItem(IntPtr item);
        [PreserveSig] int ApplyPropertiesToItems(IntPtr items);
        [PreserveSig] int RenameItem(IntPtr item, IntPtr name, IntPtr sink);
        [PreserveSig] int RenameItems(IntPtr items, IntPtr name);
        [PreserveSig] int MoveItem(IntPtr item, IntPtr folder, IntPtr name, IntPtr sink);
        [PreserveSig] int MoveItems(IntPtr items, IntPtr folder);
        [PreserveSig] int CopyItem(IDocumentsShellItem item, IDocumentsShellItem folder,
            [MarshalAs(UnmanagedType.LPWStr)] string name, [MarshalAs(UnmanagedType.Interface)] IDocumentsCopyProgressSink sink);
        [PreserveSig] int CopyItems(IntPtr items, IntPtr folder);
        [PreserveSig] int DeleteItem(IntPtr item, IntPtr sink);
        [PreserveSig] int DeleteItems(IntPtr items);
        [PreserveSig] int NewItem(IntPtr folder, uint attributes, IntPtr name, IntPtr template, IntPtr sink);
        [PreserveSig] int PerformOperations();
        [PreserveSig] int GetAnyOperationsAborted([MarshalAs(UnmanagedType.Bool)] out bool aborted);
    }
}

// Published COM interfaces are needed for the Shell to call the managed sink.
[ComImport]
[Guid("43826D1E-E718-42EE-BC55-A1E261C37BFE")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IDocumentsShellItem
{
    [PreserveSig] int BindToHandler(IntPtr context, ref Guid handler, ref Guid iid, out IntPtr target);
    [PreserveSig] int GetParent(out IDocumentsShellItem parent);
    [PreserveSig] int GetDisplayName(uint representation, out IntPtr name);
    [PreserveSig] int GetAttributes(uint mask, out uint attributes);
    [PreserveSig] int Compare(IDocumentsShellItem other, uint hint, out int order);
}

[ComVisible(true)]
[Guid("04B0F1A7-9490-44BC-96E1-4296A31252E2")]
[InterfaceType(ComInterfaceType.InterfaceIsIUnknown)]
public interface IDocumentsCopyProgressSink
{
    [PreserveSig] int StartOperations();
    [PreserveSig] int FinishOperations(int result);
    [PreserveSig] int PreRenameItem(uint flags, IDocumentsShellItem item, [MarshalAs(UnmanagedType.LPWStr)] string name);
    [PreserveSig] int PostRenameItem(uint flags, IDocumentsShellItem item, [MarshalAs(UnmanagedType.LPWStr)] string name, int result, IDocumentsShellItem created);
    [PreserveSig] int PreMoveItem(uint flags, IDocumentsShellItem item, IDocumentsShellItem folder, [MarshalAs(UnmanagedType.LPWStr)] string name);
    [PreserveSig] int PostMoveItem(uint flags, IDocumentsShellItem item, IDocumentsShellItem folder, [MarshalAs(UnmanagedType.LPWStr)] string name, int result, IDocumentsShellItem created);
    [PreserveSig] int PreCopyItem(uint flags, IDocumentsShellItem item, IDocumentsShellItem folder, [MarshalAs(UnmanagedType.LPWStr)] string name);
    [PreserveSig] int PostCopyItem(uint flags, IDocumentsShellItem item, IDocumentsShellItem folder, [MarshalAs(UnmanagedType.LPWStr)] string name, int result, IDocumentsShellItem created);
    [PreserveSig] int PreDeleteItem(uint flags, IDocumentsShellItem item);
    [PreserveSig] int PostDeleteItem(uint flags, IDocumentsShellItem item, int result, IDocumentsShellItem created);
    [PreserveSig] int PreNewItem(uint flags, IDocumentsShellItem folder, [MarshalAs(UnmanagedType.LPWStr)] string name);
    [PreserveSig] int PostNewItem(uint flags, IDocumentsShellItem folder, [MarshalAs(UnmanagedType.LPWStr)] string name, [MarshalAs(UnmanagedType.LPWStr)] string template, uint attributes, int result, IDocumentsShellItem created);
    [PreserveSig] int UpdateProgress(uint total, uint completed);
    [PreserveSig] int ResetTimer();
    [PreserveSig] int PauseTimer();
    [PreserveSig] int ResumeTimer();
}
