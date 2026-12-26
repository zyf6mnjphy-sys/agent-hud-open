//! Gemini Desktop 1.150.3.1601 Core Data ChatInfo2.store schema. Query only
//! conversation IDs and timestamps, never ZENCRYPTEDPROTOBYTES. There are no
//! plaintext model, token or remaining-quota columns in the observed schema.
use crate::{
    transcript::records::{Page, Record},
    Usage,
};
use rusqlite::Connection;
pub fn read(db: &Connection) -> rusqlite::Result<Page> {
    let mut statement = db.prepare(
        "SELECT c.ZCHATUUID, max(coalesce(c.ZLASTUPDATEDTIME,0), max(m.ZCREATEDTIME))
         FROM ZCHATINFOSTOREDMODEL c JOIN ZCHATMESSAGESTOREDMODEL m ON m.ZCHATUUID=c.ZCHATUUID
         WHERE c.ZCHATUUID IS NOT NULL GROUP BY c.ZCHATUUID ORDER BY c.ZCHATUUID",
    )?;
    let records = statement
        .query_map([], |row| {
            let id: String = row.get(0)?;
            let seconds: f64 = row.get(1)?;
            // NSDate / Core Data seconds since 2001-01-01, not Unix seconds.
            let ms = (seconds + 978_307_200.0) * 1000.0;
            if !seconds.is_finite() || seconds <= 0.0 || ms > i64::MAX as f64 {
                return Err(rusqlite::Error::InvalidQuery);
            }
            Ok(Record {
                id: format!("gemini-desktop:{id}"),
                title: None,
                title_fallback: Some("Gemini Desktop".into()),
                cwd: None,
                model: "Unknown".into(),
                key: "desktop-metadata".into(),
                at: ms as i64,
                usage: Usage::default(),
                parent: None,
                archived: None,
                updated: Some(ms as i64),
                duration_ms: None,
            })
        })?
        .collect::<rusqlite::Result<Vec<_>>>()?;
    Ok(Page {
        records,
        cursor: None,
        watermark: None,
    })
}
#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn metadata_keeps_real_times_without_guessing_usage_or_reading_ciphertext() {
        let db = Connection::open_in_memory().unwrap();
        // Deliberately no encrypted columns: the adapter must not query them.
        db.execute_batch(
            "CREATE TABLE ZCHATINFOSTOREDMODEL(ZCHATUUID TEXT,ZLASTUPDATEDTIME REAL);
            CREATE TABLE ZCHATMESSAGESTOREDMODEL(ZCHATUUID TEXT,ZCREATEDTIME REAL);
            INSERT INTO ZCHATINFOSTOREDMODEL VALUES('empty',800000000),('chat',800000000);
            INSERT INTO ZCHATMESSAGESTOREDMODEL VALUES('chat',800000001),('chat',800000002);",
        )
        .unwrap();
        let page = read(&db).unwrap();
        assert_eq!(page.records.len(), 1);
        let r = &page.records[0];
        assert_eq!(r.id, "gemini-desktop:chat");
        assert_eq!(r.at, 1_778_307_202_000);
        assert_eq!(r.usage.total(), 0);
        assert_eq!(r.model, "Unknown");
    }
    #[test]
    #[ignore = "explicit local Desktop metadata audit; no encrypted payloads or credentials"]
    fn local_desktop_metadata() {
        let path = std::path::PathBuf::from(std::env::var_os("HOME").unwrap())
            .join("Library/Caches/com.google.GeminiMacOS/Gemini/user1/ChatInfo2.store");
        let db = crate::sqlite::ReadOnlyDatabase::open(&path).unwrap();
        let page = read(&db.connection).unwrap();
        println!("Gemini Desktop: {} nonempty local conversation headers; numeric usage and quota unavailable",page.records.len());
        assert!(page
            .records
            .iter()
            .all(|r| r.usage.total() == 0 && r.model == "Unknown"));
    }
}
