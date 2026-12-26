//! Per-user LaunchAgent fallback for macOS builds whose `SMAppService`
//! main-app item is unavailable (for example ad-hoc signed local builds).
use std::{
    fs,
    path::{Path, PathBuf},
};

const MARKER: &str = "<!-- Agent HUD autostart -->";

fn directory() -> Result<PathBuf, String> {
    std::env::var_os("HOME")
        .filter(|value| !value.is_empty())
        .map(|home| PathBuf::from(home).join("Library/LaunchAgents"))
        .ok_or_else(|| "User LaunchAgents directory is unavailable".into())
}

fn plist_path(dir: &Path, identifier: &str) -> Result<PathBuf, String> {
    if identifier.is_empty()
        || identifier.contains(['/', '\\', '\0', '\n', '\r'])
        || identifier.contains("..")
    {
        return Err("The application identifier cannot be used for a LaunchAgent".into());
    }
    Ok(dir.join(format!("{identifier}.plist")))
}

fn escape_xml(value: &str) -> Result<String, String> {
    if value.contains(['\0', '\n', '\r']) {
        return Err("The LaunchAgent value contains invalid control characters".into());
    }
    let mut escaped = String::with_capacity(value.len());
    for ch in value.chars() {
        match ch {
            '&' => escaped.push_str("&amp;"),
            '<' => escaped.push_str("&lt;"),
            '>' => escaped.push_str("&gt;"),
            '"' => escaped.push_str("&quot;"),
            '\'' => escaped.push_str("&apos;"),
            _ => escaped.push(ch),
        }
    }
    Ok(escaped)
}

pub(super) fn render_plist(identifier: &str, bundle: &Path) -> Result<String, String> {
    let label = escape_xml(identifier)?;
    let path = bundle
        .to_str()
        .ok_or("The application bundle path is not valid UTF-8")?;
    let path = escape_xml(path)?;
    Ok(format!(
        "<?xml version=\"1.0\" encoding=\"UTF-8\"?>\n\
         <!DOCTYPE plist PUBLIC \"-//Apple//DTD PLIST 1.0//EN\" \"http://www.apple.com/DTDs/PropertyList-1.0.dtd\">\n\
         {MARKER}\n\
         <plist version=\"1.0\">\n\
         <dict>\n\
         \t<key>Label</key>\n\
         \t<string>{label}</string>\n\
         \t<key>ProgramArguments</key>\n\
         \t<array>\n\
         \t\t<string>/usr/bin/open</string>\n\
         \t\t<string>-g</string>\n\
         \t\t<string>-a</string>\n\
         \t\t<string>{path}</string>\n\
         \t\t<string>--args</string>\n\
         \t\t<string>--background</string>\n\
         \t</array>\n\
         \t<key>RunAtLoad</key>\n\
         \t<true/>\n\
         \t<key>KeepAlive</key>\n\
         \t<false/>\n\
         \t<key>LimitLoadToSessionType</key>\n\
         \t<string>Aqua</string>\n\
         </dict>\n\
         </plist>\n"
    ))
}

fn is_owned(content: &str) -> bool {
    content.contains(MARKER)
}

pub(super) fn is_installed(identifier: &str, bundle: &Path) -> bool {
    directory()
        .ok()
        .is_some_and(|dir| is_installed_in(&dir, identifier, bundle))
}

fn is_installed_in(dir: &Path, identifier: &str, bundle: &Path) -> bool {
    let Ok(path) = plist_path(dir, identifier) else {
        return false;
    };
    let Ok(expected) = render_plist(identifier, bundle) else {
        return false;
    };
    fs::read_to_string(path).is_ok_and(|content| content == expected)
}

pub(super) fn install(identifier: &str, bundle: &Path) -> Result<(), String> {
    install_in(&directory()?, identifier, bundle)
}

