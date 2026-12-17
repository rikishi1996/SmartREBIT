#requires -Version 7.4
param()
$ErrorActionPreference = 'Stop'
$cargoBin = Join-Path $env:CARGO_HOME 'bin'
$gen = Join-Path $cargoBin 'flutter_rust_bridge_codegen.exe'
$expand = Join-Path $cargoBin 'cargo-expand.exe'
if (-not (Test-Path -LiteralPath $expand)) {
    & rustup.exe component add rustfmt
    if ($LASTEXITCODE -ne 0) { throw 'Installazione di rustfmt non riuscita.' }
    & cargo.exe install cargo-expand --version 1.0.95 --locked
    if ($LASTEXITCODE -ne 0) { throw 'Installazione di cargo-expand non riuscita.' }
}
if (-not (Test-Path -LiteralPath $gen)) {
    & cargo.exe install flutter_rust_bridge_codegen --version 1.80.1 --features uuid --locked
    if ($LASTEXITCODE -ne 0) { throw 'Installazione del generatore FFI non riuscita.' }
}
$arguments = @('--rust-input','./src/flutter_ffi.rs','--dart-output','./flutter/lib/generated_bridge.dart',
    '--c-output','./flutter/macos/Runner/bridge_generated.h','--skip-add-mod-to-lib')
if ($env:LIBCLANG_PATH) {
    $llvmRoot = Split-Path -Parent $env:LIBCLANG_PATH
    $arguments += @('--llvm-path',$llvmRoot)
}
$previousLog = $env:RUST_LOG
try {
    $env:RUST_LOG = 'info'
    & $gen @arguments
    if ($LASTEXITCODE -ne 0) { throw "Generazione dell'interfaccia Flutter/Rust non riuscita." }
} finally {
    $env:RUST_LOG = $previousLog
}
foreach ($file in @('src/bridge_generated.rs','src/bridge_generated.io.rs','flutter/lib/generated_bridge.dart','flutter/lib/generated_bridge.freezed.dart')) {
    if (-not (Test-Path -LiteralPath $file)) { throw "File FFI mancante: $file" }
}
Copy-Item -LiteralPath 'flutter/macos/Runner/bridge_generated.h' -Destination 'flutter/ios/Runner/bridge_generated.h' -Force
