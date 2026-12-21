#![windows_subsystem = "windows"]

use serde_json::{json, Value};
use std::io::{self, Write};
use std::sync::Mutex;

fn exchange(action: &str, request: Value) -> Result<Value, String> {
    static PIPE: Mutex<()> = Mutex::new(());
    let _guard = PIPE.try_lock().map_err(|_| "正在处理其他操作")?;
    let mut output = io::stdout().lock();
    writeln!(output, "{}", json!({"action":action,"data":request})).map_err(|e| e.to_string())?;
    output.flush().map_err(|e| e.to_string())?;
    let mut line = String::new();
    io::stdin()
        .read_line(&mut line)
        .map_err(|e| e.to_string())?;
    let response: Value = serde_json::from_str(&line).map_err(|e| e.to_string())?;
    if let Some(error) = response["error"].as_str() {
        return Err(error.to_string());
    }
    Ok(response)
}

fn main() {
    let mode = std::env::args().nth(1).unwrap_or_default();
    if mode == "--check" {
        let result = exchange("status", json!({})).and_then(|state| {
            let learning = exchange("learning", json!({}))?;
            if !learning["rows"].is_array()
                || !learning["status"].is_string()
                || !learning["version"].is_string()
                || learning["hasData"] != false
            {
                return Err("Unexpected learning records after clear".into());
            }
            let mut settings = state["options"].clone();
            settings["Documents"] = state["documents"].clone();
            settings["Documents"]["weasel"]["patch"]["style/layout"]["candidate_spacing"] =
                json!(21);
            settings["Documents"]["weasel"]["patch"]["style/mark_text"] = json!("中文");
            let mut progress = exchange(
                "apply",
                json!({"settings":settings,"documents":state["documents"]}),
            )?;
            while progress["busy"] == true {
                std::thread::sleep(std::time::Duration::from_millis(40));
                progress = exchange("job-progress", json!({}))?;
            }
            exchange("status", json!({}))
        });
        let success = result
            .is_ok_and(|state| state["documents"]["weasel"]["patch"]["style/mark_text"] == "中文");
        std::process::exit(if success { 0 } else { 1 });
    }
    tauri::Builder::default()
        .setup(move |app| {
            use tauri::Manager;
            if mode != "--manager" {
                app.get_webview_window("main")
                    .unwrap()
                    .set_title("Miro 拼音 · 预览")?;
            }
            Ok(())
        })
        .invoke_handler(tauri::generate_handler![manage])
        .run(tauri::generate_context!())
        .expect("Miro preview startup failed");
}

#[tauri::command]
async fn manage(action: String, request: Value) -> Result<Value, String> {
    if std::env::args().nth(1).as_deref() != Some("--manager") {
        return Err("preview".to_owned());
    }
    tauri::async_runtime::spawn_blocking(move || exchange(&action, request))
        .await
        .map_err(|e| e.to_string())?
}
