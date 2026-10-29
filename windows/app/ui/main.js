// The control window: talks to the Rust side through Tauri's global API (no bundler).
const { invoke } = window.__TAURI__.core;
const { listen } = window.__TAURI__.event;

const toggle = document.getElementById("toggle");
const status = document.getElementById("status");
const transcript = document.getElementById("transcript");
let listening = false;

function render(snapshot) {
  listening = snapshot.listening;
  toggle.textContent = listening ? "Stop" : "Start";
  status.textContent = snapshot.status;
  transcript.replaceChildren(
    ...snapshot.segments.map((segment) => {
      const item = document.createElement("div");
      item.className = segment.state === "final" ? "segment" : "segment partial";
      const text = document.createElement("div");
      text.textContent = segment.text;
      item.append(text);
      if (segment.translation) {
        const translation = document.createElement("div");
        translation.className = "translation";
        translation.textContent = segment.translation;
        item.append(translation);
      }
      return item;
    }),
  );
}

toggle.addEventListener("click", async () => {
  try {
    if (listening) {
      await invoke("stop");
    } else {
      await invoke("start", { source: document.getElementById("source").value });
    }
  } catch (error) {
    status.textContent = String(error);
  }
});
document.getElementById("translate").addEventListener("change", (event) => invoke("set_translate", { on: event.target.checked }));
document.getElementById("overlay-visible").addEventListener("change", (event) => invoke("set_overlay_visible", { visible: event.target.checked }));
document.getElementById("overlay-locked").addEventListener("change", (event) => invoke("set_overlay_locked", { locked: event.target.checked }));
document.getElementById("copy-srt").addEventListener("click", async () => {
  const srt = await invoke("export_srt");
  await navigator.clipboard.writeText(srt);
  status.textContent = "Copied the subtitles as SRT.";
});

listen("snapshot", (event) => render(event.payload));
invoke("snapshot").then(render);

// Subtitle files for chosen videos; progress and results arrive as "subtitles" events.
const jobs = document.getElementById("subtitle-jobs");
const jobRows = new Map();
function jobRow(file) {
  if (!jobRows.has(file)) {
    const row = document.createElement("div");
    row.className = "job";
    const label = document.createElement("span");
    label.textContent = file;
    const bar = document.createElement("progress");
    bar.max = 100;
    bar.value = 0;
    const result = document.createElement("span");
    result.className = "result";
    row.append(label, bar, result);
    jobs.append(row);
    jobRows.set(file, { bar, result });
  }
  return jobRows.get(file);
}
document.getElementById("choose-videos").addEventListener("click", async () => {
  const chosen = await window.__TAURI__.dialog.open({
    multiple: true,
    filters: [{ name: "Video or audio", extensions: ["mp4", "m4v", "mov", "mkv", "mp3", "m4a", "wav", "ogg", "flac"] }],
  });
  if (!chosen) return;
  const paths = Array.isArray(chosen) ? chosen : [chosen];
  invoke("make_subtitles", { paths, target: document.getElementById("subtitle-target").value });
});
listen("subtitles", (event) => {
  const { file, fraction, done, written, error } = event.payload;
  const row = jobRow(file);
  row.bar.value = Math.round(fraction * 100);
  if (done) row.result.textContent = error ? error : `→ ${written.map((p) => p.split(/[\\/]/).pop()).join(", ")}`;
});

// Subtitle style: kept in this window's storage and sent to the subtitle window as a "style" event.
const { emit } = window.__TAURI__.event;
const styleInputs = {
  size: document.getElementById("style-size"),
  original: document.getElementById("style-original"),
  opacity: document.getElementById("style-opacity"),
  lines: document.getElementById("style-lines"),
};
const defaultStyle = { size: 26, original: true, opacity: 62, lines: 2 };
function loadStyle() {
  try {
    return { ...defaultStyle, ...JSON.parse(localStorage.getItem("subtitleStyle") || "{}") };
  } catch {
    return { ...defaultStyle };
  }
}
function currentStyle() {
  return {
    size: Number(styleInputs.size.value),
    original: styleInputs.original.checked,
    opacity: Number(styleInputs.opacity.value),
    lines: Number(styleInputs.lines.value),
  };
}
function showStyle(style) {
  styleInputs.size.value = style.size;
  styleInputs.original.checked = style.original;
  styleInputs.opacity.value = style.opacity;
  styleInputs.lines.value = String(style.lines);
}
function publishStyle() {
  const style = currentStyle();
  try {
    localStorage.setItem("subtitleStyle", JSON.stringify(style));
  } catch {}
  emit("style", style);
}
for (const input of Object.values(styleInputs)) input.addEventListener("input", publishStyle);
showStyle(loadStyle());
// The subtitle window asks for the style when it opens.
listen("style-wanted", () => emit("style", currentStyle()));
publishStyle();

// First run: the recognizer is downloaded on demand; Start waits for it.
const download = document.getElementById("download");
const downloadButton = document.getElementById("download-button");
const downloadProgress = document.getElementById("download-progress");
async function checkModels() {
  const ready = await invoke("models_ready");
  download.classList.toggle("hidden", ready);
  toggle.disabled = !ready;
}
downloadButton.addEventListener("click", () => {
  downloadButton.disabled = true;
  downloadProgress.classList.remove("hidden");
  invoke("download_models");
});
listen("download", (event) => {
  const { received, total, done, error } = event.payload;
  if (error) {
    status.textContent = error;
    downloadButton.disabled = false;
    downloadProgress.classList.add("hidden");
    return;
  }
  if (done) {
    status.textContent = "Recognizer installed.";
    checkModels();
    return;
  }
  if (total) downloadProgress.value = Math.round((received / total) * 100);
  status.textContent = `Downloading… ${Math.round(received / 1048576)} MB${total ? ` of ${Math.round(total / 1048576)}` : ""}`;
});
checkModels();
