//! Earshot for Windows: a transparent always-on-top subtitle window fed by the session, and a small control
//! window (start / stop, source, translation on or off, lock the subtitle window so clicks pass through).

#![cfg_attr(not(debug_assertions), windows_subsystem = "windows")]

mod session;

use std::sync::{Arc, Mutex};

use earshot_core::transcript::SubtitleText;
use earshot_engine::capture::Source;
use earshot_engine::download::{
    fetch_sense_voice_model, fetch_streaming_model, sense_voice_model_ready, streaming_model_ready,
};
use earshot_engine::subtitles;
use serde::Serialize;
use session::{Session, Sink, Snapshot};
use tauri::menu::{Menu, MenuItem};
use tauri::tray::TrayIconBuilder;
use tauri::{AppHandle, Emitter, Manager, State, WindowEvent};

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

/// Whether both recognizers are installed; without the streaming one Start can't work, and without SenseVoice
/// the finals stay as the streaming model heard them.
#[tauri::command]
fn models_ready() -> bool {
    streaming_model_ready() && sense_voice_model_ready()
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
            let mut progress = |received: u64, total: Option<u64>| {
                // Once per megabyte is plenty for a progress bar.
                if received.abs_diff(last) >= 1 << 20 {
                    last = received;
                    let _ =
                        app.emit("download", DownloadProgress { received, total, done: false, error: None });
                }
            };
            let result =
                fetch_streaming_model(&mut progress).and_then(|_| fetch_sense_voice_model(&mut progress));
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

#[derive(Clone, Serialize)]
#[serde(rename_all = "camelCase")]
struct SubtitleProgress {
    file: String,
    fraction: f32,
    done: bool,
    written: Vec<String>,
    error: Option<String>,
}

/// Makes subtitle files for each of `paths` in turn on a thread, reporting "subtitles" events: progress per
/// file, then the files written or the error.
#[tauri::command]
fn make_subtitles(app: AppHandle, paths: Vec<String>, target: String) {
    std::thread::Builder::new()
        .name("earshot-subtitles".into())
        .spawn(move || {
            for path in paths {
                let name = std::path::Path::new(&path)
                    .file_name()
                    .map(|n| n.to_string_lossy().into_owned())
                    .unwrap_or(path.clone());
                let reporter = app.clone();
                let file = name.clone();
                let mut last = -1.0f32;
                let result = subtitles::make(std::path::Path::new(&path), &target, None, &mut |fraction| {
                    if fraction - last >= 0.02 {
                        last = fraction;
                        let _ = reporter.emit(
                            "subtitles",
                            SubtitleProgress {
                                file: file.clone(),
                                fraction,
                                done: false,
                                written: vec![],
                                error: None,
                            },
                        );
                    }
                });
                let progress = match result {
                    Ok(written) => SubtitleProgress {
                        file: name,
                        fraction: 1.0,
                        done: true,
                        written: [Some(written.names.translated), written.names.bilingual]
                            .into_iter()
                            .flatten()
                            .map(|p| p.display().to_string())
                            .collect(),
                        error: None,
                    },
                    Err(error) => SubtitleProgress {
                        file: name,
                        fraction: 1.0,
                        done: true,
                        written: vec![],
                        error: Some(error.to_string()),
                    },
                };
                let _ = app.emit("subtitles", progress);
            }
        })
        .expect("subtitle thread");
}

/// The transcript so far as SRT (original over translation).
#[tauri::command]
fn export_srt(app: AppHandle, state: State<'_, AppState>) -> String {
    state.with_session(&app, |session| session.transcript().to_srt(SubtitleText::Bilingual))
}

/// The tray: start or stop, bring the control window back, show or hide the subtitles, quit. Closing the
/// control window only hides it, so subtitles keep running in the background; Quit is the way out.
fn install_tray(app: &AppHandle) -> tauri::Result<()> {
    let toggle = MenuItem::with_id(app, "toggle", "Start / Stop", true, None::<&str>)?;
    let show = MenuItem::with_id(app, "show", "Show Earshot", true, None::<&str>)?;
    let subtitles = MenuItem::with_id(app, "subtitles", "Show / Hide Subtitles", true, None::<&str>)?;
    let quit = MenuItem::with_id(app, "quit", "Quit Earshot", true, None::<&str>)?;
    let menu = Menu::with_items(app, &[&toggle, &show, &subtitles, &quit])?;
    let mut tray =
        TrayIconBuilder::with_id("earshot").menu(&menu).show_menu_on_left_click(true).tooltip("Earshot");
    if let Some(icon) = app.default_window_icon() {
        tray = tray.icon(icon.clone());
    }
    tray.on_menu_event(|app, event| match event.id().as_ref() {
        "toggle" => {
            let state: State<'_, AppState> = app.state();
            let handle = app.clone();
            state.with_session(&handle, |session| {
                if session.is_listening() {
                    session.stop();
                } else if let Err(error) = session.start(Source::SystemAudio) {
                    eprintln!("couldn't start from the tray: {error}");
                }
            });
        }
        "show" => {
            if let Some(window) = app.get_webview_window("main") {
                let _ = window.show();
                let _ = window.set_focus();
            }
        }
        "subtitles" => {
            if let Some(window) = app.get_webview_window("overlay") {
                let visible = window.is_visible().unwrap_or(false);
                let _ = if visible { window.hide() } else { window.show() };
            }
        }
        "quit" => app.exit(0),
        _ => {}
    })
    .build(app)?;
    Ok(())
}

fn main() {
    tauri::Builder::default()
        .plugin(tauri_plugin_dialog::init())
        .manage(AppState { session: Mutex::new(None) })
        .on_window_event(|window, event| {
            if window.label() == "main" {
                if let WindowEvent::CloseRequested { api, .. } = event {
                    api.prevent_close();
                    let _ = window.hide();
                }
            }
        })
        .invoke_handler(tauri::generate_handler![
            start,
            stop,
            snapshot,
            set_translate,
            set_overlay_locked,
            set_overlay_visible,
            export_srt,
            models_ready,
            download_models,
            make_subtitles
        ])
        .setup(|app| {
            // Loads the models in the background so the first Start is quick.
            let handle = app.handle().clone();
            let state: State<'_, AppState> = app.state();
            state.with_session(&handle, |_| {});
            install_tray(&handle)?;
            Ok(())
        })
        .run(tauri::generate_context!())
        .expect("error while running Earshot");
}
