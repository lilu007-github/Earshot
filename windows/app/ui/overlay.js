// The subtitle window: the newest sentences, the partial dimmer, the translation under each; the window
// drags by its background while unlocked.
const { invoke } = window.__TAURI__.core;
const { listen } = window.__TAURI__.event;
const { getCurrentWindow } = window.__TAURI__.window;

const lines = document.getElementById("lines");

function render(snapshot) {
  const shown = snapshot.segments.slice(-2);
  lines.replaceChildren(
    ...shown.map((segment) => {
      const line = document.createElement("div");
      line.className = segment.state === "final" ? "line" : "line partial";
      const text = document.createElement("div");
      text.className = "original";
      text.textContent = segment.text;
      line.append(text);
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
invoke("snapshot").then(render);
