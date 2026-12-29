//! Microphone capture with cpal, mono down-mix and streaming windowed-sinc resampling to 16 kHz.

use cpal::traits::{DeviceTrait, HostTrait, StreamTrait};
use cpal::SampleFormat;
use std::sync::mpsc::SyncSender;

pub const TARGET_RATE: u32 = 16_000;

pub struct Capture {
    pub stream: cpal::Stream,
    #[allow(dead_code)]
    pub device_name: String,
    #[allow(dead_code)]
    pub input_rate: u32,
}

pub fn list_devices() -> Vec<String> {
    let host = cpal::default_host();
    let mut names: Vec<String> = Vec::new();
    if let Ok(devices) = host.input_devices() {
        for device in devices {
            if let Ok(name) = device.name() {
                if !names.contains(&name) {
                    names.push(name);
                }
            }
        }
    }
    names
}

fn find_device(
    host: &cpal::Host,
    wanted: Option<&str>,
) -> Result<(cpal::Device, String), String> {
    if let Some(wanted) = wanted {
        if let Ok(devices) = host.input_devices() {
            for device in devices {
                if device.name().ok().as_deref() == Some(wanted) {
                    return Ok((device, wanted.to_string()));
                }
            }
        }
    }
    let device = host
        .default_input_device()
        .ok_or_else(|| "میکروفون پیش‌فرض پیدا نشد".to_string())?;
    let name = device.name().unwrap_or_else(|_| "میکروفون پیش‌فرض".to_string());
    Ok((device, name))
}

pub fn start_capture(
    device_name: Option<String>,
    tx: SyncSender<Vec<f32>>,
) -> Result<Capture, String> {
    let host = cpal::default_host();
    let (device, name) = find_device(&host, device_name.as_deref())?;
    let default = device
        .default_input_config()
        .map_err(|e| format!("تنظیمات میکروفون در دسترس نیست: {e}"))?;
    let sample_format = default.sample_format();
    let config = default.config();
    let channels = config.channels as usize;
    let input_rate = config.sample_rate.0;

    let stream = match sample_format {
        SampleFormat::F32 => build_stream::<f32>(&device, &config, channels, input_rate, tx, |v| v),
        SampleFormat::I16 => build_stream::<i16>(&device, &config, channels, input_rate, tx, |v| {
            v as f32 / 32768.0
        }),
        SampleFormat::U16 => build_stream::<u16>(&device, &config, channels, input_rate, tx, |v| {
            (v as f32 - 32768.0) / 32768.0
        }),
        other => Err(format!("فرمت صدای میکروفون پشتیبانی نمی‌شود: {other:?}")),
    }?;

    stream
        .play()
        .map_err(|e| format!("شروع ضبط میکروفون ممکن نشد: {e}"))?;
    Ok(Capture {
        stream,
        device_name: name,
        input_rate,
    })
}

fn build_stream<T>(
    device: &cpal::Device,
    config: &cpal::StreamConfig,
    channels: usize,
    input_rate: u32,
    tx: SyncSender<Vec<f32>>,
    to_f32: fn(T) -> f32,
) -> Result<cpal::Stream, String>
where
    T: cpal::SizedSample + Copy + Send + 'static,
{
    let mut resampler = Resampler::new(input_rate, TARGET_RATE);
    let channels = channels.max(1);
    device
        .build_input_stream(
            config,
            move |data: &[T], _| {
                if data.is_empty() {
                    return;
                }
                let mut mono = Vec::with_capacity(data.len() / channels + 1);
                for frame in data.chunks(channels) {
                    let sum: f32 = frame.iter().map(|&v| to_f32(v)).sum();
                    mono.push(sum / frame.len() as f32);
                }
                let out = resampler.push(&mono);
                if !out.is_empty() {
                    // Never block the audio callback: drop a chunk only if the worker is far behind.
                    let _ = tx.try_send(out);
                }
            },
            |err| eprintln!("[futter] audio stream error: {err}"),
            None,
        )
        .map_err(|e| format!("باز کردن میکروفون ممکن نشد: {e}"))
}

/// Opens the selected input briefly, which triggers the OS microphone permission prompt on macOS.
pub fn probe(device_name: Option<String>) -> Result<String, String> {
    let (tx, rx) = std::sync::mpsc::sync_channel::<Vec<f32>>(8);
    let capture = start_capture(device_name, tx)?;
    std::thread::sleep(std::time::Duration::from_millis(320));
    drop(capture.stream);
    while rx.try_recv().is_ok() {}
    Ok(capture.device_name)
}

