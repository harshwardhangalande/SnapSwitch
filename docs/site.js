// Draw two receding walls of window outlines. Curvature increases toward the edges.
function drawTunnel() {
  const colors = [
    ["#0aff78", "#08e8ab", "#11b0aa", "#09b9b9"],
    ["#baff32", "#08ffd2", "#039bb6", "#28cec7"],
    ["#8447ff", "#389cd3", "#05cdb5", "#1be387"],
    ["#7756f2", "#07ed86", "#2def84", "#15b6b9"],
    ["#00f577", "#058ba9", "#05a275", "#1cb6ab"],
    ["#0ce5ed", "#04cabb", "#0cbdb2", "#03b1a4"],
    ["#9a50ff", "#795fee", "#00d7b9", "#00d69c"],
    ["#00ee99", "#0adbcd", "#815ee9", "#14b8ab"],
    ["#00cebf", "#9a4eef", "#3dffb0", "#03cbbd"],
    ["#00d6d6", "#07adcf", "#976bff", "#099782"]
  ];
  let defs = "";
  const boundaries = [-85, 142, 256, 335, 393, 439, 477, 509];
  const columns = Array(boundaries.length - 1).fill("");
  colors.forEach((row, i) => {
    const base = i % 5;
    const right = i >= 5;
    for (let c = 0; c < boundaries.length - 1; c++) {
      const color = row[Math.min(c, 3)];
      const id = "tile" + i + "-" + c;
      const corner = (x, y) => {
        const depth = 1 - x / 640;
        const line = 628 + (y - 2.5) * 202 * depth - 120 * depth * depth;
        const side = x + (y - 1) * 17 * depth;
        return [right ? 1600 - side : side, line];
      };
      const l = boundaries[c] + 5, r = boundaries[c+1] - 5;
      const top = base + .10, bottom = base + .92;
      const points = [corner(l,top), corner(r,top), corner(r,bottom), corner(l,bottom)];
      const lerp = (a,b) => a.map((v,k) => v + (b[k]-v) * .07);
      let d = "M" + lerp(points[0],points[3]);
      points.forEach((p,j) => {
        const q = points[(j+1)%4];
        d += "Q" + p + " " + lerp(p,q) + "L" + lerp(q,p);
      });
      const bright = (base === 1 && !c) || (right && base === 0 && !c);
      defs += '<linearGradient id="' + id + '" x1="0" y1="0" x2=".7" y2="1">' +
        '<stop stop-color="' + color + '" stop-opacity=".08"/><stop offset="1" stop-color="' + color + '"/></linearGradient>';
      columns[c] += '<path d="' + d + 'Z" stroke="' + color + '" stroke-width="1.5" fill="url(#' + id +
        ')" opacity="' + (bright ? 1 : .84) * Math.pow(.63,c) + '" fill-opacity="' + (bright ? .98 : .62) + '"/>';
    }
  });
  const tiles = columns.map((paths, index) =>
    '<g style="animation-delay:' + (columns.length - 1 - index) * 65 + 'ms">' + paths + '</g>'
  ).join("");
  document.getElementById("tunnel").innerHTML = "<defs>" + defs + "</defs>" + tiles;
}
drawTunnel();

const menu = document.querySelector(".menu");
const nav = document.querySelector("nav");
const downloads = document.querySelector(".downloads");
function setMenu(open) {
  menu.setAttribute("aria-expanded", String(open));
  nav.classList.toggle("open", open);
}
document.addEventListener("click", event => {
  if (!event.target.closest(".downloads summary")) downloads.open = false;
  setMenu(menu.contains(event.target) && !nav.classList.contains("open"));
});
document.addEventListener("keydown", event => {
  if (event.key !== "Escape") return;
  if (downloads.open) {
    downloads.open = false;
    downloads.querySelector("summary").focus();
  }
  if (nav.classList.contains("open")) {
    setMenu(false);
    menu.focus();
  }
});

const slides = document.querySelector(".slides");
const cards = Array.from(slides.children);
function slideIndex() {
  return Math.round(slides.scrollLeft / (cards[1].offsetLeft - cards[0].offsetLeft));
}
function updateCounter() {
  const visible = Math.round(slides.clientWidth / cards[0].offsetWidth);
  const first = slideIndex() + 1;
  document.getElementById("counter").textContent = first + (visible === 1 ? "" : "–" + (first + visible - 1)) + " / " + cards.length;
}
function advanceFeatures(direction) {
  const step = cards[1].offsetLeft - cards[0].offsetLeft;
  const count = Math.round((slides.scrollWidth - slides.clientWidth) / step) + 1;
  const next = (slideIndex() + direction + count) % count;
  slides.scrollTo({left: next * step});
}
document.querySelectorAll("[data-step]").forEach(button => button.addEventListener("click", () => {
  setRotation(false);
  advanceFeatures(Number(button.dataset.step));
}));
slides.addEventListener("scroll", updateCounter);
window.addEventListener("resize", updateCounter);
updateCounter();

