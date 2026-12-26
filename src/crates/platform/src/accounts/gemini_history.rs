//! Read-only Gemini Web history, scoped to the explicitly authorized Chrome
//! session. No prompts, cookie rotation, login, settings or account mutations.
use super::{AccountContext, AccountService};
use agent_hud_agents::gemini::history::{self, CACHE};
use reqwest::{
    blocking::{Client, Response},
    header::HeaderValue,
    redirect::Policy,
};
use serde_json::{json, Value};
use std::{
    collections::{BTreeMap, BTreeSet},
    io::Read,
    sync::{
        atomic::{AtomicBool, AtomicI64, Ordering},
        PoisonError,
    },
    time::Duration,
};

static BUSY: AtomicBool = AtomicBool::new(false);
static REDIRECT: AtomicI64 = AtomicI64::new(0);
static ATTEMPT: AtomicI64 = AtomicI64::new(0);
const LIMIT: u64 = 4 * 1024 * 1024;
const ORIGIN: &str = "https://gemini.google.com";

fn text(response: Response) -> Result<String, &'static str> {
    if !response.status().is_success() {
        return Err(match response.status().as_u16() {
            400 => "history_bad_request",
            401 | 403 => "history_signin_or_access_denied",
            429 => "history_rate_limited",
            301 | 302 | 303 | 307 | 308 => match REDIRECT.load(Ordering::Relaxed) {
                1 => "history_redirect_to_signin",
                2 => "history_redirect_to_other_account",
                3 => "history_redirect_to_restricted_page",
                4 => "history_redirect_to_other_host",
                _ => "history_redirect_refused",
            },
            404 => "history_endpoint_missing",
            _ => "history_http_error",
        });
    }
    let mut bytes = Vec::new();
    response
        .take(LIMIT + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| "history_body_failed")?;
    if bytes.len() as u64 > LIMIT {
        return Err("history_body_too_large");
    }
    String::from_utf8(bytes).map_err(|_| "history_encoding_changed")
}

fn bootstrap(html: &str, key: &str) -> Option<String> {
    let rest = html.split_once(&format!("\"{key}\":"))?.1.trim_start();
    serde_json::Deserializer::from_str(rest)
        .into_iter::<String>()
        .next()?
        .ok()
}

fn encode(value: &str) -> String {
    use std::fmt::Write;
    let mut result = String::new();
    for b in value.bytes() {
        if b.is_ascii_alphanumeric() || b"-_.~".contains(&b) {
            result.push(b as char);
        } else {
            let _ = write!(result, "%{b:02X}");
        }
    }
    result
}

fn rpc(
    client: &Client,
    cookie: &HeaderValue,
    csrf: &str,
    build: &str,
    session: &str,
    id: &str,
    payload: Value,
) -> Result<Value, &'static str> {
    if !matches!(id, "MaZiqc" | "hNvQHb") {
        return Err("history_rpc_not_allowed");
    }
    let body = json!([[[id, payload.to_string(), null, "generic"]]]).to_string();
    let response = client
        .post(format!(
            "{ORIGIN}/_/BardChatUi/data/batchexecute?authuser=0&rpcids={id}&source-path=%2Fapp&hl=en&rt=c&bl={}&f.sid={}&_reqid={}",encode(build),encode(session),chrono::Utc::now().timestamp_subsec_micros()
        ))
        .header("Cookie", cookie.clone())
        .header("Origin", ORIGIN)
        .header("Referer", format!("{ORIGIN}/app"))
        .header("X-Same-Domain", "1")
        .header("x-goog-ext-525001261-jspb", "[1,null,null,null,null,null,null,null,[4,5,6,8],null,null,null,null,null,null,null]")
        .header("x-goog-ext-73010989-jspb", "[0]")
        .header(
            "Content-Type",
            "application/x-www-form-urlencoded;charset=UTF-8",
        )
        .body(format!("at={}&f.req={}", encode(csrf), encode(&body)))
        .send()
        .map_err(|_| "history_unreachable")?;
    history::rpc_body(&text(response)?, id)
}

