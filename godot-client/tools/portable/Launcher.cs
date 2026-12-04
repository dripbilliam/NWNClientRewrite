using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Reflection;
using System.Runtime.Serialization;
using System.Runtime.Serialization.Json;
using System.Security.Cryptography;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

internal static class Launcher
{
    internal static readonly string Bundle = Path.GetFullPath(AppDomain.CurrentDomain.BaseDirectory);
    internal static readonly string DefaultData = Path.Combine(Bundle, "Data");
    private static readonly string DataSelection = Path.Combine(Bundle, "launcher-data.txt");

    [STAThread]
    private static int Main(string[] args)
    {
        bool menuSmoke = Array.IndexOf(args, "--menu-smoke") >= 0;
        bool backupSmoke = Array.IndexOf(args, "--backup-smoke") >= 0;
        try
        {
            bool backups = Array.IndexOf(args, "--backup") >= 0;
            string inheritedData = backups ? Environment.GetEnvironmentVariable("NWN_PORTABLE_DATA") : null;
            var folders = Load(inheritedData);
            if (backupSmoke)
            {
                if (!folders.Configured) return 2;
                using (var backup = new BackupControl())
                    DocumentsBackup.CopyWithWindows(folders.Profile, backup, null, false, IntPtr.Zero, false, folders.Data);
                return 0;
            }
            if (menuSmoke)
                return folders.Configured ? RunClient(folders.Data, true) : 2;

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            bool settings = backups || Array.IndexOf(args, "--settings") >= 0
                || (Control.ModifierKeys & Keys.Shift) != 0;
            if (settings)
            {
                using (var setup = new SetupWindow(folders, backups))
                    setup.ShowDialog();
                return 0;
            }
            Application.Run(new LauncherWindow(folders));
            return 0;
        }
        catch (Exception error)
        {
            if (!menuSmoke && !backupSmoke)
                MessageBox.Show(error.Message, "NWNAnalog", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    private static ProcessStartInfo BootstrapStartInfo(string data, string arguments)
    {
        string script = Path.Combine(Bundle, "runtime", "godot-client", "tools", "portable-bootstrap.cjs");
        var info = new ProcessStartInfo(Path.Combine(Bundle, "runtime", "node", "node.exe"), Quote(script) + arguments);
        info.WorkingDirectory = Bundle;
        info.UseShellExecute = false;
        info.CreateNoWindow = true;
        info.EnvironmentVariables.Remove("NODE_OPTIONS");
        info.EnvironmentVariables.Remove("NODE_PATH");
        info.EnvironmentVariables.Remove("ELECTRON_RUN_AS_NODE");
        info.EnvironmentVariables["NWN_PORTABLE_DATA"] = data;
        return info;
    }

    private static T WithDataLock<T>(string data, Func<T> action)
    {
        string identity;
        using (var hash = SHA256.Create())
            identity = BitConverter.ToString(hash.ComputeHash(Encoding.UTF8.GetBytes(FullFolder(data).ToUpperInvariant())));

        using (var mutex = new Mutex(false, @"Local\NWNAnalog.Data." + identity))
        {
            try
            {
                if (!mutex.WaitOne(0))
                    throw new IOException("This data folder is in use. Close the running client before importing.");
            }
            catch (AbandonedMutexException) { }
            try { return action(); }
            finally { mutex.ReleaseMutex(); }
        }
    }

    internal static int RunClient(string data, bool smoke)
    {
        return WithDataLock(data, () =>
        {
            using (var child = Process.Start(BootstrapStartInfo(data, smoke ? " --menu-smoke" : "")))
            {
                child.WaitForExit();
                return child.ExitCode;
            }
        });
    }

    internal static ProfileImportResult ImportExisting(string data, bool preferences, bool logins)
    {
        return WithDataLock(data, () => RunProfileImport(data, preferences, logins));
    }

    private static ProfileImportResult RunProfileImport(string data, bool preferences, bool logins)
    {
        string arguments = " --import-existing" + (preferences ? " --import-preferences" : "") + (logins ? " --import-login-profiles" : "");
        var info = BootstrapStartInfo(data, arguments);
        info.RedirectStandardOutput = true;
        info.RedirectStandardError = true;
        using (var child = Process.Start(info))
        {
            // The result contains counts only. Keep native/auth helper errors
            // out of dialogs and launcher logs.
            child.ErrorDataReceived += (sender, e) => { };
            child.BeginErrorReadLine();
            string output = child.StandardOutput.ReadToEnd();
            child.WaitForExit();
            if (child.ExitCode != 0 || String.IsNullOrWhiteSpace(output) || output.Length > 4096)
                throw new IOException("Could not import the selected settings. Check that both clients are closed and the selected data folder is writable.");
            using (var resultStream = new MemoryStream(Encoding.UTF8.GetBytes(output)))
            {
                var serializer = new DataContractJsonSerializer(typeof(ProfileImportResult));
                var result = serializer.ReadObject(resultStream) as ProfileImportResult;
                if (result == null || !result.Valid)
                    throw new IOException("The settings import did not return a valid summary.");
                return result;
            }
        }
    }

    internal static string FullFolder(string folder)
    {
        string value = (folder ?? "").Trim();
        if (value.Length == 0)
            throw new IOException("Choose a folder.");
        var root = Path.GetPathRoot(value);
        if (String.IsNullOrEmpty(root) || root == "\\" || root == "/" || root.EndsWith(":"))
            throw new IOException("Choose an absolute folder path.");
        var full = Path.GetFullPath(value);
        return full.Length == Path.GetPathRoot(full).Length ? full : full.TrimEnd('\\', '/');
    }

    internal static bool SameOrInside(string folder, string parent)
    {
        return String.Equals(folder, parent, StringComparison.OrdinalIgnoreCase)
            || folder.StartsWith(parent.TrimEnd('\\', '/') + "\\", StringComparison.OrdinalIgnoreCase);
    }

    internal static bool ValidInstall(string folder)
    {
        return !String.IsNullOrWhiteSpace(folder)
            && File.Exists(Path.Combine(folder, "data", "nwn_base.key"))
            && File.Exists(Path.Combine(folder, "bin", "win32", "nwmain.exe"))
            && File.Exists(Path.Combine(folder, "bin", "win32", "build.txt"));
    }

    private static string DefaultInstall()
    {
        var candidate = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86),
            "Steam", "steamapps", "common", "Neverwinter Nights");
        return ValidInstall(candidate) ? candidate : "";
    }

    private static string DefaultDocuments()
    {
        var documents = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
        var regular = Path.Combine(documents, "Neverwinter Nights");
        var alternate = regular + ".0";
        if (File.Exists(Path.Combine(alternate, "nwsync", "nwsyncmeta.sqlite3"))) return alternate;
        return Directory.Exists(alternate) && !Directory.Exists(regular) ? alternate : regular;
    }

    private static string FoldersFile(string data)
    {
        return Path.Combine(data, "config", "folders.txt");
    }

    internal static LauncherFolders Load(string selectedData = null)
    {
        string data = !String.IsNullOrWhiteSpace(selectedData) ? FullFolder(selectedData)
            : File.Exists(DataSelection) ? FullFolder(File.ReadAllText(DataSelection)) : DefaultData;
        string config = FoldersFile(data);
        string[] folders = File.Exists(config) ? File.ReadAllLines(config) : new string[0];
        return folders.Length == 2
            ? new LauncherFolders(folders[0], folders[1], data, true)
            : new LauncherFolders(DefaultInstall(), DefaultDocuments(), data, false);
    }

    internal static string ValidateData(string data, string profile)
    {
        data = FullFolder(data);
        if (SameOrInside(FullFolder(profile), data))
            throw new IOException("Choose a data folder separate from the NWN Documents folder.");
        return data;
    }

    internal static LauncherFolders Save(string install, string profile, string data)
    {
        install = FullFolder(install);
        profile = FullFolder(profile);
        data = ValidateData(data, profile);
        if (!ValidInstall(install))
            throw new IOException("Choose the installed game folder containing data and bin.");
        if (!Directory.Exists(profile))
            throw new IOException("Choose an existing NWN Documents folder.");
        if (SameOrInside(data, install) || SameOrInside(install, data))
            throw new IOException("Choose a data folder separate from the original game installation.");
        AtomicSave(FoldersFile(data), new[] { install, profile });
        if (String.Equals(data, DefaultData, StringComparison.OrdinalIgnoreCase))
        {
            if (File.Exists(DataSelection)) File.Delete(DataSelection);
        }
        else
            AtomicSave(DataSelection, new[] { data });
        return new LauncherFolders(install, profile, data, true);
    }

    private static void AtomicSave(string path, string[] lines)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(path));
        var temporary = path + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            File.WriteAllLines(temporary, lines, new UTF8Encoding(false));
            if (File.Exists(path)) File.Replace(temporary, path, null);
            else File.Move(temporary, path);
        }
        finally
        {
            if (File.Exists(temporary)) File.Delete(temporary);
        }
    }

    // An argv path ending in a backslash needs the slash escaped before the closing quote.
    private static string Quote(string value)
    {
        return "\"" + value + new string('\\', value.Length - value.TrimEnd('\\').Length) + "\"";
    }
}

