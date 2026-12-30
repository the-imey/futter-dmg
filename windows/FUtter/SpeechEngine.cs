using System.Collections.Concurrent;
using System.Runtime.InteropServices;

namespace FUtter;

public sealed class SpeechEngine : IDisposable
{
    private readonly BlockingCollection<Action> _queue = new();
    private readonly Thread _worker;
    private readonly FutterCore.EventCallback _callback;
    private IntPtr _handle;
    private GCHandle _self;

    public event Action<string>? EventReceived;

    public SpeechEngine()
    {
        _callback = NativeCallback;
        _self = GCHandle.Alloc(this);
        _worker = new Thread(WorkerLoop)
        {
            IsBackground = true,
            Name = "FUtter-ASR"
        };
        _worker.Start();
    }

    private void WorkerLoop()
    {
        foreach (var action in _queue.GetConsumingEnumerable())
        {
            try
            {
                action();
            }
            catch (Exception ex)
            {
                System.Diagnostics.Debug.WriteLine($"FUtter ASR worker: {ex}");
            }
        }
    }

    private void Enqueue(Action action)
    {
        if (!_queue.IsAddingCompleted)
        {
            _queue.Add(action);
        }
    }

    public void Prepare(string modelPath, string vadPath, string paraPath, string language, Action<string?> completed)
    {
        Enqueue(() =>
        {
            if (_handle != IntPtr.Zero)
            {
                FutterCore.Destroy(_handle);
                _handle = IntPtr.Zero;
            }
            _handle = FutterCore.Create(modelPath, vadPath, paraPath, language, out var error);
            completed(_handle == IntPtr.Zero ? error : null);
        });
    }

    public void Start()
    {
        Enqueue(() =>
        {
            if (_handle != IntPtr.Zero)
            {
                _ = FutterCore.Start(_handle);
            }
        });
    }

    public void Feed(float[] samples)
    {
        if (samples.Length == 0) return;
        Enqueue(() =>
        {
            if (_handle != IntPtr.Zero)
            {
                _ = FutterCore.Push(_handle, samples, _callback, GCHandle.ToIntPtr(_self));
            }
        });
    }

    public void Finish(Action completed)
    {
        Enqueue(() =>
        {
            if (_handle != IntPtr.Zero)
            {
                _ = FutterCore.Finish(_handle, _callback, GCHandle.ToIntPtr(_self));
            }
            completed();
        });
    }

    public void Destroy()
    {
        Enqueue(() =>
        {
            if (_handle != IntPtr.Zero)
            {
                FutterCore.Destroy(_handle);
                _handle = IntPtr.Zero;
            }
        });
    }

    private void NativeCallback(IntPtr user, IntPtr eventJson)
    {
        if (eventJson == IntPtr.Zero) return;
        var json = Marshal.PtrToStringUTF8(eventJson);
        if (!string.IsNullOrEmpty(json))
        {
            EventReceived?.Invoke(json);
        }
    }

    public void Dispose()
    {
        Destroy();
        _queue.CompleteAdding();
        _worker.Join(1000);
        if (_self.IsAllocated)
        {
            _self.Free();
        }
    }
}
