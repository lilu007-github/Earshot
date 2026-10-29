//! Earshot for Windows: a transparent always-on-top subtitle window fed by the session, and a small control
//! window (start / stop, source, translation on or off, lock the subtitle window so clicks pass through).

#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod session;

use std::sync::{Arc, Mutex};

use earshot_core::transcript::SubtitleText;
use earshot_engine::capture::Source;
use earshot_engine::download::{fetch_streaming_model, streaming_model_ready};
use serde::Serialize;
use session::{Session, Sink, Snapshot};
use tauri::{AppHandle, Emitter, Manager, State};

/// Sends every change to both windows as a "snapshot" event.
struct WindowSink(AppHandle);

impl Sink for WindowSink {
    fn changed(&self, snapshot: Snapshot) {
        let _ = self.0.emit("snapshot", snapshot);
    }
}

struct AppState {
    session: Mutex<Option<Session>>,
}

impl AppState {
    fn with_session<T>(&self, app: &AppHandle, f: impl FnOnce(&mut Session) -> T) -> T {
        let mut guard = self.session.lock().unwrap_or_else(|e| e.into_inner());
        let session = guard.get_or_insert_with(|| Session::new(Arc::new(WindowSink(app.clone()))));
        f(session)
    }
}

#[tauri::command]
fn start(app: AppHandle, state: State<'_, AppState>, source: String) -> Result<(), String> {
    let source = if source == "microphone" { Source::Microphone } else { Source::SystemAudio };
    state.with_session(&app, |session| session.start(source))
}

#[tauri::command]
fn stop(app: AppHandle, state: State<'_, AppState>) {
    state.with_session(&app, |session| session.stop());
}

#[tauri::command]
fn snapshot(app: AppHandle, state: State<'_, AppState>) -> Snapshot {
    state.with_session(&app, |session| session.snapshot())
}

#[tauri::command]
fn set_translate(app: AppHandle, state: State<'_, AppState>, on: bool) {
    state.with_session(&app, |session| *session.translate.lock().unwrap_or_else(|e| e.into_inner()) = on);
}

/// Locked: the subtitle window ignores the mouse, so clicks reach the video under it.
#[tauri::command]
fn set_overlay_locked(app: AppHandle, locked: bool) -> Result<(), String> {
    let window = app.get_webview_window("overlay").ok_or("no subtitle window")?;
    window.set_ignore_cursor_events(locked).map_err(|e| e.to_string())
}

#[tauri::command]
fn set_overlay_visible(app: AppHandle, visible: bool) -> Result<(), String> {
    let window = app.get_webview_window("overlay").ok_or("no subtitle window")?;
    if visible { window.show() } else { window.hide() }.map_err(|e| e.to_string())
}

/// Whether the bundled recognizer is installed; without it Start can't work.
#[tauri::command]
fn models_ready() -> bool {
    streaming_model_ready()
}

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct DownloadProgress {
    received: u64,
    total: Option<u64>,
    done: bool,
    error: Option<String>,
}

/// Downloads the bundled recognizer on a thread, reporting "download" events to the windows.
#[tauri::command]
fn download_models(app: AppHandle) {
    std::thread::Builder::new()
        .name("earshot-download".into())
        .spawn(move || {
            let mut last = 0u64;
            let result = fetch_streaming_model(&mut |received, total| {
                // Once per megabyte is plenty for a progress bar.
                if received - last >= 1 << 20 {
                    last = received;
                    let _ =
                        app.emit("download", DownloadProgress { received, total, done: false, error: None });
                }
            });
            let progress = match result {
                Ok(_) => DownloadProgress { received: last, total: None, done: true, error: None },
                Err(error) => DownloadProgress {
                    received: last,
                    total: None,
                    done: true,
                    error: Some(error.to_string()),
                },
            };
            let _ = app.emit("download", progress);
        })
        .expect("download thread");
}

/// The transcript so far as SRT (original over translation).
#[tauri::command]
fn export_srt(app: AppHandle, state: State<'_, AppState>) -> String {
    state.with_session(&app, |session| session.transcript().to_srt(SubtitleText::Bilingual))
}

fn main() {
    tauri::Builder::default()
        .manage(AppState { session: Mutex::new(None) })
        .invoke_handler(tauri::generate_handler![
            start,
            stop,
            snapshot,
            set_translate,
            set_overlay_locked,
            set_overlay_visible,
            export_srt,
            models_ready,
            download_models
        ])
        .setup(|app| {
            // Loads the models in the background so the first Start is quick.
            let handle = app.handle().clone();
            let state: State<'_, AppState> = app.state();
            state.with_session(&handle, |_| {});
            Ok(())
        })
        .run(tauri::generate_context!())
        .expect("error while running Earshot");
}
