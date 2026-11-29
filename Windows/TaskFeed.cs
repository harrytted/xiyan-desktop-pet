using System.Diagnostics;

namespace XiyanDesktopPet;

internal enum TaskPhase : byte { Working = 1, Finished, Failed, Interrupted }

internal static class TaskFeed
{
    internal static readonly string PipeName = $"XiyanDesktopPet.Tasks.{Process.GetCurrentProcess().SessionId}";
}
