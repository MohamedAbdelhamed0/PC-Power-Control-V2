use anyhow::{Context, Result, ensure};
use rand::random;
use std::{
    ptr::{null_mut, read_unaligned},
    sync::Mutex,
    thread,
    time::{Duration, Instant},
};
use subtle::ConstantTimeEq;
use tokio::sync::{mpsc, oneshot, watch};
use windows::{
    Win32::{
        Media::Audio::{
            AUDCLNT_BUFFERFLAGS_SILENT, AUDCLNT_SHAREMODE_SHARED, AUDCLNT_STREAMFLAGS_LOOPBACK,
            IAudioCaptureClient, IAudioClient, IMMDeviceEnumerator, MMDeviceEnumerator,
            WAVEFORMATEX, WAVEFORMATEXTENSIBLE, eMultimedia, eRender,
        },
        System::Com::{
            CLSCTX_ALL, COINIT_MULTITHREADED, CoCreateInstance, CoInitializeEx, CoTaskMemFree,
            CoUninitialize,
        },
    },
    core::GUID,
};

const TICKET_AGE: Duration = Duration::from_secs(10);
const MIN_RATE: u32 = 8_000;
const MAX_RATE: u32 = 192_000;

pub struct AudioAccess {
    ticket: Mutex<Option<(String, Instant)>>,
    epoch: watch::Sender<u64>,
}

impl AudioAccess {
    pub fn new() -> Self {
        Self {
            ticket: Mutex::new(None),
            epoch: watch::channel(0).0,
        }
    }

    pub fn issue(&self) -> String {
        let mut ticket = self.ticket.lock().unwrap();
        self.epoch
            .send_modify(|epoch| *epoch = epoch.wrapping_add(1));
        let token = hex::encode(random::<[u8; 32]>());
        *ticket = Some((token.clone(), Instant::now()));
        token
    }

    pub fn claim(&self, candidate: &str) -> Option<watch::Receiver<u64>> {
        let mut ticket = self.ticket.lock().unwrap();
        let (token, issued) = ticket.as_ref()?;
        if issued.elapsed() >= TICKET_AGE
            || !bool::from(token.as_bytes().ct_eq(candidate.as_bytes()))
        {
            return None;
        }
        *ticket = None;
        Some(self.epoch.subscribe())
    }
}

pub struct PlaybackCapture {
    pub format: oneshot::Receiver<u32>,
    pub packets: mpsc::Receiver<Vec<u8>>,
}

impl PlaybackCapture {
    pub fn start() -> Result<Self> {
        let (announce, format) = oneshot::channel();
        let (output, packets) = mpsc::channel(5);
        thread::Builder::new()
            .name("desktop-audio".into())
            .spawn(move || {
                if let Err(error) = capture(announce, output) {
                    eprintln!("Remote playback audio stopped: {error:#}");
                }
            })?;
        Ok(Self { format, packets })
    }
}

struct Com;

impl Drop for Com {
    fn drop(&mut self) {
        unsafe { CoUninitialize() }
    }
}

struct MixFormat(*mut WAVEFORMATEX);

impl Drop for MixFormat {
    fn drop(&mut self) {
        unsafe { CoTaskMemFree(Some(self.0.cast())) }
    }
}

#[derive(Clone, Copy)]
enum Sample {
    Float,
    Pcm(usize),
}

struct Format {
    rate: u32,
    stride: usize,
    channels: usize,
    sample: Sample,
}

impl Format {
    fn read(mix: &MixFormat) -> Result<Self> {
        ensure!(!mix.0.is_null(), "no Windows playback format");
        let wave = unsafe { read_unaligned(mix.0) };
        let channels = usize::from(wave.nChannels);
        let bytes = usize::from(wave.wBitsPerSample) / 8;
        let stride = usize::from(wave.nBlockAlign);
        ensure!(
            (MIN_RATE..=MAX_RATE).contains(&{ wave.nSamplesPerSec })
                && (1..=32).contains(&channels)
                && stride == channels * bytes,
            "unsupported Windows playback format"
        );
        let tag = if wave.wFormatTag == 0xfffe && wave.cbSize >= 22 {
            let guid = unsafe { read_unaligned(mix.0.cast::<WAVEFORMATEXTENSIBLE>()) }.SubFormat;
            if guid == GUID::from_u128(0x00000001_0000_0010_8000_00aa00389b71) {
                1
            } else if guid == GUID::from_u128(0x00000003_0000_0010_8000_00aa00389b71) {
                3
            } else {
                0
            }
        } else {
            wave.wFormatTag
        };
        let sample = match (tag, bytes) {
            (3, 4) => Sample::Float,
            (1, 2..=4) => Sample::Pcm(bytes),
            _ => anyhow::bail!("unsupported Windows playback samples"),
        };
        Ok(Self {
            rate: wave.nSamplesPerSec,
            stride,
            channels,
            sample,
        })
    }

    fn stereo(&self, data: &[u8], target: &mut Vec<u8>) {
        for frame in data.chunks_exact(self.stride) {
            let size = self.stride / self.channels;
            let sample = |channel: usize| self.sample.decode(&frame[channel * size..][..size]);
            let (left, right) = if self.channels == 1 {
                (sample(0), sample(0))
            } else if self.channels == 2 {
                (sample(0), sample(1))
            } else {
                let rest = (2..self.channels).map(sample).sum::<f32>() / (self.channels - 2) as f32;
                (0.7 * sample(0) + 0.3 * rest, 0.7 * sample(1) + 0.3 * rest)
            };
            for value in [left, right] {
                let pcm = (value * 32768.0).clamp(-32768.0, 32767.0) as i16;
                target.extend_from_slice(&pcm.to_le_bytes());
            }
        }
    }
}

