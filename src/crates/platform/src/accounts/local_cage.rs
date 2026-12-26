//! Cage file changes take the local collector's fast path. Remote account
//! polling and its rate limits stay separate from this bounded file read.
use super::{settle::settle, AccountService, Providers};
use agent_hud_agents::{
    account::{Host, QuotaReading},
    claude::account,
};
use std::{
    io::Write,
    process::{Child, Command, Stdio},
    sync::{
        atomic::{AtomicBool, Ordering},
        Arc, PoisonError,
    },
    time::{Duration, Instant, SystemTime},
};

pub(super) struct LocalCage {
    supported: bool,
    stamp: Option<(SystemTime, u64)>,
    quota_requested: Option<Instant>,
    stats_requested: Option<Instant>,
    requesting: Arc<AtomicBool>,
}

impl LocalCage {
    pub(super) fn new(readers: Providers) -> Self {
        Self {
            supported: readers.iter().any(|reader| reader.id == "claude"),
            stamp: None,
            quota_requested: None,
            stats_requested: None,
            requesting: Arc::new(AtomicBool::new(false)),
        }
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum ClaudeMode {
    Disabled,
    PendingInitialRead,
    Native,
    CageFallback,
}

fn claude_mode(state: &super::Control) -> ClaudeMode {
    if state.stopped || !state.enabled.contains("claude") {
        return ClaudeMode::Disabled;
    }
    let Some(entry) = state.entries.get("claude") else {
        return ClaudeMode::PendingInitialRead;
    };
    if entry.restored {
        return ClaudeMode::PendingInitialRead;
    }
    if entry.failures > 0
        || entry.reading.quotas.is_empty()
        || account::is_cage_reading(&entry.reading)
    {
        ClaudeMode::CageFallback
    } else {
        ClaudeMode::Native
    }
}

impl AccountService {
    /// The JSON-lines clients poll snapshots without running Runtime::look.
    /// Only poll Cage here after the native reader has tried and needs a fallback.
    pub fn poll_cage_fallback(&self) {
        let mode = claude_mode(
            &self
                .shared
                .state
                .lock()
                .unwrap_or_else(PoisonError::into_inner),
        );
        if mode == ClaudeMode::CageFallback
            && self.context.quota_reading("claude") != QuotaReading::Off
        {
            self.sync_local_snapshot(false);
        }
    }

    /// Called by the collector's stat-only look (every 3 seconds), and on
    /// manual refresh. Never queues behind the account HTTP scheduler.
    ///
    /// Native Claude has priority over Cage: local Cage quota sync only runs
    /// after the worker has tried native and fallen back to Cage (or failed on
    /// both), and preserves the worker's `attempted` timestamp so native is
    /// re-tried on its normal schedule.
    pub fn sync_local_snapshot(&self, force: bool) -> bool {
        let mut local = self
            .local_cage
            .lock()
            .unwrap_or_else(PoisonError::into_inner);
        if !local.supported {
            return false;
        }
        let mode = {
            let state = self
                .shared
                .state
                .lock()
                .unwrap_or_else(PoisonError::into_inner);
            claude_mode(&state)
        };
        if mode == ClaudeMode::Disabled {
            return false;
        }
        let quota_enabled = self.context.quota_reading("claude") != QuotaReading::Off;
        let in_cage_fallback = mode == ClaudeMode::CageFallback;
        if !in_cage_fallback {
            local.stamp = None;
        }
        let path = self.context.home.join(".claude-cage/claude-accounts.json");
        // Ask Cage itself to refresh. This worker never receives cookies and does
        // not hold the local collector or HTTP scheduler while Cage accesses its VM.
        let stats_due = force
            || local
                .stats_requested
                .is_none_or(|at| at.elapsed() >= Duration::from_secs(60));
        let quota_due = quota_enabled
            && in_cage_fallback
            && (force
                || local
                    .quota_requested
                    .is_none_or(|at| at.elapsed() >= Duration::from_secs(60)));
        if (stats_due || quota_due) && !local.requesting.load(Ordering::Relaxed) {
            let executable = [
                self.context
                    .home
                    .join("Applications/Cage.app/Contents/Resources/cage"),
                std::path::PathBuf::from("/Applications/Cage.app/Contents/Resources/cage"),
            ]
            .into_iter()
            .find(|p| p.is_file());
            if let Some(executable) = executable {
                let ids = if quota_due {
                    std::fs::read(&path)
                        .ok()
                        .filter(|data| data.len() <= 1024 * 1024)
                        .and_then(|data| serde_json::from_slice::<serde_json::Value>(&data).ok())
                        .map(|v| refresh_ids(&v))
                        .unwrap_or_default()
                } else {
                    Vec::new()
                };
                let statistics = stats_due
                    && std::fs::read(self.context.home.join(".claude-cage/token-usage.json"))
                        .ok()
                        .and_then(|bytes| serde_json::from_slice::<serde_json::Value>(&bytes).ok())
                        .is_some_and(|state| state["enabled"] == true);
                if !ids.is_empty() || statistics {
                    let now = Instant::now();
                    if !ids.is_empty() {
                        local.quota_requested = Some(now);
                    }
                    if statistics {
                        local.stats_requested = Some(now);
                    }
                    local.requesting.store(true, Ordering::Relaxed);
                    let running = local.requesting.clone();
                    let cancelled = self.context.cancelled.clone();
                    std::thread::spawn(move || {
                        // This POST scans the VM's current Claude JSONL usage;
                        // Cage atomically publishes the response for HUD's normal
                        // ingestion and pricing. It does not serve an old GET cache.
                        if statistics && !cancelled.load(Ordering::Relaxed) {
                            if let Ok(child) = spawn_statistics_refresh(&executable) {
                                finish_refresh(child, &cancelled);
                            }
                        }
                        for id in ids {
                            if cancelled.load(Ordering::Relaxed) {
                                break;
                            }
                            let input =
                                serde_json::json!({"action":"refresh", "id":id}).to_string();
                            if let Ok(child) = spawn_refresh(&executable, &input) {
                                finish_refresh(child, &cancelled);
                            }
                        }
                        running.store(false, Ordering::Relaxed);
                    });
                }
            }
        }

        if !quota_enabled || !in_cage_fallback {
            return false;
        }
        let stamp = std::fs::metadata(path)
            .ok()
            .and_then(|metadata| Some((metadata.modified().ok()?, metadata.len())));
        if !force && local.stamp == stamp {
            return false;
        }
        local.stamp = stamp;
        let Some(reading) = account::read_local_snapshot(&self.context) else {
            // An atomic replacement in progress or an invalid document must
            // not discard the last good reading or invoke a login fallback.
            return false;
        };
        let mut state = self
            .shared
            .state
            .lock()
            .unwrap_or_else(PoisonError::into_inner);
        if claude_mode(&state) != ClaudeMode::CageFallback {
            return false;
        }
        // Keep the worker's last probe timestamp and spread so fast-path Cage
        // file updates do not indefinitely defer retrying native Claude.
        let (attempted, attempted_ms, spread) = state
            .entries
            .get("claude")
            .map(|entry| (entry.attempted, entry.attempted_ms, entry.spread))
            .unwrap_or_else(|| (Instant::now(), chrono::Utc::now().timestamp_millis(), 0));
        settle(
            &mut state.entries,
            &account::PROVIDER,
            Ok(reading),
            (attempted, attempted_ms),
            spread,
        );
        true
    }
}

// Cage's --input accepts a FILE or "-"; JSON must be written to stdin.
fn spawn_refresh(executable: &std::path::Path, input: &str) -> std::io::Result<Child> {
    spawn_cage(
        executable,
        &["agent", "call", "claude-accounts.change", "--input", "-"],
        input,
    )
}

fn spawn_statistics_refresh(executable: &std::path::Path) -> std::io::Result<Child> {
    spawn_cage(
        executable,
        &[
            "agent",
            "request",
            "POST",
            "/api/token-usage",
            "--input",
            "-",
        ],
        r#"{"action":"refresh"}"#,
    )
}

fn spawn_cage(
    executable: &std::path::Path,
    arguments: &[&str],
    input: &str,
) -> std::io::Result<Child> {
    let mut child = Command::new(executable)
        .args(arguments)
        .stdin(Stdio::piped())
        .stdout(Stdio::null())
        .stderr(Stdio::null())
        .spawn()?;
    if let Some(mut stdin) = child.stdin.take() {
        if let Err(error) = stdin.write_all(input.as_bytes()) {
            let _ = child.kill();
            let _ = child.wait();
            return Err(error);
        }
    }
    Ok(child)
}

fn finish_refresh(mut child: Child, cancelled: &AtomicBool) {
    let started = Instant::now();
    loop {
        match child.try_wait() {
            Ok(Some(_)) => break,
            Err(_) => {
                let _ = child.kill();
                let _ = child.wait();
                break;
            }
            Ok(None) => {}
        }
        if cancelled.load(Ordering::Relaxed) || started.elapsed() > Duration::from_secs(30) {
            let _ = child.kill();
            let _ = child.wait();
            break;
        }
        std::thread::sleep(Duration::from_millis(100));
    }
}

// Snapshot IDs select Cage-owned accounts; no shell or authentication material.
fn refresh_ids(value: &serde_json::Value) -> Vec<String> {
    value["accounts"]
        .as_array()
        .into_iter()
        .flatten()
        .filter(|a| {
            a["enabled"].as_bool() != Some(false) && a["code_unlinked"].as_bool() != Some(true)
        })
        .filter_map(|a| a["id"].as_str())
        .filter(|id| {
            id.len() == 24
                && id
                    .bytes()
                    .all(|b| b.is_ascii_hexdigit() && !b.is_ascii_uppercase())
        })
        .take(32)
        .map(str::to_owned)
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::accounts::{AccountReading, CollectionGate};
    use agent_hud_agents::account::{Provider, Unread};
    use serde_json::json;
    use std::{
        collections::HashSet,
        sync::{Arc, Mutex},
    };

    fn empty(_: &dyn Host) -> Result<AccountReading, Unread> {
        Ok(AccountReading::empty("claude"))
    }
    static CLAUDE: Provider = Provider::new("claude", empty);
    static READERS: [&Provider; 1] = [&CLAUDE];

    #[cfg(unix)]
    #[test]
    fn refresh_delivers_json_on_stdin_using_the_cage_cli_contract() {
        use std::os::unix::fs::PermissionsExt;
        let temp = tempfile::tempdir().unwrap();
        let executable = temp.path().join("cage");
        // Match Cage's documented FILE-or-stdin contract, not Rust argv internals.
        std::fs::write(
            &executable,
            r#"#!/bin/sh
[ "$1" = agent ] || exit 2
if [ "$2" = call ]; then
  [ "$3" = claude-accounts.change ] && [ "$4" = --input ] && [ "$5" = - ] || exit 2
elif [ "$2" = request ]; then
  [ "$3" = POST ] && [ "$4" = /api/token-usage ] && [ "$5" = --input ] && [ "$6" = - ] || exit 2
else exit 2; fi
cat > "$(dirname "$0")/request.json"
"#,
        )
        .unwrap();
        std::fs::set_permissions(&executable, std::fs::Permissions::from_mode(0o700)).unwrap();
        let input = json!({"action":"refresh","id":"a".repeat(24)});
        assert!(spawn_refresh(&executable, &input.to_string())
            .unwrap()
            .wait()
            .unwrap()
            .success());
        let received: serde_json::Value =
            serde_json::from_slice(&std::fs::read(temp.path().join("request.json")).unwrap())
                .unwrap();
        assert_eq!(received, input);
        assert!(spawn_statistics_refresh(&executable)
            .unwrap()
            .wait()
            .unwrap()
            .success());
        let received: serde_json::Value =
            serde_json::from_slice(&std::fs::read(temp.path().join("request.json")).unwrap())
                .unwrap();
        assert_eq!(received, json!({"action":"refresh"}));
    }

    #[test]
    fn refresh_targets_only_valid_enabled_cage_accounts() {
        let id = "a".repeat(24);
        assert_eq!(
            refresh_ids(&json!({"accounts":[{"id":id}, {"id":"../bad"},
            {"id":"b".repeat(24),"enabled":false},{"id":"c".repeat(24),"code_unlinked":true}]})),
            vec![id]
        );
    }

    #[test]
    fn local_cage_waits_for_initial_read_and_never_overwrites_native() {
        let home = tempfile::tempdir().unwrap();
        let cage = home.path().join(".claude-cage");
        std::fs::create_dir(&cage).unwrap();
        let path = cage.join("claude-accounts.json");
        std::fs::write(
            &path,
            json!({"accounts":[{"id":"local","plan":"team",
                "usage_status":"reported","quota":{"observed_at":chrono::Utc::now().timestamp(),
                "five_hour":{"used_percentage":88}}}]})
            .to_string(),
        )
        .unwrap();

        let gate: CollectionGate = Arc::new(Mutex::new(()));
        let held = gate.lock().unwrap();
        let service = AccountService::with_readers(
            home.path().to_owned(),
            home.path().join("data"),
            HashSet::from(["claude".into()]),
            gate.clone(),
            &READERS,
        )
        .unwrap();

        // Pending initial read (no entry yet): Cage must not preempt native-first worker.
        assert!(!service.sync_local_snapshot(false));
        assert!(!service.sync_local_snapshot(true));
        assert!(service.projection().quotas.is_empty());

        // Active native reading: Cage must not overwrite it even on force refresh.
        {
            let mut state = service.shared.state.lock().unwrap();
            let mut native = AccountReading::empty("claude");
            native.account =
                Some(json!({"id":"claude:user-1","provider":"claude","label":"me@example.com"}));
            native.quotas.push(json!({"id":"native:5h","vendor":"claude","accountId":"claude:user-1","usedPercent":12.0}));
            settle(
                &mut state.entries,
                &account::PROVIDER,
                Ok(native),
                (Instant::now(), chrono::Utc::now().timestamp_millis()),
                0,
            );
        }
        assert!(!service.sync_local_snapshot(false));
        assert!(!service.sync_local_snapshot(true));
        assert_eq!(service.projection().quotas[0]["usedPercent"], 12.0);

        // An unreachable desktop keeps the native window throughout the
        // grace period, even on manual refresh, until Cage has a real update.
        {
            let mut state = service.shared.state.lock().unwrap();
            settle(
                &mut state.entries,
                &account::PROVIDER,
                Err(Unread::transient("offline")),
                (Instant::now(), chrono::Utc::now().timestamp_millis()),
                0,
            );
        }
        let fresh = std::fs::read(&path).unwrap();
        let mut stale: serde_json::Value = serde_json::from_slice(&fresh).unwrap();
        stale["accounts"][0]["quota"]["five_hour"]["resets_at"] = json!(1);
        std::fs::write(&path, stale.to_string()).unwrap();
        service.poll_cage_fallback();
        assert!(!service.sync_local_snapshot(true));
        assert_eq!(service.projection().quotas[0]["usedPercent"], 12.0);
        std::fs::write(&path, fresh).unwrap();
        service.poll_cage_fallback();
        assert_eq!(service.projection().quotas[0]["usedPercent"], 88.0);
        service.stop();
        drop(held);
    }

    #[test]
    fn local_changes_and_manual_refresh_work_in_cage_fallback_without_starving_native_retry() {
        let home = tempfile::tempdir().unwrap();
        let cage = home.path().join(".claude-cage");
        std::fs::create_dir(&cage).unwrap();
        let path = cage.join("claude-accounts.json");
        let write = |used| {
            std::fs::write(
                &path,
                json!({"accounts":[{"id":"local","plan":"team",
            "usage_status":"reported","quota":{"observed_at":chrono::Utc::now().timestamp(),
            "five_hour":{"used_percentage":used}}}]})
                .to_string(),
            )
            .unwrap()
        };
        write(20);
        // A blocked remote worker cannot block the local file input once in Cage fallback.
        let gate: CollectionGate = Arc::new(Mutex::new(()));
        let held = gate.lock().unwrap();
        let service = AccountService::with_readers(
            home.path().to_owned(),
            home.path().join("data"),
            HashSet::from(["claude".into()]),
            gate.clone(),
            &READERS,
        )
        .unwrap();
        // Simulate worker having already attempted native and fallen back to Cage 90s ago.
        let initial_attempted = Instant::now() - Duration::from_secs(90);
        let initial_attempted_ms = chrono::Utc::now().timestamp_millis() - 90_000;
        {
            let mut state = service.shared.state.lock().unwrap();
            let reading = account::read_local_snapshot(&service.context).unwrap();
            settle(
                &mut state.entries,
                &account::PROVIDER,
                Ok(reading),
                (initial_attempted, initial_attempted_ms),
                17,
            );
        }
        assert!(service.sync_local_snapshot(false));
        assert_eq!(service.projection().quotas[0]["usedPercent"], 20.0);
        // Preserving `attempted` ensures the worker still re-tries native on schedule.
        {
            let state = service.shared.state.lock().unwrap();
            let entry = &state.entries["claude"];
            assert_eq!(entry.attempted, initial_attempted);
            assert_eq!(entry.attempted_ms, initial_attempted_ms);
            assert_eq!(entry.spread, 17);
        }
        assert!(!service.sync_local_snapshot(false));
        write(9);
        assert!(service.sync_local_snapshot(false));
        assert_eq!(service.projection().quotas[0]["usedPercent"], 9.0);
        write(42);
        service.refresh();
        assert_eq!(service.projection().quotas[0]["usedPercent"], 42.0);
        std::fs::write(&path, "{").unwrap();
        assert!(!service.sync_local_snapshot(false));
        assert_eq!(service.projection().quotas[0]["usedPercent"], 42.0);
        service
            .context
            .quota_levels
            .lock()
            .unwrap()
            .insert("claude".into(), QuotaReading::Off);
        write(60);
        assert!(!service.sync_local_snapshot(true));
        service.stop();
        drop(held);
    }
}