[DataContract]
internal sealed class ProfileImportResult
{
    [DataMember(Name = "preferencesImported", IsRequired = true)]
    internal int PreferencesImported { get; private set; }

    [DataMember(Name = "loginsImported", IsRequired = true)]
    internal int LoginsImported { get; private set; }

    [DataMember(Name = "preferencesSkipped", IsRequired = true)]
    internal int PreferencesSkipped { get; private set; }

    [DataMember(Name = "loginsSkipped", IsRequired = true)]
    internal int LoginsSkipped { get; private set; }

    [DataMember(Name = "preferencesAlreadyImported")]
    internal bool PreferencesAlreadyImported { get; private set; }

    [DataMember(Name = "loginsAlreadyImported")]
    internal bool LoginsAlreadyImported { get; private set; }

    [DataMember(Name = "preferencesUnavailable")]
    internal bool PreferencesUnavailable { get; private set; }

    [DataMember(Name = "loginsUnavailable")]
    internal bool LoginsUnavailable { get; private set; }

    internal bool Valid
    {
        get { return InRange(PreferencesImported) && InRange(LoginsImported) && InRange(PreferencesSkipped) && InRange(LoginsSkipped); }
    }

    private static bool InRange(int value) { return value >= 0 && value <= 128; }
}

internal sealed class LauncherFolders
{
    internal readonly string Install;
    internal readonly string Profile;
    internal readonly string Data;
    internal readonly bool Configured;
    internal bool Ready { get { return Configured && Launcher.ValidInstall(Install) && Directory.Exists(Profile); } }

