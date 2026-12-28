using System.Numerics;
using CX.Alloy.Db;
using CX.Framework;
using CX.Services.Chat;
using CX.Services.Nameplate;
using CX.Ui;
using NWNAnalog.AlloyHost;

namespace NWNAnalog.Upgrade;

internal static class NameplateTellCheck
{
    // This disclosure has only a name. Point at the last text quad in the
    // actual plate draw without predicting the location or creating a hit.
    private static (int X, int Y) Glyph(Window window, Action present)
    {
        var layer = UiHostService.Windows(window.DrawBand);
        int begin = -1, x = -1, y = -1;
        void Begin() => begin = layer.VertN;
        void End()
        {
            if (begin < 0 || layer.VertN - begin < 6 * VertexBatch.Floats || layer.CmdN == 0) return;
            var cmd = layer.Cmds[layer.CmdN - 1];
            if (cmd.Kind != UiDrawKind.Text || cmd.Count < 6)
                throw new InvalidDataException($"Expected the final name glyph, received {cmd.Kind}.");
            int a = (cmd.First + cmd.Count - 6) * VertexBatch.Floats, c = a + 2 * VertexBatch.Floats;
            x = (int)((layer.Verts[a] + layer.Verts[c]) / 2 + cmd.OffX);
            y = (int)((layer.Verts[a + 1] + layer.Verts[c + 1]) / 2 + cmd.OffY);
        }
        var draw = window.DrawContent;
        window.DrawContent = (Action)Begin + draw + End;
        try { present(); }
        finally { window.DrawContent = draw; }
        if (x < 0 || x >= TextRig.ViewportW || y < 0 || y >= TextRig.ViewportH || UiHost.HitTest(x, y) != null)
            throw new InvalidDataException($"Expected an uncovered name glyph at {x},{y}.");
        return (x, y);
    }

    internal static void Run(PlateInput input, PlateObject actor, string name, Window window, Action present,
        ChatConnection chat, ChatCompletionCheck.CheckKey check)
    {
        if (NameplateKnobs.ClickToTell.Enforced || NameplateKnobs.ClickToTell.V || actor.Damage >= 0 ||
            actor.Portrait.Length != 0 || input.Cutscene || actor.Anchor == null || ChatService.WantsKey ||
            chat.Events.Count != 0 || UiHost.HasPointerGrab)
            throw new InvalidDataException("Expected an idle chat area with click-to-Tell disabled.");
        int sent = chat.Sent;
        var eye = DbCamera.PosOf(input.Camera);
        var rot = DbCamera.RotOf(input.Camera);
        var identity = actor.Identity;
        string expected = $"/t \"{name}\" ";
        bool Click(int x, int y)
        {
            bool press = LiveClient.RouteHudPointer(null, 1, true, x, y, 0, false, false);
            bool grabbed = UiHost.HasPointerGrab;
            bool release = LiveClient.RouteHudPointer(null, 1, false, x, y, 0, false, false);
            if (grabbed != press || release != press || UiHost.HasPointerGrab || ChatService.WantsKey != press)
                throw new InvalidDataException($"Unexpected name click at {x},{y}, press={press} grab={grabbed} release={release} key={ChatService.WantsKey}.");
            if (press)
            {
                if (ChatService.Edit.Text != expected)
                    throw new InvalidDataException($"Unexpected plate Tell length {ChatService.Edit.Length}.");
                ChatSendCheck.Edge(chat, true);
                check(5, expected, ctrl: true);
                check(3, "");
                check(2, "");
                ChatSendCheck.Edge(chat, false);
            }
            if (ChatService.WantsKey || chat.Sent != sent || chat.Events.Count != 0 || ChatService.Edit.Length != 0)
                throw new InvalidDataException("Nameplate left a draft or sent a message.");
            return press;
        }

        try
        {
            DbCamera.SetOrientation(input.Camera, Quaternion.Identity);
            // The stock chat window covers the centre of the small test viewport.
            // Use CX's own camera ray to approach from its exposed right edge.
            var ray = DbCamera.MouseDir(input.Camera, (int)TextRig.ViewportW - 100,
                (int)TextRig.ViewportH / 2, 0, 0, TextRig.ViewportW, TextRig.ViewportH);
            DbCamera.SetPosition(input.Camera, actor.Anchor.Value - ray * 6);
            NameplateService.NoteStandalone(actor.Id);
            present();
            var shown = NameplateService.ObservedPlate(actor.Id);
            if (shown is not { Alive: true, Plated: true, HasWorld: true, DistanceFade: > 0 } ||
                shown.Identity != identity || shown.Plain != name)
                throw new InvalidDataException("The name-only Wizard did not reach the table.");
            if (shown.Alpha == 0)
            {
                long tick = Environment.TickCount64;
                if (!SpinWait.SpinUntil(() => Environment.TickCount64 > tick, 1000))
                    throw new InvalidDataException("No new tick for the nameplate fade.");
            }
            var off = Glyph(window, present);
            if (Click(off.X, off.Y) || !NameplateKnobs.ClickToTell.Enforce("1"))
                throw new InvalidDataException("The opt-in plate setting did not gate the click.");
            var at = Glyph(window, present);
            NameplateService.WithdrawStandalone(actor.Id, identity.NativeLifetime, identity.KnownLifetime + 1);
            if (!Click(at.X, at.Y)) throw new InvalidDataException($"No Tell on the current name at {at}.");
            input.Cutscene = true;
            bool scene = Click(at.X, at.Y);
            input.Cutscene = false;
            actor.NativeLifetime++;
            bool native = Click(at.X, at.Y);
            actor.NativeLifetime = identity.NativeLifetime;
            actor.KnownLifetime++;
            bool known = Click(at.X, at.Y);
            actor.KnownLifetime = identity.KnownLifetime;
            NameplateService.WithdrawStandalone(actor.Id, identity.NativeLifetime, identity.KnownLifetime);
            input.Objects.Remove(actor.Id);
            bool retired = Click(at.X, at.Y);
            if (NameplateService.ObservedPlate(actor.Id) != null || !scene || !native || !known || !retired)
                throw new InvalidDataException($"Recheck original Tell inputs, cutscene={scene}, native={native}, known={known}, retired={retired}.");
            Console.WriteLine($"CX plate Tell original actor={actor.Id} disabled=quiet current=exact cutscene=opened changed=2 withdrawn=opened cancelled=5 sent=0");
        }
        finally
        {
            NameplateKnobs.ClickToTell.Release();
            actor.NativeLifetime = identity.NativeLifetime;
            actor.KnownLifetime = identity.KnownLifetime;
            input.Objects[actor.Id] = actor;
            input.Cutscene = false;
            DbCamera.SetPosition(input.Camera, eye);
            DbCamera.SetOrientation(input.Camera, rot);
        }
        present();
    }
}
