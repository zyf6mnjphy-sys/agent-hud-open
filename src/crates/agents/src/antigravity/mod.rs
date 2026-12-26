//! Antigravity.
pub mod account;
mod cli;
mod hooks;
pub mod permissions;
pub mod plans;
pub mod process;
pub mod proto;
mod quotas;

/// A zero epoch means the vendor has not scheduled this window’s reset.
fn reset_time(value: &str) -> Option<&str> {
    chrono::DateTime::parse_from_rfc3339(value)
        .ok()
        .filter(|at| at.timestamp() > 0)
        .map(|_| value)
}
mod reducer;
pub mod statusline;
pub mod transcript;

use crate::Discovery;
use crate::{Agent, Carries, Channel, PerOs, Support};
use crate::{Location, Source};

/// Antigravity's running language server, found and called on loopback: its
/// quota, and the permission requests it waits on. Platform runs it in
/// `platform/src/clients/antigravity/`.
pub static LOCAL_SERVICE: Channel = Channel {
    name: "Antigravity's local language server",
    carries: &[Carries::Requests, Carries::Quota],
    support: PerOs {
        macos: Support::Verified(()),
        windows: Support::Unverified(()),
        linux: Support::Unverified(()),
    },
};

/// Account reads are independently qualified from the permission observer and
/// remote control operations. Windows currently supports read-only discovery.
pub static ACCOUNT_SERVICE: Channel = Channel {
    name: "Antigravity's local account service",
    carries: &[Carries::Quota],
    support: PerOs {
        macos: Support::Verified(()),
        windows: Support::Unverified(()),
        linux: Support::Unverified(()),
    },
};

static SOURCES: [Source; 5] = [
    Source {
        reads_as: "antigravity",
        location: Location::home(&["GEMINI_CLI_HOME"], &[".gemini"], "antigravity-cli"),
    },
    Source {
        reads_as: "antigravity",
        location: Location::home(
            &["GEMINI_CLI_HOME"],
            &[".gemini"],
            "antigravity-cli/conversations",
        ),
    },
    Source {
        reads_as: "antigravity",
        location: Location::home(&["GEMINI_CLI_HOME"], &[".gemini"], "antigravity"),
    },
    Source {
        reads_as: "antigravity",
        location: Location::home(
            &["GEMINI_CLI_HOME"],
            &[".gemini"],
            "antigravity/conversations",
        ),
    },
    Source {
        reads_as: "antigravity",
        location: Location::home(&["GEMINI_CLI_HOME"], &[".gemini"], "antigravity-ide"),
    },
];
static DISCOVERY: Discovery = Discovery {
    storage: &[
        Location::home(&["GEMINI_CLI_HOME"], &[".gemini"], "antigravity"),
        Location::home(&["GEMINI_CLI_HOME"], &[".gemini"], "antigravity-cli"),
        Location::home(&["GEMINI_CLI_HOME"], &[".gemini"], "antigravity-ide"),
    ],
    settings: &[Location::home(
        &["GEMINI_CLI_HOME"],
        &[".gemini"],
        "config/hooks.json",
    )],
    sessions: &[
        Location::home(
            &["GEMINI_CLI_HOME"],
            &[".gemini"],
            "antigravity/conversations",
        ),
        Location::home(&["GEMINI_CLI_HOME"], &[".gemini"], "antigravity/brain"),
        Location::home(
            &["GEMINI_CLI_HOME"],
            &[".gemini"],
            "antigravity-cli/conversations",
        ),
        Location::home(&["GEMINI_CLI_HOME"], &[".gemini"], "antigravity-cli/brain"),
        Location::home(
            &["GEMINI_CLI_HOME"],
            &[".gemini"],
            "antigravity-ide/conversations",
        ),
        Location::home(&["GEMINI_CLI_HOME"], &[".gemini"], "antigravity-ide/brain"),
    ],
    commands: &["agy", "antigravity"],
    apps: &["Antigravity", "Antigravity IDE"],
    session_target: Some(conversation_target),
    ..Discovery::NONE
};

/// An Antigravity session opens on its conversation in the app, with its
/// folder; its CLI has no conversation to open.
fn conversation_target(
    id: &str,
    cwd: Option<&str>,
    client: Option<&str>,
) -> Option<serde_json::Value> {
    let id = id.strip_prefix("antigravity:")?;
    (client != Some("CLI"))
        .then(|| serde_json::json!({"kind":"antigravity-conversation","id":id,"cwd":cwd}))
}

pub static AGENT: Agent = Agent {
    id: "antigravity",
    name: "Antigravity",
    sessions: true,
    hooks: Some(&hooks::HOOKS),
    observer: None,
    channel: Some(&LOCAL_SERVICE),
    program: Some(process::PROGRAM),
    replies: None,
    turns: Some(&transcript::TURNS),
    items: Some(&transcript::ITEMS),
    sources: crate::everywhere(&SOURCES),
    discovery: &DISCOVERY,
};

#[cfg(test)]
mod tests {
    use super::*;
    use crate::Os;

    #[test]
    fn reset_placeholders_are_missing_and_real_dates_are_preserved() {
        for value in [
            "1970-01-01T00:00:00Z",
            "1969-12-31T23:59:59Z",
            "",
            "unknown",
        ] {
            assert!(reset_time(value).is_none());
        }
        let real = "2026-12-03T07:16:48Z";
        assert_eq!(reset_time(real), Some(real));
    }

    #[test]
    fn local_service_runs_on_all_supported_desktop_oses() {
        for os in [Os::MacOs, Os::Windows, Os::Linux] {
            assert!(LOCAL_SERVICE.runs_on(os), "{os:?}");
            assert_ne!(LOCAL_SERVICE.support.on(os).label(), "unsupported");
        }
    }
}
