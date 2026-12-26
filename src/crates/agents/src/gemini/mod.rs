//! Gemini Desktop for macOS. Only unencrypted local conversation metadata
//! is read; encrypted payloads, account files and credentials stay untouched.
pub mod account;
pub mod history;
pub mod transcript;
use crate::{Agent, Discovery, Location, PerOs, Source, Support};
static SOURCES: [Source; 1] = [Source {
    reads_as: "gemini",
    location: Location::home(&[], &["Library/Caches/com.google.GeminiMacOS/Gemini"], ""),
}];
static DISCOVERY: Discovery = Discovery {
    apps: &["Gemini"],
    bundles: &["com.google.GeminiMacOS"],
    storage: &[Location::home(
        &[],
        &["Library/Caches/com.google.GeminiMacOS/Gemini"],
        "",
    )],
    ..Discovery::NONE
};
pub static AGENT: Agent = Agent {
    id: "gemini",
    name: "Gemini Desktop",
    sessions: true,
    hooks: None,
    observer: None,
    channel: None,
    program: None,
    replies: None,
    turns: None,
    items: None,
    sources: PerOs {
        macos: Support::Verified(&SOURCES),
        windows: Support::Unsupported("Gemini Desktop local metadata is verified on macOS only"),
        linux: Support::Unsupported("Gemini Desktop local metadata is verified on macOS only"),
    },
    discovery: &DISCOVERY,
};
