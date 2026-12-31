using NAudio.CoreAudioApi;
using NAudio.Wave;

namespace FUtter;

/// Captures the microphone in the format the device actually provides, then
/// resamples to mono 16 kHz PCM for tinyasr. Requesting 16 kHz directly from
/// every sound card fails on many Windows machines.
public sealed class AudioCapture : IDisposable
{
    private WasapiCapture? _capture;
    private BufferedWaveProvider? _buffer;
    private MediaFoundationResampler? _resampler;
    private CancellationTokenSource? _workerCts;
    private Thread? _worker;
    private readonly object _stateLock = new();
    private bool _running;

    public event Action<float[]>? SamplesAvailable;
    public event Action<float>? LevelChanged;

    public bool IsSupported => WaveInEvent.DeviceCount > 0;

    public void Start()
    {
        lock (_stateLock)
        {
            if (_running) return;
            if (!IsSupported)
                throw new InvalidOperationException("No microphone input was found.");

            var capture = new WasapiCapture();
            try
            {
                var nativeFormat = capture.WaveFormat;
                var buffer = new BufferedWaveProvider(nativeFormat)
                {
                    BufferDuration = TimeSpan.FromSeconds(3),
                    DiscardOnBufferOverflow = true,
                    ReadFully = false
                };
                var resampler = new MediaFoundationResampler(buffer, new WaveFormat(16_000, 16, 1))
                {
                    ResamplerQuality = 60
                };
                capture.DataAvailable += (_, args) =>
                {
                    if (args.BytesRecorded > 0)
                    {
                        buffer.AddSamples(args.Buffer, 0, args.BytesRecorded);
                    }
                };
                capture.StartRecording();

                var cts = new CancellationTokenSource();
                var worker = new Thread(() => ReadLoop(resampler, cts.Token))
                {
                    IsBackground = true,
                    Name = "FUtter audio resampler"
                };
                _capture = capture;
                _buffer = buffer;
                _resampler = resampler;
                _workerCts = cts;
                _worker = worker;
                _running = true;
                worker.Start();
            }
            catch
            {
                capture.Dispose();
                throw;
            }
        }
    }

    private void ReadLoop(MediaFoundationResampler resampler, CancellationToken token)
    {
        var bytes = new byte[6400];
        while (!token.IsCancellationRequested)
        {
            int read;
            try
            {
                read = resampler.Read(bytes, 0, bytes.Length);
            }
            catch
            {
                break;
            }
            if (read <= 0)
            {
                Thread.Sleep(5);
                continue;
            }
            int sampleCount = read / 2;
            if (sampleCount <= 0) continue;
            var samples = new float[sampleCount];
            double sum = 0;
            for (int i = 0; i < sampleCount; i++)
            {
                short pcm = BitConverter.ToInt16(bytes, i * 2);
                float value = pcm / 32768f;
                samples[i] = value;
                sum += value * value;
            }
            float rms = (float)Math.Sqrt(sum / sampleCount);
            LevelChanged?.Invoke(Math.Clamp(rms * 14f, 0f, 1f));
            SamplesAvailable?.Invoke(samples);
        }
    }

    public void Stop()
    {
        WasapiCapture? capture;
        BufferedWaveProvider? buffer;
        MediaFoundationResampler? resampler;
        CancellationTokenSource? cts;
        Thread? worker;
        lock (_stateLock)
        {
            if (!_running) return;
            _running = false;
            capture = _capture;
            buffer = _buffer;
            resampler = _resampler;
            cts = _workerCts;
            worker = _worker;
            _capture = null;
            _buffer = null;
            _resampler = null;
            _workerCts = null;
            _worker = null;
        }
        try { cts?.Cancel(); } catch { }
        try { capture?.StopRecording(); } catch { }
        if (worker is not null && worker.IsAlive && worker != Thread.CurrentThread)
        {
            worker.Join(500);
        }
        resampler?.Dispose();
        capture?.Dispose();
        cts?.Dispose();
        buffer?.ClearBuffer();
    }

    public void Dispose()
    {
        Stop();
    }
}
