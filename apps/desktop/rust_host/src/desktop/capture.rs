use super::Quality;
use anyhow::{Context, Result, ensure};
use jpeg_encoder::{ColorType, Encoder};
use serde_json::{Value, json};
use std::{ffi::c_void, mem::size_of, slice};
use windows::{
    Win32::{
        Foundation::{HMODULE, LPARAM, RECT},
        Graphics::{
            Direct3D::D3D_DRIVER_TYPE_UNKNOWN,
            Direct3D11::*,
            Dxgi::{Common::*, *},
            Gdi::*,
        },
        UI::WindowsAndMessaging::*,
    },
    core::{BOOL, Interface},
};

#[derive(Clone, Debug, PartialEq)]
pub struct Display {
    pub id: String,
    pub label: String,
    pub rect: RECT,
    pub primary: bool,
    pub monitor: usize,
}

impl Display {
    pub fn width(&self) -> i32 {
        self.rect.right - self.rect.left
    }

    pub fn height(&self) -> i32 {
        self.rect.bottom - self.rect.top
    }

    pub fn descriptor(&self) -> Value {
        json!({
            "id": self.id, "label": self.label, "width": self.width(),
            "height": self.height(), "primary": self.primary,
        })
    }
}

pub fn displays() -> Vec<Display> {
    unsafe extern "system" fn collect(
        monitor: HMONITOR,
        _: HDC,
        _: *mut RECT,
        out: LPARAM,
    ) -> BOOL {
        let mut info = MONITORINFOEXW::default();
        info.monitorInfo.cbSize = size_of::<MONITORINFOEXW>() as u32;
        if unsafe { GetMonitorInfoW(monitor, &mut info.monitorInfo) }.as_bool() {
            let id = String::from_utf16_lossy(&info.szDevice)
                .trim_end_matches('\0')
                .to_owned();
            let rect = info.monitorInfo.rcMonitor;
            if rect.right > rect.left && rect.bottom > rect.top {
                let name = id.trim_start_matches(r"\\.\DISPLAY");
                let label = if name.parse::<u32>().is_ok() {
                    format!("Screen {name}")
                } else {
                    id.clone()
                };
                // The callback is synchronous and the caller owns this vector.
                unsafe { &mut *(out.0 as *mut Vec<Display>) }.push(Display {
                    id,
                    label,
                    rect,
                    primary: info.monitorInfo.dwFlags & 1 != 0,
                    monitor: monitor.0 as usize,
                });
            }
        }
        BOOL(1)
    }

    let mut found: Vec<Display> = Vec::new();
    let _ = unsafe {
        EnumDisplayMonitors(
            None,
            None,
            Some(collect),
            LPARAM(&mut found as *mut Vec<Display> as isize),
        )
    };
    found.sort_by(|a, b| b.primary.cmp(&a.primary).then(a.id.cmp(&b.id)));
    found
}

pub struct Capture {
    display: Display,
    output: Dib,
    dxgi: Option<Duplication>,
    quality: Quality,
}

impl Capture {
    pub fn open(display: Display, quality: Quality) -> Result<Self> {
        let (width, height) =
            fit_dimensions(display.width(), display.height(), quality.settings().0);
        let output = Dib::new(width, height)?;
        let dxgi = match Duplication::open(&display) {
            Ok(capture) => Some(capture),
            Err(error)
                if error
                    .downcast_ref::<windows::core::Error>()
                    .is_some_and(|err| {
                        err.code() == DXGI_ERROR_ACCESS_LOST
                            || err.code() == windows::core::HRESULT(0x80070005u32 as i32)
                    }) =>
            {
                return Err(error);
            }
            // Some indirect/USB displays do not expose Desktop Duplication.
            Err(_) => None,
        };
        Ok(Self {
            display,
            output,
            dxgi,
            quality,
        })
    }

