//! Cage owns authentication and refresh. This adapter reads only its local
//! account/usage snapshot and exports quota fields into the existing Claude card.
use crate::account::{account_id, read_json_bounded, status, Answer, Host, Reading, Unread};
use crate::l10n::tr;
use chrono::{DateTime, Utc};
use serde_json::{json, Value};

const MAX_BYTES: u64 = 512 * 1024;
pub(super) const MAX_AGE: i64 = 30 * 60;

/// The flag is true if at least one enabled window is still current.
pub(super) fn read(host: &dyn Host) -> Result<Option<(Reading, bool)>, Unread> {
    let home = host.home().join(".claude-cage");
    let pending =
        || Unread::transient(tr("Cage quota is unavailable; waiting for Cage to refresh"));
    match read_json_bounded(host, &home.join("claude-accounts.json"), MAX_BYTES) {
        Answer::Found(record) => parse(&record, Utc::now().timestamp())
            .map(Some)
            .ok_or_else(pending),
        Answer::Missing
            if matches!(host.file_info(&home), Answer::Missing | Answer::Unsupported) =>
        {
            Ok(None)
        }
        Answer::Unsupported => Ok(None),
        _ => Err(pending()),
    }
}

fn positive(value: &Value) -> Option<i64> {
    value.as_i64().filter(|&n| n > 0)
}
fn iso(time: Option<i64>) -> Option<String> {
    time.and_then(|at| DateTime::from_timestamp(at, 0))
        .map(|at| at.to_rfc3339())
}

fn parse(record: &Value, now: i64) -> Option<(Reading, bool)> {
    let mut reading = Reading::empty("claude");
    let mut fresh = false;
    for account in record["accounts"].as_array()? {
        if account["enabled"] == false {
            continue;
        }
        // A stable Cage-local identifier, never a guessed upstream identity.
        let key = account["id"]
            .as_str()
            .map(str::to_owned)
            .or_else(|| account["number"].as_u64().map(|n| n.to_string()));
        let Some(key) = key else { continue };
        let id = account_id("claude-cage", &[&key]);
        let label = account["number"]
            .as_u64()
            .map_or_else(|| "Cage".to_owned(), |n| format!("Cage · {n}"));
        let start = reading.quotas.len();
        let mut account_fresh = false;
        let mut checked_at = None;
        for (key, short, duration) in [("five_hour", "5h", 18000), ("seven_day", "7d", 604800)] {
            let window = &account["quota"][key];
            let Some(used) = window["used_percentage"]
                .as_f64()
                .filter(|v| v.is_finite() && (0.0..=100.0).contains(v))
            else {
                continue;
            };
            let observed = positive(&window["observed_at"])
                .or_else(|| positive(&account["quota"]["observed_at"]))
                .or_else(|| positive(&account["usage_checked_at"]));
            let reset = positive(&window["resets_at"]);
            let stale = observed.is_none_or(|at| at > now + 60 || now - at > MAX_AGE)
                || reset.is_some_and(|at| at <= now)
                || !matches!(
                    account["usage_status"].as_str(),
                    Some("reported" | "partial")
                );
            account_fresh |= !stale;
            checked_at = checked_at.max(observed);
            reading.quotas.push(json!({
                "id":format!("{id}:{key}"), "vendor":"claude", "accountId":id,
                "account":label, "name":format!("Cage · {short}"), "shortLabel":short,
                "usedPercent":used, "resetAt":iso(reset), "observedAt":iso(observed),
                "status":if stale {"stale"} else {status(used)},
                "consumerSource":"claude", "windowDurationSeconds":duration,
                "allModels":true, "modelFamilies":["claude"], "source":"cage"
            }));
        }
        if reading.quotas.len() == start {
            continue;
        }
        let row = json!({"id":id,"provider":"claude","label":label,
            "identity":"local-home","stale":!account_fresh,"source":"cage","checkedAt":iso(checked_at),
            "plan":account["plan"].as_str()});
        if reading.account.is_none() {
            reading.account = Some(row);
        } else {
            reading.additional_accounts.push(row);
        }
        fresh |= account_fresh;
    }
    if reading.quotas.is_empty() {
        return None;
    }
    Some((reading, fresh))
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::account::fake::FakeHost;

    fn record(now: i64) -> Value {
        json!({"accounts":[{"id":"cage-local","number":1,"email":"private@example.test",
            "enabled":true,"usage_status":"reported","quota":{"observed_at":now,
                "five_hour":{"used_percentage":25,"resets_at":now+3600},
                "seven_day":{"used_percentage":60,"resets_at":0}}}]})
    }
    #[test]
    fn cage_windows_keep_source_identity_times_and_freshness() {
        let now = 1_800_000_000;
        let (reading, fresh) = parse(&record(now), now).unwrap();
        assert!(fresh);
        assert_eq!(reading.quotas.len(), 2);
        assert_eq!(reading.quotas[0]["vendor"], "claude");
        assert_eq!(reading.quotas[0]["windowDurationSeconds"], 18000);
        assert_eq!(reading.quotas[1]["windowDurationSeconds"], 604800);
        assert!(reading.quotas[1]["resetAt"].is_null());
        assert!(!serde_json::to_string(&reading.quotas)
            .unwrap()
            .contains('@'));
        assert!(!parse(&record(now), now + 1801).unwrap().1);
        assert!(!parse(&record(now), now - 61).unwrap().1);
        let mut invalid = record(now);
        invalid["accounts"][0]["enabled"] = json!(false);
        assert!(parse(&invalid, now).is_none());
        invalid = record(now);
        invalid["accounts"][0]["quota"]["five_hour"]["used_percentage"] = json!(101);
        assert_eq!(parse(&invalid, now).unwrap().0.quotas.len(), 1);
    }
    #[test]
    fn cage_fallback_reads_snapshot_without_native_claude() {
        let mut host = FakeHost::new("/home/test");
        host.files.insert(
            host.home.join(".claude-cage/claude-accounts.json"),
            Answer::Found(serde_json::to_vec(&record(Utc::now().timestamp())).unwrap()),
        );
        let reading = super::super::account::read(&host).unwrap();
        assert_eq!(reading.quotas.len(), 2);
        assert!(super::super::account::is_cage_reading(&reading));
        assert!(host.started.borrow().is_empty());
        assert!(host.asked.borrow().is_empty());
    }
    #[test]
    #[ignore = "explicit local quota-only verification; no credentials or engines"]
    fn cage_local_snapshot() {
        let path = std::path::PathBuf::from(std::env::var_os("HOME").unwrap())
            .join(".claude-cage/claude-accounts.json");
        let data = std::fs::read(path).unwrap();
        assert!(data.len() as u64 <= MAX_BYTES);
        let record: Value = serde_json::from_slice(&data).unwrap();
        let (reading, fresh) = parse(&record, Utc::now().timestamp()).unwrap();
        let mut host = FakeHost::new("/quota-verification");
        host.files.insert(
            host.home.join(".claude-cage/claude-accounts.json"),
            Answer::Found(data),
        );
        let routed = super::super::account::read(&host).unwrap();
        assert_eq!(routed.quotas, reading.quotas);
        assert!(host.started.borrow().is_empty());
        assert!(host.asked.borrow().is_empty());
        assert_eq!(routed.notice, reading.notice);
        println!(
            "Cage local snapshot: {} windows, fresh={fresh}",
            reading.quotas.len()
        );
        for q in reading.quotas {
            println!(
                "{} used={} reset={} observed={} status={}",
                q["shortLabel"], q["usedPercent"], q["resetAt"], q["observedAt"], q["status"]
            );
        }
    }
}
