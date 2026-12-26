//! Gemini App's 5h/weekly web quota, using an explicitly selected Chrome
//! profile and macOS Safe Storage permission. No native protected-keychain,
//! Accessibility, CLI, Antigravity, token refresh or model requests.
//!
//! Endpoint/shape cross-checked against CodexBar's MIT-licensed gemini-web
//! plugin (steipete/CodexBar, PR #4535). The public UsagePageQuery signature
//! is not an authentication credential. Google fractions are multiplied
//! by 100 exactly once; they are not model billing multipliers.
use crate::account::{
    account_id, status, Answer, Host, HttpFailure, HttpRequest, Provider, Reading, Unread,
};
use serde_json::{json, Value};
use std::time::Duration;
pub static PROVIDER: Provider = Provider::new("gemini", read);
const APP: &str = "Google/Chrome/Default";
const URL: &str="https://gemini.google.com/_/BardChatUi/graphql/schemas/GEMINI_WEB_GRAPHQL/executeQuery?query_signature=2%2FdWbCvkVB0X16r9NPnxifeOAAqdCqMf0xeWvau9yPy7g%3D&variables=%7B%22g1Request%22%3A%7B%22entrypoints%22%3A%5B%22GEMINI_USAGE_SETTINGS_UPGRADE_BANNER%22%5D%7D%2C%22workspaceRequest%22%3A%7B%22recommendationsForSurfaceRequests%22%3A%5B%5D%7D%7D";
// Only Google's session cookies used by the Gemini request; never enumerate
// unrelated websites. Each exact domain/name is queried read-only.
const NAMES: &[&str] = &[
    "__Secure-1PSID",
    "__Secure-3PSID",
    "SID",
    "__Secure-1PSIDTS",
    "__Secure-3PSIDTS",
    "__Secure-1PSIDCC",
    "__Secure-3PSIDCC",
    "HSID",
    "SSID",
    "APISID",
    "SAPISID",
    "__Secure-1PAPISID",
    "__Secure-3PAPISID",
    "AEC",
    "NID",
    "SOCS",
    // Gemini's first-party web session is separate from Google's SID cookies.
    // These stay scoped to the same explicitly authorized Gemini request.
    "OSID",
    "__Secure-OSID",
    "COMPASS",
    "SIDCC",
];
fn cookies(host: &dyn Host) -> Result<(String, String), Unread> {
    let mut parts = Vec::new();
    let mut identity = None;
    for name in NAMES {
        for domain in ["gemini.google.com", "google.com"] {
            match host.app_cookie(APP, domain, name) {
                Answer::Found(value) if !value.is_empty() => {
                    if value.contains(['\r', '\n', ';']) {
                        return Err(Unread::Failed("Gemini 登录 Cookie 格式无效".into()));
                    }
                    if identity.is_none()
                        && matches!(*name, "__Secure-1PSID" | "__Secure-3PSID" | "SID")
                    {
                        // A nonreversible session identity avoids merging a new
                        // Google sign-in into a different account's quota.
                        identity = Some(account_id("gemini-app-web", &[APP, &value]));
                    }
                    parts.push(format!("{name}={value}"));
                    break;
                }
                Answer::Denied => return Err(Unread::transient(
                    "Chrome 钥匙串访问被拒绝；不会重试其他账号或登录源，请重新打开个人 HUD 后授权",
                )),
                Answer::Failed
                    if matches!(*name, "OSID" | "__Secure-OSID" | "COMPASS" | "SIDCC") =>
                {
                    // An optional first-party history cookie cannot invalidate
                    // a working quota session (for example, a newer format).
                    continue;
                }
                Answer::Failed => {
                    return Err(Unread::transient(
                        "Chrome Safe Storage 尚未授权、等待系统弹窗，或 Cookie 不可解密",
                    ))
                }
                _ => {}
            }
        }
    }
    let id=identity.ok_or_else(||Unread::SignedOut("Chrome Default 中未找到 Gemini 的 Google 登录会话，请在该浏览器登录 gemini.google.com/usage".into()))?;
    Ok((parts.join("; "), id))
}
fn parse(value: &Value, id: &str, now: i64) -> Result<Reading, Unread> {
    let entries = value
        .as_array()
        .ok_or_else(|| Unread::Failed("Gemini App 额度响应格式已改变".into()))?;
    let data = entries
        .iter()
        .map(|v| &v["data"])
        .find(|v| v.get("viewer").is_some())
        .ok_or_else(|| Unread::Failed("Gemini App 响应未提供 viewer".into()))?;
    if data["viewer"].is_null() {
        return Err(Unread::SignedOut("Chrome 的 Gemini 登录会话已过期".into()));
    }
    let info = &data["viewer"]["rpcs"]["getUsageInfo"];
    let pools = info["pools"]
        .as_array()
        .ok_or_else(|| Unread::Failed("Gemini App 响应未提供额度池".into()))?;
    let observed =
        crate::iso(now).ok_or_else(|| Unread::Failed("Gemini App 采样时间无效".into()))?;
    let mut reading = Reading::empty("gemini");
    for (kind, key, seconds) in [
        ("GXU_FIVE_HOURLY", "5h", 18000),
        ("GXU_WEEKLY", "7d", 604800),
    ] {
        let matching = pools
            .iter()
            .filter(|p| p["poolType"] == kind)
            .collect::<Vec<_>>();
        if matching.len() > 1 {
            return Err(Unread::Failed(
                "Gemini App 返回重复额度池，未猜测合并".into(),
            ));
        }
        let Some(pool) = matching.first() else {
            continue;
        };
        let Some(fraction) = pool["percentageUsed"]
            .as_f64()
            .filter(|v| v.is_finite() && (0.0..=1.0).contains(v))
        else {
            continue;
        };
        let used = fraction * 100.0;
        let reset = pool["gxu"]["windowRefreshesAt"]
            .as_str()
            .and_then(|s| chrono::DateTime::parse_from_rfc3339(s).ok())
            .filter(|d| d.timestamp() > 0)
            .map(|d| d.to_rfc3339());
        reading.quotas.push(json!({"id":format!("{id}:{key}"),"vendor":"gemini","accountId":id,
            "account":"Gemini App · Chrome","name":format!("Gemini App · {key}"),"shortLabel":key,
            "usedPercent":used,"status":status(used),"observedAt":observed,"resetAt":reset,
            "source":"gemini_app_web","consumerSource":"gemini","allModels":true,"windowDurationSeconds":seconds}));
    }
    if reading.quotas.is_empty() {
        return Err(Unread::transient(
            "当前 Chrome 账号未返回有效 Gemini App 5h/7d 额度，未使用 CLI 或 Antigravity 代替",
        ));
    }
    reading.account = Some(
        json!({"id":id,"provider":"gemini","label":"Gemini App · Chrome Default",
        "identity":"local-home","source":"gemini_app_web","plan":if info["subscriptionTier"]=="TIER1"{Some("pro")}else{None}}),
    );
    Ok(reading)
}
fn collect(host: &dyn Host) -> Result<Reading, Unread> {
    if host.quota_reading("gemini") == crate::account::QuotaReading::Off {
        return Ok(Reading::empty("gemini"));
    }
    let choice = host
        .read_own("gemini-auth-source.json", 4096)
        .found()
        .filter(|b| b.len() <= 4096)
        .and_then(|b| serde_json::from_slice::<Value>(&b).ok());
    if !choice.is_some_and(|v| {
        v["source"] == "chrome" && v["profile"] == "Default" && v["consent"] == true
    }) {
        return Err(Unread::Failed("Gemini App 需要用户明确选择 Chrome 登录会话来源；不读取原生受保护钥匙串，也不使用辅助功能".into()));
    }
    let (cookie, id) = cookies(host)?;
    // The native transport starts a bounded read-only job. Cookie headers stay
    // in process memory and are never included in its result or saved cache.
    let _ = host.native(
        "gemini",
        "SyncHistory",
        &json!({"cookie":cookie,"accountId":id}),
    );

    let result = host
        .http_json(&HttpRequest {
            url: URL,
            secrets: &[("Cookie", &cookie)],
            headers: &[
                ("Accept", "application/json"),
                ("Referer", "https://gemini.google.com/usage"),
            ],
            body: None,
            timeout: Duration::from_secs(15),
        })
        .map_err(|e| match e {
            HttpFailure::Status(401 | 403) => {
                Unread::SignedOut("Chrome 的 Gemini App 登录会话已过期或无访问权限".into())
            }
            other => other.unread(),
        })?;
    let mut reading = parse(&result, &id, chrono::Utc::now().timestamp_millis())?;
    if let Some(cache) = host
        .read_own(super::history::CACHE, 1024 * 1024)
        .found()
        .and_then(|bytes| serde_json::from_slice::<Value>(&bytes).ok())
    {
        if cache["accountId"] == id {
            reading.session_records = super::history::records(&cache);
            if let Some(account) = reading.account.as_mut() {
                account["history"] = super::history::summary(&cache);
            }
        }
    }
    Ok(reading)
}
fn read(host: &dyn Host) -> Result<Reading, Unread> {
    let result = collect(host);
    let status = json!({"checkedAt":chrono::Utc::now().to_rfc3339(),"source":"chrome-gemini-app",
        "ready":result.is_ok(),"windows":result.as_ref().map(|r|r.quotas.len()).unwrap_or(0),
        "error":result.as_ref().err().map(Unread::reason)});
    let _ = host.write_own("gemini-desktop-status.json", status.to_string().as_bytes());
    result
}
#[cfg(test)]
mod tests {
    use super::*;
    fn response() -> Value {
        json!([{"data":{"viewer":{"rpcs":{"getUsageInfo":{"subscriptionTier":"TIER1","pools":[
            {"poolType":"GXU_FIVE_HOURLY","percentageUsed":0.0,"gxu":{"windowRefreshesAt":"2026-11-30T08:08:00Z"}},
            {"poolType":"GXU_WEEKLY","percentageUsed":0.84,"gxu":{"windowRefreshesAt":"2026-12-02T09:08:00Z"}}
        ]}}}}}])
    }
    #[test]
    fn fractions_and_dates_are_reported_once_not_estimated() {
        let mut v = response();
        let r = parse(&v, "web-one", 1796010000000).unwrap();
        assert_eq!(r.quotas[0]["usedPercent"], 0.0);
        assert_eq!(r.quotas[1]["usedPercent"], 84.0);
        assert_eq!(r.quotas[1]["resetAt"], "2026-12-02T09:08:00+00:00");
        v[0]["data"]["viewer"]["rpcs"]["getUsageInfo"]["pools"][1]["percentageUsed"] = json!(84);
        assert_eq!(parse(&v, "web-one", 1796010000000).unwrap().quotas.len(), 1);
        assert!(parse(&json!([{"data":{"viewer":null}}]), "web-one", 1796010000000).is_err());
    }
    #[test]
    fn no_credential_read_without_explicit_source_consent() {
        let host = crate::account::fake::FakeHost::new("/test");
        assert!(read(&host).is_err());
        assert!(host.asked.borrow().is_empty());
        assert!(host.sent.borrow().is_empty());
        assert!(host.started.borrow().is_empty());
        assert!(host.read.borrow().is_empty());
    }
    #[test]
    fn selected_chrome_session_sends_only_google_cookie_and_never_cli_or_native() {
        let mut host = crate::account::fake::FakeHost::new("/test");
        host.own.borrow_mut().insert(
            "gemini-auth-source.json".into(),
            json!({"source":"chrome","profile":"Default","consent":true})
                .to_string()
                .into_bytes(),
        );
        host.cookies.insert(
            format!("{APP}|google.com|__Secure-1PSID"),
            Answer::Found("synthetic-session-not-real".into()),
        );
        host.web.insert(URL.into(), Ok(response()));
        let r = read(&host).unwrap();
        assert_eq!(r.quotas.len(), 2);
        assert!(host.started.borrow().is_empty());
        assert!(host.natives.is_empty());
        assert_eq!(host.sent.borrow().len(), 1);
    }
}