    pub fn jpeg(&mut self, max_bytes: usize) -> Result<Option<Vec<u8>>> {
        let draw_pointer = if let Some(dxgi) = &mut self.dxgi {
            let Some(pointer) = dxgi.copy_into(&mut self.output)? else {
                return Ok(None);
            };
            pointer
        } else {
            self.output.copy_screen(&self.display)?;
            true
        };
        if draw_pointer {
            self.output.cursor(&self.display);
        }
        let mut jpeg = Vec::new();
        let width = self.output.width as u16;
        let height = self.output.height as u16;
        let preferred = self.quality.settings().2;
        let max_bytes = if self.quality == Quality::Sharp {
            max_bytes
        } else {
            512 * 1024
        };
        for quality in [preferred, 58, 38, 24, 12] {
            jpeg.clear();
            Encoder::new(&mut jpeg, quality).encode(
                self.output.pixels(),
                width,
                height,
                ColorType::Bgra,
            )?;
            if jpeg.len() <= max_bytes {
                return Ok(Some(jpeg));
            }
        }
        Ok(None)
    }
}

fn fit_dimensions(width: i32, height: i32, short: u32) -> (i32, i32) {
    let short = f64::from(short);
    let long = short * 16.0 / 9.0;
    let (limit_x, limit_y) = if width >= height {
        (long, short)
    } else {
        (short, long)
    };
    let scale = (limit_x / f64::from(width))
        .min(limit_y / f64::from(height))
        .min(1.0);
    (
        (f64::from(width) * scale).round().max(1.0) as i32,
        (f64::from(height) * scale).round().max(1.0) as i32,
    )
}

struct Dib {
    dc: HDC,
    bitmap: HBITMAP,
    original: HGDIOBJ,
    bits: *mut u8,
    width: i32,
    height: i32,
}

impl Dib {
    fn new(width: i32, height: i32) -> Result<Self> {
        let dc = unsafe { CreateCompatibleDC(None) };
        ensure!(!dc.is_invalid(), "capture_unavailable");
        let info = BITMAPINFO {
            bmiHeader: BITMAPINFOHEADER {
                biSize: size_of::<BITMAPINFOHEADER>() as u32,
                biWidth: width,
                biHeight: -height,
                biPlanes: 1,
                biBitCount: 32,
                ..Default::default()
            },
            ..Default::default()
        };
        let mut pointer = std::ptr::null_mut();
        let bitmap = match unsafe {
            CreateDIBSection(Some(dc), &info, DIB_RGB_COLORS, &mut pointer, None, 0)
        } {
            Ok(bitmap) => bitmap,
            Err(error) => {
                let _ = unsafe { DeleteDC(dc) };
                return Err(error.into());
            }
        };
        let original = unsafe { SelectObject(dc, HGDIOBJ(bitmap.0)) };
        if original.is_invalid() || pointer.is_null() {
            let _ = unsafe { DeleteDC(dc) };
            let _ = unsafe { DeleteObject(HGDIOBJ(bitmap.0)) };
            anyhow::bail!("capture_unavailable");
        }
        Ok(Self {
            dc,
            bitmap,
            original,
            bits: pointer.cast(),
            width,
            height,
        })
    }

    fn pixels(&mut self) -> &mut [u8] {
        // Complete GDI writes to the DIB before accessing the shared pixels.
        let _ = unsafe { GdiFlush() };
        unsafe {
            slice::from_raw_parts_mut(self.bits, self.width as usize * self.height as usize * 4)
        }
    }

    fn copy_screen(&mut self, display: &Display) -> Result<()> {
        let screen = unsafe { GetDC(None) };
        ensure!(!screen.is_invalid(), "capture_unavailable");
        let success = unsafe {
            SetStretchBltMode(self.dc, HALFTONE);
            StretchBlt(
                self.dc,
                0,
                0,
                self.width,
                self.height,
                Some(screen),
                display.rect.left,
                display.rect.top,
                display.width(),
                display.height(),
                SRCCOPY | CAPTUREBLT,
            )
        };
        unsafe { ReleaseDC(None, screen) };
        ensure!(success.as_bool(), "capture_unavailable");
        Ok(())
    }

