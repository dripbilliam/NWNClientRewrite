namespace NWNAnalog.AlloyHost;

internal sealed unsafe partial class ChatConnection
{
    internal readonly Queue<(string Kind, int Code, long Id, string Name, string Body)> Events = new();
    internal string Paste = "";
    public bool Focused { get; internal set; }

    public string Clipboard
    {
        get => Paste;
        set => Events.Enqueue(("copy", 0, -1, "", value));
    }

    internal void CopyDialogText(string text, bool engineBytes)
    {
        // CX already selected the text. Only an unlaid-out message still has engine markup.
        if (engineBytes)
            text = string.Concat(CX.Services.Chat.Core.ColorRunParser.Parse(text).Select(run => run.Text));
        if (text.Length != 0) Clipboard = text;
    }
}