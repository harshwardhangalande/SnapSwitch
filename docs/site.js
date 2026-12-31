// Project the window, title bar and controls onto the same concentric arc.
function drawArc() {
  const palette = [
    ["#baff5f", "#32ef70", "#00aa6f", "#00453e"],
    ["#70ffe9", "#07dbba", "#00869e", "#022944"],
    ["#c5b2ff", "#9065ff", "#5537dc", "#212071"],
    ["#daff85", "#b1ff23", "#52c933", "#007c58"],
    ["#a3faff", "#2dbef9", "#3463ed", "#282181"],
    ["#7affbe", "#09e181", "#02a395", "#004746"]
  ];
  const rows = [
    [1, 4, 5, 1, 2, 0, 1, 3, 2],
    [2, 5, 0, 1, 2, 1, 4, 1, 5],
    [1, 3, 2, 0, 1, 5, 1, 2, 1],
    [2, 5, 1, 3, 4, 5, 2, 4, 5],
    [1, 4, 2, 5, 1, 1, 3, 2, 1]
  ];
  const gradients = palette.map((colors, i) => {
    const stops = colors.map((color, j) =>
      '<stop offset="' + [0, .35, .72, 1][j] + '" stop-color="' + color + '"/>');
    return '<linearGradient id="arc-' + i + '" x2=".65" y2="1">' + stops.join("") + '</linearGradient>';
  }).join("");

  function pane(row, column, tone) {
    const angle = (column + (row % 2 ? .30 : -.17)) * .198;
    function project(x, y) {
      const a = angle + (x - .5) * .94 * .198;
      const radius = 1440 - 175 * (row + .92 * y);
      return [800 + radius * Math.sin(a), 1360 - radius * Math.cos(a)];
    }
    const format = values => values.map(v => v.toFixed(2)).join(" ");
    const point = (x, y) => format(project(x, y));
    // Fit a quadratic through the midpoint of a projected horizontal edge.
    function edge(from, to, y) {
      const a = project(from, y), b = project(to, y);
      const control = project((from + to) / 2, y).map((v, i) => 2 * v - (a[i] + b[i]) / 2);
      return "Q" + format(control) + " " + format(b);
    }
    const rx = .053, ry = .08, bar = .177;
    const outline = "M" + point(rx, 0) + edge(rx, 1 - rx, 0) +
      "Q" + point(1, 0) + " " + point(1, ry) + "L" + point(1, 1 - ry) +
      "Q" + point(1, 1) + " " + point(1 - rx, 1) + edge(1 - rx, rx, 1) +
      "Q" + point(0, 1) + " " + point(0, 1 - ry) + "L" + point(0, ry) +
      "Q" + point(0, 0) + " " + point(rx, 0) + "Z";
    const toolbar = "M" + point(0, bar) + edge(0, 1, bar);
    const dots = [.072, .126, .18].map(x => {
      const [cx, cy] = project(x, bar / 2);
      const [vx, vy] = project(x + .016, bar / 2);
      const [wx, wy] = project(x, bar / 2 + .024);
      const matrix = format([vx - cx, vy - cy, wx - cx, wy - cy, cx, cy]);
      return '<circle r="1" transform="matrix(' + matrix + ')"/>';
    }).join("");
    const id = "pane-" + row + "-" + (column + 4);
    const opacity = [.35, .4, .6, .94, .9][Math.abs(column)];
    // A repeatable stagger from the inner arc out, finishing before the shade.
    const offset = (column * 53 + row * 19 + 440) % 83;
    const delay = Math.round((390 + (4 - row) * 132 + offset * 9) * .49);
    return `<g opacity="${opacity}">
      <path id="${id}" d="${outline}" fill="#02151f" stroke="#7aa7ad" stroke-width="1.65"/>
      <clipPath id="${id}-clip"><use href="#${id}"/></clipPath>
      <g clip-path="url(#${id}-clip)">
        <g class="arc-fill" style="--delay:${delay}ms">
          <path d="${outline}" fill="url(#arc-${tone})"/>
          <path d="${outline}" fill="url(#arc-shine)"/>
          <path d="${toolbar}L${point(1, -.1)} ${point(0, -.1)}Z" fill="#001926" fill-opacity=".19"/>
          <path d="${outline}" stroke="${palette[tone][0]}" stroke-width="3" fill="none"/>
        </g>
        <path d="${toolbar}" stroke="#cefaff" opacity=".5" fill="none" stroke-width="1.25"/>
        <g fill="#ebffff" opacity=".82">${dots}</g>
      </g>
    </g>`;
  }

  const panes = rows.map((tones, row) =>
    tones.map((tone, i) => pane(row, i - 4, tone)).join("")).join("");
  document.getElementById("window-arc").innerHTML = `<defs>${gradients}
    <linearGradient id="arc-shine" x2=".35" y2="1">
      <stop stop-color="#fff" stop-opacity=".5"/>
      <stop offset=".42" stop-color="#fff" stop-opacity="0"/>
      <stop offset="1" stop-color="#fff" stop-opacity=".13"/>
    </linearGradient>
  </defs>${panes}`;
}

