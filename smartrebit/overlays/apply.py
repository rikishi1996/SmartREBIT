"""Apply the Smart REBIT product overlay to a pinned RustDesk checkout."""

import argparse
import re
import shutil
from pathlib import Path


ROOT = Path(__file__).resolve().parents[1]


class Overlay:
    def __init__(self, source: Path):
        self.source = source

    def replace(self, name: str, original: str, replacement: str, count: int = 1, previous: str | None = None):
        path = self.source / name
        text = path.read_text(encoding="utf-8")
        if text.count(replacement) == count:
            return
        if previous is not None and text.count(previous) == count:
            original = previous
        if text.count(original) != count:
            raise RuntimeError(f"Upstream changed: {name}, expected {count} match(es) for {original!r}")
        path.write_text(text.replace(original, replacement), encoding="utf-8", newline="\n")

    def start_of(self, name: str, signature: str, statement: str, previous: str | None = None):
        prefix = signature + " {\n"
        self.replace(name, prefix, prefix + statement + "\n",
                     previous=prefix + previous + "\n" if previous is not None else None)

    def configure(self):
        shutil.copyfile(ROOT / "overlays/src/smartrebit.rs", self.source / "src/smartrebit.rs")
        shutil.copyfile(ROOT / "overlays/src/smartrebit_config.rs", self.source / "src/smartrebit_config.rs")
        desktop_module = '#[cfg(windows)]\nmod smartrebit;\n/// cbindgen:ignore\npub mod common;\n'
        native_modules = '#[cfg(any(windows, target_os = "android"))]\nmod smartrebit_config;\n'
        previous = native_modules + desktop_module
        self.replace("src/lib.rs", "/// cbindgen:ignore\npub mod common;\n",
                     native_modules + desktop_module.replace('#[cfg(windows)]',
                         '#[cfg(any(windows, target_os = "android"))]'), previous=previous)
        for signature, body in (
            ("pub fn load_custom_client()", "        crate::smartrebit::initialize();\n        return;"),
            ("pub async fn get_rendezvous_server(ms_timeout: u64) -> (String, Vec<String>, bool)",
             "        return (crate::smartrebit::ID_SERVER.to_owned(), Vec::new(), true);"),
            ("pub fn get_custom_rendezvous_server(custom: String) -> String",
             "        return crate::smartrebit::ID_SERVER.to_owned();"),
            ("pub async fn get_key(sync: bool) -> String",
             "        return crate::smartrebit::SERVER_KEY.to_owned();"),
        ):
            condition = '    if option_env!("SMARTREBIT_EDITION").is_some() {\n'
            previous = "    #[cfg(windows)]\n" + condition + body + "\n    }"
            statement = '    #[cfg(any(windows, target_os = "android"))]\n' + condition + (
                body.replace("crate::smartrebit::", "crate::smartrebit_config::")
            ) + "\n    }"
            self.start_of("src/common.rs", signature, statement, previous=previous)
        self.start_of("src/common.rs", "pub fn get_api_server(api: String, custom: String) -> String", '''    if option_env!("SMARTREBIT_EDITION").is_some() {
        return String::new();
    }''')
        self.start_of("src/common.rs", "pub fn read_custom_client(config: &str)", '''    #[cfg(target_os = "android")]
    if option_env!("SMARTREBIT_EDITION").is_some() {
        crate::smartrebit_config::initialize();
        return;
    }''')
        self.replace("src/flutter_ffi.rs", '        log::debug!("startServer from jvm");', '''        log::debug!("startServer from jvm");
        if option_env!("SMARTREBIT_EDITION").is_some() {
            crate::smartrebit_config::initialize();
        }''')
        self.start_of("libs/hbb_common/src/config.rs", "    pub fn get_rendezvous_server() -> String", '''        if let Some(server) = option_env!("SMARTREBIT_ID_SERVER") {
            return server.to_owned();
        }''')
        self.start_of("libs/hbb_common/src/config.rs", "    pub fn get_rendezvous_servers() -> Vec<String>", '''        if let Some(server) = option_env!("SMARTREBIT_ID_SERVER") {
            return vec![server.to_owned()];
        }''')
        config = "libs/hbb_common/src/config.rs"
        self.replace(config, 'directories_next::ProjectDirs::from("", &org, &APP_NAME.read().unwrap())',
                     'directories_next::ProjectDirs::from("", &org, &profile_name())')
        self.replace(config, '''                *APP_NAME.read().unwrap(),
                postfix''',
                     '''                profile_name(),
                postfix''')
        self.replace(config, "pub const RENDEZVOUS_SERVERS:", '''fn profile_name() -> String {
    let name = APP_NAME.read().unwrap().clone();
    if option_env!("SMARTREBIT_EDITION") == Some("quick") {
        return format!("{name} Quick Support");
    }
    name
}

pub const RENDEZVOUS_SERVERS:''')
        self.replace("src/client.rs", '''        // to-do: remember the port for each peer, so that we can retry easier''', '''        if option_env!("SMARTREBIT_EDITION").is_some() && peer.contains('@') {
            bail!("This edition uses the Smart REBIT server");
        }
        // to-do: remember the port for each peer, so that we can retry easier''')
        self.start_of("src/platform/windows.rs", "pub fn is_installed() -> bool", '''    if crate::smartrebit::quick() {
        return false;
    }''')
        self.start_of("src/platform/windows.rs", "pub fn install_me(options: &str, path: String, silent: bool, debug: bool) -> ResultType<()>", '''    if crate::smartrebit::quick() {
        bail!("Quick Support is portable");
    }
    crate::smartrebit::backup_profile()?;''')
        self.start_of("src/platform/windows.rs", "pub fn update_me(debug: bool) -> ResultType<()>",
                      "    crate::smartrebit::backup_profile()?;")
        self.windows_installer()
        self.replace("libs/portable/src/main.rs", 'let click_setup = args.is_empty() && arg_exe.to_lowercase().ends_with("install.exe");',
                     '''let name = arg_exe.to_lowercase();
    let click_setup = args.is_empty() && (name.ends_with("install.exe") || name.ends_with("-setup.exe"));''')
        self.replace("libs/portable/src/main.rs", 'const APP_PREFIX: &str = "rustdesk";',
                     'const APP_PREFIX: &str = env!("SMARTREBIT_PACKER_DIR");')
        self.replace("libs/portable/generate.py", 'help="compression level, default is 11, highest", default=11)',
                     'help="compression level, default is 7", default=7)')

    def windows_installer(self):
        windows = "src/platform/windows.rs"
        self.replace(
            "src/platform/windows/installer_handoff.rs",
            "    validate_install_app_name(&crate::get_app_name())?;",
            """    let display_name = crate::get_app_name();
    // The fixed Smart REBIT label uses quoted batch operands; its Windows protocol
    // identifier has no space. All other names still go through the upstream validator.
    validate_install_app_name(crate::smartrebit::windows_install_id(&display_name))?;""",
        )
        previous_uri = '''pub(crate) fn get_uri_scheme() -> String {
    let name = get_app_name();
    #[cfg(windows)]
    let name = crate::smartrebit::windows_install_id(&name);
    name.to_lowercase()
}

#[inline]
pub fn get_uri_prefix() -> String {
    format!("{}://", get_uri_scheme())
}'''
        self.replace(
            "src/common.rs",
            '''#[inline]
pub fn get_uri_prefix() -> String {
    format!("{}://", get_app_name().to_lowercase())
}''',
            previous_uri.replace('#[cfg(windows)]', '#[cfg(any(windows, target_os = "android"))]')
            .replace("crate::smartrebit::windows_install_id", "crate::smartrebit_config::uri_name"),
            previous=previous_uri,
        )
        self.replace(windows, "    // Resolve the saved choice before the reinstall script deletes its registry key.",
                     """    let uri_scheme = crate::common::get_uri_scheme();
    // Resolve the saved choice before the reinstall script deletes its registry key.""")
        self.replace(
            windows,
            "    let ext = app_name.to_lowercase();\n    let filter = if kill_self {",
            "    let ext = app_name.to_lowercase();\n    let uri_scheme = crate::common::get_uri_scheme();\n    let filter = if kill_self {",
        )
        self.replace(
            windows,
            """    let subkey = get_subkey(IS1, false);
    if !get_reg_of(&subkey, "InstallLocation").is_empty() {
        return subkey;
    }
    let subkey = get_subkey(IS1, true);
    if !get_reg_of(&subkey, "InstallLocation").is_empty() {
        return subkey;
    }""",
            """    for wow in [false, true] {
        let subkey = get_subkey(IS1, wow);
        if !get_reg_of(&subkey, "InstallLocation").is_empty()
            && (crate::is_rustdesk()
                || get_reg_of(&subkey, "DisplayName").eq_ignore_ascii_case(&app_name))
        {
            return subkey;
        }
    }""",
        )
        self.replace(windows, r"HKEY_CLASSES_ROOT\\{ext}", r"HKEY_CLASSES_ROOT\\{uri_scheme}", count=7)
        self.replace(windows, r'''format!("sc stop {app_name}\r\nsc delete {app_name}")''',
                     r'''format!("sc stop \"{app_name}\"\r\nsc delete \"{app_name}\"")''')
        self.replace(windows, r'"reg add {} /f /v DisplayIcon /t REG_SZ /d \"{}\""',
                     r'"reg add \"{}\" /f /v DisplayIcon /t REG_SZ /d \"{}\""')
        self.replace(windows, r'"reg add {} /f /v share_rdp /t REG_SZ /d \"{}\""',
                     r'"reg add \"{}\" /f /v share_rdp /t REG_SZ /d \"{}\""')
        self.replace(windows, '''        allow_err!(std::process::Command::new("cmd")
            .args(&["/c", "timeout", "/t", "2", "&", &format!("{exe}")])
            .creation_flags(winapi::um::winbase::CREATE_NO_WINDOW)
            .spawn());''', '''        std::thread::sleep(std::time::Duration::from_secs(2));
        allow_err!(std::process::Command::new(&exe).spawn());''')
        self.replace(
            "src/platform/windows/installer_shell.rs",
            "pub(super) const BATCH_SHORTCUT_COPY_FAILURE_EXIT_CODE: u32 = 0x5253_0008;",
            """pub(super) const BATCH_SHORTCUT_COPY_FAILURE_EXIT_CODE: u32 = 0x5253_0008;
pub(super) const BATCH_PAYLOAD_COPY_FAILURE_EXIT_CODE: u32 = 0x5253_000D;
pub(super) const BATCH_INSTALLED_EXE_MISSING_EXIT_CODE: u32 = 0x5253_000E;""",
        )
        self.replace(
            "src/platform/windows/installer_handoff.rs",
            """        trusted_install_environment, BATCH_SHORTCUT_COPY_FAILURE_EXIT_CODE, CMD_RELATIVE_PATH,""",
            """        trusted_install_environment, BATCH_INSTALLED_EXE_MISSING_EXIT_CODE,
        BATCH_PAYLOAD_COPY_FAILURE_EXIT_CODE, BATCH_SHORTCUT_COPY_FAILURE_EXIT_CODE, CMD_RELATIVE_PATH,""",
        )
        self.replace(
            "src/platform/windows/installer_handoff.rs",
            '        BATCH_SHORTCUT_COPY_FAILURE_EXIT_CODE => "failed to copy a prepared shortcut",',
            '''        BATCH_SHORTCUT_COPY_FAILURE_EXIT_CODE => "failed to copy a prepared shortcut",
        BATCH_PAYLOAD_COPY_FAILURE_EXIT_CODE => "failed to copy the application files",
        BATCH_INSTALLED_EXE_MISSING_EXIT_CODE => "failed to place the installed application executable",''',
        )
        self.replace(
            windows,
            "    staged_tray_shortcut_commands, validate_install_value,\n};",
            """    staged_tray_shortcut_commands, validate_install_value,
    BATCH_INSTALLED_EXE_MISSING_EXIT_CODE, BATCH_PAYLOAD_COPY_FAILURE_EXIT_CODE,
};""",
        )
        self.replace(windows, r'"XCOPY \"{}\" \"{}\" /Y /E /H /C /I /K /R /Z",',
                     r'"XCOPY \"{}\" \"{}\" /Y /E /H /I /K /R /Z",')
        self.replace(
            windows,
            r'''    let main_exe = copy_raw_cmd(src_exe, exe, path)?;
    Ok(format!(
        "
        {main_exe}
        copy /Y''',
            r'''    let main_exe = copy_raw_cmd(src_exe, exe, path)?;
    let rename_exe = rename_exe_cmd(src_exe, path)?;
    Ok(format!(
        "
        {main_exe}
        if errorlevel 1 exit /b {BATCH_PAYLOAD_COPY_FAILURE_EXIT_CODE}
        {rename_exe}
        if not exist \"{exe}\" exit /b {BATCH_INSTALLED_EXE_MISSING_EXIT_CODE}
        copy /Y''',
        )
        self.replace(windows, '    if src_exe_filename == format!("{app_name}.exe") {',
                     '    if src_exe_filename.eq_ignore_ascii_case(&format!("{app_name}.exe")) {')
        self.replace(
            windows,
            r'move /Y \"{path}\\{src_exe_filename}\" \"{path}\\{app_name}.exe\"',
            r'move /Y \"{path}\\{src_exe_filename}\" \"{path}\\{app_name}.exe\" || exit /b {BATCH_INSTALLED_EXE_MISSING_EXIT_CODE}',
        )
        self.replace(windows, "{reg_cmd}\n{copy_exe}\n{rename_exe}\n{remove_meta_toml}",
                     "{copy_exe}\n{reg_cmd}\n{remove_meta_toml}")
        self.replace(
            windows,
            """        copy_exe = copy_exe_cmd(&src_exe, &exe, &path)?,
        rename_exe = rename_exe_cmd(&src_exe, &path)?,
        remove_meta_toml""",
            """        copy_exe = copy_exe_cmd(&src_exe, &exe, &path)?,
        remove_meta_toml""",
        )
        self.replace(windows, 'format!("sc start {}", &app_name)', r'format!("sc start \"{app_name}\"")')
        self.replace(windows, '        version = crate::VERSION.replace("-", "."),',
                     '        version = env!("SMARTREBIT_VERSION"),')
        self.replace(windows, '    let version = crate::VERSION.replace("-", ".");',
                     '    let version = env!("SMARTREBIT_VERSION").to_owned();')

        service = self.source / windows
        text = service.read_text(encoding="utf-8")
        text = re.sub(r"(?m)^(sc (?:create|delete|start|stop) )\{app_name\}", r'\1\"{app_name}\"', text)
        text = text.replace("taskkill /F /IM {app_name}.exe", r'taskkill /F /IM \"{app_name}.exe\"')
        registry_key = re.compile(
            r"(reg (?:add|delete) )(\{(?:subkey|reg_msi_key)\}|"
            r"HKEY_CLASSES_ROOT\\\\\.?\{(?:ext|uri_scheme)\}(?:\\{2}\w+)*)(?= /f\b)"
        )
        text = registry_key.sub(lambda match: rf'{match[1]}\"{match[2]}\"', text)
        # Respect the machine's existing software secure-attention policy.
        install_sas_write = (
            r"    reg add HKEY_LOCAL_MACHINE\\Software\\Microsoft\\Windows\\CurrentVersion\\Policies\\System"
            " /f /v SoftwareSASGeneration /t REG_DWORD /d 1\n"
        )
        text = text.replace(install_sas_write, "")
        sas_start = text.index('        log::info!("SAS received");') + len('        log::info!("SAS received");')
        sas_end = text.index("\n    }\n}\n", sas_start)
        text = text[:sas_start] + "\n        SendSAS(FALSE);" + text[sas_end:]
        service.write_text(text, encoding="utf-8", newline="\n")

    def updater(self):
        windows_update = '''    #[cfg(windows)]
    {
        if key == "smartrebit-version" {
            return env!("SMARTREBIT_VERSION").to_owned();
        }
        if matches!(key.as_str(), "smartrebit-check-update" | "smartrebit-install-update") {
            return crate::smartrebit::updater(&key);
        }
        if key.starts_with("verified-download-url-") {
            return "error:Usa il canale Smart REBIT".to_owned();
        }
    }'''
        self.start_of("src/flutter_ffi.rs", "pub fn main_get_common(key: String) -> String", windows_update + '''
    #[cfg(target_os = "android")]
    if matches!(key.as_str(), "smartrebit-version" | "smartrebit-source-url" | "smartrebit-check-update") ||
        key.starts_with("smartrebit-download-update:") {
        return crate::smartrebit::android_update(&key);
    }''', previous=windows_update)
        sync_previous = '''    if key.starts_with("verified-download-url-") ||
        matches!(key.as_str(), "smartrebit-check-update" | "smartrebit-install-update") {
        return SyncReturn("error:unsupported".to_owned());'''
        self.replace("src/flutter_ffi.rs", '    if key.starts_with("verified-download-url-") {\n        return SyncReturn("error:unsupported".to_owned());',
                     sync_previous.replace(' ||\n', ' ||\n        key.starts_with("smartrebit-download-update:") ||\n', 1),
                     previous=sync_previous)
        self.start_of("src/flutter_ffi.rs", "pub fn main_set_common(_key: String, _value: String)", '''    #[cfg(windows)]
    if matches!(_key.as_str(), "download-new-version" | "update-me") {
        return;
    }''')
        self.start_of("src/updater.rs", "pub fn start_auto_update()", '''    if option_env!("SMARTREBIT_EDITION").is_some() {
        return;
    }''')
        self.start_of("src/updater.rs", "pub fn manually_check_update() -> ResultType<()>", '''    if option_env!("SMARTREBIT_EDITION").is_some() {
        return Ok(());
    }''')
        check_previous = '''  if (isWindows && bind.isCustomClient()) {
    if (bind.mainIsInstalled()) {
      Future<void> checkSmartRebitUpdate() async {
        final version = await bind.mainGetCommon(key: 'smartrebit-check-update');
        stateGlobal.updateUrl.value = version.startsWith('error:') ? '' : version;
      }
      Timer(const Duration(seconds: 2), checkSmartRebitUpdate);
      Timer.periodic(const Duration(minutes: 30), (_) => checkSmartRebitUpdate());
    }
    return;
  }'''
        self.start_of("flutter/lib/common.dart", "void checkUpdate()",
                      check_previous.replace('isWindows &&', '(isWindows || isAndroid) &&', 1)
                          .replace('if (bind.mainIsInstalled())', 'if (isAndroid || bind.mainIsInstalled())', 1),
                      previous=check_previous)
        home_page = "flutter/lib/desktop/pages/desktop_home_page.dart"
        card_widget = "smartrebit_update_card.dart"
        shutil.copyfile(ROOT / "overlays/src" / card_widget,
                        self.source / "flutter/lib/desktop/widgets" / card_widget)
        self.replace(home_page, "import '../widgets/button.dart';",
                     "import '../widgets/button.dart';\nimport '../widgets/smartrebit_update_card.dart';")
        self.replace(home_page, '''      FutureBuilder<Widget>(
        future: Future.value(
            Obx(() => buildHelpCards(stateGlobal.updateUrl.value))),
        builder: (_, data) {
          if (data.hasData) {
            if (isIncomingOnly) {
              if (isInHomePage()) {
                Future.delayed(Duration(milliseconds: 300), () {
                  _updateWindowSize();
                });
              }
            }
            return data.data!;
          } else {
            return const Offstage();
          }
        },
      ),''', '''      Obx(() {
        final cards = buildHelpCards(stateGlobal.updateUrl.value);
        if (isIncomingOnly) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted && isInHomePage()) _updateWindowSize();
          });
        }
        return cards;
      }),''')
        self.replace(home_page, '''        child: Stack(
          children: [
            Column(
              children: [
                SingleChildScrollView(
                  controller: _leftPaneScrollController,
                  child: Column(
                    key: _childKey,
                    children: children,
                  ),
                ),
                Expanded(child: Container())
              ],
            ),''', '''        child: Stack(
          fit: StackFit.expand,
          children: [
            SingleChildScrollView(
              controller: _leftPaneScrollController,
              child: Column(key: _childKey, children: children),
            ),''')
        old_card = '''    if (isWindows && bind.isCustomClient() && bind.mainIsInstalled() &&
        updateUrl.isNotEmpty && !isCardClosed) {
      return buildInstallCard(
        'Status',
        'Smart REBIT $updateUrl è disponibile.',
        'Update',
        () async {
          final dialog = gFFI.dialogManager;
          unawaited(dialog.show<void>((setState, close, context) =>
              const CustomAlertDialog(
                title: Text('Aggiornamento Smart REBIT'),
                content: LinearProgressIndicator(),
                actions: [],
              ), tag: 'smartrebit-updating'));
          String result;
          try {
            result = await bind.mainGetCommon(key: 'smartrebit-install-update');
          } catch (error) {
            result = 'error:$error';
          }
          dialog.dismissAll();
          if (result != 'ok') {
            msgBox(gFFI.sessionId, 'custom-nocancel-nook-hasclose',
                'Error', result.startsWith('error:') ? result.substring(6) :
                'Aggiornamento non disponibile.', '', dialog);
          }
        },
        closeButton: true,
      );
    }'''
        card = old_card.replace('''      return buildInstallCard(
        'Status',
        'Smart REBIT $updateUrl è disponibile.',
        'Update',
        () async {''', '''      return SmartRebitUpdateCard(
        version: updateUrl,
        onDismiss: () => setState(() => isCardClosed = true),
        onUpdate: () async {''').replace('''        },
        closeButton: true,
      );''', '''        },
      );''').replace('dialog.dismissAll();', "dialog.dismissByTag('smartrebit-updating');")
        self.start_of(home_page, "  Widget buildHelpCards(String updateUrl)", card, previous=old_card)
        settings = "flutter/lib/desktop/pages/desktop_setting_page.dart"
        self.replace(settings, "    final showAutoUpdate = (isWindows && bind.mainIsInstalled()) ||",
                     "    final showAutoUpdate = (isWindows && bind.mainIsInstalled() && !bind.isCustomClient()) ||")
        self.replace(settings, "_Card(title: translate('About RustDesk'), children: [",
                     "_Card(title: 'Smart REBIT', children: [")
        self.replace(settings, "      final version = await bind.mainGetVersion();", """      final version = isWindows && bind.isCustomClient()
          ? await bind.mainGetCommon(key: 'smartrebit-version')
          : await bind.mainGetVersion();""")
        self.replace(settings, "launchUrlString('https://rustdesk.com');",
                     "launchUrlString('https://www.smartrebit.it');")
        self.replace(settings, '''              Container(
                decoration: const BoxDecoration(color: Color(0xFF2c8cff)),''',
                     '''              if (isWindows && bind.isCustomClient())
                InkWell(
                  onTap: () {
                    final version = bind.mainGetCommonSync(key: 'smartrebit-version');
                    launchUrlString('https://91.99.8.1/releases/$version/SmartREBIT-Sorgenti.zip');
                  },
                  child: Text('Codice sorgente Smart REBIT (AGPL-3.0)', style: linkStyle)
                      .marginSymmetric(vertical: 4.0)),
              Container(
                decoration: const BoxDecoration(color: Color(0xFF2c8cff)),''')

    def android(self):
        self.replace("build.rs", '''    #[cfg(all(windows, feature = "inline"))]
    build_manifest();
    #[cfg(windows)]
    build_windows();
    let target_os = std::env::var("CARGO_CFG_TARGET_OS").unwrap();''', '''    let target_os = std::env::var("CARGO_CFG_TARGET_OS").unwrap();
    if target_os == "windows" {
        #[cfg(all(windows, feature = "inline"))]
        build_manifest();
        #[cfg(windows)]
        build_windows();
    }''')
        app = "flutter/android/app"
        manifest = f"{app}/src/main/AndroidManifest.xml"
        resources = self.source / f"{app}/src/main/res"
        self.replace(f"{app}/build.gradle", 'applicationId "com.carriez.flutter_hbb"',
                     'applicationId "it.smartrebit.app"')
        self.replace(f"{app}/build.gradle", "    signingConfigs {\n", '''    packaging {
        jniLibs {
            useLegacyPackaging = false
        }
    }

    signingConfigs {
''')
        self.replace(f"{app}/build.gradle", "            signingConfig signingConfigs.release",
                     "            if (keystorePropertiesFile.exists()) signingConfig signingConfigs.release")
        self.replace("flutter/android/gradle.properties", "org.gradle.jvmargs=-Xmx1024M",
                     "org.gradle.jvmargs=-Xmx3072M")
        for old, new in (
            ('android:label="RustDesk"', 'android:label="@string/app_name"'),
            ('android:roundIcon="@mipmap/ic_launcher"', 'android:roundIcon="@mipmap/ic_launcher_round"'),
            ('android:label="RustDesk Input"', 'android:label="@string/input_service_name"'),
            ('android:scheme="rustdesk"', 'android:scheme="smartrebit"'),
            ('android:name="com.carriez.flutter_hbb.DEBUG_BOOT_COMPLETED"',
             'android:name="it.smartrebit.app.DEBUG_BOOT_COMPLETED"'),
        ):
            self.replace(manifest, old, new)
        strings = f"{app}/src/main/res/values/strings.xml"
        self.replace(strings, '<string name="app_name">RustDesk</string>',
                     '<string name="app_name">Smart REBIT</string>\n'
                     '    <string name="input_service_name">Smart REBIT Input</string>')
        self.replace(strings, 'when RustDesk screen sharing', 'when Smart REBIT screen sharing')
        self.replace(strings, 'Keeps the RustDesk remote desktop host', 'Keeps the Smart REBIT remote desktop host')
        self.replace(f"{app}/src/main/res/values/ic_launcher_background.xml", "#ffffff", "#091f40")
        kotlin = f"{app}/src/main/kotlin/com/carriez/flutter_hbb"
        self.replace(f"{kotlin}/BootReceiver.kt", '"com.carriez.flutter_hbb.DEBUG_BOOT_COMPLETED"',
                     '"it.smartrebit.app.DEBUG_BOOT_COMPLETED"')
        self.replace(f"{kotlin}/BootReceiver.kt", '"RustDesk is Open"', '"Smart REBIT is Open"')
        self.replace(f"{kotlin}/MainService.kt", 'const val DEFAULT_NOTIFY_TITLE = "RustDesk"',
                     'const val DEFAULT_NOTIFY_TITLE = "Smart REBIT"')
        self.replace(f"{kotlin}/MainService.kt", '"RustDesk Service"', '"Smart REBIT Service"')
        self.replace(f"{kotlin}/MainService.kt", '"RustDesk Service Channel"', '"Smart REBIT Service Channel"')
        for name in ("ic_launcher", "ic_launcher_round"):
            self.replace(f"{app}/src/main/res/mipmap-anydpi-v26/{name}.xml",
                         '<monochrome android:drawable="@mipmap/ic_launcher_foreground"/>',
                         '<monochrome android:drawable="@mipmap/ic_launcher_monochrome"/>')
        for graphic in (ROOT / "branding/generated/android").glob("mipmap-*/*.png"):
            shutil.copyfile(graphic, resources / graphic.parent.name / graphic.name)
        home = "flutter/lib/mobile/pages/home_page.dart"
        self.replace(home, "            title: appTitle(),",
                     """            leading: isAndroid && bind.isCustomClient()
                ? Center(child: loadIcon(24))
                : null,
            title: appTitle(),""")
        self.replace(home, "            centerTitle: true,",
                     "            centerTitle: !isAndroid || !bind.isCustomClient(),")
        self.replace(home, "    return Text(bind.mainGetAppNameSync());",
                     """    final name = Text(bind.mainGetAppNameSync());
    if (!isAndroid || !bind.isCustomClient()) return name;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [name, loadPowered(context)],
    );""")
        settings = "flutter/lib/mobile/pages/settings_page.dart"
        self.replace(settings, "const url = 'https://rustdesk.com/';",
                     "const url = 'https://www.smartrebit.it/';", count=2)
        self.replace(settings, "Text('rustdesk.com',", "Text('smartrebit.it',", count=2)
        self.replace("vcpkg.json", '"platform": "windows & arm64"',
                     '"platform": "(windows & arm64) | android"')
        self.android_updater(app, manifest, kotlin, settings)

        # AOM's upstream assembler fallback assumes a Unix host.
        self.replace(
            "res/vcpkg/aom/portfile.cmake",
            'if(VCPKG_TARGET_ARCHITECTURE STREQUAL "arm" AND VCPKG_TARGET_IS_LINUX)',
            '''if(VCPKG_HOST_IS_WINDOWS AND VCPKG_TARGET_IS_ANDROID AND VCPKG_TARGET_ARCHITECTURE MATCHES "^arm")
    file(TO_CMAKE_PATH "$ENV{ANDROID_NDK_HOME}/toolchains/llvm/prebuilt/windows-x86_64/bin/clang.exe" aom_assembler)
    list(APPEND aom_target_cpu "-DCMAKE_ASM_COMPILER=${aom_assembler}")
endif()

if(VCPKG_TARGET_ARCHITECTURE STREQUAL "arm" AND VCPKG_TARGET_IS_LINUX)''',
        )

    def android_updater(self, app, manifest, kotlin, settings):
        for source, target in (
            ("SmartRebitUpdates.kt", f"{kotlin}/SmartRebitUpdates.kt"),
            ("smartrebit_update_paths.xml", f"{app}/src/main/res/xml/smartrebit_update_paths.xml"),
            ("smartrebit_android_update.dart", "flutter/lib/mobile/widgets/smartrebit_android_update.dart"),
        ):
            shutil.copyfile(ROOT / "overlays/src" / source, self.source / target)
        self.replace(manifest, '    <uses-permission android:name="android.permission.INTERNET" />',
                     '''    <uses-permission android:name="android.permission.INTERNET" />
    <uses-permission android:name="android.permission.REQUEST_INSTALL_PACKAGES" />''')
        self.replace(manifest, '    <queries>\n', '''    <queries>
        <intent>
            <action android:name="android.intent.action.VIEW" />
            <data android:mimeType="application/vnd.android.package-archive" />
        </intent>
''')
        self.replace(manifest, '        <receiver\n            android:name=".BootReceiver"',
                     '''        <provider
            android:name=".SmartRebitUpdateFileProvider"
            android:authorities="${applicationId}.updates"
            android:exported="false"
            android:grantUriPermissions="true">
            <meta-data
                android:name="android.support.FILE_PROVIDER_PATHS"
                android:resource="@xml/smartrebit_update_paths" />
        </provider>

        <receiver
            android:name=".BootReceiver"''', previous='''        <provider
            android:name="androidx.core.content.FileProvider"
            android:authorities="${applicationId}.updates"
            android:exported="false"
            android:grantUriPermissions="true">
            <meta-data
                android:name="android.support.FILE_PROVIDER_PATHS"
                android:resource="@xml/smartrebit_update_paths" />
        </provider>

        <receiver
            android:name=".BootReceiver"''')
        self.replace(f"{kotlin}/MainActivity.kt", '            when (call.method) {\n',
                     '''            when (call.method) {
                "smartrebit_authorize_update" -> {
                    result.success(SmartRebitUpdates.prepare(this))
                }
                "smartrebit_install_update" -> SmartRebitUpdates.install(this, result)
''')
        self.replace("src/flutter.rs", '    #[inline]\n    pub fn get_session_count(peer_id:',
                     '''    #[cfg(target_os = "android")]
    pub(crate) fn has_active_session() -> bool {
        !SESSIONS.read().unwrap().is_empty()
    }

    #[inline]
    pub fn get_session_count(peer_id:''')
        connection = "flutter/lib/mobile/pages/connection_page.dart"
        for target in (connection, settings):
            self.replace(target, "import '../../common.dart';", '''import '../../common.dart';
import '../widgets/smartrebit_android_update.dart';''')
        self.replace(connection, '''          if (!bind.isCustomClient() && !isIOS)
            Obx(() => _buildUpdateUI(stateGlobal.updateUrl.value)),''',
                     '''          if (!bind.isCustomClient() && !isIOS)
            Obx(() => _buildUpdateUI(stateGlobal.updateUrl.value)),
          if (isAndroid && bind.isCustomClient())
            Obx(() {
              final version = stateGlobal.updateUrl.value;
              if (version.isEmpty) return const SizedBox.shrink();
              return ListTile(
                leading: const Icon(Icons.system_update),
                title: Text('Smart REBIT $version disponibile'),
                onTap: () => showSmartRebitAndroidUpdate(context),
              );
            }),''')
        about = '          title: Text(translate("About")),\n          tiles: ['
        prior_about = about + '''
            if (isAndroid && bind.isCustomClient())
              SettingsTile(
                title: const Text('RustDesk (AGPL-3.0)'),
                leading: const Icon(Icons.code),
              ),'''
        self.replace(settings, about, about + '''
            if (isAndroid && bind.isCustomClient()) ...[
              SettingsTile(
                title: const Text('Controlla aggiornamenti'),
                leading: const Icon(Icons.system_update),
                onPressed: showSmartRebitAndroidUpdate,
              ),
              SettingsTile(
                title: const Text('Codice sorgente Smart REBIT (AGPL-3.0)'),
                leading: const Icon(Icons.code),
                onPressed: (_) async {
                  final url = await bind.mainGetCommon(key: 'smartrebit-source-url');
                  if (url.isNotEmpty) await launchUrlString(url);
                },
              ),
            ],''', previous=prior_about)

    def graphics(self):
        windows_cmake = self.source / "flutter/windows/CMakeLists.txt"
        cmake = windows_cmake.read_text(encoding="utf-8")
        window_helper = '''# Stock RustDesk window helper, built from its pinned source.
if(EXISTS "${CMAKE_CURRENT_SOURCE_DIR}/../../res/WindowInjection.dll")
  install(FILES "${CMAKE_CURRENT_SOURCE_DIR}/../../res/WindowInjection.dll"
    DESTINATION "${CMAKE_INSTALL_PREFIX}" COMPONENT Runtime)
endif()
'''
        if window_helper not in cmake:
            windows_cmake.write_text(cmake + "\n" + window_helper, encoding="utf-8", newline="\n")
        generated = ROOT / "branding/generated"
        icons = {
            "flutter/windows/runner/resources/app_icon.ico": "SmartREBIT.ico",
            "res/icon.ico": "SmartREBIT.ico",
            "res/tray-icon.ico": "SmartREBIT.ico",
            "res/icon.png": "SmartREBIT-256.png",
            "flutter/assets/icon.png": "SmartREBIT-24.png",
            "flutter/assets/logo_dark.png": "logo_dark.png",
            "flutter/assets/logo_light.png": "logo_light.png",
            "flutter/assets/logo.png": "logo_dark.png",
        }
        for path, graphic in icons.items():
            shutil.copyfile(generated / graphic, self.source / path)
        for old, new in (('"CompanyName", "Purslane Tech Pte. Ltd."', '"CompanyName", "Smart REBIT"'),
                         ("RustDesk Remote Desktop", "Smart REBIT Teleassistenza"),
                         ('"ProductName", "RustDesk"', '"ProductName", "Smart REBIT"')):
            self.replace("flutter/windows/runner/Runner.rc", old, new)
        self.replace(
            "flutter/windows/runner/CMakeLists.txt",
            "# Add preprocessor definitions for the build version.\n",
            """# Use the Smart REBIT release number in the installed executable's Windows properties.
if(DEFINED ENV{SMARTREBIT_VERSION})
  set(FLUTTER_VERSION "$ENV{SMARTREBIT_VERSION}")
  string(REPLACE "." ";" SMARTREBIT_VERSION_PARTS "${FLUTTER_VERSION}")
  list(GET SMARTREBIT_VERSION_PARTS 0 FLUTTER_VERSION_MAJOR)
  list(GET SMARTREBIT_VERSION_PARTS 1 FLUTTER_VERSION_MINOR)
  list(GET SMARTREBIT_VERSION_PARTS 2 FLUTTER_VERSION_PATCH)
  list(GET SMARTREBIT_VERSION_PARTS 3 FLUTTER_VERSION_BUILD)
endif()

# Add preprocessor definitions for the build version.
""",
        )
        self.replace("flutter/windows/runner/main.cpp", 'std::wstring app_name = L"RustDesk";',
                     'std::wstring app_name = L"Smart REBIT";')
        self.replace("libs/portable/build.rs", 'res.set_icon("../../res/icon.ico")',
                     '''res.set_icon("../../res/icon.ico")
            .set("CompanyName", "Smart REBIT")
            .set("ProductName", "Smart REBIT")
            .set("FileDescription", "Smart REBIT Teleassistenza")
            .set("FileVersion", env!("SMARTREBIT_VERSION"))
            .set("ProductVersion", env!("SMARTREBIT_VERSION"))''')
        common = "flutter/lib/common.dart"
        self.replace(
            common,
            """        launchUrl(Uri.parse('https://rustdesk.com'));
      },
      child: Opacity(
          opacity: 0.5,
          child: Text(
            translate("powered_by_me"),""",
            """        launchUrl(Uri.parse('https://www.smartrebit.it'));
      },
      child: Opacity(
          opacity: 0.5,
          child: Text(
            'Powered by Smart REBIT',""",
        )
        self.replace(common, "  static ThemeMode themeModeFromString(String v) {\n    switch (v) {",
                     "  static ThemeMode themeModeFromString(String v) {\n    if (v.isEmpty && isWindows) return ThemeMode.dark;\n    switch (v) {")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("source", type=Path)
    parser.add_argument("--platform", choices=("windows", "android"), default="windows")
    args = parser.parse_args()
    overlay = Overlay(args.source)
    overlay.configure()
    overlay.updater()
    overlay.graphics()
    if args.platform == "android":
        overlay.android()
