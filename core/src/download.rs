use sha2::{Digest, Sha256};
use std::fs::{self, File};
use std::io::{self, Read, Write};
use std::path::Path;

use flate2::read::GzDecoder;

/// Lowercase hex SHA-256 of a file.
pub fn sha256_file(path: &Path) -> Result<String, String> {
    let mut file = File::open(path).map_err(|e| format!("cannot open {}: {e}", path.display()))?;
    let mut hasher = Sha256::new();
    let mut buffer = [0u8; 64 * 1024];
    loop {
        let read = file
            .read(&mut buffer)
            .map_err(|e| format!("cannot read {}: {e}", path.display()))?;
        if read == 0 {
            break;
        }
        hasher.update(&buffer[..read]);
    }
    Ok(hex(&hasher.finalize()))
}

pub fn hex(bytes: &[u8]) -> String {
    const DIGITS: &[u8; 16] = b"0123456789abcdef";
    let mut out = String::with_capacity(bytes.len() * 2);
    for &byte in bytes {
        out.push(DIGITS[(byte >> 4) as usize] as char);
        out.push(DIGITS[(byte & 0x0f) as usize] as char);
    }
    out
}

/// Checks the downloaded gzip archive against the catalog SHA-256 when one is
/// supplied, then decompresses it atomically into `output_path`. An empty hash
/// skips the compressed-file hash (used for GitHub raw mirrors whose gzip bytes
/// differ from the Hugging Face copy) while gzip CRC validation still runs.
pub fn prepare_asset(
    archive_path: &Path,
    output_path: &Path,
    expected_sha256: &str,
) -> Result<u64, String> {
    if !expected_sha256.is_empty() {
        if expected_sha256.len() != 64 || !expected_sha256.bytes().all(|b| b.is_ascii_hexdigit()) {
            return Err("invalid expected SHA-256".into());
        }

        let actual = sha256_file(archive_path)?;
        if !actual.eq_ignore_ascii_case(expected_sha256) {
            return Err(format!(
                "download checksum mismatch: expected {}, got {}",
                expected_sha256.to_ascii_lowercase(),
                actual
            ));
        }
    }

    let parent = output_path
        .parent()
        .ok_or_else(|| format!("output has no parent: {}", output_path.display()))?;
    fs::create_dir_all(parent).map_err(|e| format!("cannot create {}: {e}", parent.display()))?;

    let file_name = output_path
        .file_name()
        .and_then(|n| n.to_str())
        .ok_or_else(|| "output path has no file name".to_string())?;
    let temporary = parent.join(format!(".{file_name}.tmp"));

    let result = (|| -> Result<u64, String> {
        let archive = File::open(archive_path)
            .map_err(|e| format!("cannot open {}: {e}", archive_path.display()))?;
        let mut decoder = GzDecoder::new(archive);
        let mut out = File::create(&temporary)
            .map_err(|e| format!("cannot create {}: {e}", temporary.display()))?;
        let written = io::copy(&mut decoder, &mut out)
            .map_err(|e| format!("cannot decompress {}: {e}", archive_path.display()))?;
        out.flush()
            .map_err(|e| format!("cannot flush {}: {e}", temporary.display()))?;
        if written == 0 {
            return Err(format!("decompressed asset is empty: {}", archive_path.display()));
        }
        out.sync_all().ok();
        drop(out);
        if let Err(first_error) = fs::rename(&temporary, output_path) {
            // On Windows rename does not replace an existing destination.
            if output_path.exists() {
                fs::remove_file(output_path).map_err(|e| {
                    format!(
                        "cannot replace {}: {e} (rename failed: {first_error})",
                        output_path.display()
                    )
                })?;
                fs::rename(&temporary, output_path)
                    .map_err(|e| format!("cannot install {}: {e}", output_path.display()))?;
            } else {
                return Err(format!(
                    "cannot install {}: {first_error}",
                    output_path.display()
                ));
            }
        }
        Ok(written)
    })();

    if result.is_err() {
        let _ = fs::remove_file(&temporary);
    }
    result
}

#[cfg(test)]
mod tests {
    use super::*;
    use flate2::write::GzEncoder;
    use flate2::Compression;
    use std::time::{SystemTime, UNIX_EPOCH};

    fn temp_dir(name: &str) -> std::path::PathBuf {
        let nonce = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .unwrap()
            .as_nanos();
        let dir = std::env::temp_dir().join(format!("futter-{name}-{nonce}"));
        fs::create_dir_all(&dir).unwrap();
        dir
    }

    #[test]
    fn verifies_and_unpacks_asset() {
        let dir = temp_dir("asset");
        let archive = dir.join("model.tzf.gz");
        let output = dir.join("nested").join("model.tzf");
        let payload = b"FUtter test payload";
        {
            let file = File::create(&archive).unwrap();
            let mut encoder = GzEncoder::new(file, Compression::default());
            encoder.write_all(payload).unwrap();
            encoder.finish().unwrap();
        }

        let sha = sha256_file(&archive).unwrap();
        let written = prepare_asset(&archive, &output, &sha).unwrap();
        assert_eq!(written as usize, payload.len());
        assert_eq!(fs::read(&output).unwrap(), payload.to_vec());
        assert!(!dir.join("nested").join(".model.tzf.tmp").exists());

        let bad = "0".repeat(64);
        assert!(prepare_asset(&archive, &output, &bad).is_err());

        // GitHub raw mirrors carry a different gzip header, so callers may skip
        // the compressed-file hash; the gzip CRC and decompression still validate.
        let output_no_hash = dir.join("nested").join("model-no-hash.tzf");
        let written = prepare_asset(&archive, &output_no_hash, "").unwrap();
        assert_eq!(written as usize, payload.len());
        assert_eq!(fs::read(&output_no_hash).unwrap(), payload.to_vec());

        let corrupt = dir.join("corrupt.tzf.gz");
        fs::write(&corrupt, b"not a gzip stream").unwrap();
        assert!(prepare_asset(&corrupt, &dir.join("corrupt.tzf"), "").is_err());

        let empty = dir.join("empty.tzf.gz");
        {
            let file = File::create(&empty).unwrap();
            let encoder = GzEncoder::new(file, Compression::default());
            encoder.finish().unwrap();
        }
        assert!(prepare_asset(&empty, &dir.join("empty.tzf"), "").is_err());
        assert!(!dir.join("empty.tzf").exists());
        let _ = fs::remove_dir_all(dir);
    }
}