    internal LauncherFolders(string install, string profile, string data, bool configured)
    {
        Install = install;
        Profile = profile;
        Data = data;
        Configured = configured;
    }
}

internal sealed class LauncherWindow : Form
{
    private static readonly Color Metal = Color.FromArgb(23, 29, 37);
    private static readonly Color Ink = Color.FromArgb(13, 17, 22);
    private static readonly Color Gold = Color.FromArgb(221, 190, 129);
    private static readonly Color Line = Color.FromArgb(91, 79, 61);
    private static readonly Color Mist = Color.FromArgb(213, 222, 228);
    private readonly Image artwork;
    private readonly Label status;
    private LauncherFolders folders;

    internal LauncherWindow(LauncherFolders folders)
    {
        this.folders = folders;
        Text = "NWNAnalog Launcher";
        StartPosition = FormStartPosition.CenterScreen;
        ClientSize = new Size(822, 742);
        MinimumSize = new Size(600, 480);
        BackColor = Ink;
        Font = SystemFonts.MessageBoxFont;

        var layout = new TableLayoutPanel { Dock = DockStyle.Fill, ColumnCount = 1, RowCount = 3, Padding = new Padding(10) };
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 45));
        layout.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        layout.RowStyles.Add(new RowStyle(SizeType.Absolute, 77));
        Controls.Add(layout);

        var title = new Label {
            Text = "NWNAnalog", Dock = DockStyle.Fill, Margin = new Padding(0, 0, 0, 5),
            Padding = new Padding(12, 0, 0, 0), TextAlign = ContentAlignment.MiddleLeft,
            ForeColor = Gold, BackColor = Metal, Font = new Font("Georgia", 21, FontStyle.Bold)
        };
        layout.Controls.Add(title, 0, 0);

        using (var stream = Assembly.GetExecutingAssembly().GetManifestResourceStream("NWNAnalog.LauncherBackground"))
        using (var image = Image.FromStream(stream))
            artwork = new Bitmap(image);
        layout.Controls.Add(new PictureBox {
            Image = artwork, Dock = DockStyle.Fill, Margin = Padding.Empty, BackColor = Ink,
            SizeMode = PictureBoxSizeMode.Zoom, BorderStyle = BorderStyle.FixedSingle,
            AccessibleName = "Graphic design is my passion background"
        }, 0, 1);

        var footer = new TableLayoutPanel {
            Dock = DockStyle.Fill, ColumnCount = 2, RowCount = 2, Padding = new Padding(10, 5, 10, 5),
            Margin = new Padding(0, 5, 0, 0), BackColor = Metal
        };
        footer.ColumnStyles.Add(new ColumnStyle(SizeType.Percent, 100));
        footer.ColumnStyles.Add(new ColumnStyle(SizeType.Absolute, 151));
        footer.RowStyles.Add(new RowStyle(SizeType.Absolute, 24));
        footer.RowStyles.Add(new RowStyle(SizeType.Percent, 100));
        layout.Controls.Add(footer, 0, 2);

        status = new Label { Dock = DockStyle.Fill, Margin = Padding.Empty, ForeColor = Mist, TextAlign = ContentAlignment.MiddleLeft };
        footer.Controls.Add(status, 0, 0);
        var actions = new FlowLayoutPanel { Dock = DockStyle.Fill, Margin = Padding.Empty, WrapContents = false };
        var settings = ButtonWithStyle("Settings", 92);
        var backup = ButtonWithStyle("Back Up…", 102);
        var exit = ButtonWithStyle("Exit", 70);
        actions.Controls.AddRange(new Control[] { settings, backup, exit });
        footer.Controls.Add(actions, 0, 1);

        var play = ButtonWithStyle("PLAY", 145);
        play.Dock = DockStyle.Fill;
        play.BackColor = Color.FromArgb(30, 64, 83);
        play.FlatAppearance.BorderColor = Gold;
        play.ForeColor = Gold;
        play.Font = new Font("Georgia", 18, FontStyle.Bold);
        play.AccessibleName = "Play NWNAnalog";
        footer.Controls.Add(play, 1, 0);
        footer.SetRowSpan(play, 2);
        AcceptButton = play;

        settings.Click += (sender, e) => Configure(false);
        backup.Click += (sender, e) => Configure(true);
        exit.Click += (sender, e) => Close();
        play.Click += async (sender, e) => await Play();
        RefreshStatus();
    }

    private static Button ButtonWithStyle(string caption, int width)
    {
        var button = new Button {
            Text = caption, Size = new Size(width, 31), Margin = new Padding(0, 0, 7, 0),
            BackColor = Ink, ForeColor = Mist, FlatStyle = FlatStyle.Flat
        };
        button.FlatAppearance.BorderColor = Line;
        button.FlatAppearance.MouseOverBackColor = Color.FromArgb(52, 67, 77);
        return button;
    }

    private void RefreshStatus()
    {
        status.Text = folders.Ready ? "Ready to play" : "Choose your game and Documents folders to get started.";
    }

    private bool Configure(bool backup)
    {
        using (var setup = new SetupWindow(folders, backup))
        {
            if (setup.ShowDialog(this) != DialogResult.OK) return false;
            folders = setup.Saved;
        }
        RefreshStatus();
        return true;
    }

    private async Task Play()
    {
        if (!folders.Ready && !Configure(false)) return;
        string data = folders.Data;
        Hide();
        try
        {
            int exit = await Task.Run(() => Launcher.RunClient(data, false));
            if (exit != 0)
                throw new IOException("The client exited with an error. See the logs in " + Path.Combine(data, "logs") + ".");
            Close();
        }
        catch (Exception error)
        {
            Show();
            status.Text = "Client startup failed";
            MessageBox.Show(this, error.Message, "NWNAnalog", MessageBoxButtons.OK, MessageBoxIcon.Error);
        }
    }

    protected override void Dispose(bool disposing)
    {
        base.Dispose(disposing);
        if (disposing && artwork != null) artwork.Dispose();
    }
}