fn collect(context: &AccountContext, cookie: &str, account: &str) -> Result<Value, &'static str> {
    let client=Client::builder().redirect(Policy::custom(|attempt| {
        let url=attempt.url();
        let path=url.path();
        if attempt.previous().len()<3 && url.scheme()=="https" && url.host_str()==Some("gemini.google.com")
            && url.port_or_known_default()==Some(443)
            && (path=="/" || path=="/app" || path.starts_with("/app/") || path=="/u/0/app" || path.starts_with("/u/0/app/")) {
            attempt.follow()
        } else {
            REDIRECT.store(if url.host_str()==Some("accounts.google.com") { 1 }
                else if url.host_str()!=Some("gemini.google.com") { 4 }
                else if path.starts_with("/u/") { 2 } else { 3 }, Ordering::Relaxed);
            attempt.stop()
        }
    })).timeout(Duration::from_secs(15))
        .user_agent("Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 Chrome/145.0.0.0 Safari/537.36")
        .build().map_err(|_|"history_client_failed")?;
    let mut cookie = HeaderValue::from_str(cookie).map_err(|_| "history_invalid_header")?;
    cookie.set_sensitive(true);
    let html = text(
        client
            .get(format!("{ORIGIN}/u/0/app"))
            .header("Cookie", cookie.clone())
            .send()
            .map_err(|_| "history_unreachable")?,
    )?;
    let csrf = bootstrap(&html, "SNlM0e").ok_or("history_bootstrap_missing")?;
    let build = bootstrap(&html, "cfb2h").unwrap_or_default();
    let session = bootstrap(&html, "FdrFJe").unwrap_or_default();
    let now = chrono::Utc::now().timestamp_millis();
    let mut sessions = BTreeMap::new();
    let mut fields = BTreeSet::new();
    let mut truncated = false;
    let mut valid_lists = 0;
    let mut last_error = "history_rpc_no_valid_list";
    // Both documented protocol versions are READ-only. Some deployments
    // reject the pinned-category variant while accepting the ordinary list.
    for payload in [
        json!([50]),
        json!([50, null, [0, null, 1]]),
        json!([50, null, [1, null, 1]]),
    ] {
        if context.cancelled.load(Ordering::Relaxed) {
            return Err("history_cancelled");
        }
        let data = match rpc(&client, &cookie, &csrf, &build, &session, "MaZiqc", payload) {
            Ok(value) => value,
            Err(reason) => {
                if matches!(
                    reason,
                    "history_rpc_unauthenticated"
                        | "history_rpc_permission_denied"
                        | "history_rate_limited"
                ) {
                    return Err(reason);
                }
                last_error = reason;
                continue;
            }
        };
        let rows = match history::conversations(&data, account, now) {
            Ok(rows) => rows,
            Err(reason) => {
                last_error = reason;
                continue;
            }
        };
        valid_lists += 1;
        truncated |= rows.len() >= 50 || data[1].as_str().is_some_and(|next| !next.is_empty());
        for row in rows {
            sessions.insert(row["id"].as_str().unwrap().to_owned(), row);
        }
        history::counter_fields(&data, &mut fields);
    }
    if valid_lists == 0 {
        return Err(last_error);
    }
    // Inspect a bounded sample of existing turns. Never generate a new turn.
    let mut inspected = 0;
    let mut recent = sessions.values().collect::<Vec<_>>();
    recent.sort_by_key(|row| std::cmp::Reverse(row["at"].as_i64().unwrap_or(0)));
    for row in recent.into_iter().take(5) {
        if context.cancelled.load(Ordering::Relaxed) {
            return Err("history_cancelled");
        }
        if let Ok(data) = rpc(
            &client,
            &cookie,
            &csrf,
            &build,
            &session,
            "hNvQHb",
            json!([row["cid"], 20, null, 1, [1], [4], null, 1]),
        ) {
            history::counter_fields(&data, &mut fields);
            inspected += 1;
        }
    }
    for row in sessions.values_mut() {
        row.as_object_mut().unwrap().remove("cid");
    }
    Ok(
        json!({"version":1,"source":"gemini_web_history","accountId":account,"checkedAt":now,
        "sessions":sessions.into_values().collect::<Vec<_>>(),"truncated":truncated,
        "turnSamplesInspected":inspected,"tokenFieldsObserved":fields,"tokens":"unavailable",
        "sessionTime":"last_activity"}),
    )
}

