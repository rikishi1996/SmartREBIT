use hbb_common::{
    anyhow::{anyhow, Context},
    bail,
    base64::{engine::general_purpose::STANDARD, Engine},
    rand,
    sodiumoxide::crypto::sign::{verify_detached, PublicKey, Signature},
    ResultType,
};
use serde_derive::Deserialize;
use sha2::{Digest, Sha256};
use std::{
    fs::{self, File, OpenOptions},
    io::{Read, Write},
    path::{Path, PathBuf},
    sync::Mutex,
    time::{Duration, SystemTime, UNIX_EPOCH},
};
use crate::smartrebit_config::{EDITION, NAME};
#[cfg(windows)]
use {hbb_common::config, std::os::windows::fs::MetadataExt};
#[cfg(windows)]
pub(crate) use crate::smartrebit_config::{quick, uri_name as windows_install_id};

const ORIGIN: &str = env!("SMARTREBIT_UPDATE_ORIGIN");
const SIGNING_KEY: &str = env!("SMARTREBIT_UPDATE_KEY");
const VERSION: &str = env!("SMARTREBIT_VERSION");
const SIGNATURE_CONTEXT: &[u8] = b"Smart REBIT update manifest v1\n";
const MAX_MANIFEST: u64 = 32 * 1024;
const MAX_ARTIFACT: u64 = 192 * 1024 * 1024;
#[cfg(windows)]
const REPARSE_POINT: u32 = 0x400;
#[cfg(windows)]
const CHANNEL: &str = "/channel/manifest.json";
#[cfg(windows)]
const RELEASES: &str = "/releases";
#[cfg(target_os = "android")]
const CHANNEL: &str = "/releases/android/manifest.json";
#[cfg(target_os = "android")]
const RELEASES: &str = "/releases/android";
static INSTALL: Mutex<()> = Mutex::new(());

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Envelope {
    payload: String,
    signature: String,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Manifest {
    schema: u32,
    product: String,
    version: String,
    expires: u64,
    artifacts: Vec<Artifact>,
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct Artifact {
    edition: String,
    arch: String,
    file: String,
    bytes: u64,
    sha256: String,
}

struct Offer {
    version: String,
    artifact: Artifact,
}

fn version_parts(value: &str) -> Option<[u16; 4]> {
    let mut parts = value.split('.');
    let mut parsed = [0; 4];
    for part in &mut parsed {
        let text = parts.next()?;
        if text.is_empty() || (text.len() > 1 && text.starts_with('0')) || !text.bytes().all(|c| c.is_ascii_digit()) {
            return None;
        }
        *part = text.parse().ok()?;
    }
    parts.next().is_none().then_some(parsed)
}

fn read_offer(body: &[u8], now: u64) -> ResultType<Option<Offer>> {
    hbb_common::sodiumoxide::init().map_err(|_| anyhow!("Inizializzazione della firma non riuscita"))?;
    let envelope: Envelope = serde_json::from_slice(body).context("Manifest non valido")?;
    let payload = STANDARD.decode(envelope.payload)?;
    let signature = Signature::from_bytes(&STANDARD.decode(envelope.signature)?)
        .map_err(|_| anyhow!("Formato della firma non valido"))?;
    let key = PublicKey::from_slice(&STANDARD.decode(SIGNING_KEY)?)
        .ok_or_else(|| anyhow!("Chiave di aggiornamento non valida"))?;
    let mut signed = SIGNATURE_CONTEXT.to_vec();
    signed.extend_from_slice(&payload);
    if !verify_detached(&signature, &signed, &key) {
        bail!("Firma del manifest non valida");
    }
    let manifest: Manifest = serde_json::from_slice(&payload).context("Dati del manifest non validi")?;
    if manifest.schema != 1 || manifest.product != NAME || manifest.expires <= now {
        bail!("Manifest incompatibile o scaduto");
    }
    let offered = version_parts(&manifest.version).ok_or_else(|| anyhow!("Versione del manifest non valida"))?;
    let current = version_parts(VERSION).ok_or_else(|| anyhow!("Versione installata non valida"))?;
    if offered <= current {
        return Ok(None);
    }
    let mut matching = manifest.artifacts.into_iter().filter(|artifact| {
        artifact.edition == EDITION && artifact.arch == std::env::consts::ARCH
    });
    let artifact = matching.next().ok_or_else(|| anyhow!("Pacchetto per questa edizione assente"))?;
    let expected = match EDITION {
        "tecnico" => "SmartREBIT-Tecnico-Setup.exe",
        "cliente" => "SmartREBIT-Cliente-Setup.exe",
        "android" => "SmartREBIT-Android.apk",
        _ => bail!("Edizione non aggiornabile"),
    };
    if matching.next().is_some() || artifact.file != expected ||
        artifact.bytes == 0 || artifact.bytes > MAX_ARTIFACT ||
        artifact.sha256.len() != 64 || !artifact.sha256.bytes().all(|c| c.is_ascii_hexdigit()) {
        bail!("Pacchetto non valido");
    }
    Ok(Some(Offer { version: manifest.version, artifact }))
}

fn web_client() -> ResultType<reqwest::blocking::Client> {
    let builder = reqwest::blocking::Client::builder()
        .https_only(true)
        .redirect(reqwest::redirect::Policy::none())
        .connect_timeout(Duration::from_secs(8))
        .timeout(Duration::from_secs(180));
    #[cfg(target_os = "android")]
    let builder = builder.use_rustls_tls();
    Ok(builder.build()?)
}

fn fetch_offer(client: &reqwest::blocking::Client) -> ResultType<Option<Offer>> {
    let response = client.get(format!("{ORIGIN}{CHANNEL}"))
        .header(reqwest::header::CACHE_CONTROL, "no-cache")
        .send()?;
    if response.status() == reqwest::StatusCode::NOT_FOUND {
        return Ok(None);
    }
    if response.status() != reqwest::StatusCode::OK {
        bail!("Risposta imprevista del canale di aggiornamento");
    }
    let mut body = Vec::new();
    response.take(MAX_MANIFEST + 1).read_to_end(&mut body)?;
    if body.len() as u64 > MAX_MANIFEST {
        bail!("Manifest troppo grande");
    }
    read_offer(&body, SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs())
}

#[cfg(windows)]
fn copy_profile(from: &Path, to: &Path) -> ResultType<()> {
    let info = fs::symlink_metadata(from)?;
    if info.file_attributes() & REPARSE_POINT != 0 {
        bail!("Rilevato un collegamento nel profilo da salvare");
    }
    if info.is_dir() {
        fs::create_dir(to)?;
        for entry in fs::read_dir(from)? {
            let entry = entry?;
            copy_profile(&entry.path(), &to.join(entry.file_name()))?;
        }
    } else if info.is_file() {
        fs::copy(from, to)?;
    }
    Ok(())
}

#[cfg(windows)]
pub fn backup_profile() -> ResultType<()> {
    let config_dir = config::Config::path("");
    if !config_dir.is_dir() {
        return Ok(());
    }
    let stamp = SystemTime::now().duration_since(UNIX_EPOCH)?.as_secs();
    let backup_root = config_dir.parent().ok_or_else(|| anyhow!("Directory profilo non valida"))?;
    let target = backup_root.join(format!("backup-{stamp}-{:016x}", rand::random::<u64>()));
    copy_profile(&config_dir, &target).context("Copia di sicurezza del profilo non riuscita")
}

struct Download {
    directory: PathBuf,
    path: PathBuf,
}

impl Drop for Download {
    fn drop(&mut self) {
        let _ = fs::remove_file(&self.path);
        let _ = fs::remove_dir(&self.directory);
    }
}

fn download_offer(client: &reqwest::blocking::Client, offer: &Offer, staging: &Path) -> ResultType<Download> {
    let artifact = &offer.artifact;
    let mut response = client
        .get(format!("{ORIGIN}{RELEASES}/{}/{}", offer.version, artifact.file))
        .header(reqwest::header::ACCEPT_ENCODING, "identity")
        .send()?;
    if response.status() != reqwest::StatusCode::OK ||
        response.content_length().is_some_and(|len| len != artifact.bytes) {
        bail!("Dimensione o risposta del download non valida");
    }
    let directory = staging.join(format!("smartrebit-{:032x}", rand::random::<u128>()));
    fs::create_dir(&directory)?;
    let download = Download { path: directory.join(&artifact.file), directory };
    let mut output = OpenOptions::new().create_new(true).write(true).open(&download.path)?;
    let mut bounded = (&mut response).take(artifact.bytes + 1);
    let bytes = std::io::copy(&mut bounded, &mut output)?;
    output.flush()?;
    drop(output);
    let mut input = File::open(&download.path)?;
    let mut digest = Sha256::new();
    let mut buffer = [0; 65536];
    loop {
        let length = input.read(&mut buffer)?;
        if length == 0 { break; }
        digest.update(&buffer[..length]);
    }
    if bytes != artifact.bytes || !format!("{:x}", digest.finalize()).eq_ignore_ascii_case(&artifact.sha256) {
        bail!("Integrità del pacchetto non valida");
    }
    Ok(download)
}

#[cfg(windows)]
pub fn updater(action: &str) -> String {
    let run = || -> ResultType<String> {
        if quick() || !crate::platform::is_installed() {
            return Ok(String::new());
        }
        let client = web_client()?;
        let Some(offer) = fetch_offer(&client)? else {
            return Ok(String::new());
        };
        if action == "smartrebit-check-update" {
            return Ok(offer.version);
        }
        let _guard = INSTALL.try_lock().map_err(|_| anyhow!("Aggiornamento già in corso"))?;
        if !crate::updater::has_no_active_conns() {
            bail!("Chiudi le sessioni attive prima di aggiornare");
        }
        let download = download_offer(&client, &offer, &std::env::temp_dir())?;
        backup_profile()?;
        crate::platform::update_to_verified(
            download.path.to_str().ok_or_else(|| anyhow!("Percorso del pacchetto non valido"))?,
            &offer.artifact.sha256,
            offer.artifact.bytes,
        )?;
        Ok("ok".to_owned())
    };
    match run() {
        Ok(value) => value,
        Err(error) => format!("error:{error}"),
    }
}

#[cfg(target_os = "android")]
pub(crate) fn android_update(action: &str) -> String {
    let run = || -> ResultType<String> {
        if action == "smartrebit-version" {
            return Ok(VERSION.to_owned());
        }
        if action == "smartrebit-source-url" {
            return Ok(format!("{ORIGIN}{RELEASES}/{VERSION}/SmartREBIT-Android-Sorgenti.zip"));
        }
        let client = web_client()?;
        let Some(offer) = fetch_offer(&client)? else {
            return Ok(String::new());
        };
        if action == "smartrebit-check-update" {
            return Ok(offer.version);
        }
        let (version, cache) = action.strip_prefix("smartrebit-download-update:")
            .and_then(|value| value.split_once(':'))
            .filter(|(_, path)| Path::new(path).is_absolute())
            .ok_or_else(|| anyhow!("Directory aggiornamenti non valida"))?;
        if version != offer.version {
            bail!("La versione disponibile è cambiata. Controlla di nuovo gli aggiornamenti");
        }
        let _guard = INSTALL.try_lock().map_err(|_| anyhow!("Aggiornamento già in corso"))?;
        if !crate::Connection::alive_conns().is_empty() || crate::flutter::sessions::has_active_session() {
            bail!("Chiudi le sessioni attive prima di aggiornare");
        }
        let staging = Path::new(cache).join("smartrebit-updates");
        fs::create_dir_all(&staging)?;
        let download = download_offer(&client, &offer, &staging)?;
        fs::rename(&download.path, staging.join(&offer.artifact.file))?;
        Ok("ok".to_owned())
    };
    match run() {
        Ok(value) => value,
        Err(error) => format!("error:{error}"),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn versions_are_canonical_and_ordered() {
        assert!(version_parts("1.5.5.2") > version_parts("1.5.5.1"));
        assert!(version_parts("1.5.10.1") > version_parts("1.5.9.100"));
        for invalid in ["1.5.5", "1.5.5.0.0", "1.5.05.1", "1.5.5.+1", "1.5.5.70000"] {
            assert_eq!(version_parts(invalid), None);
        }
    }
}