// Use the visible progress ring as the carousel clock so pausing freezes both.
const motion = matchMedia("(prefers-reduced-motion: no-preference)");
const rotation = document.getElementById("rotation");
const progress = rotation.querySelector("circle");
let inView = false;
let rotating = true;
function syncRotation() {
  const running = rotating && inView && motion.matches && !document.hidden && !slides.matches(":hover");
  progress.style.animationPlayState = running ? "running" : "paused";
}
function setRotation(enabled) {
  rotating = enabled;
  rotation.classList.toggle("paused", !enabled);
  rotation.setAttribute("aria-label", (enabled ? "Pause" : "Play") + " automatic feature rotation");
  syncRotation();
}
rotation.addEventListener("click", () => setRotation(!rotating));
progress.addEventListener("animationiteration", () => {
  if (progress.style.animationPlayState === "running") advanceFeatures(1);
});
for (const event of ["focusin", "pointerdown", "wheel"]) {
  slides.addEventListener(event, () => setRotation(false), {passive: true});
}
slides.addEventListener("pointerenter", syncRotation);
slides.addEventListener("pointerleave", syncRotation);
document.addEventListener("visibilitychange", syncRotation);
if ("IntersectionObserver" in window) {
  const visibility = new IntersectionObserver(([entry]) => {
    inView = entry.intersectionRatio >= 0.5;
    syncRotation();
  }, {threshold: 0.5});
  visibility.observe(slides);
  const configureMotion = () => {
    rotation.hidden = !motion.matches;
    syncRotation();
  };
  motion.addEventListener("change", configureMotion);
  configureMotion();

  // Reveal once. Content remains visible if scripting or observation is unavailable.
  const reveal = new IntersectionObserver(entries => {
    for (const entry of entries) {
      if (!entry.isIntersecting) continue;
      entry.target.classList.add("arrived");
      reveal.unobserve(entry.target);
    }
  }, {rootMargin: "0px 24px 24px"});
  document.querySelectorAll(
    ".feature-layout > div:first-child, .slides article, .updates details, .split > div, " +
    ".split-col, #comparison details, .install > div, footer .wrap"
  ).forEach(element => reveal.observe(element));
}

