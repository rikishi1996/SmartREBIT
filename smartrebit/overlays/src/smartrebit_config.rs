use hbb_common::config;

pub(crate) const NAME: &str = env!("SMARTREBIT_NAME");
pub(crate) const ID_SERVER: &str = env!("SMARTREBIT_ID_SERVER");
const RELAY: &str = env!("SMARTREBIT_RELAY_SERVER");
pub(crate) const SERVER_KEY: &str = env!("SMARTREBIT_SERVER_KEY");
pub(crate) const EDITION: &str = env!("SMARTREBIT_EDITION");

pub(crate) fn uri_name(display_name: &str) -> &str {
    match display_name {
        "Smart REBIT" => "smartrebit",
        other => other,
    }
}

pub(crate) fn quick() -> bool {
    EDITION == "quick"
}

pub(crate) fn initialize() {
    *config::APP_NAME.write().unwrap() = NAME.to_owned();
    {
        let mut settings = config::OVERWRITE_SETTINGS.write().unwrap();
        for (key, value) in [
            ("custom-rendezvous-server", ID_SERVER),
            ("relay-server", RELAY),
            ("key", SERVER_KEY),
            ("api-server", ""),
        ] {
            settings.insert(key.to_owned(), value.to_owned());
        }
        if quick() {
            settings.insert("verification-method".to_owned(), "use-temporary-password".to_owned());
            settings.insert("approve-mode".to_owned(), "password-click".to_owned());
        }
    }
    if matches!(EDITION, "cliente" | "quick") {
        config::DEFAULT_SETTINGS.write().unwrap().insert(
            "verification-method".to_owned(),
            "use-temporary-password".to_owned(),
        );
        config::HARD_SETTINGS.write().unwrap().insert("conn-type".to_owned(), "incoming".to_owned());
    }
    if quick() {
        config::HARD_SETTINGS.write().unwrap().insert("disable-installation".to_owned(), "Y".to_owned());
    }
    config::DEFAULT_LOCAL_SETTINGS.write().unwrap().insert("lang".to_owned(), "it".to_owned());
}