internal sealed class SetupWindow : Form
{
    private readonly TextBox game;
    private readonly TextBox profile;
    private readonly TextBox data;
    private readonly CheckBox firstBackup;
    private readonly CheckBox includeNWSync;
    private readonly CheckBox quiet;
    private readonly FlowLayoutPanel rate;
    private readonly Label status;
    private readonly TableLayoutPanel layout;
    private readonly Button backup;
    private readonly Button importExisting;
    private readonly Button save;
    private readonly Button cancel;
    private readonly NumericUpDown speed;
    private readonly Button pause;
    private readonly ProgressBar overallBar;
    private readonly ProgressBar fileBar;
    private readonly Label currentFile;
    private BackupControl backupControl;
    private bool importing;

    internal LauncherFolders Saved { get; private set; }

    internal SetupWindow(LauncherFolders folders, bool backupFocus)
    {
        Text = backupFocus ? "Back Up NWN Documents" : folders.Configured ? "NWNAnalog Settings" : "Set up NWNAnalog";
        StartPosition = FormStartPosition.CenterParent;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        MinimizeBox = false;
        MaximizeBox = false;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        Font = SystemFonts.MessageBoxFont;
        layout = new TableLayoutPanel { AutoSize = true, ColumnCount = 2, Padding = new Padding(16), Dock = DockStyle.Fill };
        Controls.Add(layout);
        game = FolderRow("Neverwinter Nights installation", folders.Install);
        profile = FolderRow("NWN Documents folder", folders.Profile);
        data = FolderRow("NWNAnalog data folder", folders.Data, true);
        Wide(new Label { AutoSize = true, MaximumSize = new Size(580, 0),
            Text = "The data folder holds NWNAnalog settings, downloads, logs, and backups." });
        if (!backupFocus)
        {
            importExisting = new Button { AutoSize = true, Text = "Import Existing NWNAnalog Settings…" };
            Wide(importExisting);
            importExisting.Click += async (sender, e) => await ImportExisting();
        }
        firstBackup = new CheckBox { AutoSize = true, Text = "Back up NWN Documents before saving" };
        if (!folders.Configured && !backupFocus) Wide(firstBackup);
        Wide(new Label { AutoSize = true, MaximumSize = new Size(580, 0),
            Text = "Backups go into Backups in the selected data folder. Close the original game first." });

        includeNWSync = new CheckBox { AutoSize = true, Text = "Include the stock NWSync cache" };
        quiet = new CheckBox { AutoSize = true, Text = "Limit copy speed for background use" };
        Wide(includeNWSync);
        Wide(quiet);
        rate = new FlowLayoutPanel { AutoSize = true, WrapContents = false, Visible = false };
        rate.Controls.Add(new Label { AutoSize = true, Text = "Speed limit (MiB/s)", Margin = new Padding(3, 6, 6, 0) });
        speed = new NumericUpDown { Minimum = 1, Maximum = 64, Value = 8, Width = 64 };
        rate.Controls.Add(speed);
        Wide(rate);
        quiet.CheckedChanged += (sender, e) => rate.Visible = quiet.Checked;
        speed.ValueChanged += (sender, e) => { if (backupControl != null) backupControl.Speed = (int)speed.Value; };
        status = new Label { AutoSize = true, MaximumSize = new Size(580, 0) };
        Wide(status);
        overallBar = new ProgressBar { Width = 580, Visible = false };
        currentFile = new Label { Width = 580, Height = 22, AutoEllipsis = true, Visible = false };
        fileBar = new ProgressBar { Width = 580, Visible = false };
        Wide(overallBar);
        Wide(currentFile);
        Wide(fileBar);

        var actions = new FlowLayoutPanel { AutoSize = true, WrapContents = false };
        backup = new Button { AutoSize = true, Text = "Back Up Now" };
        save = new Button { AutoSize = true, Text = "Save" };
        pause = new Button { AutoSize = true, Text = "Pause", Visible = false };
        cancel = new Button { AutoSize = true, Text = "Close", DialogResult = DialogResult.Cancel };
        actions.Controls.AddRange(new Control[] { backup, save, pause, cancel });
        Wide(actions);
        CancelButton = cancel;
        AcceptButton = backupFocus ? backup : save;
        if (backupFocus) Shown += (sender, e) => backup.Focus();

        FormClosing += (sender, e) =>
        {
            if (importing)
            {
                e.Cancel = true;
                return;
            }
            if (backupControl == null) return;
            e.Cancel = true;
            CancelBackup();
        };
        cancel.Click += (sender, e) => CancelBackup();
        pause.Click += (sender, e) =>
        {
            if (backupControl == null || backupControl.Canceled) return;
            if (backupControl.Paused)
            {
                backupControl.Resume();
                pause.Text = "Pause";
                status.Text = "Resuming backup…";
            }
            else
            {
                backupControl.Pause();
                pause.Text = "Resume";
                status.Text = "Backup paused";
            }
        };
        backup.Click += async (sender, e) => await Backup();
        save.Click += async (sender, e) =>
        {
            try
            {
                string installRoot = Launcher.FullFolder(game.Text);
                string profileRoot = Launcher.FullFolder(profile.Text);
                string dataRoot = Launcher.ValidateData(data.Text, profileRoot);
                if (!Launcher.ValidInstall(installRoot))
                    throw new IOException("Choose the installed game folder containing data and bin.");
                if (!Directory.Exists(profileRoot))
                    throw new IOException("Choose an existing NWN Documents folder.");
                if (firstBackup.Checked && !await Backup()) return;
                Saved = Launcher.Save(installRoot, profileRoot, dataRoot);
                DialogResult = DialogResult.OK;
            }
            catch (Exception error) { status.Text = error.Message; }
        };
    }