/// Loudness of a 16 kHz chunk mapped to 0..1 (roughly -55 dBFS .. -5 dBFS) for the waveform bars.
pub fn rms_level(chunk: &[f32]) -> f32 {
    if chunk.is_empty() {
        return 0.0;
    }
    let sum: f32 = chunk.iter().map(|&v| v * v).sum();
    let rms = (sum / chunk.len() as f32).sqrt();
    let db = 20.0 * (rms + 1e-7).log10();
    ((db + 55.0) / 50.0).clamp(0.0, 1.0)
}

/// Streaming band-limited resampler (Hann-windowed sinc, 16 zero crossings per side).
pub struct Resampler {
    ratio: f64,
    cutoff: f64,
    half: usize,
    input: Vec<f32>,
    base: usize,
    total_in: u64,
    next_out: u64,
    finished: bool,
}

impl Resampler {
    pub fn new(in_rate: u32, out_rate: u32) -> Self {
        let in_rate = in_rate.max(1) as f64;
        let out_rate = out_rate.max(1) as f64;
        let ratio = in_rate / out_rate;
        let cutoff = (out_rate / in_rate).min(1.0);
        let half = (16.0 / cutoff).ceil() as usize;
        Self {
            ratio,
            cutoff,
            half,
            input: Vec::new(),
            base: 0,
            total_in: 0,
            next_out: 0,
            finished: false,
        }
    }

    fn produce(&mut self, out: &mut Vec<f32>) {
        loop {
            let pos = self.next_out as f64 * self.ratio;
            if pos >= self.total_in as f64 {
                break;
            }
            let center = pos.floor() as i64;
            let available_end = self.base + self.input.len();
            if center + self.half as i64 + 1 >= available_end as i64 {
                break;
            }
            let start = center - self.half as i64;
            let mut acc = 0.0f64;
            let mut norm = 0.0f64;
            for k in 0..=(2 * self.half) {
                let idx = start + k as i64;
                if idx < self.base as i64 {
                    continue;
                }
                let rel = (idx - self.base as i64) as usize;
                if rel >= self.input.len() {
                    break;
                }
                let dist = pos - idx as f64;
                let x = dist * self.cutoff;
                let pix = std::f64::consts::PI * x;
                let sinc = if pix.abs() < 1e-9 { 1.0 } else { pix.sin() / pix };
                let win = 0.5 + 0.5 * (std::f64::consts::PI * dist / self.half as f64).cos();
                let weight = sinc * win.max(0.0);
                acc += weight * self.input[rel] as f64;
                norm += weight;
            }
            out.push(if norm.abs() > 1e-9 { (acc / norm) as f32 } else { 0.0 });
            self.next_out += 1;
        }

        // Drop input that future outputs can no longer touch.
        let need_from = (self.next_out as f64 * self.ratio).floor() as i64 - self.half as i64 - 2;
        if need_from > self.base as i64 + 4096 {
            let drop_n = ((need_from - self.base as i64) as usize).min(self.input.len());
            self.input.drain(..drop_n);
            self.base += drop_n;
        }
    }

    pub fn push(&mut self, samples: &[f32]) -> Vec<f32> {
        if self.finished || samples.is_empty() {
            return Vec::new();
        }
        self.input.extend_from_slice(samples);
        self.total_in += samples.len() as u64;
        let mut out = Vec::with_capacity((samples.len() as f64 / self.ratio).ceil() as usize + 4);
        self.produce(&mut out);
        out
    }

    pub fn finish(&mut self) -> Vec<f32> {
        if self.finished {
            return Vec::new();
        }
        self.finished = true;
        self.input.resize(self.input.len() + self.half + 2, 0.0);
        let mut out = Vec::new();
        self.produce(&mut out);
        out
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn resampler_48k_to_16k_length_and_peak() {
        let mut r = Resampler::new(48_000, 16_000);
        let input: Vec<f32> = (0..48_000)
            .map(|i| (i as f32 * 2.0 * std::f32::consts::PI * 440.0 / 48_000.0).sin())
            .collect();
        let mut out = Vec::new();
        for chunk in input.chunks(512) {
            out.extend(r.push(chunk));
        }
        out.extend(r.finish());
        assert!((out.len() as i64 - 16_000).abs() <= 2, "len {}", out.len());
        let peak = out.iter().fold(0.0f32, |a, &b| a.max(b.abs()));
        assert!(peak > 0.8, "peak {peak}");
    }

    #[test]
    fn resampler_44k1_to_16k_length() {
        let mut r = Resampler::new(44_100, 16_000);
        let input = vec![0.1f32; 44_100];
        let mut out = Vec::new();
        for chunk in input.chunks(777) {
            out.extend(r.push(chunk));
        }
        out.extend(r.finish());
        assert!((out.len() as i64 - 16_000).abs() <= 2, "len {}", out.len());
    }

    #[test]
    fn rms_level_is_clamped() {
        assert_eq!(rms_level(&[0.0; 100]), 0.0);
        assert!(rms_level(&[0.5; 100]) > 0.9);
    }
}