fn save(context: &AccountContext, name: &str, value: &Value) -> Result<(), String> {
    use agent_hud_agents::account::Host;
    let temporary = format!("{name}.tmp");
    context.write_own(
        &temporary,
        &serde_json::to_vec(value).map_err(|_| "history_encode_failed")?,
    )?;
    #[cfg(unix)]
    {
        use std::os::unix::fs::PermissionsExt;
        std::fs::set_permissions(
            context.data_dir.join(&temporary),
            std::fs::Permissions::from_mode(0o600),
        )
        .map_err(|_| "history_permissions_failed")?;
    }
    std::fs::rename(
        context.data_dir.join(temporary),
        context.data_dir.join(name),
    )
    .map_err(|_| "history_save_failed".into())
}

pub(super) fn queue(context: &AccountContext, params: &Value) -> Result<Value, String> {
    let cookie = params["cookie"]
        .as_str()
        .ok_or("history_header_missing")?
        .to_owned();
    let account = params["accountId"]
        .as_str()
        .ok_or("history_account_missing")?
        .to_owned();
    let now = chrono::Utc::now().timestamp();
    if now - ATTEMPT.load(Ordering::Relaxed) < 300 || BUSY.swap(true, Ordering::AcqRel) {
        return Ok(json!({"queued":false}));
    }
    ATTEMPT.store(now, Ordering::Relaxed);
    let context = context.clone();
    std::thread::spawn(move || {
        let result = collect(&context, &cookie, &account);
        let status = match result {
            Ok(value) => match save(&context, CACHE, &value) {
                Ok(()) => {
                    json!({"ready":true,"checkedAt":chrono::Utc::now().timestamp_millis(),"sessions":value["sessions"].as_array().map(Vec::len),"turnSamplesInspected":value["turnSamplesInspected"],"tokenFieldsObserved":value["tokenFieldsObserved"]})
                }
                Err(_) => json!({"ready":false,"error":"history_save_failed"}),
            },
            Err(reason) => {
                json!({"ready":false,"checkedAt":chrono::Utc::now().timestamp_millis(),"error":reason})
            }
        };
        let _ = save(&context, "gemini-history-status.json", &status);
        BUSY.store(false, Ordering::Release);
    });
    Ok(json!({"queued":true}))
}

impl AccountService {
    // Collector's fast path transfers metadata without re-aging the quota reading.
    pub fn sync_gemini_history(&self) -> bool {
        let path = self.context.data_dir.join(CACHE);
        let Ok(bytes) = std::fs::read(path) else {
            return false;
        };
        if bytes.len() > 1024 * 1024 {
            return false;
        }
        let Ok(cache) = serde_json::from_slice::<Value>(&bytes) else {
            return false;
        };
        let rows = history::records(&cache);
        let mut state = self
            .shared
            .state
            .lock()
            .unwrap_or_else(PoisonError::into_inner);
        if state.stopped || !state.enabled.contains("gemini") {
            return false;
        }
        let Some(entry) = state.entries.get_mut("gemini") else {
            return false;
        };
        if entry.reading.account.as_ref().map(|a| &a["id"]) != Some(&cache["accountId"]) {
            return false;
        }
        let summary = history::summary(&cache);
        if entry.reading.session_records == rows
            && entry.reading.account.as_ref().map(|a| &a["history"]) == Some(&summary)
        {
            return false;
        }
        entry.reading.session_records = rows;
        if let Some(account) = entry.reading.account.as_mut() {
            account["history"] = summary;
        }
        true
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn bootstrap_is_in_memory_and_json_decoded() {
        let html =
            r#"<script>window.WIZ_global_data={"SNlM0e":"csrf\\value","other":"x"};</script>"#;
        assert_eq!(bootstrap(html, "SNlM0e"), Some("csrf\\value".into()));
        assert!(bootstrap("<html>Sign in</html>", "SNlM0e").is_none());
    }
}