(() => {
  const metrics = document.querySelectorAll("[data-metric]");
  const note = document.getElementById("timingNote");
  const visualNote = note.textContent;
  metrics.forEach(button => button.addEventListener("click", () => {
    const metric = button.dataset.metric;
    const visual = metric === "visual";
    document.getElementById("scale").textContent = visual ? "0–500 ms" : "0–60 ms";
    document.getElementById("graphTitle").textContent = visual ? "Time to a stable frame" : "Time to keyboard focus";
    metrics.forEach(item => item.setAttribute("aria-pressed", String(item === button)));
    document.querySelectorAll(".time-row").forEach(row => {
      const value = row.dataset[metric];
      row.querySelector("strong").textContent = value + " ms";
      row.querySelector(".track div").style.width = (100 * Number(value) / (visual ? 500 : 60)) + "%";
    });
    note.textContent = visual ? visualNote :
      "Native macOS delivered keyboard focus first. The target can receive focus while the desktop is still sliding. Each bar measures the time until the target window became key.";
  }));

  const initialWindows = [
    { id: 1, app: "Editor", title: "ContentView.swift", space: "Desktop 1", color: "#57c9ff", note: "Editing the switcher view.", icon: "‹›" },
    { id: 2, app: "Browser", title: "Alpine sunrise", space: "Full Screen", fullScreen: true, color: "#ab85ff", note: "A sunrise above the clouds.", icon: "↗" },
    { id: 3, app: "Notes", title: "Design", space: "Desktop 1", color: "#ffc72a", note: "Design checklist for the next release.", icon: "≡" },
    { id: 4, app: "Finder", title: "Downloads", space: "Desktop 2", color: "#6bc8ff", note: "Downloads and other favorite folders.", icon: null },
    { id: 5, app: "Terminal", title: "zsh", space: "Desktop 2", color: "#2b3a45", note: "Build complete.", icon: "›_", closed: true },
    { id: 6, app: "Music", title: "Library", space: "Desktop 1", color: "#fa3c60", note: "Your favorite albums.", icon: "♫", closed: true }
  ];
  const previews = [
    '<div class="editor"><b>import</b> SwiftUI<br><br><b>struct</b> <i>ContentView</i>: View {<br>　<b>var</b> body: some View {<br>　　Text(<em>"SnapSwitch"</em>)<br>　　　.font(.largeTitle)<br>　　　.bold()<br>　}<br>}</div>',
    '<div class="photo"></div>',
    '<div class="notes"><b>Design</b>☐ Refine switcher<br>☑ Polish animations<br>☑ Update icons<br>☑ Ship v1.1.2</div>',
    '<div class="files"><div>Applications</div><div>Desktop</div><div>Documents</div><div>Downloads</div></div>',
    '<div class="terminal">$ swift build -c release<br>Building for production…<br>Build complete!<br>› _</div>',
    '<div class="music">♫</div>'
  ];
  function thumbnail(win) {
    return '<div class="shot" aria-hidden="true"><div class="chrome"><i></i>' +
      win.title + '</div>' + previews[win.id - 1] + '</div>';
  }
  const startingWindows = () => initialWindows.filter(w => !w.closed).map(w => ({ ...w }));
  let openWindows = startingWindows();
  let windows = openWindows;
  const pins = new Map();
  let selected = 1;
  let peeking = false;

  const demoEl = document.getElementById("switcherDemo");
  const gridEl = document.getElementById("demoGrid");
  const statusEl = document.getElementById("demoStatus");
  const peekEl = document.getElementById("peekOverlay");
  const peekDot = document.getElementById("peekDot");
  const peekTitle = document.getElementById("peekTitle");
  const peekBadge = document.getElementById("peekBadge");
  const peekDesc = document.getElementById("peekDescription");

  const search = document.getElementById("demoSearch");
  const pinBtn = demoEl.querySelector('[data-action="pin"]');
  const searchBtn = demoEl.querySelector('[data-action="search"]');

  function digits() {
    const free = [1,2,3,4,5,6,7,8,9].filter(n => !pins.has(n));
    return openWindows.map(win => [...pins].find(([, id]) => win.id === id)?.[0] ?? free.shift());
  }

  function matchScore(win, term) {
    if (term === "/full") return win.fullScreen ? 1 : 0;
    if (term === "/min") return win.minimized ? 1 : 0;
    if (term === "/hidden") return win.hidden ? 1 : 0;
    if (/^#\d+$/.test(term)) return win.space === "Desktop " + term.slice(1) ? 1 : 0;
    const appOnly = term.startsWith("@");
    const q = appOnly ? term.slice(1) : term;
    return Math.max(...(appOnly ? [win.app] : [win.app, win.title]).map(value => {
      const text = value.toLowerCase();
      if (text === q) return 8;
      if (text.startsWith(q)) return 4;
      if (text.includes(q)) return 2;
      let start = 0;
      for (const c of q) {
        start = text.indexOf(c, start) + 1;
        if (!start) return 0;
      }
      return 1;
    }));
  }

  function filterWindows() {
    const terms = search.value.toLowerCase().trim().split(/\s+/).filter(Boolean);
    windows = openWindows.map(win => {
      const scores = terms.map(term => matchScore(win, term));
      return {win, score: scores.includes(0) ? -1 : scores.reduce((a,b) => a+b, 0)};
    }).filter(x => x.score >= 0).sort((a,b) => b.score - a.score).map(x => x.win);
    selected = 0;
    render();
  }

  function toggleSearch() {
    peeking = false;
    search.hidden = !search.hidden;
    searchBtn.setAttribute("aria-expanded", String(!search.hidden));
    searchBtn.textContent = search.hidden ? "/ Search" : "Esc Exit search";
    search.value = "";
    filterWindows();
    (search.hidden ? demoEl : search).focus({preventScroll:true});
  }
  search.addEventListener("input", filterWindows);

  function updateStatus(msg) {
    statusEl.textContent = msg;
  }

  function renderPeek() {
    const current = windows[selected];
    if (!peeking || !current) {
      peekEl.hidden = true;
      return;
    }
    peekEl.hidden = false;
    peekDot.style.background = current.color;
    peekTitle.textContent = current.app + " — " + current.title;
    peekBadge.textContent = current.minimized ? "Minimized" : (current.hidden ? "Hidden" : current.space);
    peekDesc.textContent = current.note;
    document.getElementById("peekArt").innerHTML = thumbnail(current);
  }

  const dockEl = document.getElementById("demoDock");
  function renderDock() {
    const apps = initialWindows.filter(app => !openWindows.some(w => w.id === app.id))
      .sort((a, b) => a.app.localeCompare(b.app));
    dockEl.hidden = !apps.length || !search.hidden;
    dockEl.replaceChildren();
    for (const app of apps) {
      const button = document.createElement("button");
      button.type = "button";
      button.title = "Reopen " + app.app;
      button.setAttribute("aria-label", button.title);
      const icon = document.createElement("span");
      icon.style.backgroundColor = app.color;
      if (app.app === "Finder") {
        icon.innerHTML = '<svg width="100%" height="100%" aria-hidden="true"><use href="#folder-face"/></svg>';
      } else {
        icon.textContent = app.icon;
      }
      button.appendChild(icon);
      button.addEventListener("click", () => {
        openWindows.unshift({ ...app, closed: false });
        windows = openWindows;
        selected = 0;
        peeking = false;
        render("Reopened " + app.app);
        gridEl.firstElementChild.focus({preventScroll:true});
      });
      dockEl.appendChild(button);
    }
  }

  function render(message) {
    renderDock();
    const restoreFocus = gridEl.contains(document.activeElement);
    const numbers = digits();
    demoEl.querySelectorAll("[data-action]").forEach(btn => {
      btn.disabled = !windows.length && !["reset", "search"].includes(btn.dataset.action);
    });
    const isPinned = [...pins.values()].includes(windows[selected]?.id);
    pinBtn.setAttribute("aria-pressed", String(isPinned));
    pinBtn.textContent = isPinned ? "P Unpin" : "P Pin";
    pinBtn.disabled = !search.hidden || !windows.length;
    document.getElementById("demoHint").textContent = search.hidden
      ? "Use ← → to cycle or 1–9 to jump" : "↑ ↓ to select · Esc to exit search";
    gridEl.classList.toggle("many", windows.length > 4);
    gridEl.replaceChildren();
    if (windows.length === 0) {
      peeking = false;
      renderPeek();
      updateStatus(search.hidden ? "Click an icon to reopen a window." :
        (openWindows.length ? "No matching windows. Try another search." : "Exit search or reset the demo."));
      if (restoreFocus) demoEl.focus({preventScroll:true});
      return;
    }
    if (selected >= windows.length) selected = windows.length - 1;
    if (selected < 0) selected = 0;

    windows.forEach((win, idx) => {
      const card = document.createElement("button");
      card.type = "button";
      card.className = "hud-card" + ((win.hidden || win.minimized) ? " is-hidden" : "");
      card.setAttribute("role", "option");
      card.setAttribute("aria-selected", idx === selected ? "true" : "false");

      const number = numbers[openWindows.indexOf(win)];
      const pinned = pins.get(number) === win.id;
      card.setAttribute("aria-label", [win.app, win.title, win.space, pinned ? "Pinned to " + number : ""].join(" "));
      card.tabIndex = idx === selected ? 0 : -1;
      card.title = win.app + " — " + win.title + " · " + win.space;
      card.innerHTML = thumbnail(win) +
        (search.hidden ? '<span class="num' + (pinned ? ' pinned' : '') + '">' + number + '</span>' : '') +
        (win.minimized || win.hidden ? '<span class="state">' + (win.minimized ? "Minimized" : "Hidden") + '</span>' : '');

      card.addEventListener("click", () => {
        selected = idx;
        render(`Selected: ${win.app} — ${win.title}`);
      });
      gridEl.appendChild(card);
    });

    renderPeek();
    const chosen = gridEl.children[selected];
    if (restoreFocus) chosen.focus({preventScroll:true});

    const active = windows[selected];
    updateStatus(message || `Selected: ${active.app} — ${active.title}`);
  }

  function act(type) {
    if (type === "reset") {
      pins.clear();
      if (!search.hidden) toggleSearch();
      openWindows = startingWindows();
      windows = openWindows;
      selected = 1;
      peeking = false;
      render("Reset demo windows.");
      return;
    }
    if (type === "search") { toggleSearch(); return; }
    if (windows.length === 0) return;

    const current = windows[selected];
    if (type === "pin" && search.hidden) {
      const slot = [...pins].find(([, id]) => id === current.id)?.[0];
      if (slot) {
        pins.delete(slot);
        render("Unpinned " + current.app);
      } else {
        const free = [1,2,3,4,5,6,7,8,9].find(n => !pins.has(n));
        pins.set(free, current.id);
        render(current.app + " pinned to " + free);
      }
    } else if (type === "next") {
      selected = (selected + 1) % windows.length;
      render();
    } else if (type === "prev") {
      selected = (selected - 1 + windows.length) % windows.length;
      render();
    } else if (type === "peek") {
      peeking = !peeking;
      if (!peeking && peekEl.contains(document.activeElement)) {
        demoEl.querySelector(".controls [data-action=peek]").focus({preventScroll:true});
      }
      render(peeking ? `Peeking at ${current.app}` : "Closed Peek");
    } else if (type === "close") {
      peeking = false;
      openWindows = openWindows.filter(w => w !== current);
      windows.splice(selected, 1);
      for (const [slot, id] of pins) if (id === current.id) pins.delete(slot);
      selected = Math.max(0, Math.min(selected, windows.length - 1));
      render(search.hidden ? `Closed ${current.app}. Click its icon to reopen.` : `Closed ${current.app}.`);
    } else if (type === "hide") {
      if (current.fullScreen && !current.hidden) {
        render(`Exit fullscreen before hiding (${current.app})`);
      } else {
        current.hidden = !current.hidden;
        if (current.hidden) current.minimized = false;
        render(`${current.hidden ? "Hidden" : "Unhidden"}: ${current.app}`);
      }
    } else if (type === "min") {
      if (current.fullScreen && !current.minimized) {
        render(`Exit fullscreen before minimizing (${current.app})`);
      } else {
        current.minimized = !current.minimized;
        if (current.minimized) current.hidden = false;
        render(`${current.minimized ? "Minimized" : "Restored"}: ${current.app}`);
      }
    }
  }

  document.querySelectorAll("[data-action]").forEach((btn) => {
    btn.addEventListener("click", () => act(btn.getAttribute("data-action")));
  });

  demoEl.addEventListener("keydown", (event) => {
    if (event.metaKey || event.ctrlKey || event.altKey) return;
    const k = event.key;
    if (k === "Escape" && !peeking && !search.hidden) {
      event.preventDefault();
      toggleSearch();
      return;
    }
    if (k === "Tab") return; // Keep browser focus navigation available.
    if (event.target === search && !(peeking && k === "Escape")) {
      if (k === "ArrowDown" || k === "ArrowUp") {
        event.preventDefault();
        act(k === "ArrowDown" ? "next" : "prev");
      }
      return;
    }
    if (k === " " && event.target.tagName === "BUTTON") return;
    if (k === "/" && search.hidden) {
      event.preventDefault();
      act("search");
    } else if ((k === "p" || k === "P") && !event.repeat) {
      event.preventDefault();
      act("pin");
    } else if (k === "ArrowRight" || k === "ArrowDown") {
      event.preventDefault();
      act("next");
    } else if (k === "ArrowUp" || k === "ArrowLeft") {
      event.preventDefault();
      act("prev");
    } else if (k === "e" || k === "E" || k === "`" || k === " ") {
      event.preventDefault();
      act("peek");
    } else if (k === "Escape" && peeking) {
      event.preventDefault();
      act("peek");
    } else if (k === "w" || k === "W") {
      event.preventDefault();
      act("close");
    } else if (k === "h" || k === "H") {
      event.preventDefault();
      act("hide");
    } else if (k === "m" || k === "M") {
      event.preventDefault();
      act("min");
    } else if (/^[1-9]$/.test(k)) {
      if (!search.hidden) return;
      const target = digits().indexOf(Number(k));
      if (target >= 0 && target < windows.length) {
        event.preventDefault();
        selected = target;
        peeking = false;
        render(`Jumped directly to #${k}: ${windows[target].app}`);
      }
    }
  });

  const copyBtn = document.getElementById("copyBtn");
  copyBtn.addEventListener("click", async () => {
    const text = document.getElementById("buildCmd").textContent;
    try {
      await navigator.clipboard.writeText(text);
      copyBtn.textContent = "Copied";
      setTimeout(() => { copyBtn.textContent = "Copy commands"; }, 1600);
    } catch {
      copyBtn.textContent = "Select text to copy";
      setTimeout(() => { copyBtn.textContent = "Copy commands"; }, 2000);
    }
  });

  render();
})();
