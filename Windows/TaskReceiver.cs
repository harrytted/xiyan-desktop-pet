using System;
using System.IO;
using System.IO.Pipes;
using System.Threading;
using System.Threading.Tasks;
using System.Windows.Threading;

namespace XiyanDesktopPet;

internal sealed class TaskReceiver : IDisposable
{
    private readonly CancellationTokenSource stopping = new();
    private readonly Task[] listeners;

    internal TaskReceiver(Action<Guid, TaskPhase> deliver)
    {
        var ui = Dispatcher.CurrentDispatcher;
        var token = stopping.Token;
        listeners = new Task[8];
        for (int i = 0; i < listeners.Length; i++)
            listeners[i] = Task.Run(() => ReceiveAsync(ui, deliver, token));
    }

    private static async Task ReceiveAsync(Dispatcher ui, Action<Guid, TaskPhase> deliver, CancellationToken token)
    {
        var buffer = new byte[1];
        try
        {
            while (!token.IsCancellationRequested)
            {
                var id = Guid.NewGuid();
                var active = false;

                using var pipe = new NamedPipeServerStream(TaskFeed.PipeName, PipeDirection.In, 8,
                    PipeTransmissionMode.Byte, PipeOptions.Asynchronous | PipeOptions.CurrentUserOnly);
                try
                {
                    await pipe.WaitForConnectionAsync(token);
                    while (await pipe.ReadAsync(buffer, token) > 0)
                    {
                        var phase = (TaskPhase)buffer[0];
                        switch (phase)
                        {
                            case TaskPhase.Working when !active:
                                active = true;
                                await ui.InvokeAsync(() => deliver(id, phase), DispatcherPriority.Normal, token);
                                break;
                            case TaskPhase.Finished or TaskPhase.Failed or TaskPhase.Interrupted when active:
                                active = false;
                                await ui.InvokeAsync(() => deliver(id, phase), DispatcherPriority.Normal, token);
                                break;
                        }
                    }
                }
                catch (IOException) { }
                finally
                {
                    if (active && !token.IsCancellationRequested)
                        await ui.InvokeAsync(() => deliver(id, TaskPhase.Interrupted), DispatcherPriority.Normal, token);
                }
            }
        }
        catch (OperationCanceledException) when (token.IsCancellationRequested || ui.HasShutdownStarted) { }
        catch (IOException) { }
        catch (UnauthorizedAccessException) { }
    }

    public void Dispose()
    {
        stopping.Cancel();
        _ = Task.WhenAll(listeners).ContinueWith(_ => stopping.Dispose(), TaskScheduler.Default);
    }
}
