//! JSON-lines development transport; the desktop embeds the same Runtime directly.
use agent_hud_runtime::Runtime;
use serde_json::{json, Value};
use std::io::{self, BufRead, Write};
use std::sync::PoisonError;

mod relay;

fn main() -> Result<(), Box<dyn std::error::Error>> {
    if let Some(status) = agent_hud_runtime::hooks::entry(&std::env::args().collect::<Vec<_>>()) {
        std::process::exit(status);
    }
    // App-channel mode is a transport only. No Runtime, watcher, database or
    // provider job is created, even when the application is absent or tools off.
    if std::env::args().any(|arg| arg == "--app-channel") {
        return Ok(relay::run(&agent_hud_runtime::local_tools_directory()?)?);
    }
    // Keep sample data separate from the live collector, even when both run.
    // Runtime::demo clears its path, so only pass a fresh private subdirectory.
    let demo = std::env::args().any(|arg| arg == "--demo");
    let (_ownership, _fixture, mut runtime) = if demo {
        let fixture = tempfile::tempdir()?;
        let runtime = Runtime::demo(fixture.path().join("sample"), None)?;
        (None, Some(fixture), runtime)
    } else {
        let executable = std::env::current_exe().ok();
        let owner = agent_hud_runtime::claim_collector(false, executable.as_deref())?;
        // Fixture runs still use the real local transcript collector, with
        // account readers and preference migration disabled.
        let runtime = if std::env::args().any(|arg| arg == "--no-accounts") {
            Runtime::new_with_preferences(None, false, None)?
        } else {
            Runtime::new(None)?
        };
        (Some(owner), None, runtime)
    };
    let collection = runtime.collection_gate();
    let mut output = io::BufWriter::new(io::stdout().lock());
    for line in io::stdin().lock().lines() {
        // A Windows UTF-8 console can cause .NET Framework's redirected
        // StreamWriter to send a byte-order mark before the first request.
        let line = line?;
        let response = match serde_json::from_str::<Value>(line.trim_start_matches('\u{feff}')) {
            Ok(request) => {
                let id = request.get("id").cloned().unwrap_or(Value::Null);
                match request["method"].as_str() {
                    Some(method) => {
                        // A collection pass waits for an account reading in progress.
                        let _turn = matches!(method, "snapshot" | "refresh" | "request_snapshot")
                            .then(|| collection.lock().unwrap_or_else(PoisonError::into_inner));
                        match runtime
                            .request(method, request.get("params").cloned().unwrap_or(json!({})))
                        {
                            Ok(result) => json!({"id":id,"result":result}),
                            Err(error) => {
                                json!({"id":id,"error":{"code":"operation_failed","message":error}})
                            }
                        }
                    }
                    None => {
                        json!({"id":id,"error":{"code":"invalid_request","message":"method must be a string"}})
                    }
                }
            }
            Err(_) => {
                json!({"id":null,"error":{"code":"parse_error","message":"Expected one JSON request per line"}})
            }
        };
        serde_json::to_writer(&mut output, &response)?;
        output.write_all(b"\n")?;
        output.flush()?;
    }
    Ok(())
}