drawArc();
const root = document.documentElement;
if (root.classList.replace("arc-loading", "arc-playing")) {
  // A visitor who starts navigating should never wait for the intro.
  const skip = new AbortController();
  function finishIntro() {
    root.classList.remove("arc-playing");
    skip.abort();
  }
  for (const event of ["focusin", "pointerdown", "scroll", "hashchange"]) {
    window.addEventListener(event, finishIntro, {signal: skip.signal, passive: true});
  }
  document.querySelector(".demo").addEventListener("animationend", event => {
    if (event.target === event.currentTarget) finishIntro();
  }, {signal: skip.signal});
}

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

  // Start just inside the viewport. Arm offscreen items only, so a deep
  // link or restored scroll position never flashes visible content away.
  const reveal = new IntersectionObserver(entries => {
    for (const entry of entries) {
      if (!entry.isIntersecting) continue;
      entry.target.classList.replace("pending", "arrived");
      reveal.unobserve(entry.target);
    }
  }, {rootMargin: "0px 0px -32px"});
  document.querySelectorAll(
    ".feature-layout > div:first-child, .slides article, .updates details, .split > div, " +
    ".split-col, .install > div, footer .wrap"
  ).forEach(element => {
    if (element.getBoundingClientRect().top < innerHeight) return;
    element.classList.add("pending");
    reveal.observe(element);
  });
}

(() => {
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
  let windows = [...openWindows];
  const pins = new Map();
  let selected = 1;
  // Browsing, pinning and filtering never count as opening a window.
  const initialHistory = () => [windows[selected], ...windows.filter((_, i) => i !== selected)];
  let history = initialHistory();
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

  function freeSlots() {
    const reserved = new Set(pins.values());
    return [1,2,3,4,5,6,7,8,9].filter(n => !reserved.has(n));
  }

  function digits() {
    const free = freeSlots();
    return windows.map(win => pins.get(win.id) ?? free.shift());
  }

  function browseOrder() {
    return [...openWindows].sort((a,b) => (pins.get(a.id) ?? 10) - (pins.get(b.id) ?? 10));
  }

  function activate(win, message) {
    history = [win, ...history.filter(other => other !== win)];
    peeking = false;
    if (!search.hidden) setSearching(false);
    windows = browseOrder();
    selected = windows.indexOf(win);
    render(message);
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
    windows = browseOrder().map(win => {
      const scores = terms.map(term => matchScore(win, term));
      return {win, score: scores.includes(0) ? -1 : scores.reduce((a,b) => a+b, 0)};
    }).filter(x => x.score >= 0).sort((a,b) => b.score - a.score).map(x => x.win);
    selected = 0;
    render();
  }

  function setSearching(active) {
    peeking = false;
    search.hidden = !active;
    searchBtn.setAttribute("aria-expanded", String(active));
    searchBtn.textContent = active ? "Esc Exit search" : "/ Search";
    search.value = "";
    (active ? search : demoEl).focus({preventScroll:true});
  }
  function toggleSearch() {
    setSearching(search.hidden);
    filterWindows();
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
        const reopened = { ...app, closed: false };
        openWindows.unshift(reopened);
        activate(reopened, "Reopened " + app.app);
        gridEl.children[selected].focus({preventScroll:true});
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
    const isPinned = pins.has(windows[selected]?.id);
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

      const number = numbers[idx];
      const pinned = pins.has(win.id);
      card.setAttribute("aria-label", [win.app, win.title, win.space, pinned ? "Pinned to " + number : ""].join(" "));
      card.tabIndex = idx === selected ? 0 : -1;
      card.title = win.app + " — " + win.title + " · " + win.space;
      card.innerHTML = thumbnail(win) +
        (search.hidden ? '<span class="num' + (pinned ? ' pinned' : '') + '">' + number + '</span>' : '') +
        (win.minimized || win.hidden ? '<span class="state">' + (win.minimized ? "Minimized" : "Hidden") + '</span>' : '');

      card.addEventListener("click", () => {
        activate(win);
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
      if (!search.hidden) setSearching(false);
      openWindows = startingWindows();
      windows = browseOrder();
      selected = 1;
      history = initialHistory();
      peeking = false;
      render("Reset demo windows.");
      return;
    }
    if (type === "search") { toggleSearch(); return; }
    if (windows.length === 0) return;

    const current = windows[selected];
    if (type === "pin" && search.hidden) {
      const slot = pins.get(current.id);
      if (slot) pins.delete(current.id);
      else pins.set(current.id, freeSlots()[0]);
      windows = browseOrder();
      selected = windows.indexOf(current);
      render(slot ? "Unpinned " + current.app : current.app + " pinned to " + pins.get(current.id));
    } else if (type === "next" && search.hidden) {
      activate(history[1] ?? history[0]);
    } else if (type === "forward" || type === "next") {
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
      history = history.filter(w => w !== current);
      windows.splice(selected, 1);
      selected = search.hidden ? Math.max(0, windows.indexOf(history[0])) :
        Math.max(0, Math.min(selected, windows.length - 1));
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
        act(k === "ArrowDown" ? "forward" : "prev");
      } else if (k === "Enter" && windows.length) {
        event.preventDefault();
        activate(windows[selected]);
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
      act("forward");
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
        activate(windows[target], `Jumped directly to #${k}: ${windows[target].app}`);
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