    private async Task ImportExisting()
    {
        string target;
        try
        {
            target = Launcher.ValidateData(data.Text, profile.Text);
            if (!String.IsNullOrWhiteSpace(game.Text))
            {
                string install = Launcher.FullFolder(game.Text);
                if (Launcher.SameOrInside(target, install) || Launcher.SameOrInside(install, target))
                    throw new IOException("Choose a data folder separate from the original game installation.");
            }
        }
        catch (IOException error) { status.Text = error.Message; return; }
        catch (Exception) { status.Text = "Choose a valid NWNAnalog data folder."; return; }

        bool preferences;
        bool logins;
        using (var dialog = new ProfileImportDialog(target))
        {
            if (dialog.ShowDialog(this) != DialogResult.OK) return;
            preferences = dialog.Preferences;
            logins = dialog.Logins;
        }

        importing = true;
        status.Text = "Importing selected NWNAnalog settings…";
        layout.Enabled = false;
        try
        {
            var result = await Task.Run(() => Launcher.ImportExisting(target, preferences, logins));
            var summary = new StringBuilder();
            if (preferences)
                summary.AppendLine(DescribeImport("Game preferences", result.PreferencesImported, result.PreferencesSkipped,
                    result.PreferencesAlreadyImported, result.PreferencesUnavailable));
            if (logins)
                summary.AppendLine(DescribeImport("Saved logins", result.LoginsImported, result.LoginsSkipped,
                    result.LoginsAlreadyImported, result.LoginsUnavailable));
            summary.Append("Save any folder changes before starting the game.");
            status.Text = summary.ToString();
        }
        catch (Exception)
        {
            status.Text = "Could not import the selected settings. Close any running clients and check that the data folder is writable.";
        }
        finally
        {
            layout.Enabled = true;
            importing = false;
        }
    }