    fn cursor(&self, display: &Display) {
        let mut cursor = CURSORINFO {
            cbSize: size_of::<CURSORINFO>() as u32,
            ..Default::default()
        };
        if unsafe { GetCursorInfo(&mut cursor) }.is_err() || cursor.flags != CURSOR_SHOWING {
            return;
        }
        let x = cursor.ptScreenPos.x - display.rect.left;
        let y = cursor.ptScreenPos.y - display.rect.top;
        if !(0..display.width()).contains(&x) || !(0..display.height()).contains(&y) {
            return;
        }
        let mut icon = ICONINFO::default();
        if unsafe { GetIconInfo(cursor.hCursor.into(), &mut icon) }.is_err() {
            return;
        }
        let mut bitmap = BITMAP::default();
        let bitmap_handle = if icon.hbmColor.is_invalid() {
            icon.hbmMask
        } else {
            icon.hbmColor
        };
        let available = unsafe {
            GetObjectW(
                HGDIOBJ(bitmap_handle.0),
                size_of::<BITMAP>() as i32,
                Some((&mut bitmap as *mut BITMAP).cast::<c_void>()),
            )
        } != 0;
        let width = if available { bitmap.bmWidth } else { 32 };
        let height = if available {
            if icon.hbmColor.is_invalid() {
                bitmap.bmHeight / 2
            } else {
                bitmap.bmHeight
            }
        } else {
            32
        };
        let sx = f64::from(self.width) / f64::from(display.width());
        let sy = f64::from(self.height) / f64::from(display.height());
        unsafe {
            let _ = DrawIconEx(
                self.dc,
                (f64::from(x - icon.xHotspot as i32) * sx).round() as i32,
                (f64::from(y - icon.yHotspot as i32) * sy).round() as i32,
                cursor.hCursor.into(),
                (f64::from(width) * sx).round().max(1.0) as i32,
                (f64::from(height) * sy).round().max(1.0) as i32,
                0,
                None,
                DI_NORMAL,
            );
            let _ = DeleteObject(HGDIOBJ(icon.hbmColor.0));
            let _ = DeleteObject(HGDIOBJ(icon.hbmMask.0));
        }
    }
}

impl Drop for Dib {
    fn drop(&mut self) {
        unsafe {
            SelectObject(self.dc, self.original);
            let _ = DeleteObject(HGDIOBJ(self.bitmap.0));
            let _ = DeleteDC(self.dc);
        }
    }
}

struct Duplication {
    dupe: IDXGIOutputDuplication,
    device: ID3D11Device,
    context: ID3D11DeviceContext,
    staging: Option<(u32, u32, ID3D11Texture2D)>,
    rotation: DXGI_MODE_ROTATION,
    pointer_visible: bool,
}

impl Duplication {
    fn open(display: &Display) -> Result<Self> {
        let factory: IDXGIFactory1 = unsafe { CreateDXGIFactory1()? };
        for adapter_index in 0.. {
            let Ok(adapter) = (unsafe { factory.EnumAdapters1(adapter_index) }) else {
                break;
            };
            for output_index in 0.. {
                let Ok(output) = (unsafe { adapter.EnumOutputs(output_index) }) else {
                    break;
                };
                let desc = unsafe { output.GetDesc()? };
                if !desc.AttachedToDesktop.as_bool() || desc.Monitor.0 as usize != display.monitor {
                    continue;
                }
                let mut device = None;
                let mut context = None;
                unsafe {
                    D3D11CreateDevice(
                        &adapter,
                        D3D_DRIVER_TYPE_UNKNOWN,
                        HMODULE::default(),
                        D3D11_CREATE_DEVICE_BGRA_SUPPORT,
                        None,
                        D3D11_SDK_VERSION,
                        Some(&mut device),
                        None,
                        Some(&mut context),
                    )?;
                }
                let device = device.context("capture_unavailable")?;
                let context = context.context("capture_unavailable")?;
                let output: IDXGIOutput1 = output.cast()?;
                let dupe = unsafe { output.DuplicateOutput(&device)? };
                return Ok(Self {
                    dupe,
                    device,
                    context,
                    staging: None,
                    rotation: desc.Rotation,
                    pointer_visible: false,
                });
            }
        }
        anyhow::bail!("capture_unavailable")
    }

    fn copy_into(&mut self, output: &mut Dib) -> Result<Option<bool>> {
        let mut info = DXGI_OUTDUPL_FRAME_INFO::default();
        let mut resource = None;
        let frame = unsafe { self.dupe.AcquireNextFrame(0, &mut info, &mut resource) };
        if let Err(error) = frame {
            if error.code() == DXGI_ERROR_WAIT_TIMEOUT {
                return Ok(None);
            }
            return Err(error.into());
        }
        if info.LastMouseUpdateTime != 0 {
            self.pointer_visible = info.PointerPosition.Visible.as_bool();
        }
        let copied = resource
            .context("capture_unavailable")
            .and_then(|resource| self.copy_resource(&resource, output));
        let release = unsafe { self.dupe.ReleaseFrame() };
        copied?;
        release?;
        Ok(Some(self.pointer_visible))
    }

