//! Package PNG representations without depending on a running IconServices session.
use std::{env, fs, io::Write, path::Path};

fn main() -> std::io::Result<()> {
    let paths: Vec<_> = env::args_os().collect();
    let root = Path::new(&paths[1]);
    let mut family = Vec::new();
    for (pt, code, retina) in [
        (16u32, "icp4", "ic11"),
        (32, "icp5", "ic12"),
        (128, "ic07", "ic13"),
        (256, "ic08", "ic14"),
        (512, "ic09", "ic10"),
    ] {
        for (tag, suffix, size) in [(code, "", pt), (retina, "@2x", pt * 2)] {
            let png = fs::read(root.join(format!("icon_{pt}x{pt}{suffix}.png")))?;
            assert_eq!(&png[..8], b"\x89PNG\r\n\x1a\n");
            assert_eq!(png[16..20], size.to_be_bytes());
            assert_eq!(png[20..24], size.to_be_bytes());
            assert_eq!(png[25], 6, "expected RGBA artwork");
            family.extend(tag.as_bytes());
            family.extend(u32::try_from(png.len() + 8).unwrap().to_be_bytes());
            family.extend(png);
        }
    }
    let mut out = fs::File::create(&paths[2])?;
    out.write_all(b"icns")?;
    out.write_all(&u32::try_from(family.len() + 8).unwrap().to_be_bytes())?;
    out.write_all(&family)
}
