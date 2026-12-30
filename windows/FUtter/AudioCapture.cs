using NAudio.Wave;

namespace FUtter;

public sealed class AudioCapture : IDisposable
{
    private WaveInEvent? _waveIn;
    private bool _running;

    public event Action<float[]>? SamplesAvailable;
    public event Action<float>? LevelChanged;

    public bool IsSupported => WaveInEvent.DeviceCount > 0;

    public void Start()
    {
        if (_running) return;
        if (WaveInEvent.DeviceCount == 0)
            throw new InvalidOperationException("No microphone input was found.");

        _waveIn = new WaveInEvent
        {
            DeviceNumber = 0,
            WaveFormat = new WaveFormat(16000, 16, 1),
            BufferMilliseconds = 40,
            NumberOfBuffers = 4
        };
        _waveIn.DataAvailable += OnDataAvailable;
        _waveIn.RecordingStopped += OnRecordingStopped;
        _waveIn.StartRecording();
        _running = true;
    }

    public void Stop()
    {
        if (!_running) return;
        _running = false;
        try
        {
            _waveIn?.StopRecording();
        }
        catch
        {
            // A device can disappear while recording; release it below.
        }
        _waveIn?.Dispose();
        _waveIn = null;
    }

    private void OnDataAvailable(object? sender, WaveInEventArgs e)
    {
        int count = e.BytesRecorded / 2;
        if (count <= 0) return;
        var samples = new float[count];
        double sum = 0;
        for (int i = 0; i < count; i++)
        {
            short pcm = BitConverter.ToInt16(e.Buffer, i * 2);
            float value = pcm / 32768f;
            samples[i] = value;
            sum += value * value;
        }
        float rms = (float)Math.Sqrt(sum / count);
        LevelChanged?.Invoke(Math.Clamp(rms * 14f, 0f, 1f));
        SamplesAvailable?.Invoke(samples);
    }

    private void OnRecordingStopped(object? sender, StoppedEventArgs e)
    {
        _running = false;
    }

    public void Dispose()
    {
        Stop();
    }
}
