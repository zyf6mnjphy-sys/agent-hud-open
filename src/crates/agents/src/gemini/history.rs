//! Gemini Web read-only history protocol. No generated requests or text estimates.
use serde_json::{json, Value};

pub const CACHE: &str = "gemini-history.json";

// batchexecute wraps JSON payloads inside anti-XSSI, length-prefixed frames.
pub fn rpc_body(text: &str, rpc: &str) -> Result<Value, &'static str> {
    for line in text.lines() {
        if !line.trim_start().starts_with('[') {
            continue;
        }
        let Ok(value) = serde_json::from_str::<Value>(line) else {
            continue;
        };
        for row in value.as_array().into_iter().flatten() {
            if row[0] == "wrb.fr" && row[1] == rpc {
                if row[2].is_null() {
                    if let Some(code) = row[5]
                        .as_array()
                        .and_then(|v| v.first())
                        .and_then(Value::as_i64)
                        .filter(|c| *c != 0)
                    {
                        return Err(match code {
                            16 => "history_rpc_unauthenticated",
                            7 => "history_rpc_permission_denied",
                            3 => "history_rpc_invalid_request",
                            9 => "history_rpc_precondition_required",
                            12 => "history_rpc_unsupported",
                            _ => "history_rpc_error",
                        });
                    }
                    return Ok(Value::Null);
                }
                return serde_json::from_str(row[2].as_str().ok_or("empty_rpc")?)
                    .map_err(|_| "invalid_rpc_json");
            }
        }
    }
    Err("rpc_not_found")
}

pub fn conversations(body: &Value, account: &str, now: i64) -> Result<Vec<Value>, &'static str> {
    if body.is_null()
        || body
            .as_array()
            .is_some_and(|rows| rows.iter().all(Value::is_null))
    {
        return Ok(vec![]);
    }
    let rows = body[2].as_array().ok_or("conversation_schema_changed")?;
    let mut result = Vec::new();
    for row in rows {
        let Some(cid) = row[0].as_str().filter(|v| {
            v.starts_with("c_")
                && v.len() < 200
                && v.bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b"_-".contains(&b))
        }) else {
            continue;
        };
        let Some(seconds) = row[5][0]
            .as_i64()
            .filter(|v| *v > 0 && *v <= now / 1000 + 300)
        else {
            continue;
        };
        let nanos = row[5][1].as_i64().unwrap_or(0).clamp(0, 999_999_999);
        let id = crate::account::account_id("gemini-web-history", &[account, cid]);
        result.push(json!({"id":id,"cid":cid,"at":seconds*1000+nanos/1_000_000}));
    }
    Ok(result)
}

// Persist no remote chat IDs or message text. Session time is LAST ACTIVITY,
// not the creation time or the time of each generated turn.
pub fn records(cache: &Value) -> Vec<Value> {
    if cache["version"] != 1 {
        return vec![];
    }
    cache["sessions"].as_array().into_iter().flatten().filter_map(|s| {
        let id=s["id"].as_str()?;
        let at=s["at"].as_i64().filter(|at| *at>0)?;
        Some(json!({"source":"gemini","id":format!("gemini-web:{id}"),"key":"cloud-history-metadata",
            "at":at,"model":"Unknown","titleFallback":"Gemini · cloud history","metadataOnly":true}))
    }).collect()
}

// Only field NAME evidence is retained. Arbitrary integer positions in protobuf
// arrays cannot establish token counts, model identity or cost.
pub fn counter_fields(value: &Value, found: &mut std::collections::BTreeSet<String>) {
    match value {
        Value::Object(object) => {
            for (key, value) in object {
                if matches!(
                    key.as_str(),
                    "usageMetadata"
                        | "promptTokenCount"
                        | "candidatesTokenCount"
                        | "thoughtsTokenCount"
                        | "totalTokenCount"
                        | "input_tokens"
                        | "output_tokens"
                ) {
                    found.insert(key.clone());
                }
                counter_fields(value, found);
            }
        }
        Value::Array(array) => {
            for value in array {
                counter_fields(value, found);
            }
        }
        _ => {}
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn frames_keep_only_matching_rpc_and_reject_unknown_schema() {
        let payload = json!([
            null,
            null,
            [[
                "c_one",
                "private prompt title",
                false,
                null,
                null,
                [1796000000, 123000000]
            ]]
        ]);
        let wire = format!(
            ")]}}'\n120\n{}\n",
            json!([["wrb.fr", "MaZiqc", payload.to_string()]])
        );
        let body = rpc_body(&wire, "MaZiqc").unwrap();
        let rows = conversations(&body, "account-a", 1796010000000).unwrap();
        let cache = json!({"version":1,"sessions":rows});
        let records = records(&cache);
        assert_eq!(records.len(), 1);
        assert_eq!(records[0]["at"], 1796000000123_i64);
        let text = serde_json::to_string(&records).unwrap();
        assert!(!text.contains("private prompt"));
        assert!(!text.contains("c_one"));
        assert!(records[0].get("input").is_none());
        assert!(rpc_body(&wire, "other").is_err());
        assert!(conversations(&json!({}), "a", 1796010000000).is_err());
    }
    #[test]
    fn empty_history_and_authentication_failure_are_distinct() {
        let empty = r#"[["wrb.fr","MaZiqc",null,null,null,null,"generic"]]"#;
        let value = rpc_body(empty, "MaZiqc").unwrap();
        assert!(conversations(&value, "account", 1796010000000)
            .unwrap()
            .is_empty());
        let denied = r#"[["wrb.fr","MaZiqc",null,null,null,[16],"generic"]]"#;
        assert_eq!(
            rpc_body(denied, "MaZiqc").unwrap_err(),
            "history_rpc_unauthenticated"
        );
    }

    #[test]
    fn no_token_counts_are_inferred_from_text_or_positional_numbers() {
        let mut fields = std::collections::BTreeSet::new();
        counter_fields(&json!(["totalTokenCount 5000", 123, 456]), &mut fields);
        assert!(fields.is_empty());
        counter_fields(
            &json!({"usageMetadata":{"totalTokenCount":5000}}),
            &mut fields,
        );
        assert!(fields.contains("totalTokenCount"));
    }
}

/// Public metadata only, including a successfully queried empty history.
pub fn summary(cache: &Value) -> Value {
    json!({"available":cache["version"]==1,"checkedAt":cache["checkedAt"],"truncated":cache["truncated"],
        "sessions":cache["sessions"].as_array().map(Vec::len),"tokens":"unavailable"})
}
