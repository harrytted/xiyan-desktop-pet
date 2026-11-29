using System.IO.Pipes;
using System.Text;
using System.Text.Json;
using XiyanDesktopPet;

Console.InputEncoding = Encoding.UTF8;
Console.OutputEncoding = new UTF8Encoding(encoderShouldEmitUTF8Identifier: false);

NamedPipeClientStream? pipe = null;
var working = false;
var warned = false;
try
{
    while (Console.ReadLine() is { } line)
    {
        Console.WriteLine(line);
        if (line.Length > 1_048_576) continue;
        var phase = Parse(line);
        if (phase == TaskPhase.Working && (!working || pipe is null))
        {
            working = true;
            Send(phase.Value);
        }
        else if (working && phase is TaskPhase.Finished or TaskPhase.Failed)
        {
            working = false;
            Send(phase.Value);
        }
    }
    if (working) Send(TaskPhase.Interrupted);
}
finally
{
    pipe?.Dispose();
}

void Send(TaskPhase phase)
{
    try
    {
        if (pipe is null)
        {
            pipe = new NamedPipeClientStream(".", TaskFeed.PipeName, PipeDirection.Out, PipeOptions.CurrentUserOnly);
            pipe.Connect(250);
        }
        pipe.WriteByte((byte)phase);
        pipe.Flush();
    }
    catch (Exception error) when (error is TimeoutException or IOException or UnauthorizedAccessException)
    {
        pipe?.Dispose();
        pipe = null;
        if (!warned) Console.Error.WriteLine("溪言桌宠未连接。Codex 输出继续传递到终端。");
        warned = true;
    }
}

static TaskPhase? Parse(string line)
{
    try
    {
        using var document = JsonDocument.Parse(line);
        if (document.RootElement.ValueKind != JsonValueKind.Object
            || !document.RootElement.TryGetProperty("type", out var type)
            || type.ValueKind != JsonValueKind.String)
            return null;
        return type.GetString() switch
        {
            "turn.started" => TaskPhase.Working,
            "turn.completed" => TaskPhase.Finished,
            "turn.failed" => TaskPhase.Failed,
            _ => null
        };
    }
    catch (JsonException) { return null; }
}
