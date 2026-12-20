use openmarks::{Result, Store};
use std::{
    env,
    io::{self, Read},
    path::Path,
};
const MAX_INPUT: u64 = 256 * 1024 * 1024;
fn bounded(reader: impl Read, max: u64) -> Result<Vec<u8>> {
    let mut bytes = Vec::new();
    let mut input = reader.take(max);
    input.read_to_end(&mut bytes)?;
    if input.limit() == 0 && input.into_inner().take(1).read(&mut [0u8])? != 0 {
        return Err("Request exceeds the OpenMarks input limit".into());
    }
    Ok(bytes)
}
fn framed(mut reader: impl Read, max: u64) -> Result<(Vec<u8>, Vec<u8>)> {
    let mut header = [0; 8];
    reader.read_exact(&mut header)?;
    let len = u64::from_be_bytes(header);
    if len > max {
        return Err("Library exceeds the OpenMarks input limit".into());
    }
    let mut doc = Vec::new();
    reader.by_ref().take(len).read_to_end(&mut doc)?;
    if doc.len() as u64 != len {
        return Err("Incomplete input".into());
    }
    Ok((doc, bounded(reader, max)?))
}
#[test]
fn framed_requests_check_both_parts() {
    let mut input = 3u64.to_be_bytes().to_vec();
    assert!(framed(input.as_slice(), 3).is_err());
    assert!(framed(u64::MAX.to_be_bytes().as_slice(), 3).is_err());
    input.extend(b"abcdef");
    assert_eq!(
        framed(input.as_slice(), 3).unwrap(),
        (b"abc".to_vec(), b"def".to_vec())
    );
    input.push(0);
    assert!(framed(input.as_slice(), 3).is_err());
}
#[test]
fn enforce_boundary() {
    assert_eq!(bounded(&b"abc"[..], 3).unwrap(), b"abc");
    assert!(bounded(&b"abcd"[..], 3).is_err());
    assert!(bounded(io::repeat(0), 1024).is_err());
}
fn run() -> Result<()> {
    let args: Vec<_> = env::args().collect();
    let usage = "Usage: openmarks init|resume|identity|inspect|apply|apply-delta|export|stage|restore DATABASE [< input.json] or openmarks publish|verify DATABASE FOLDER [device:inode] or openmarks read-copy|inspect-copy GENERATION";
    let op = args.get(1).ok_or(usage)?.as_str();
    let path = Path::new(args.get(2).ok_or(usage)?);
    if op == "memory" {
        let cmd = args.get(3).ok_or(usage)?.as_str();
        let (doc, msg) = framed(io::stdin().lock(), MAX_INPUT)?;
        let store = Store::memory()?;
        if !doc.is_empty() {
            store.stage_restore(std::str::from_utf8(&doc)?)?;
        }
        let msg = std::str::from_utf8(&msg)?;
        let (output, save) = match cmd {
            "trial" if doc.is_empty() => (store.trial(msg)?, false),
            "init" if doc.is_empty() && msg.is_empty() => (store.inspect()?, true),
            "identity" => (store.identity()?, false),
            "report" if !doc.is_empty() && msg.is_empty() => (store.archive_report()?, false),
            "inspect" | "resume" => (store.inspect()?, false),
            "stage" => (store.stage_restore(msg)?, false),
            "restore" => (store.restore(msg)?, true),
            "apply" => (store.apply(msg)?, true),
            "apply-delta" => (store.apply_delta(msg)?, true),
            "sync-files" => (store.sync_files(msg)?, false),
            "file" => (store.attachment(msg)?, false),
            _ => return Err("Invalid memory request".into()),
        };
        if save {
            let json = store.export()?;
            println!("{output}\n{json}");
        } else {
            println!("{output}");
        }
        return Ok(());
    }
    let mut input = String::new();
    if matches!(
        op,
        "apply" | "apply-delta" | "restore" | "stage" | "file" | "sync-files"
    ) {
        input = String::from_utf8(bounded(io::stdin().lock(), MAX_INPUT)?)?;
    }
    let output = match op {
        "init" => Store::create(path)?.inspect()?,
        "resume" => Store::resume(path)?,
        "identity" => Store::open(path, true)?.identity()?,
        "inspect" => Store::open(path, true)?.inspect()?,
        "apply" => Store::open(path, false)?.apply(&input)?,
        "apply-delta" => Store::open(path, false)?.apply_delta(&input)?,
        "inspect-copy" => Store::inspect_copy(path)?,
        "read-copy" => Store::read_copy(path)?,
        "sync-files" => Store::open(path, true)?.sync_files(&input)?,
        "file" => Store::open(path, true)?.attachment(&input)?,
        "export" => Store::open(path, true)?.export()?,
        "stage" => Store::open(path, false)?.stage_restore(&input)?,
        "restore" => Store::open(path, false)?.restore(&input)?,
        "publish" | "verify" => {
            let folder = Path::new(args.get(3).ok_or(usage)?);
            let db = Store::open(path, op == "verify")?;
            // Pin the selected folder for this single-purpose child process.
            // A new directory at the same path must not receive an automatic copy.
            #[cfg(not(unix))]
            if args.get(4).is_some() {
                return Err("This platform cannot verify a Unix folder identity.".into());
            }
            #[cfg(unix)]
            let folder = if let Some(expected) = args.get(4) {
                use std::os::unix::fs::MetadataExt;
                env::set_current_dir(folder)?;
                let here = Path::new(".");
                let meta = std::fs::metadata(here)?;
                if format!("{}:{}", meta.dev(), meta.ino()) != *expected {
                    return Err(
                        "The recovery folder changed. Reconnect it or choose it again.".into(),
                    );
                }
                here
            } else {
                folder
            };
            let dir = if op == "publish" {
                db.publish(folder)?
            } else {
                db.verify(folder)?
            };
            dir.display().to_string()
        }
        _ => return Err(usage.into()),
    };
    println!("{output}");
    Ok(())
}
fn main() {
    if let Err(err) = run() {
        eprintln!("{err}");
        std::process::exit(1)
    }
}