    private static string DescribeImport(string category, int imported, int skipped, bool completed, bool unavailable)
    {
        if (completed) return category + " were already imported into this data folder.";
        if (unavailable) return "No compatible " + category.ToLowerInvariant() + " were available to import.";
        return String.Format("{0} · {1} imported, {2} skipped.", category, imported, skipped);
    }

    private async Task<bool> Backup()
    {
        try
        {
            string folder = Launcher.FullFolder(profile.Text);
            string dataRoot = Launcher.ValidateData(data.Text, folder);
            string destination = Path.Combine(dataRoot, "Backups");
            if (!Directory.Exists(folder))
                throw new IOException("Choose an existing NWN Documents folder.");
            if (!String.IsNullOrWhiteSpace(game.Text) && Launcher.SameOrInside(dataRoot, Launcher.FullFolder(game.Text)))
                throw new IOException("Choose a data folder outside the original game installation.");
            bool copyCache = includeNWSync.Checked;
            bool quietCopy = quiet.Checked;
            if (MessageBox.Show(this,
                    "Copy " + folder + "\n\nto " + destination + "?" + (copyCache ? "\n\nIncludes the stock NWSync cache." : ""),
                    "Back up NWN Documents", MessageBoxButtons.OKCancel) != DialogResult.OK)
                return false;
            return await RunBackup(folder, dataRoot, copyCache, quietCopy);
        }
        catch (Exception error) { status.Text = error.Message; return false; }
    }

