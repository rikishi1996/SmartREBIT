"""Apply Windows-host cross-compilation fixes to the pinned Android dependencies."""

import argparse
from pathlib import Path


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("build_script", type=Path)
    parser.add_argument("openssl_source", type=Path)
    args = parser.parse_args()
    path = args.build_script
    content = path.read_text(encoding="utf-8")
    original = content
    for comment in ("    // system\n", '    let _platform_path = common_dir.join("platform");\n'):
        old = comment + "    #[cfg(windows)]\n    {"
        new = comment + '    if target_os == "windows" {'
        if new not in content:
            if content.count(old) != 1:
                raise ValueError(f"Unrecognized hwcodec build script: {path}")
            content = content.replace(old, new)
    if content != original:
        path.write_text(content, encoding="utf-8", newline="\n")

    path = args.openssl_source
    content = path.read_text(encoding="utf-8")
    original = content
    cc_original = '            configure.env("CC", cc_env);'
    # Accept a cache prepared before the direct NDK compiler was selected.
    cc_normalized = '            configure.env("CC", shell_path(&cc_env));'
    if cc_normalized in content:
        content = content.replace(cc_normalized, cc_original)
    for old, new in (
        (cc_original, '''            let openssl_cc = if host.contains("windows") && target.contains("android") {
                env::var_os("SMARTREBIT_OPENSSL_CC").unwrap_or(cc_env)
            } else {
                cc_env
            };
            configure.env("CC", shell_path(&openssl_cc));'''),
        ('            configure.env("AR", ar.get_program());',
         '            configure.env("AR", shell_path(ar.get_program()));'),
        ('            configure.env("RANLIB", args.join(OsStr::new(" ")));',
         '            configure.env("RANLIB", shell_path(&args.join(OsStr::new(" "))));'),
    ):
        if new not in content:
            if content.count(old) != 1:
                raise ValueError(f"Unrecognized OpenSSL build source: {path}")
            content = content.replace(old, new)
    if '            let shell_path = |tool: &OsStr| {' not in content:
        content = content.replace('            let openssl_cc = ', r'''            let shell_path = |tool: &OsStr| {
                if host.contains("windows") && target.contains("android") {
                    tool.to_string_lossy().replace('\\', "/").into()
                } else {
                    tool.to_os_string()
                }
            };
            let openssl_cc = ''', 1)
    if content != original:
        path.write_text(content, encoding="utf-8", newline="\n")
        print("openssl-src")
