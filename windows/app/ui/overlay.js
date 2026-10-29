// The subtitle window: the newest sentences, the partial dimmer, the translation under each; the window
// drags by its background while unlocked.
const { invoke } = window.__TAURI__.core;
const { listen } = window.__TAURI__.event;
const { getCurrentWindow } = window.__TAURI__.window;

const { emit } = window.__TAURI__.event;

const lines = document.getElementById("lines");
let style = { size: 26, original: true, opacity: 62, lines: 2 };
let lastSnapshot = { segments: [] };

function applyStyle(next) {
  style = { ...style, ...next };
  document.documentElement.style.setProperty("--size", `${style.size}px`);
  document.documentElement.style.setProperty("--box", `rgba(0, 0, 0, ${style.opacity / 100})`);
  render(lastSnapshot);
}

function render(snapshot) {
  lastSnapshot = snapshot;
  const shown = snapshot.segments.slice(-style.lines);
  lines.replaceChildren(
    ...shown.map((segment) => {
      const line = document.createElement("div");
      line.className = segment.state === "final" ? "line" : "line partial";
      const text = document.createElement("div");
      text.className = "original";
      text.textContent = segment.text;
      // Without a translation the original is the subtitle, so it is never hidden.
      if (style.original || !segment.translation) line.append(text);
      if (segment.translation) {
        const translation = document.createElement("div");
        translation.className = "translated";
        translation.textContent = segment.translation;
        line.append(translation);
      }
      return line;
    }),
  );
}

document.body.addEventListener("mousedown", (event) => {
  if (event.button === 0) getCurrentWindow().startDragging();
});

listen("snapshot", (event) => render(event.payload));
listen("style", (event) => applyStyle(event.payload));
invoke("snapshot").then(render);
emit("style-wanted");
