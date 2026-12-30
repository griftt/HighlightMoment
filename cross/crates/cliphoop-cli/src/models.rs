use std::fs::{self, File, OpenOptions};
use std::io::{Read, Write};
use std::path::{Path, PathBuf};
use std::time::{Duration, Instant};

use cliphoop_core::goal_decision::is_loopback_url;
use serde::{Deserialize, Serialize};
use sha2::{Digest, Sha256};

/// Embedded `cross/models/manifest.json` so standalone single-file `cliphoop` binaries
/// can list, verify, and download the 5 FP16 ONNX models even outside the source repo.
pub const EMBEDDED_MANIFEST_JSON: &str = include_str!("../../../models/manifest.json");

pub const MODELS_BASE_URL_ENV: &str = "CLIPHOOP_MODELS_BASE_URL";
pub const MODELS_DIR_ENV: &str = "CLIPHOOP_MODELS_DIR";
pub const DEFAULT_MODELS_BASE_URL: &str =
    "https://github.com/griftt/HighlightMoment/releases/download/cliphoop-models-v1";
pub const DEFAULT_GOAL_MODEL_FILENAME: &str = "yolo26s_4cls_v2_fp16.onnx";
pub const DEFAULT_DOWNLOAD_TIMEOUT_SECS: f64 = 600.0;

#[derive(Debug, Clone, Deserialize)]
pub struct ManifestDocument {
    pub schema_version: u64,
    #[serde(default)]
    pub models: Vec<ManifestModelEntry>,
}