impl Sample {
    fn decode(self, value: &[u8]) -> f32 {
        match self {
            Self::Float => f32::from_le_bytes(value.try_into().unwrap()),
            Self::Pcm(2) => i16::from_le_bytes(value.try_into().unwrap()) as f32 / 32768.0,
            Self::Pcm(3) => {
                i32::from_le_bytes([0, value[0], value[1], value[2]]) as f32 / 2147483648.0
            }
            Self::Pcm(_) => i32::from_le_bytes(value.try_into().unwrap()) as f32 / 2147483648.0,
        }
    }
}

fn capture(announce: oneshot::Sender<u32>, output: mpsc::Sender<Vec<u8>>) -> Result<()> {
    unsafe { CoInitializeEx(None, COINIT_MULTITHREADED).ok()? };
    let _com = Com;
    let devices: IMMDeviceEnumerator =
        unsafe { CoCreateInstance(&MMDeviceEnumerator, None, CLSCTX_ALL)? };
    let endpoint = unsafe { devices.GetDefaultAudioEndpoint(eRender, eMultimedia)? };
    let client: IAudioClient = unsafe { endpoint.Activate(CLSCTX_ALL, None)? };
    let mix = MixFormat(unsafe { client.GetMixFormat()? });
    let format = Format::read(&mix)?;
    unsafe {
        client.Initialize(
            AUDCLNT_SHAREMODE_SHARED,
            AUDCLNT_STREAMFLAGS_LOOPBACK,
            1_000_000,
            0,
            mix.0,
            None,
        )?;
    }
    let reader: IAudioCaptureClient = unsafe { client.GetService()? };
    unsafe { client.Start()? };
    let result = if announce.send(format.rate).is_ok() {
        drain(&reader, &format, &output)
    } else {
        Ok(())
    };
    let _ = unsafe { client.Stop() };
    result
}

fn drain(
    reader: &IAudioCaptureClient,
    format: &Format,
    output: &mpsc::Sender<Vec<u8>>,
) -> Result<()> {
    let frames_per_packet = (format.rate / 50) as usize;
    let packet_bytes = frames_per_packet * 4;
    let mut converted = Vec::with_capacity(packet_bytes);
    while !output.is_closed() {
        if unsafe { reader.GetNextPacketSize()? } == 0 {
            thread::sleep(Duration::from_millis(5));
            continue;
        }
        let (mut bytes, mut frames, mut flags) = (null_mut(), 0, 0);
        unsafe { reader.GetBuffer(&mut bytes, &mut frames, &mut flags, None, None)? };
        let samples = usize::try_from(frames)
            .ok()
            .filter(|n| *n <= format.rate as usize)
            .context("invalid Windows audio packet");
        converted.clear();
        if let Ok(frames) = samples.as_ref() {
            if (flags & AUDCLNT_BUFFERFLAGS_SILENT.0 as u32) != 0 {
                converted.resize(frames * 4, 0);
            } else if !bytes.is_null() && *frames != 0 {
                // WASAPI owns the returned buffer until ReleaseBuffer below.
                let data = unsafe { std::slice::from_raw_parts(bytes, frames * format.stride) };
                format.stereo(data, &mut converted);
            }
        }
        unsafe { reader.ReleaseBuffer(frames)? };
        samples?;
        for packet in converted.chunks(packet_bytes) {
            if output.try_send(packet.to_vec()).is_err() {
                break;
            }
        }
    }
    Ok(())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn audio_tickets_are_single_use_and_replaced_with_the_next_request() {
        let access = AudioAccess::new();
        let first = access.issue();
        assert!(access.claim("wrong ticket").is_none());
        let active = access.claim(&first).unwrap();
        assert!(access.claim(&first).is_none());
        let second = access.issue();
        assert!(active.has_changed().unwrap());
        assert!(access.claim(&second).is_some());
    }

    #[tokio::test]
    async fn captures_a_real_windows_playback_tone_when_requested() {
        if std::env::var("PC_POWER_VERIFY_AUDIO_CAPTURE").as_deref() != Ok("1") {
            return;
        }
        let PlaybackCapture {
            format,
            mut packets,
        } = PlaybackCapture::start().unwrap();
        tokio::time::timeout(Duration::from_secs(4), format)
            .await
            .unwrap()
            .unwrap();
        let tone = thread::spawn(|| {
            use windows::Win32::System::Diagnostics::Debug::Beep;
            unsafe { Beep(523, 500) }
        });
        let audible = tokio::time::timeout(Duration::from_secs(5), async {
            while let Some(packet) = packets.recv().await {
                if packet.iter().any(|&byte| byte != 0) {
                    return true;
                }
            }
            false
        })
        .await;
        tone.join().unwrap().unwrap();
        assert_eq!(
            audible.ok(),
            Some(true),
            "no PCM arrived from the Windows playback endpoint"
        );
    }

    #[test]
    fn mono_float_is_clipped_and_copied_to_both_channels() {
        let format = Format {
            rate: 48_000,
            stride: 4,
            channels: 1,
            sample: Sample::Float,
        };
        let mut bytes = Vec::new();
        let input: Vec<u8> = [-2.0f32, 0.5, 2.0]
            .into_iter()
            .flat_map(f32::to_le_bytes)
            .collect();
        format.stereo(&input, &mut bytes);
        let samples: Vec<_> = bytes
            .chunks_exact(2)
            .map(|v| i16::from_le_bytes(v.try_into().unwrap()))
            .collect();
        assert_eq!(samples, [-32768, -32768, 16384, 16384, 32767, 32767]);
    }
}