    private async Task<bool> RunBackup(string folder, string dataRoot, bool copyCache, bool quietCopy)
    {
        var owner = Handle;
        using (var control = new BackupControl { Speed = (int)speed.Value })
        {
            backupControl = control;
            game.ReadOnly = profile.ReadOnly = data.ReadOnly = true;
            foreach (Control child in layout.Controls)
                if (child is Button) child.Enabled = false;
            firstBackup.Enabled = backup.Enabled = save.Enabled = includeNWSync.Enabled = quiet.Enabled = false;
            cancel.DialogResult = DialogResult.None;
            cancel.Text = "Cancel Backup";
            pause.Text = "Pause";
            pause.Enabled = pause.Visible = quietCopy;
            overallBar.Value = fileBar.Value = 0;
            overallBar.Style = ProgressBarStyle.Marquee;
            overallBar.Visible = fileBar.Visible = currentFile.Visible = quietCopy;
            currentFile.Text = "";
            status.Text = "Scanning NWN Documents…";
            var progress = new Progress<BackupProgress>(update =>
            {
                if (backupControl != control || control.Canceled || control.Paused) return;
                if (quietCopy) ShowProgress(update);
                else status.Text = update.Scanning
                    ? String.Format("Scanning NWN Documents… {0:N0} files found", update.TotalFiles)
                    : "Copying with Windows…";
            });
            try
            {
                var destination = await Task.Factory.StartNew(
                    () => quietCopy
                        ? DocumentsBackup.Copy(folder, control, progress, copyCache, dataRoot)
                        : DocumentsBackup.CopyWithWindows(folder, control, progress, copyCache, owner, true, dataRoot),
                    CancellationToken.None, TaskCreationOptions.LongRunning, TaskScheduler.Default);
                overallBar.Style = ProgressBarStyle.Continuous;
                overallBar.Value = fileBar.Value = 100;
                status.Text = "Backup saved to\n" + destination;
                return true;
            }
            catch (OperationCanceledException)
            {
                status.Text = "Backup canceled. Any partial copy stays in the Backups folder.";
                return false;
            }
            catch (Exception error) { status.Text = error.Message; return false; }
            finally
            {
                backupControl = null;
                pause.Visible = false;
                overallBar.Style = ProgressBarStyle.Continuous;
                game.ReadOnly = profile.ReadOnly = data.ReadOnly = false;
                foreach (Control child in layout.Controls)
                    if (child is Button) child.Enabled = true;
                firstBackup.Enabled = backup.Enabled = save.Enabled = cancel.Enabled = includeNWSync.Enabled = quiet.Enabled = true;
                cancel.DialogResult = DialogResult.Cancel;
                cancel.Text = "Close";
            }
        }
    }

    private void CancelBackup()
    {
        if (backupControl == null) return;
        backupControl.Cancel();
        cancel.Enabled = pause.Enabled = false;
        status.Text = "Canceling backup…";
    }

    private void ShowProgress(BackupProgress update)
    {
        if (update.Scanning)
        {
            status.Text = String.Format("Scanning NWN Documents… {0:N0} files found", update.TotalFiles);
            return;
        }
        overallBar.Style = ProgressBarStyle.Continuous;
        int percentage = update.TotalBytes > 0
            ? Percent(update.BytesCopied, update.TotalBytes)
            : Percent(update.FilesCopied, update.TotalFiles);
        overallBar.Value = Math.Min(99, percentage);
        currentFile.Text = update.File;
        fileBar.Value = Percent(update.FileBytesCopied, update.FileBytes);
        status.Text = String.Format("{0:N0} of {1:N0} files · {2:N1} of {3:N1} MiB copied",
            update.FilesCopied, update.TotalFiles, update.BytesCopied / 1048576.0, update.TotalBytes / 1048576.0);
    }

