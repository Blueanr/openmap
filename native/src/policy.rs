use crate::Result;
use serde::Deserialize;

#[derive(Deserialize)]
#[serde(tag = "kind", rename_all = "lowercase")]
pub enum Asset {
    Image {
        format: String,
        bytes: u64,
        width: u32,
        height: u32,
        frames: u32,
        visible: bool,
    },
    Audio {
        format: String,
        bytes: u64,
        #[serde(rename = "durationMs")]
        duration_ms: u64,
    },
}

impl Asset {
    /// The platform decodes the file and supplies measured metadata. No file
    /// paths, raw bytes or user content cross the FFI boundary.
    pub fn validate(&self) -> Result<()> {
        match self {
            Self::Image {
                format,
                bytes,
                width,
                height,
                frames,
                visible,
            } => {
                if !matches!(
                    format.to_ascii_lowercase().as_str(),
                    "png" | "jpg" | "jpeg" | "webp"
                ) {
                    return Err("请选择 PNG、JPEG 或 WebP 图片");
                }
                if *bytes == 0 || *width == 0 || *height == 0 || *frames == 0 {
                    return Err("图片为空或已损坏");
                }
                if *bytes > 5 * 1024 * 1024 {
                    return Err("图片不能超过 5 MB");
                }
                if (*width).max(*height) > 4096 {
                    return Err("图片长边不能超过 4096 像素");
                }
                if *frames != 1 {
                    return Err("请选择静态图片");
                }
                if !visible {
                    return Err("图片完全透明，请更换图片");
                }
            }
            Self::Audio {
                format,
                bytes,
                duration_ms,
            } => {
                if !matches!(format.to_ascii_lowercase().as_str(), "mp3" | "m4a" | "wav") {
                    return Err("请选择 MP3、M4A 或 WAV 录音");
                }
                if *bytes == 0 || *duration_ms == 0 {
                    return Err("录音为空或已损坏");
                }
                if *bytes > 2 * 1024 * 1024 {
                    return Err("录音不能超过 2 MB");
                }
                if *duration_ms > 5000 {
                    return Err("录音不能超过 5 秒");
                }
            }
        }
        Ok(())
    }
}

#[derive(Deserialize)]
pub struct Capabilities {
    installed: Vec<String>,
    licensed: Vec<String>,
    verified: Vec<String>,
    permitted: Vec<String>,
}

impl Capabilities {
    pub fn enabled(&self) -> Vec<&'static str> {
        let checks = [
            &self.installed,
            &self.licensed,
            &self.verified,
            &self.permitted,
        ];
        [
            "map",
            "locate",
            "search",
            "plan",
            "navigation",
            "marker",
            "voice",
            "background",
        ]
        .into_iter()
        .filter(|name| {
            checks
                .iter()
                .all(|list| list.iter().any(|item| item == name))
        })
        .collect()
    }
}