#[derive(Debug, Clone, Deserialize)]
pub struct ManifestModelEntry {
    pub name: String,
    pub precision: String,
    #[serde(default)]
    pub bundled: bool,
    pub filename: String,
    #[serde(default)]
    pub role: String,
    #[serde(default)]
    pub serial_stage: String,
    #[serde(default)]
    pub size_bytes: Option<u64>,
    #[serde(default)]
    pub sha256: Option<String>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ModelListItem {
    pub name: String,
    pub filename: String,
    pub precision: String,
    pub role: String,
    pub serial_stage: String,
    pub bundled: bool,
    pub expected_bytes: Option<u64>,
    pub expected_sha256: Option<String>,
    pub path: String,
    pub exists: bool,
    pub actual_bytes: Option<u64>,
    pub size_matched: bool,
    pub status: &'static str,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ModelListReport {
    pub schema_version: u32,
    pub manifest_source: String,
    pub models_dir: String,
    pub total: usize,
    pub present: usize,
    pub size_matched: usize,
    pub missing: usize,
    pub models: Vec<ModelListItem>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ModelVerifyItem {
    pub name: String,
    pub filename: String,
    pub precision: String,
    pub path: String,
    pub exists: bool,
    pub expected_bytes: Option<u64>,
    pub actual_bytes: Option<u64>,
    pub expected_sha256: Option<String>,
    pub actual_sha256: Option<String>,
    pub size_matched: bool,
    pub sha256_matched: bool,
    pub status: &'static str,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ModelVerifyReport {
    pub schema_version: u32,
    pub ok: bool,
    pub manifest_source: String,
    pub models_dir: String,
    pub total: usize,
    pub verified: usize,
    pub missing: usize,
    pub corrupted: usize,
    pub models: Vec<ModelVerifyItem>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ModelDownloadItem {
    pub name: String,
    pub filename: String,
    pub url: String,
    pub path: String,
    pub action: &'static str,
    pub resumed_from_bytes: u64,
    pub downloaded_bytes: u64,
    pub total_bytes: u64,
    pub sha256: String,
    pub elapsed_seconds: f64,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ModelDownloadReport {
    pub schema_version: u32,
    pub ok: bool,
    pub manifest_source: String,
    pub base_url: String,
    pub models_dir: String,
    pub downloaded_count: usize,
    pub skipped_count: usize,
    pub total_bytes: u64,
    pub elapsed_seconds: f64,
    pub models: Vec<ModelDownloadItem>,
}

/// Resolves the OS cache directory for standalone `cliphoop` model storage.
pub fn os_cache_models_dir() -> PathBuf {
    #[cfg(target_os = "macos")]
    {
        if let Ok(home) = std::env::var("HOME") {
            if !home.trim().is_empty() {
                return PathBuf::from(home)
                    .join("Library")
                    .join("Caches")
                    .join("cliphoop")
                    .join("models");
            }
        }
    }
    #[cfg(target_os = "windows")]
    {
        if let Ok(local) = std::env::var("LOCALAPPDATA") {
            if !local.trim().is_empty() {
                return PathBuf::from(local).join("cliphoop").join("models");
            }
        }
        if let Ok(profile) = std::env::var("USERPROFILE") {
            if !profile.trim().is_empty() {
                return PathBuf::from(profile)
                    .join(".cache")
                    .join("cliphoop")
                    .join("models");
            }
        }
    }
    if let Ok(xdg) = std::env::var("XDG_CACHE_HOME") {
        if !xdg.trim().is_empty() {
            return PathBuf::from(xdg).join("cliphoop").join("models");
        }
    }
    if let Ok(home) = std::env::var("HOME") {
        if !home.trim().is_empty() {
            return PathBuf::from(home)
                .join(".cache")
                .join("cliphoop")
                .join("models");
        }
    }
    PathBuf::from("cross/models/artifacts")
}

/// Resolves the models directory: explicit flag > `CLIPHOOP_MODELS_DIR` > repo artifacts > OS cache.
fn dir_has_onnx_models(dir: &Path) -> bool {
    std::fs::read_dir(dir).is_ok_and(|entries| {
        entries.filter_map(Result::ok).any(|entry| {
            entry
                .path()
                .extension()
                .and_then(|s| s.to_str())
                .is_some_and(|ext| ext.eq_ignore_ascii_case("onnx"))
        })
    })
}

fn prefer_existing_models_dir(preferred: PathBuf) -> PathBuf {
    if dir_has_onnx_models(&preferred) {
        return preferred;
    }
    let cache = os_cache_models_dir();
    if dir_has_onnx_models(&cache) {
        return cache;
    }
    preferred
}

pub fn resolve_models_dir(explicit: Option<&Path>, manifest_path: Option<&Path>) -> PathBuf {
    if let Some(dir) = explicit {
        return dir.to_path_buf();
    }
    if let Ok(env_dir) = std::env::var(MODELS_DIR_ENV) {
        let trimmed = env_dir.trim();
        if !trimmed.is_empty() {
            return PathBuf::from(trimmed);
        }
    }
    if let Some(mp) = manifest_path {
        if mp.exists() {
            return mp
                .parent()
                .unwrap_or_else(|| Path::new("."))
                .join("artifacts");
        }
    }
    let repo_manifest = Path::new("cross/models/manifest.json");
    if repo_manifest.is_file() {
        return prefer_existing_models_dir(PathBuf::from("cross/models/artifacts"));
    }
    let local_manifest = Path::new("models/manifest.json");
    if local_manifest.is_file() {
        return prefer_existing_models_dir(PathBuf::from("models/artifacts"));
    }
    os_cache_models_dir()
}

/// Resolves the default goal detector ONNX path for `cliphoop analyze` when `--model` is omitted.
pub fn resolve_default_goal_model_path() -> PathBuf {
    let repo_file = PathBuf::from("cross/models/artifacts").join(DEFAULT_GOAL_MODEL_FILENAME);
    if repo_file.is_file() {
        return repo_file;
    }
    let cache_file = resolve_models_dir(None, None).join(DEFAULT_GOAL_MODEL_FILENAME);
    if cache_file.is_file() {
        return cache_file;
    }
    cache_file
}

/// Resolves the Release base URL for model downloads (`--base-url` > `CLIPHOOP_MODELS_BASE_URL` > default).
pub fn resolve_base_url(explicit: Option<&str>) -> String {
    if let Some(u) = explicit.map(str::trim).filter(|s| !s.is_empty()) {
        return u.trim_end_matches('/').to_string();
    }
    if let Ok(env_u) = std::env::var(MODELS_BASE_URL_ENV) {
        let trimmed = env_u.trim();
        if !trimmed.is_empty() {
            return trimmed.trim_end_matches('/').to_string();
        }
    }
    DEFAULT_MODELS_BASE_URL.to_string()
}

/// Loads `manifest.json` from explicit path, workspace relative path, or embedded single-binary fallback.
pub fn load_manifest(explicit: Option<&Path>) -> Result<(ManifestDocument, String), String> {
    if let Some(path) = explicit {
        let raw = fs::read_to_string(path)
            .map_err(|e| format!("failed to read manifest {}: {e}", path.display()))?;
        let doc: ManifestDocument = serde_json::from_str(&raw)
            .map_err(|e| format!("failed to parse manifest {}: {e}", path.display()))?;
        return Ok((doc, path.display().to_string()));
    }

    for candidate in ["cross/models/manifest.json", "models/manifest.json"] {
        let p = Path::new(candidate);
        if p.is_file() {
            let raw = fs::read_to_string(p)
                .map_err(|e| format!("failed to read manifest {}: {e}", p.display()))?;
            let doc: ManifestDocument = serde_json::from_str(&raw)
                .map_err(|e| format!("failed to parse manifest {}: {e}", p.display()))?;
            return Ok((doc, p.display().to_string()));
        }
    }

    let doc: ManifestDocument = serde_json::from_str(EMBEDDED_MANIFEST_JSON)
        .map_err(|e| format!("failed to parse embedded manifest.json: {e}"))?;
    Ok((doc, "embedded://cross/models/manifest.json".to_string()))
}

/// Computes lowercase hex SHA-256 of a file using constant 64 KB streaming memory.
pub fn sha256_file(path: &Path) -> Result<String, String> {
    let mut file =
        File::open(path).map_err(|e| format!("failed to open {}: {e}", path.display()))?;
    let mut hasher = Sha256::new();
    let mut buf = [0u8; 64 * 1024];
    loop {
        let n = file
            .read(&mut buf)
            .map_err(|e| format!("failed to read {}: {e}", path.display()))?;
        if n == 0 {
            break;
        }
        hasher.update(&buf[..n]);
    }
    let digest = hasher.finalize();
    let mut hex = String::with_capacity(64);
    for b in digest {
        hex.push_str(&format!("{b:02x}"));
    }
    Ok(hex)
}

fn select_entries<'a>(
    doc: &'a ManifestDocument,
    include_all: bool,
    filter_model: Option<&str>,
) -> Result<Vec<&'a ManifestModelEntry>, String> {
    let mut entries: Vec<&ManifestModelEntry> = doc
        .models
        .iter()
        .filter(|m| include_all || m.bundled)
        .collect();

    if let Some(filter) = filter_model.map(str::trim).filter(|s| !s.is_empty()) {
        entries.retain(|m| {
            m.filename.eq_ignore_ascii_case(filter) || m.name.eq_ignore_ascii_case(filter)
        });
        if entries.is_empty() {
            return Err(format!(
                "no matching model '{filter}' found in manifest (try `cliphoop models list`)"
            ));
        }
    }
    Ok(entries)
}

pub fn list_models(
    manifest_path: Option<&Path>,
    models_dir: Option<&Path>,
    include_all: bool,
) -> Result<ModelListReport, String> {
    let (doc, source) = load_manifest(manifest_path)?;
    let dir = resolve_models_dir(models_dir, manifest_path);
    let selected = select_entries(&doc, include_all, None)?;

    let mut present = 0usize;
    let mut size_matched = 0usize;
    let mut missing = 0usize;
    let mut items = Vec::with_capacity(selected.len());

    for entry in selected {
        let path = dir.join(&entry.filename);
        let meta = fs::metadata(&path).ok();
        let exists = meta.as_ref().is_some_and(|m| m.is_file());
        let actual_bytes = meta.as_ref().map(|m| m.len());
        let size_ok = exists
            && entry
                .size_bytes
                .is_none_or(|exp| actual_bytes == Some(exp));
        let status = if !exists {
            missing += 1;
            "missing"
        } else if size_ok {
            present += 1;
            size_matched += 1;
            "present"
        } else {
            present += 1;
            "size_mismatch"
        };

        items.push(ModelListItem {
            name: entry.name.clone(),
            filename: entry.filename.clone(),
            precision: entry.precision.clone(),
            role: entry.role.clone(),
            serial_stage: entry.serial_stage.clone(),
            bundled: entry.bundled,
            expected_bytes: entry.size_bytes,
            expected_sha256: entry.sha256.clone(),
            path: path.display().to_string(),
            exists,
            actual_bytes,
            size_matched: size_ok,
            status,
        });
    }

    Ok(ModelListReport {
        schema_version: 1,
        manifest_source: source,
        models_dir: dir.display().to_string(),
        total: items.len(),
        present,
        size_matched,
        missing,
        models: items,
    })
}

pub fn verify_models(
    manifest_path: Option<&Path>,
    models_dir: Option<&Path>,
    include_all: bool,
) -> Result<ModelVerifyReport, String> {
    let (doc, source) = load_manifest(manifest_path)?;
    let dir = resolve_models_dir(models_dir, manifest_path);
    let selected = select_entries(&doc, include_all, None)?;

    let mut verified = 0usize;
    let mut missing = 0usize;
    let mut corrupted = 0usize;
    let mut items = Vec::with_capacity(selected.len());

    for entry in selected {
        let path = dir.join(&entry.filename);
        if !path.is_file() {
            missing += 1;
            items.push(ModelVerifyItem {
                name: entry.name.clone(),
                filename: entry.filename.clone(),
                precision: entry.precision.clone(),
                path: path.display().to_string(),
                exists: false,
                expected_bytes: entry.size_bytes,
                actual_bytes: None,
                expected_sha256: entry.sha256.clone(),
                actual_sha256: None,
                size_matched: false,
                sha256_matched: false,
                status: "missing",
            });
            continue;
        }

        let actual_bytes = fs::metadata(&path).map(|m| m.len()).ok();
        let size_ok = entry
            .size_bytes
            .is_none_or(|exp| actual_bytes == Some(exp));
        let actual_sha = sha256_file(&path)?;
        let sha_ok = entry
            .sha256
            .as_deref()
            .is_none_or(|exp| exp.eq_ignore_ascii_case(&actual_sha));
        let status = if size_ok && sha_ok {
            verified += 1;
            "verified"
        } else {
            corrupted += 1;
            "corrupted"
        };

        items.push(ModelVerifyItem {
            name: entry.name.clone(),
            filename: entry.filename.clone(),
            precision: entry.precision.clone(),
            path: path.display().to_string(),
            exists: true,
            expected_bytes: entry.size_bytes,
            actual_bytes,
            expected_sha256: entry.sha256.clone(),
            actual_sha256: Some(actual_sha),
            size_matched: size_ok,
            sha256_matched: sha_ok,
            status,
        });
    }

    Ok(ModelVerifyReport {
        schema_version: 1,
        ok: missing == 0 && corrupted == 0,
        manifest_source: source,
        models_dir: dir.display().to_string(),
        total: items.len(),
        verified,
        missing,
        corrupted,
        models: items,
    })
}

fn build_http_agent(url: &str, timeout_secs: f64) -> ureq::Agent {
    let proxy = if is_loopback_url(url) {
        None
    } else {
        ureq::Proxy::try_from_env()
    };
    let tls_config = ureq::tls::TlsConfig::builder()
        .provider(ureq::tls::TlsProvider::NativeTls)
        .build();
    ureq::Agent::config_builder()
        .http_status_as_error(false)
        .timeout_global(Some(Duration::from_secs_f64(timeout_secs.max(5.0))))
        .proxy(proxy)
        .tls_config(tls_config)
        .build()
        .into()
}

fn download_one_model(
    entry: &ManifestModelEntry,
    dest_dir: &Path,
    base_url: &str,
    force: bool,
    timeout_secs: f64,
) -> Result<ModelDownloadItem, String> {
    let started = Instant::now();
    let dest_path = dest_dir.join(&entry.filename);
    let url = format!("{}/{}", base_url.trim_end_matches('/'), entry.filename);

    // 1. Check existing verified file to skip download
    if !force && dest_path.is_file() {
        let actual_size = fs::metadata(&dest_path).map(|m| m.len()).unwrap_or(0);
        let size_ok = entry.size_bytes.is_none_or(|exp| exp == actual_size);
        if size_ok {
            let actual_sha = sha256_file(&dest_path)?;
            let sha_ok = entry
                .sha256
                .as_deref()
                .is_none_or(|exp| exp.eq_ignore_ascii_case(&actual_sha));
            if sha_ok {
                eprintln!("[models] verified (skip): {}", entry.filename);
                return Ok(ModelDownloadItem {
                    name: entry.name.clone(),
                    filename: entry.filename.clone(),
                    url,
                    path: dest_path.display().to_string(),
                    action: "skipped_verified",
                    resumed_from_bytes: 0,
                    downloaded_bytes: 0,
                    total_bytes: actual_size,
                    sha256: actual_sha,
                    elapsed_seconds: (started.elapsed().as_secs_f64() * 100.0).round() / 100.0,
                });
            }
            eprintln!(
                "[models] checksum mismatch on existing {}, re-downloading",
                entry.filename
            );
        }
    }

    fs::create_dir_all(dest_dir)
        .map_err(|e| format!("failed to create models dir {}: {e}", dest_dir.display()))?;

    let part_path = dest_dir.join(format!("{}.part", entry.filename));
    if force && part_path.exists() {
        let _ = fs::remove_file(&part_path);
    }

    let mut resume_from: u64 = if part_path.is_file() {
        let existing_len = fs::metadata(&part_path).map(|m| m.len()).unwrap_or(0);
        if let Some(exp) = entry.size_bytes {
            if existing_len > 0 && existing_len < exp {
                existing_len
            } else if existing_len == exp {
                // Already fully downloaded into .part; verify directly below.
                existing_len
            } else {
                let _ = fs::remove_file(&part_path);
                0
            }
        } else {
            existing_len
        }
    } else {
        0
    };

    let mut downloaded_bytes: u64 = 0;
    let need_network = entry.size_bytes.is_none_or(|exp| resume_from < exp);

    if need_network {
        let agent = build_http_agent(&url, timeout_secs);
        let mut attempt_resume = resume_from;

        for attempt in 0..2 {
            let mut req = agent.get(&url);
            if attempt_resume > 0 {
                req = req.header("Range", &format!("bytes={attempt_resume}-"));
            }
            let mut resp = req.call().map_err(|e| {
                format!("failed to download {} from {url}: {e}", entry.filename)
            })?;
            let status = resp.status().as_u16();

            if status == 416 && attempt == 0 {
                // Stale partial file exceeds remote size; restart cleanly from 0.
                let _ = fs::remove_file(&part_path);
                attempt_resume = 0;
                resume_from = 0;
                continue;
            }

            let mut file = if status == 206 && attempt_resume > 0 {
                eprintln!(
                    "[models] resuming {} from byte {attempt_resume}",
                    entry.filename
                );
                OpenOptions::new()
                    .create(true)
                    .append(true)
                    .open(&part_path)
                    .map_err(|e| format!("failed to open {} for resume: {e}", part_path.display()))?
            } else if (200..=299).contains(&status) {
                resume_from = 0;
                eprintln!("[models] downloading {} from {url}", entry.filename);
                File::create(&part_path)
                    .map_err(|e| format!("failed to create {}: {e}", part_path.display()))?
            } else {
                return Err(format!(
                    "download failed for {} ({url}): HTTP {status}",
                    entry.filename
                ));
            };

            let mut reader = resp.body_mut().as_reader();
            let mut buf = [0u8; 64 * 1024];
            loop {
                let n = reader.read(&mut buf).map_err(|e| {
                    format!("stream read error while downloading {}: {e}", entry.filename)
                })?;
                if n == 0 {
                    break;
                }
                file.write_all(&buf[..n]).map_err(|e| {
                    format!("failed writing {}: {e}", part_path.display())
                })?;
                downloaded_bytes += n as u64;
            }
            file.flush()
                .map_err(|e| format!("failed flushing {}: {e}", part_path.display()))?;
            break;
        }
    }

    // 2. Strict size & SHA-256 verification before promoting .part -> final filename
    let final_size = fs::metadata(&part_path)
        .map(|m| m.len())
        .map_err(|e| format!("failed to stat {}: {e}", part_path.display()))?;

    if let Some(expected_size) = entry.size_bytes {
        if final_size != expected_size {
            let _ = fs::remove_file(&part_path);
            return Err(format!(
                "MODEL_CHECKSUM_MISMATCH: size mismatch for {}: expected {expected_size} bytes, got {final_size} bytes",
                entry.filename
            ));
        }
    }

    let actual_sha = sha256_file(&part_path)?;
    if let Some(expected_sha) = entry.sha256.as_deref() {
        if !expected_sha.eq_ignore_ascii_case(&actual_sha) {
            let _ = fs::remove_file(&part_path);
            return Err(format!(
                "MODEL_CHECKSUM_MISMATCH: sha256 mismatch for {}: expected {expected_sha}, got {actual_sha}",
                entry.filename
            ));
        }
    }

    if let Err(err) = fs::rename(&part_path, &dest_path) {
        let _ = fs::remove_file(&dest_path);
        fs::rename(&part_path, &dest_path).map_err(|e2| {
            format!(
                "failed to move {} to {} ({err}; retry: {e2})",
                part_path.display(),
                dest_path.display()
            )
        })?;
    }

    let action = if resume_from > 0 {
        "resumed_and_verified"
    } else {
        "downloaded_and_verified"
    };
    eprintln!(
        "[models] ready: {} ({final_size} bytes, sha256={}...)",
        entry.filename,
        &actual_sha[..12]
    );

    Ok(ModelDownloadItem {
        name: entry.name.clone(),
        filename: entry.filename.clone(),
        url,
        path: dest_path.display().to_string(),
        action,
        resumed_from_bytes: resume_from,
        downloaded_bytes,
        total_bytes: final_size,
        sha256: actual_sha,
        elapsed_seconds: (started.elapsed().as_secs_f64() * 100.0).round() / 100.0,
    })
}

pub fn download_models(
    manifest_path: Option<&Path>,
    models_dir: Option<&Path>,
    base_url_override: Option<&str>,
    filter_model: Option<&str>,
    force: bool,
    timeout_secs: f64,
) -> Result<ModelDownloadReport, String> {
    let started = Instant::now();
    let (doc, source) = load_manifest(manifest_path)?;
    let dir = resolve_models_dir(models_dir, manifest_path);
    let base_url = resolve_base_url(base_url_override);
    let selected = select_entries(&doc, false, filter_model)?;

    let mut items = Vec::with_capacity(selected.len());
    let mut downloaded_count = 0usize;
    let mut skipped_count = 0usize;
    let mut total_bytes = 0u64;

    for entry in selected {
        let item = download_one_model(entry, &dir, &base_url, force, timeout_secs)?;
        if item.action == "skipped_verified" {
            skipped_count += 1;
        } else {
            downloaded_count += 1;
        }
        total_bytes += item.total_bytes;
        items.push(item);
    }

    Ok(ModelDownloadReport {
        schema_version: 1,
        ok: true,
        manifest_source: source,
        base_url,
        models_dir: dir.display().to_string(),
        downloaded_count,
        skipped_count,
        total_bytes,
        elapsed_seconds: (started.elapsed().as_secs_f64() * 100.0).round() / 100.0,
        models: items,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::collections::HashMap;
    use std::io::{BufRead, BufReader};
    use std::net::TcpListener;
    use std::sync::atomic::{AtomicUsize, Ordering};
    use std::sync::Arc;
    use std::time::{SystemTime, UNIX_EPOCH};

    fn temp_dir(tag: &str) -> PathBuf {
        let nanos = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map(|d| d.as_nanos())
            .unwrap_or(0);
        let p = std::env::temp_dir().join(format!(
            "cliphoop_models_test_{tag}_{}_{}",
            std::process::id(),
            nanos
        ));
        fs::create_dir_all(&p).unwrap();
        p
    }

    fn sha256_bytes(data: &[u8]) -> String {
        let digest = Sha256::digest(data);
        let mut s = String::with_capacity(64);
        for b in digest {
            s.push_str(&format!("{b:02x}"));
        }
        s
    }

    fn spawn_mock_http_server(
        files: HashMap<String, Vec<u8>>,
        support_range: bool,
        max_requests: usize,
    ) -> (String, Arc<AtomicUsize>, std::thread::JoinHandle<()>) {
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind mock server");
        let addr = listener.local_addr().unwrap();
        let hits = Arc::new(AtomicUsize::new(0));
        let hits_clone = Arc::clone(&hits);

        let handle = std::thread::spawn(move || {
            for _ in 0..max_requests {
                let Ok((mut stream, _)) = listener.accept() else {
                    break;
                };
                hits_clone.fetch_add(1, Ordering::SeqCst);
                let mut reader = BufReader::new(stream.try_clone().unwrap());
                let mut request_line = String::new();
                if reader.read_line(&mut request_line).is_err() {
                    continue;
                }
                let path = request_line
                    .split_whitespace()
                    .nth(1)
                    .unwrap_or("/")
                    .trim_start_matches('/')
                    .to_string();

                let mut range_start: Option<usize> = None;
                loop {
                    let mut header = String::new();
                    if reader.read_line(&mut header).is_err() || header.trim().is_empty() {
                        break;
                    }
                    let lower = header.to_ascii_lowercase();
                    if let Some(rest) = lower.strip_prefix("range: bytes=") {
                        if let Some((start_s, _)) = rest.trim().split_once('-') {
                            range_start = start_s.parse::<usize>().ok();
                        }
                    }
                }

                if let Some(payload) = files.get(&path) {
                    if support_range {
                        if let Some(start) = range_start {
                            if start < payload.len() {
                                let slice = &payload[start..];
                                let resp_head = format!(
                                    "HTTP/1.1 206 Partial Content\r\nContent-Length: {}\r\nContent-Range: bytes {}-{}/{}\r\nConnection: close\r\n\r\n",
                                    slice.len(),
                                    start,
                                    payload.len() - 1,
                                    payload.len()
                                );
                                let _ = stream.write_all(resp_head.as_bytes());
                                let _ = stream.write_all(slice);
                                continue;
                            }
                        }
                    }
                    let resp_head = format!(
                        "HTTP/1.1 200 OK\r\nContent-Length: {}\r\nConnection: close\r\n\r\n",
                        payload.len()
                    );
                    let _ = stream.write_all(resp_head.as_bytes());
                    let _ = stream.write_all(payload);
                } else {
                    let _ = stream.write_all(
                        b"HTTP/1.1 404 Not Found\r\nContent-Length: 9\r\nConnection: close\r\n\r\nnot found",
                    );
                }
            }
        });

        (format!("http://{}", addr), hits, handle)
    }

    #[test]
    fn embedded_manifest_contains_all_5_bundled_fp16_models() {
        let doc: ManifestDocument =
            serde_json::from_str(EMBEDDED_MANIFEST_JSON).expect("embedded manifest valid");
        let bundled: Vec<&str> = doc
            .models
            .iter()
            .filter(|m| m.bundled)
            .map(|m| m.filename.as_str())
            .collect();
        assert_eq!(bundled.len(), 5);
        assert!(bundled.contains(&"yolo26s_4cls_v2_fp16.onnx"));
        assert!(bundled.contains(&"dinov2_vits14_fp16.onnx"));
        assert!(bundled.contains(&"osnet_x1_0_msmt17_fp16.onnx"));
        assert!(bundled.contains(&"yolo11n_pose_fp16.onnx"));
        assert!(bundled.contains(&"yolo11n_seg_384_fp16.onnx"));
    }

    #[test]
    fn download_resume_skip_verify_and_checksum_rejection() {
        let tmp = temp_dir("flow");
        let payload_a = b"cliphoop-model-alpha-payload-0123456789".repeat(64);
        let payload_b = b"cliphoop-model-beta-payload-abcdef".repeat(48);
        let sha_a = sha256_bytes(&payload_a);
        let sha_b = sha256_bytes(&payload_b);

        let manifest_path = tmp.join("manifest.json");
        let models_dir = tmp.join("artifacts");
        fs::create_dir_all(&models_dir).unwrap();

        let manifest_json = serde_json::json!({
            "schema_version": 1,
            "models": [
                {
                    "name": "model_a",
                    "precision": "fp16",
                    "bundled": true,
                    "filename": "model_a_fp16.onnx",
                    "role": "goal_detector",
                    "serial_stage": "stage_1",
                    "size_bytes": payload_a.len(),
                    "sha256": sha_a
                },
                {
                    "name": "model_b",
                    "precision": "fp16",
                    "bundled": true,
                    "filename": "model_b_fp16.onnx",
                    "role": "player_reid",
                    "serial_stage": "stage_2",
                    "size_bytes": payload_b.len(),
                    "sha256": sha_b
                }
            ]
        });
        fs::write(&manifest_path, manifest_json.to_string()).unwrap();

        // Pre-seed a partial file for model_a so we exercise HTTP 206 resume!
        let partial_len = 512usize;
        fs::write(
            models_dir.join("model_a_fp16.onnx.part"),
            &payload_a[..partial_len],
        )
        .unwrap();

        let mut files = HashMap::new();
        files.insert("model_a_fp16.onnx".to_string(), payload_a.clone());
        files.insert("model_b_fp16.onnx".to_string(), payload_b.clone());

        let (base_url, hits, handle) = spawn_mock_http_server(files, true, 2);

        // 1. Download (model_a resumes via 206, model_b downloads fresh)
        let dl = download_models(
            Some(&manifest_path),
            Some(&models_dir),
            Some(&base_url),
            None,
            false,
            30.0,
        )
        .expect("download succeeds");
        handle.join().unwrap();

        assert_eq!(dl.downloaded_count, 2);
        assert_eq!(dl.skipped_count, 0);
        assert_eq!(dl.models[0].action, "resumed_and_verified");
        assert_eq!(dl.models[0].resumed_from_bytes, partial_len as u64);
        assert_eq!(
            dl.models[0].downloaded_bytes,
            (payload_a.len() - partial_len) as u64
        );
        assert_eq!(dl.models[1].action, "downloaded_and_verified");
        assert_eq!(hits.load(Ordering::SeqCst), 2);

        // 2. Verify succeeds
        let ver = verify_models(Some(&manifest_path), Some(&models_dir), false).unwrap();
        assert!(ver.ok);
        assert_eq!(ver.verified, 2);
        assert_eq!(ver.missing, 0);
        assert_eq!(ver.corrupted, 0);

        // 3. Second download skips both without touching network
        let dl2 = download_models(
            Some(&manifest_path),
            Some(&models_dir),
            Some("http://127.0.0.1:1"), // unreachable port proves zero network calls
            None,
            false,
            5.0,
        )
        .expect("skip verified");
        assert_eq!(dl2.downloaded_count, 0);
        assert_eq!(dl2.skipped_count, 2);

        // 4. Corrupted download must be rejected and clean up .part
        let bad_dir = tmp.join("bad_artifacts");
        let mut bad_files = HashMap::new();
        bad_files.insert(
            "model_a_fp16.onnx".to_string(),
            vec![0xAB; payload_a.len()], // same size, wrong SHA-256
        );
        let (bad_url, _, bad_handle) = spawn_mock_http_server(bad_files, true, 1);
        let err = download_models(
            Some(&manifest_path),
            Some(&bad_dir),
            Some(&bad_url),
            Some("model_a"),
            false,
            30.0,
        )
        .expect_err("corrupted sha256 must fail");
        bad_handle.join().unwrap();
        assert!(err.contains("MODEL_CHECKSUM_MISMATCH"));
        assert!(!bad_dir.join("model_a_fp16.onnx").exists());
        assert!(!bad_dir.join("model_a_fp16.onnx.part").exists());

        let _ = fs::remove_dir_all(&tmp);
    }
}