    private static int Percent(long completed, long total)
    {
        return total == 0 ? 100 : (int)Math.Min(100, completed * 100.0 / total);
    }

    private TextBox FolderRow(string caption, string initial, bool allowNew = false)
    {
        Wide(new Label { AutoSize = true, Text = caption });
        var text = new TextBox { Width = 485, Text = initial, AccessibleName = caption };
        var browse = new Button { AutoSize = true, Text = "Browse…", AccessibleName = "Browse for " + caption };
        layout.Controls.Add(text);
        layout.Controls.Add(browse);
        browse.Click += (sender, e) =>
        {
            using (var picker = new FolderBrowserDialog { Description = caption, SelectedPath = text.Text, ShowNewFolderButton = allowNew })
                if (picker.ShowDialog(this) == DialogResult.OK) text.Text = picker.SelectedPath;
        };
        return text;
    }

    private void Wide(Control control)
    {
        layout.Controls.Add(control);
        layout.SetColumnSpan(control, 2);
    }
}


internal sealed class ProfileImportDialog : Form
{
    private readonly CheckBox preferences;
    private readonly CheckBox logins;

    internal bool Preferences { get { return preferences.Checked; } }
    internal bool Logins { get { return logins.Checked; } }

    internal ProfileImportDialog(string destination)
    {
        Text = "Import Existing NWNAnalog Settings";
        StartPosition = FormStartPosition.CenterParent;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        MinimizeBox = false;
        MaximizeBox = false;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        Font = SystemFonts.MessageBoxFont;

        string appData = Environment.GetFolderPath(Environment.SpecialFolder.ApplicationData);
        string developer = Path.Combine(appData, "Godot", "app_userdata", "NWN Native Engine Prototype");
        bool prefsExist = !String.IsNullOrEmpty(appData) &&
            (File.Exists(Path.Combine(developer, "native-options.cfg"))
            || File.Exists(Path.Combine(developer, "native-menu-layout.cfg"))
            || File.Exists(Path.Combine(developer, "native-character-lobby.cfg")));
        bool loginsExist = !String.IsNullOrEmpty(appData) &&
            File.Exists(Path.Combine(appData, "nwn-model-viewer-research", "client-settings.json"));
        var panel = new FlowLayoutPanel { AutoSize = true, FlowDirection = FlowDirection.TopDown, WrapContents = false, Padding = new Padding(16) };
        Controls.Add(panel);
        panel.Controls.Add(new Label { AutoSize = true, MaximumSize = new Size(470, 0), Text = "Close the running game before importing. Destination: " + destination });
        preferences = new CheckBox { AutoSize = true, Text = "Game preferences", Checked = prefsExist, Enabled = prefsExist };
        logins = new CheckBox { AutoSize = true, Text = "Saved logins", Checked = loginsExist, Enabled = loginsExist };
        panel.Controls.Add(preferences);
        panel.Controls.Add(new Label { AutoSize = true, MaximumSize = new Size(470, 0),
            Text = "Copies your existing graphics, controls, and UI settings. This can replace current preferences in the selected data folder." });
        panel.Controls.Add(logins);
        panel.Controls.Add(new Label { AutoSize = true, MaximumSize = new Size(470, 0),
            Text = "Adds compatible Windows-protected logins. Existing saved logins stay as they are. Unavailable keys can be entered again in Login Profiles." });
        if (!prefsExist && !loginsExist)
            panel.Controls.Add(new Label { AutoSize = true, Text = "No existing NWNAnalog settings were found for this Windows account." });

        var actions = new FlowLayoutPanel { AutoSize = true, WrapContents = false };
        var import = new Button { AutoSize = true, Text = "Import Selected", DialogResult = DialogResult.OK, Enabled = prefsExist || loginsExist };
        var cancel = new Button { AutoSize = true, Text = "Cancel", DialogResult = DialogResult.Cancel };
        actions.Controls.Add(import);
        actions.Controls.Add(cancel);
        panel.Controls.Add(actions);
        preferences.CheckedChanged += (sender, e) => import.Enabled = Preferences || Logins;
        logins.CheckedChanged += (sender, e) => import.Enabled = Preferences || Logins;
        AcceptButton = import;
        CancelButton = cancel;
    }
}