fn install_in(dir: &Path, identifier: &str, bundle: &Path) -> Result<(), String> {
    let path = plist_path(dir, identifier)?;
    if let Ok(existing) = fs::read_to_string(&path) {
        if !is_owned(&existing) {
            return Err(
                "The LaunchAgent file belongs to another application; it was not changed".into(),
            );
        }
    }
    let content = render_plist(identifier, bundle)?;
    fs::create_dir_all(dir).map_err(|_| "The LaunchAgents directory is unavailable")?;
    let temporary = dir.join(format!(".{identifier}.{}.tmp", std::process::id()));
    fs::write(&temporary, content).map_err(|_| "The LaunchAgent entry could not be written")?;
    if let Err(error) = fs::rename(&temporary, &path) {
        let _ = fs::remove_file(&temporary);
        return Err(format!(
            "The LaunchAgent entry could not be committed: {error}"
        ));
    }
    Ok(())
}

pub(super) fn remove(identifier: &str) -> Result<(), String> {
    remove_in(&directory()?, identifier)
}

fn remove_in(dir: &Path, identifier: &str) -> Result<(), String> {
    let path = plist_path(dir, identifier)?;
    match fs::read_to_string(&path) {
        Ok(existing) => {
            if !is_owned(&existing) {
                return Err(
                    "The LaunchAgent file belongs to another application; it was not removed"
                        .into(),
                );
            }
            fs::remove_file(&path).map_err(|_| "The LaunchAgent entry could not be removed".into())
        }
        Err(error) if error.kind() == std::io::ErrorKind::NotFound => Ok(()),
        Err(_) => Err("The LaunchAgent entry could not be inspected".into()),
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn install_detect_update_and_remove_launch_agent() {
        let dir = tempfile::tempdir().unwrap();
        let identifier = "local.personal.agentquota";
        let app = Path::new("/Applications/Agent HUD Personal.app");

        assert!(!is_installed_in(dir.path(), identifier, app));
        install_in(dir.path(), identifier, app).unwrap();
        assert!(is_installed_in(dir.path(), identifier, app));

        let plist = dir.path().join("local.personal.agentquota.plist");
        let output = std::process::Command::new("/usr/bin/plutil")
            .args(["-lint", plist.to_str().unwrap()])
            .output()
            .unwrap();
        assert!(
            output.status.success(),
            "plutil -lint failed: {}",
            String::from_utf8_lossy(&output.stderr)
        );

        let moved = Path::new("/Users/alice/Applications/Agent HUD & Personal.app");
        assert!(!is_installed_in(dir.path(), identifier, moved));
        install_in(dir.path(), identifier, moved).unwrap();
        assert!(is_installed_in(dir.path(), identifier, moved));
        let text = fs::read_to_string(&plist).unwrap();
        assert!(text.contains("Agent HUD &amp; Personal.app"));
        assert!(text.contains("<string>--background</string>"));

        let output = std::process::Command::new("/usr/bin/plutil")
            .args(["-lint", plist.to_str().unwrap()])
            .output()
            .unwrap();
        assert!(output.status.success());

        remove_in(dir.path(), identifier).unwrap();
        assert!(!plist.exists());
        // Removing again is a no-op.
        remove_in(dir.path(), identifier).unwrap();
    }

    #[test]
    fn refuses_to_overwrite_or_remove_foreign_launch_agent() {
        let dir = tempfile::tempdir().unwrap();
        let identifier = "local.personal.agentquota";
        let plist = dir.path().join("local.personal.agentquota.plist");
        fs::write(&plist, "<plist><dict></dict></plist>").unwrap();

        let app = Path::new("/Applications/Agent HUD Personal.app");
        assert!(!is_installed_in(dir.path(), identifier, app));
        assert!(install_in(dir.path(), identifier, app).is_err());
        assert!(remove_in(dir.path(), identifier).is_err());
        assert_eq!(
            fs::read_to_string(&plist).unwrap(),
            "<plist><dict></dict></plist>"
        );
    }

    #[test]
    fn rejects_invalid_identifier_and_control_characters() {
        let dir = tempfile::tempdir().unwrap();
        assert!(install_in(dir.path(), "../escape", Path::new("/Applications/A.app")).is_err());
        assert!(render_plist("ok.id", Path::new("/Applications/Bad\nPath.app")).is_err());
    }
}