    fn copy_resource(&mut self, resource: &IDXGIResource, output: &mut Dib) -> Result<()> {
        let texture: ID3D11Texture2D = resource.cast()?;
        let mut desc = D3D11_TEXTURE2D_DESC::default();
        unsafe { texture.GetDesc(&mut desc) };
        let (width, height) = (desc.Width, desc.Height);
        if self
            .staging
            .as_ref()
            .is_none_or(|(x, y, _)| *x != width || *y != height)
        {
            desc.Usage = D3D11_USAGE_STAGING;
            desc.BindFlags = 0;
            desc.MiscFlags = 0;
            desc.CPUAccessFlags = D3D11_CPU_ACCESS_READ.0 as u32;
            let mut staging = None;
            unsafe {
                self.device
                    .CreateTexture2D(&desc, None, Some(&mut staging))?
            };
            self.staging = Some((width, height, staging.context("capture_unavailable")?));
        }
        let (_, _, staging) = self.staging.as_ref().context("capture_unavailable")?;
        let mut mapped = D3D11_MAPPED_SUBRESOURCE::default();
        unsafe {
            self.context.CopyResource(staging, &texture);
            self.context
                .Map(staging, 0, D3D11_MAP_READ, 0, Some(&mut mapped))?;
        };
        let stride = mapped.RowPitch as usize;
        let src =
            unsafe { slice::from_raw_parts(mapped.pData.cast::<u8>(), stride * height as usize) };
        let (w, h) = (output.width as usize, output.height as usize);
        resize_rotated(
            src,
            stride,
            width as usize,
            height as usize,
            output.pixels(),
            w,
            h,
            self.rotation,
        );
        unsafe { self.context.Unmap(staging, 0) };
        Ok(())
    }
}

#[allow(clippy::too_many_arguments)]
fn resize_rotated(
    src: &[u8],
    stride: usize,
    sw: usize,
    sh: usize,
    dst: &mut [u8],
    w: usize,
    h: usize,
    rotation: DXGI_MODE_ROTATION,
) {
    let rotated =
        rotation == DXGI_MODE_ROTATION_ROTATE90 || rotation == DXGI_MODE_ROTATION_ROTATE270;
    let (rw, rh) = if rotated { (sh, sw) } else { (sw, sh) };
    for (i, pixel) in dst.chunks_exact_mut(4).enumerate() {
        let (x, y) = ((i % w) * rw / w, (i / w) * rh / h);
        let (sx, sy) = match rotation {
            DXGI_MODE_ROTATION_ROTATE90 => (y, sh - 1 - x),
            DXGI_MODE_ROTATION_ROTATE180 => (sw - 1 - x, sh - 1 - y),
            DXGI_MODE_ROTATION_ROTATE270 => (sw - 1 - y, x),
            _ => (x, y),
        };
        let offset = sy * stride + sx * 4;
        pixel.copy_from_slice(&src[offset..offset + 4]);
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn portrait_and_landscape_fit_without_upscaling() {
        assert_eq!(fit_dimensions(1920, 1080, 720), (1280, 720));
        assert_eq!(fit_dimensions(1080, 1920, 720), (720, 1280));
        assert_eq!(fit_dimensions(800, 600, 720), (800, 600));
    }

    #[test]
    fn rotates_pixels_with_stride() {
        let mut src = [0; 24];
        for (index, value) in [(0, 1), (4, 2), (8, 3), (12, 4), (16, 5), (20, 6)] {
            src[index] = value;
        }
        let mut dst = [0; 24];
        resize_rotated(&src, 12, 3, 2, &mut dst, 2, 3, DXGI_MODE_ROTATION_ROTATE90);
        let first_channels: Vec<_> = dst.chunks_exact(4).map(|pixel| pixel[0]).collect();
        assert_eq!(first_channels, [4, 1, 5, 2, 6, 3]);
    }
}
