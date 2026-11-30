using System;
using System.Diagnostics;
using System.Drawing;
using System.IO;
using System.Text;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Forms;

internal static class Launcher
{
    internal static readonly string Bundle = Path.GetFullPath(AppDomain.CurrentDomain.BaseDirectory);
    private static readonly string Config = Path.Combine(Bundle, "Data", "config", "folders.txt");

    [STAThread]
    private static int Main(string[] args)
    {
        bool smoke = args.Length == 1 && args[0] == "--menu-smoke";
        bool backupSmoke = args.Length == 1 && args[0] == "--backup-smoke";
        try
        {
            string[] folders = File.Exists(Config) ? File.ReadAllLines(Config) : new string[0];
            bool configured = folders.Length == 2;
            if (backupSmoke)
            {
                if (!configured) return 2;
                using (var backup = new BackupControl()) DocumentsBackup.Copy(folders[1], backup);
                return 0;
            }
            if (smoke)
                return configured ? RunClient(true) : 2;

            Application.EnableVisualStyles();
            Application.SetCompatibleTextRenderingDefault(false);
            bool backups = Array.IndexOf(args, "--backup") >= 0;
            bool settings = backups || Array.IndexOf(args, "--settings") >= 0
                || (Control.ModifierKeys & Keys.Shift) != 0;
            if (settings || !configured || !ValidInstall(folders[0]) || !Directory.Exists(folders[1]))
            {
                using (var window = new SetupWindow(folders, !configured, settings, backups))
                {
                    if (window.ShowDialog() != DialogResult.OK || settings) return 0;
                }
            }
            int exit = RunClient(false);
            if (exit != 0)
                MessageBox.Show("The client exited with an error. See Data\\logs for details.", "NWNAnalog", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return exit;
        }
        catch (Exception error)
        {
            if (!smoke && !backupSmoke)
                MessageBox.Show(error.Message, "NWNAnalog", MessageBoxButtons.OK, MessageBoxIcon.Error);
            return 1;
        }
    }

    private static int RunClient(bool smoke)
    {
        string script = Path.Combine(Bundle, "runtime", "godot-client", "tools", "portable-bootstrap.cjs");
        var info = new ProcessStartInfo(Path.Combine(Bundle, "runtime", "node", "node.exe"), Quote(script) + (smoke ? " --menu-smoke" : ""));
        info.WorkingDirectory = Bundle;
        info.UseShellExecute = false;
        info.CreateNoWindow = true;
        info.EnvironmentVariables.Remove("NODE_OPTIONS");
        info.EnvironmentVariables.Remove("NODE_PATH");
        info.EnvironmentVariables.Remove("ELECTRON_RUN_AS_NODE");
        using (var child = Process.Start(info))
        {
            child.WaitForExit();
            return child.ExitCode;
        }
    }

    internal static string FullFolder(string folder)
    {
        var full = Path.GetFullPath(folder.Trim());
        return full.Length == Path.GetPathRoot(full).Length ? full : full.TrimEnd('\\', '/');
    }

    internal static bool ValidInstall(string folder)
    {
        return File.Exists(Path.Combine(folder, "data", "nwn_base.key"))
            && File.Exists(Path.Combine(folder, "bin", "win32", "nwmain.exe"))
            && File.Exists(Path.Combine(folder, "bin", "win32", "build.txt"));
    }

    internal static string DefaultInstall()
    {
        var candidate = Path.Combine(Environment.GetFolderPath(Environment.SpecialFolder.ProgramFilesX86),
            "Steam", "steamapps", "common", "Neverwinter Nights");
        return ValidInstall(candidate) ? candidate : "";
    }

    internal static string DefaultDocuments()
    {
        var documents = Environment.GetFolderPath(Environment.SpecialFolder.MyDocuments);
        var regular = Path.Combine(documents, "Neverwinter Nights");
        var alternate = regular + ".0";
        if (File.Exists(Path.Combine(alternate, "nwsync", "nwsyncmeta.sqlite3"))) return alternate;
        return Directory.Exists(alternate) && !Directory.Exists(regular) ? alternate : regular;
    }

    internal static void Save(string install, string profile)
    {
        Directory.CreateDirectory(Path.GetDirectoryName(Config));
        var temporary = Config + "." + Guid.NewGuid().ToString("N") + ".tmp";
        try
        {
            File.WriteAllLines(temporary, new[] { install, profile }, new UTF8Encoding(false));
            if (File.Exists(Config)) File.Replace(temporary, Config, null);
            else File.Move(temporary, Config);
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

internal sealed class SetupWindow : Form
{
    private readonly TextBox game;
    private readonly TextBox profile;
    private readonly CheckBox firstBackup;
    private readonly Label status;
    private readonly TableLayoutPanel layout;
    private readonly Button backup;
    private readonly Button save;
    private readonly Button cancel;
    private readonly NumericUpDown speed;
    private readonly Button pause;
    private readonly ProgressBar overallBar;
    private readonly ProgressBar fileBar;
    private readonly Label currentFile;
    private BackupControl backupControl;

    internal SetupWindow(string[] saved, bool firstRun, bool settings, bool backupFocus)
    {
        Text = firstRun ? "Set up NWNAnalog" : "NWNAnalog Settings";
        StartPosition = FormStartPosition.CenterScreen;
        AutoSize = true;
        AutoSizeMode = AutoSizeMode.GrowAndShrink;
        MinimizeBox = false;
        MaximizeBox = false;
        FormBorderStyle = FormBorderStyle.FixedDialog;
        Font = SystemFonts.MessageBoxFont;
        layout = new TableLayoutPanel { AutoSize = true, ColumnCount = 2, Padding = new Padding(16), Dock = DockStyle.Fill };
        Controls.Add(layout);
        game = FolderRow("Neverwinter Nights installation", saved.Length == 2 ? saved[0] : Launcher.DefaultInstall());
        profile = FolderRow("NWN Documents folder", saved.Length == 2 ? saved[1] : Launcher.DefaultDocuments());
        firstBackup = new CheckBox { AutoSize = true, Text = "Back up NWN Documents before starting" };
        if (firstRun && !settings) Wide(firstBackup);
        Wide(new Label { AutoSize = true, MaximumSize = new Size(580, 0),
            Text = "Backups are stored in Data\\Backups. Close the original game first so the copy is consistent." });
        var rate = new FlowLayoutPanel { AutoSize = true, WrapContents = false };
        rate.Controls.Add(new Label { AutoSize = true, Text = "Backup speed limit (MiB/s)", Margin = new Padding(3, 6, 6, 0) });
        speed = new NumericUpDown { Minimum = 1, Maximum = 64, Value = 8, Width = 64 };
        rate.Controls.Add(speed);
        Wide(rate);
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
        backup = new Button { AutoSize = true, Text = "Back Up Now…" };
        save = new Button { AutoSize = true, Text = settings ? "Save" : "Start Client" };
        pause = new Button { AutoSize = true, Text = "Pause", Visible = false };
        cancel = new Button { AutoSize = true, Text = settings ? "Close" : "Cancel", DialogResult = DialogResult.Cancel };
        actions.Controls.AddRange(new Control[] { backup, save, pause, cancel });
        Wide(actions);
        CancelButton = cancel;
        AcceptButton = save;
        if (backupFocus) Shown += (sender, e) => backup.Focus();
        FormClosing += (sender, e) =>
        {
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
        backup.Click += async (sender, e) => { if (ConfirmBackup()) await Backup(); };
        save.Click += async (sender, e) =>
        {
            try
            {
                if (string.IsNullOrWhiteSpace(game.Text) || !Launcher.ValidInstall(Launcher.FullFolder(game.Text)))
                    throw new IOException("Choose the installed game folder containing data and bin.");
                if (string.IsNullOrWhiteSpace(profile.Text) || !Directory.Exists(profile.Text.Trim()))
                    throw new IOException("Choose the NWN Documents folder.");
                if (firstBackup.Checked && !await Backup()) return;
                Launcher.Save(Launcher.FullFolder(game.Text), Launcher.FullFolder(profile.Text));
                DialogResult = DialogResult.OK;
            }
            catch (Exception error) { status.Text = error.Message; }
        };
    }

    private bool ConfirmBackup()
    {
        return MessageBox.Show(this, "Copy this folder to Data\\Backups?\n\n" + profile.Text,
            "Back up NWN Documents", MessageBoxButtons.OKCancel) == DialogResult.OK;
    }

    private async Task<bool> Backup()
    {
        if (string.IsNullOrWhiteSpace(profile.Text))
        {
            status.Text = "Choose the NWN Documents folder.";
            return false;
        }
        var folder = profile.Text;
        var idleText = cancel.Text;
        using (var control = new BackupControl { Speed = (int)speed.Value })
        {
            backupControl = control;
            game.ReadOnly = profile.ReadOnly = true;
            foreach (Control child in layout.Controls)
                if (child is Button) child.Enabled = false;
            firstBackup.Enabled = backup.Enabled = save.Enabled = false;
            cancel.DialogResult = DialogResult.None;
            cancel.Text = "Cancel Backup";
            cancel.Focus();
            pause.Text = "Pause";
            pause.Enabled = pause.Visible = true;
            overallBar.Value = fileBar.Value = 0;
            overallBar.Style = ProgressBarStyle.Marquee;
            overallBar.Visible = fileBar.Visible = currentFile.Visible = true;
            currentFile.Text = "";
            status.Text = "Scanning NWN Documents…";
            var progress = new Progress<BackupProgress>(update =>
            {
                if (backupControl == control && !control.Canceled && !control.Paused) ShowProgress(update);
            });
            try
            {
                var destination = await Task.Factory.StartNew(
                    () => DocumentsBackup.Copy(folder, control, progress),
                    CancellationToken.None, TaskCreationOptions.LongRunning, TaskScheduler.Default);
                overallBar.Style = ProgressBarStyle.Continuous;
                overallBar.Value = fileBar.Value = 100;
                status.Text = "Backup saved to\n" + destination;
                return true;
            }
            catch (OperationCanceledException)
            {
                status.Text = "Backup canceled. Any partial copy stays in Data\\Backups.";
                return false;
            }
            catch (Exception error) { status.Text = error.Message; return false; }
            finally
            {
                backupControl = null;
                pause.Visible = false;
                overallBar.Style = ProgressBarStyle.Continuous;
                game.ReadOnly = profile.ReadOnly = false;
                foreach (Control child in layout.Controls)
                    if (child is Button) child.Enabled = true;
                firstBackup.Enabled = backup.Enabled = save.Enabled = cancel.Enabled = true;
                cancel.DialogResult = DialogResult.Cancel;
                cancel.Text = idleText;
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
            status.Text = string.Format("Scanning NWN Documents… {0:N0} files found", update.TotalFiles);
            return;
        }
        overallBar.Style = ProgressBarStyle.Continuous;
        int percentage = update.TotalBytes > 0
            ? Percent(update.BytesCopied, update.TotalBytes)
            : Percent(update.FilesCopied, update.TotalFiles);
        overallBar.Value = Math.Min(99, percentage);
        currentFile.Text = update.File;
        fileBar.Value = Percent(update.FileBytesCopied, update.FileBytes);
        status.Text = string.Format("{0:N0} of {1:N0} files · {2:N1} of {3:N1} MiB copied",
            update.FilesCopied, update.TotalFiles, update.BytesCopied / 1048576.0, update.TotalBytes / 1048576.0);
    }

    private static int Percent(long completed, long total)
    {
        return total == 0 ? 100 : (int)Math.Min(100, completed * 100.0 / total);
    }

    private TextBox FolderRow(string caption, string initial)
    {
        Wide(new Label { AutoSize = true, Text = caption });
        var text = new TextBox { Width = 485, Text = initial };
        var browse = new Button { AutoSize = true, Text = "Browse…" };
        layout.Controls.Add(text);
        layout.Controls.Add(browse);
        browse.Click += (sender, e) =>
        {
            using (var picker = new FolderBrowserDialog { Description = caption, SelectedPath = text.Text, ShowNewFolderButton = false })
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
