//! Cage's credential-free host export of usage inside its VM. These are
//! daily aggregates, not fabricated sessions or individual model calls.
use agent_hud_agents::transcript::records::{Page, Record};
use chrono::{NaiveDate, TimeZone};
use serde_json::Value;
use std::{collections::HashSet, io::Read, path::Path};

pub(crate) fn accepts(path: &Path, source: &str) -> bool {
    source == "claude"
        && path
            .file_name()
            .is_some_and(|name| name == "token-usage.json")
}

pub(crate) fn contribution(source: &str, path: &str) -> bool {
    accepts(
        Path::new(path.split("#hud-session-").next().unwrap_or(path)),
        source,
    )
}

pub(super) fn read(path: &Path) -> rusqlite::Result<Page> {
    let mut bytes = Vec::new();
    std::fs::File::open(path)
        .and_then(|file| file.take(4 * 1024 * 1024 + 1).read_to_end(&mut bytes))
        .map_err(|_| rusqlite::Error::InvalidQuery)?;
    if bytes.len() > 4 * 1024 * 1024 {
        return Err(rusqlite::Error::InvalidQuery);
    }
    let value = serde_json::from_slice(&bytes).map_err(|_| rusqlite::Error::InvalidQuery)?;
    parse(&value).ok_or(rusqlite::Error::InvalidQuery)
}

fn parse(value: &Value) -> Option<Page> {
    if value["enabled"] != true {
        return Some(Page {
            records: vec![],
            cursor: None,
            watermark: None,
        });
    }
    let snapshot = &value["snapshot"];
    if snapshot["pending"] == true {
        return None;
    }
    let zone = match snapshot["timezone"].as_str()? {
        "JST" => chrono_tz::Asia::Tokyo,
        name => name.parse::<chrono_tz::Tz>().ok()?,
    };
    let updated = chrono::DateTime::from_timestamp(snapshot["updated_at"].as_i64()?, 0)?;
    if updated.timestamp() <= 0 {
        return None;
    }
    let mut seen = HashSet::new();
    let mut records = Vec::new();
    for row in snapshot["days"].as_array()? {
        let date = row["date"].as_str()?;
        let source = row["source"].as_str()?;
        let client = row["client"].as_str()?;
        let model = row["model"].as_str()?.trim();
        if model.is_empty() {
            return None;
        }
        // The export has day precision. Anchor at local noon, never pretend
        // its counters are the time of an actual request.
        let day = NaiveDate::parse_from_str(date, "%Y-%m-%d").ok()?;
        if day > updated.with_timezone(&zone).date_naive() {
            return None;
        }
        let at = zone
            .from_local_datetime(&day.and_hms_opt(12, 0, 0)?)
            .single()?
            .timestamp_millis()
            .min(updated.timestamp_millis());
        let key = serde_json::to_string(&(date, source, client, model)).ok()?;
        if !seen.insert(key.clone()) {
            return None;
        }
        records.push(Record {
            id: format!("cage-usage:{key}"),
            key: "daily-total".into(),
            title: None,
            title_fallback: None,
            cwd: None,
            model: model.into(),
            at,
            usage: crate::Usage {
                input: row["input_tokens"].as_u64()?,
                output: row["output_tokens"].as_u64()?,
                read: row["cache_read_input_tokens"].as_u64()?,
                write: row["cache_creation_input_tokens"].as_u64()?,
                reasoning: 0,
            },
            parent: None,
            archived: None,
            updated: None,
            duration_ms: None,
        });
    }
    Some(Page {
        records,
        cursor: None,
        watermark: None,
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::json;
    #[test]
    fn daily_values_preserve_export_categories_zone_and_identity() {
        let row = json!({"date":"2026-11-26","source":"local-profile","client":"terminal",
            "model":"claude-fable-5-2","input_tokens":2,"output_tokens":14,
            "cache_read_input_tokens":28740,"cache_creation_input_tokens":17578,"requests":1});
        let mut value = json!({"enabled":true,"snapshot":{"timezone":"JST","updated_at":1795754931_i64,"pending":false,"days":[row.clone()]}});
        let page = parse(&value).unwrap();
        assert_eq!(page.records.len(), 1);
        assert_eq!(page.records[0].usage.total(), 46334);
        assert_eq!(crate::iso(page.records[0].at), "2026-11-26T03:00:00+00:00");
        assert_eq!(page.records[0].duration_ms, None);
        value["snapshot"]["updated_at"] = json!(1795647600_i64); // Nov 26, 08:00 JST
        assert_eq!(parse(&value).unwrap().records[0].at, 1795647600000);
        value["snapshot"]["days"].as_array_mut().unwrap().push(row);
        assert!(
            parse(&value).is_none(),
            "duplicate daily keys cannot be double counted"
        );
        value["snapshot"]["timezone"] = json!("unknown-zone");
        assert!(parse(&value).is_none());
    }
}
