#!/usr/bin/env node
// Records the video in the README: the real game in real 96x28 terminals, played by this script.
// The exercises, the damage and the bot are real. Only the practice history is made up.
//
//   make link && node docs/demo/record.mjs [folder]
//
// Writes neoquest.gif (README) and neoquest.mp4 (for posts, not in Git) to the folder, by default docs/demo.
// Needs tmux, Neovim, ffmpeg, Node 22 or newer, and Chrome (or CHROME=/path/to/chrome) to draw the frames.
import { execFile, execFileSync, spawn } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";
import { fileURLToPath } from "node:url";

const ROOT = path.resolve(path.dirname(fileURLToPath(import.meta.url)), "../..");
const OUT = path.resolve(process.argv[2] || path.join(ROOT, "docs/demo"));
const CHROME = process.env.CHROME || "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const COLS = 96;
const ROWS = 28;
const FPS = 15;
const CARD_MS = 2600;
const TMP = fs.mkdtempSync(path.join(os.tmpdir(), "nq-video-"));

const sleep = (ms) => new Promise((done) => setTimeout(done, ms));
const run = (cmd, args, env) =>
  new Promise((done, fail) =>
    execFile(cmd, args, { encoding: "utf8", maxBuffer: 1 << 26, env: env || process.env }, (err, out, errOut) =>
      err ? fail(new Error(`${cmd} ${args.join(" ")}\n${errOut}`)) : done(out)));

// Nothing stays behind, also after an error or Ctrl-C.
const sockets = [];
process.on("SIGINT", () => process.exit(1));
process.on("exit", () => {
  for (const socket of sockets) try { execFileSync("tmux", ["-S", socket, "kill-server"], { stdio: "ignore" }); } catch { /* already closed */ }
  fs.rmSync(TMP, { recursive: true, force: true });
});

// ---------------------------------------------------------------- one scene: a terminal, a game and a camera

const NAMES = { "<Esc>": "Escape", "<CR>": "Enter", "<Tab>": "Tab" };
const splitKeys = (keys) => keys.match(/<[A-Za-z-]+.?>|[^]/g);

class Scene {
  frames = []; // { ms, text, cursor, caption, keys }
  caption = "";
  keys = [];
  rolling = false;

  // A new terminal with its own HOME. lua prepares the save, seed picks the exercises.
  async open(lua, seed) {
    const home = path.join(TMP, `home${sockets.length}`);
    for (const dir of ["data", "run"]) fs.mkdirSync(path.join(home, dir), { recursive: true });
    this.socket = `${home}/run/tmux`;
    sockets.push(this.socket);
    this.rpc = `${home}/run/nq.sock`;
    const env = {
      PATH: `${path.join(ROOT, "scripts")}:${process.env.PATH}`, HOME: home, LANG: "en_US.UTF-8",
      TERM: "xterm-256color", COLORTERM: "truecolor", PS1: "$ ", NEOQUEST_ARCADE_SEED: String(seed),
      XDG_DATA_HOME: `${home}/data`, XDG_CONFIG_HOME: `${home}/config`, XDG_STATE_HOME: `${home}/state`,
      XDG_RUNTIME_DIR: `${home}/run`, NVIM_LISTEN_ADDRESS: this.rpc,
    };
    const setup = path.join(home, "save.lua");
    fs.writeFileSync(setup, `vim.opt.runtimepath:prepend(${JSON.stringify(ROOT)})
      local store, drills = require('neoquest.arcade.store'), require('neoquest.arcade.drills')
      ${lua}`);
    await run("nvim", ["--headless", "-u", "NONE", "-i", "NONE", "-n", "-l", setup], { ...env, NVIM_LISTEN_ADDRESS: "" });
    const vars = Object.entries(env).map(([k, v]) => `${k}=${v}`);
    await run("tmux", ["-f", "/dev/null", "-S", this.socket, "new-session", "-d", "-s", "v", "-x", `${COLS}`, "-y", `${ROWS}`,
      "env", "-i", ...vars, "/bin/sh"]);
    await this.tmux("set-option", "-sg", "escape-time", "10");
    await this.tmux("set-option", "-g", "status", "off");
    await sleep(200);
  }

  tmux(...args) { return run("tmux", ["-S", this.socket, ...args]); }

  // Asks the running game. It answers between two keys and does not count as a key.
  async ask(lua) {
    const expr = `luaeval('vim.json.encode((function() ${lua.replaceAll("'", "''")} end)())')`;
    return JSON.parse(await run("nvim", ["--server", this.rpc, "--remote-expr", expr]));
  }

  async until(what, check) {
    for (let i = 0; i < 200; i++) {
      const value = await check().catch(() => null);
      if (value) return value;
      await sleep(40);
    }
    throw new Error(`waited too long for ${what}:\n${await this.tmux("capture-pane", "-p", "-t", "v")}`);
  }

  screen(text) { return this.until(`"${text}"`, async () => (await this.tmux("capture-pane", "-p", "-t", "v")).includes(text)); }

  async press(keys, gap = 0) {
    for (const key of splitKeys(keys)) {
      this.keys = [...this.keys, key];
      const ctrl = key.match(/^<C-(.)>$/);
      if (NAMES[key] || ctrl) await this.tmux("send-keys", "-t", "v", NAMES[key] || `C-${ctrl[1]}`);
      else await this.tmux("send-keys", "-t", "v", "-l", key === ";" ? "\\;" : key);
      await sleep(gap);
    }
  }

  // Films from here until cut().
  roll(caption) {
    this.caption = caption;
    this.keys = [];
    this.rolling = true;
    this.camera ||= this.film();
  }

  cut() { this.rolling = false; }

  async film() {
    for (let last = 0; !this.over;) {
      const began = performance.now();
      if (!this.rolling) last = 0;
      else {
        const raw = await this.tmux("capture-pane", "-e", "-p", "-N", "-t", "v", ";", "display-message", "-p", "-t", "v",
          "#{cursor_x},#{cursor_y},#{cursor_flag},#{cursor_shape}");
        const end = raw.trimEnd().lastIndexOf("\n");
        const [x, y, visible, shape] = raw.slice(end + 1).trim().split(",");
        const text = raw.slice(0, end);
        // Menus leave the cursor in a corner, where it means nothing.
        const editing = visible === "1" && /Edit Buffer|Vim Arena|Duel Arena/.test(text);
        if (last) this.frames.at(-1).ms = began - last;
        last = began;
        this.frames.push({ ms: 1000 / FPS, text, caption: this.caption, keys: this.keys.slice(-16), cursor: editing ? { x: +x, y: +y, shape } : null });
      }
      await sleep(Math.max(1, 1000 / FPS - (performance.now() - began)));
    }
  }

  // ---- playing the game

  // Starts the game and goes on with the lesson or boss that the dashboard offers.
  async launch(play = true) {
    await this.press("neoquest<CR>");
    await this.screen("CONTINUE:");
    await sleep(300);
    if (!play) return;
    await this.press("<CR>");
    await this.until("the first exercise", () => this.arena("a.current_rep() ~= nil"));
    await sleep(400);
  }

  arena(field) { return this.ask(`local a = require('neoquest.arcade.arena'); return ${field}`); }
  duel(field) { return this.ask(`local d = require('neoquest.arcade.duel'); local s = d.debug_state(); return ${field}`); }

  // Solves the exercise on the screen with its official solution.
  async solve({ read, gap }) {
    const before = await this.until("an exercise", () => this.arena("a.debug_state()"));
    const rep = await this.arena("a.current_rep()");
    this.keys = [];
    await sleep(read);
    await this.press(rep.solution, gap);
    await this.until("the next exercise", async () => {
      const now = await this.arena("a.debug_state()");
      return now.showing_result || now.rep_index !== before.rep_index;
    });
  }

  // The same in a Duel. Returns the state of the match.
  async fight({ read = 550, gap = 150 } = {}) {
    const rep = await this.until("an exercise", () => this.duel(
      "s.screen ~= 'match' and {} or s.cur_rep_id ~= nil and { id = s.cur_rep_id, keys = d.load_deck()[s.cur_rep_id].solution }"));
    if (rep.id) {
      this.keys = [];
      await sleep(read);
      await this.press(rep.keys, gap);
      await this.until("the next exercise", () => this.duel(`s.screen ~= 'match' or (s.cur_rep_id ~= nil and s.cur_rep_id ~= '${rep.id}')`));
    }
    return this.duel("s");
  }
}

// ---------------------------------------------------------------- the story

// Weeks of practice: everything cleared before `next`, and times that get better.
const history = (next) => `
  math.randomseed(7)
  local function day(ago) return os.date('%Y-%m-%d', os.time() - ago * 86400) end
  local order, stop = {}, false
  for _, c in ipairs(drills.chapters) do
    for _, l in ipairs(c.lessons) do
      if l.id == '${next}' then stop = true end
      if not stop then order[#order + 1] = l end
    end
    if c.boss.id == '${next}' then stop = true end
    if not stop then order[#order + 1] = c.boss end
  end
  for i, item in ipairs(order) do
    local ago = math.floor((#order - i) * 12 / #order)
    if item.phases then store.save_boss({ boss = item.id, won = true, shield = 2, day = day(ago) })
    else
      local goal = item.goal_keys or 30
      for n = 1, (i == #order and 9 or 2) do
        local late = (i == #order and 9 or 2) - n
        local reps = {}
        for k = 1, 10 do reps[k] = { skill = item.skills[(k - 1) % #item.skills + 1], ok = k % 10 ~= 0 or n % 2 == 0 } end
        store.save_round({ lesson = item.id, ms = 24000 + late * 2600 + math.random(0, 1500), day = day(ago), reps = reps,
          keys = math.floor(goal * (1.0 + late * 0.07)) + math.random(0, 2), crits = 9 - math.min(late, 6), kills = 3, alone = 9, helped = 1 })
      end
    end
  end
  store.save_duel_nick('Mia')`;

// Filmed at the same time, each in its own terminal, and shown in this order.
const story = [
  // A fight. The first frame is all that some people see: GitHub can keep a GIF still.
  async (t) => {
    await t.open(history("3.4"), 1);
    await t.launch();
    t.roll("Learn Vim by fighting monsters, in your terminal");
    await t.solve({ read: 1300, gap: 170 });
    await t.solve({ read: 1000, gap: 190 });
    await t.solve({ read: 800, gap: 190 });
    await sleep(500);
  },

  // Change one word, then repeat it. This is the last exercise of its lesson, so the result follows.
  async (t) => {
    await t.open(history("8.5"), 1);
    await t.launch();
    for (let i = 1; i < 10; i++) await t.solve({ read: 300, gap: 100 });
    await sleep(600);
    t.roll("Every key you press is a real Vim command");
    await t.solve({ read: 1200, gap: 220 });
    await sleep(1100);
  },

  // The end of a boss fight
  async (t) => {
    await t.open(history("boss2"), 11);
    await t.launch();
    while ((await t.arena("a.debug_state()")).enemy_hp > 85) await t.solve({ read: 60, gap: 40 });
    await sleep(1200);
    t.roll("Every chapter has its own boss");
    await t.solve({ read: 700, gap: 150 });
    await sleep(200);
    for (let i = 0; i < 3; i++) await t.solve({ read: 550, gap: 150 });
    await t.screen("VICTORY");
    await sleep(1100);
  },

  // A Duel: the start, a spell, then the last blows
  async (t) => {
    await t.open(history("none"), 1);
    await t.launch(false);
    await t.press("d");
    await t.screen("Practice vs Bot");
    await t.press("b");
    await t.screen("3");
    await sleep(300);
    await t.press("3");
    await t.until("the match", () => t.duel("s.screen == 'match' and s.cur_rep_id ~= nil"));
    const quick = { read: 250, gap: 80 };
    t.roll("Duel a bot, or a friend on the same Wi-Fi");
    await t.fight({ read: 800 });
    let now = await t.fight();
    await sleep(300);
    t.cut();
    while (now.screen === "match" && now.energy < 100) now = await t.fight(quick);
    t.roll("Solve cleanly to charge a spell, then cast it");
    await sleep(400);
    await t.press("<Tab>", 1000);
    await t.press("1", 800);
    now = await t.fight();
    await sleep(300);
    t.cut();
    while (now.screen === "match" && now.foe_hp > 40) now = await t.fight(quick);
    t.roll("Duel a bot, or a friend on the same Wi-Fi");
    while (now.screen === "match") now = await t.fight();
    await sleep(1500);
  },

  // Everything there is to play
  async (t) => {
    await t.open(history("8.6"), 1);
    await t.launch(false);
    t.roll("8 chapters and 36 lessons, from j and k to macros");
    await sleep(1700);
    await t.press("c", 900);
    await t.press("kkkkk", 150);
    await sleep(800);
  },
];

// ---------------------------------------------------------------- drawing

// Runs in Chrome. Draws one frame: the terminal cell by cell, the caption and the keys. Or the end card.
function pageCode(COLS, ROWS) {
  const W = 1920, H = 1080, CW = 18, CH = 34, TOP = 48, LEFT = (W - COLS * CW) / 2;
  const BG = "#16161e", FG = "#c8d0f0", FONT = "'JetBrainsMonoNL Nerd Font Mono','JetBrains Mono',Menlo,monospace";
  const canvas = new OffscreenCanvas(W, H);
  const g = canvas.getContext("2d");
  const wide = (c) => c === 0x26a1 || (c >= 0x1f300 && c <= 0x1faff) || (c >= 0x2e80 && c <= 0xffdc && !(c >= 0xd7a4 && c <= 0xfe2f));
  const basic = ["#15161e", "#f7768e", "#9ece6a", "#e0af68", "#7aa2f7", "#bb9af7", "#7dcfff", "#a9b1d6",
    "#414868", "#f7768e", "#9ece6a", "#e0af68", "#7aa2f7", "#bb9af7", "#7dcfff", "#c0caf5"];
  const indexed = (n) => {
    if (n < 16) return basic[n];
    if (n > 231) return `rgb(${Array(3).fill(8 + (n - 232) * 10)})`;
    const s = [0, 95, 135, 175, 215, 255], i = n - 16;
    return `rgb(${s[Math.floor(i / 36)]},${s[Math.floor(i / 6) % 6]},${s[i % 6]})`;
  };

  // tmux output -> cells. tmux does not repeat the colours at the start of a line.
  function parse(text) {
    const cells = [];
    let s = {};
    text.split("\n").slice(0, ROWS).forEach((line, y) => {
      let x = 0;
      for (const m of line.matchAll(/\x1b\[([\d;:]*)m|\x1b[()].|[\x0e\x0f\r]|(\P{M}\p{M}*)/gu)) {
        if (m[1] !== undefined) {
          const c = (m[1] || "0").split(/[;:]/).map(Number);
          for (let i = 0; i < c.length; i++) {
            const n = c[i];
            if (n === 0) s = {};
            else if (n === 1) s = { ...s, bold: true };
            else if (n === 7) s = { ...s, reverse: true };
            else if (n === 22) s = { ...s, bold: false };
            else if (n === 27) s = { ...s, reverse: false };
            else if (n === 38 || n === 48) {
              const key = n === 38 ? "fg" : "bg";
              if (c[i + 1] === 2) { s = { ...s, [key]: `rgb(${c[i + 2]},${c[i + 3]},${c[i + 4]})` }; i += 4; }
              else { s = { ...s, [key]: indexed(c[i + 2]) }; i += 2; }
            } else if (n === 39) s = { ...s, fg: undefined };
            else if (n === 49) s = { ...s, bg: undefined };
            else if (n >= 30 && n <= 37) s = { ...s, fg: basic[n - 30] };
            else if (n >= 90 && n <= 97) s = { ...s, fg: basic[n - 82] };
            else if (n >= 40 && n <= 47) s = { ...s, bg: basic[n - 40] };
            else if (n >= 100 && n <= 107) s = { ...s, bg: basic[n - 92] };
          }
        } else if (m[2]) {
          const w = wide(m[2].codePointAt(0)) ? 2 : 1;
          cells.push({ x, y, w, ch: m[2], s });
          x += w;
        }
      }
    });
    return cells;
  }

  // Lines and blocks are drawn, not typed, so neighbours touch whatever the font.
  const LINES = { "─": "lr", "│": "ud", "┌": "dr", "┐": "dl", "└": "ur", "┘": "ul", "├": "udr", "┤": "udl", "┬": "dlr", "┴": "ulr", "┼": "udlr",
    "╭": "dr", "╮": "dl", "╰": "ur", "╯": "ul" };
  const QUAD = { "▘": 1, "▝": 2, "▖": 4, "▗": 8, "▀": 3, "▄": 12, "▌": 5, "▐": 10, "▚": 9, "▞": 6, "▛": 7, "▜": 11, "▙": 13, "▟": 14, "█": 15 };
  function shape(ch, px, py) {
    const mx = px + CW / 2, my = py + CH / 2, c = ch.codePointAt(0);
    if (LINES[ch]) {
      const has = (d) => LINES[ch].includes(d), t = 2;
      if (has("l")) g.fillRect(px, my - t / 2, CW / 2 + t / 2, t);
      if (has("r")) g.fillRect(mx - t / 2, my - t / 2, CW / 2 + t / 2, t);
      if (has("u")) g.fillRect(mx - t / 2, py, t, CH / 2 + t / 2);
      if (has("d")) g.fillRect(mx - t / 2, my - t / 2, t, CH / 2 + t / 2);
      return true;
    }
    if (QUAD[ch]) {
      for (let q = 0; q < 4; q++) if (QUAD[ch] & (1 << q)) g.fillRect(px + (q % 2) * CW / 2, py + (q > 1 ? CH / 2 : 0), CW / 2, CH / 2);
      return true;
    }
    if (c >= 0x2581 && c <= 0x2587) { const h = CH * (c - 0x2580) / 8; g.fillRect(px, py + CH - h, CW, h); return true; }
    if (c >= 0x2589 && c <= 0x258f) { g.fillRect(px, py, CW * (0x2590 - c) / 8, CH); return true; }
    if (c >= 0x2591 && c <= 0x2593) { const a = g.globalAlpha; g.globalAlpha = (c - 0x2590) * 0.22; g.fillRect(px, py + 3, CW, CH - 6); g.globalAlpha = a; return true; }
    if (c > 0x2800 && c < 0x2900) {
      const at = [[0, 0], [0, 1], [0, 2], [1, 0], [1, 1], [1, 2], [0, 3], [1, 3]];
      at.forEach(([dx, dy], i) => { if ((c - 0x2800) & (1 << i)) g.fillRect(px + 3 + dx * 8, py + 4 + dy * 8, 4, 4); });
      return true;
    }
    return false;
  }

  const label = (key) => ({ "<Esc>": "Esc", "<CR>": "Enter", "<Tab>": "Tab", " ": "Space" })[key] || key.replace(/^<C-(.)>$/, "Ctrl-$1");

  const SANS = "-apple-system, 'Helvetica Neue', sans-serif";
  function card() {
    const line = (text, y, font, color) => { g.font = font; g.fillStyle = color; g.fillText(text, W / 2, y); };
    g.fillStyle = BG; g.fillRect(0, 0, W, H);
    g.textAlign = "center"; g.textBaseline = "middle";
    line("NeoQuest", 330, `bold 150px ${FONT}`, "#9ece6a");
    line("Learn Vim by fighting monsters, in your terminal", 480, `600 50px ${SANS}`, "#e6e9ff");
    line("github.com/Sheng-wei-Tsai/neoquest.nvim", 650, `bold 48px ${FONT}`, "#e0af68");
    line("Free and open source, for macOS and Linux", 760, `38px ${SANS}`, "#8a93bd");
  }

  function terminal(f) {
    g.fillStyle = "#0b0b10"; g.fillRect(0, 0, W, H);
    g.fillStyle = BG; g.beginPath(); g.roundRect(LEFT - 20, 6, COLS * CW + 40, TOP + ROWS * CH + 2, 14); g.fill();
    ["#f7768e", "#e0af68", "#9ece6a"].forEach((c, i) => { g.fillStyle = c; g.beginPath(); g.arc(LEFT + 6 + i * 26, 27, 7.5, 0, 7); g.fill(); });
    g.textBaseline = "alphabetic";
    for (const { x, y, w, ch, s } of parse(f.text)) {
      const px = LEFT + x * CW, py = TOP + y * CH;
      const at = f.cursor && f.cursor.x === x && f.cursor.y === y && f.cursor.shape !== "bar" && f.cursor.shape !== "underline";
      let fg = s.fg || FG, bg = s.bg;
      if (s.reverse) [fg, bg] = [bg || BG, fg];
      if (at) [fg, bg] = [BG, "#ffffff"];
      if (bg) { g.fillStyle = bg; g.fillRect(px, py, w * CW, CH); }
      if (ch === " ") continue;
      g.fillStyle = fg;
      if (shape(ch, px, py)) continue;
      g.font = `${s.bold ? "bold " : ""}29px ${FONT}`;
      g.textAlign = "center";
      g.fillText(ch === "⚡" ? "⚡\ufe0e" : ch, px + w * CW / 2, py + 25);
    }
    if (f.cursor && (f.cursor.shape === "bar" || f.cursor.shape === "underline")) {
      g.fillStyle = "#ffffff";
      const px = LEFT + f.cursor.x * CW, py = TOP + f.cursor.y * CH;
      if (f.cursor.shape === "bar") g.fillRect(px, py, 3, CH); else g.fillRect(px, py + CH - 4, CW, 4);
    }
    // The bar below: what you see, and the keys of this exercise
    const mid = TOP + ROWS * CH + 44;
    g.textAlign = "left"; g.textBaseline = "middle"; g.font = `600 32px ${SANS}`; g.fillStyle = "#e6e9ff";
    g.fillText(f.caption, LEFT, mid);
    g.font = `bold 26px ${FONT}`; g.textAlign = "center";
    const caps = f.keys.map(label), widths = caps.map((t) => Math.max(40, g.measureText(t).width + 24));
    let x = LEFT + COLS * CW - widths.reduce((a, b) => a + b + 8, -8);
    caps.forEach((t, i) => {
      const newest = i === caps.length - 1;
      g.fillStyle = newest ? "#e0af68" : "#2a2c3d"; g.beginPath(); g.roundRect(x, mid - 22, widths[i], 44, 8); g.fill();
      g.fillStyle = newest ? "#16161e" : "#c8d0f0"; g.fillText(t, x + widths[i] / 2, mid + 2);
      x += widths[i] + 8;
    });
  }

  return async function draw(f) {
    if (f.card) card(); else terminal(f);
    const bytes = new Uint8Array(await (await canvas.convertToBlob({ type: "image/png" })).arrayBuffer());
    let raw = "";
    for (let i = 0; i < bytes.length; i += 32768) raw += String.fromCharCode(...bytes.subarray(i, i + 32768));
    return btoa(raw);
  };
}

// Chrome with an empty profile of its own, controlled through its debugging socket
async function drawFrames(list) {
  const profile = path.join(TMP, "chrome");
  const chrome = spawn(CHROME, ["--headless=new", "--remote-debugging-port=0", `--user-data-dir=${profile}`, "--no-first-run", "about:blank"], { stdio: "ignore" });
  try {
    const portFile = path.join(profile, "DevToolsActivePort");
    for (let i = 0; i < 100 && !fs.existsSync(portFile); i++) await sleep(100);
    await sleep(200);
    const port = fs.readFileSync(portFile, "utf8").split("\n")[0];
    const page = (await (await fetch(`http://127.0.0.1:${port}/json`)).json()).find((t) => t.type === "page");
    const ws = new WebSocket(page.webSocketDebuggerUrl);
    await new Promise((done, fail) => { ws.onopen = done; ws.onerror = fail; });
    let id = 0;
    const waiting = new Map();
    ws.onmessage = (e) => { const m = JSON.parse(e.data); waiting.get(m.id)?.(m); waiting.delete(m.id); };
    const evaluate = (expression) => new Promise((done, fail) => {
      waiting.set(++id, (m) => (m.result?.exceptionDetails || m.error ? fail(new Error(JSON.stringify(m).slice(0, 800))) : done(m.result.result.value)));
      ws.send(JSON.stringify({ id, method: "Runtime.evaluate", params: { expression, awaitPromise: true, returnByValue: true } }));
    });
    await evaluate(`globalThis.draw = (${pageCode})(${COLS}, ${ROWS}); 1`);
    for (const [i, frame] of list.entries()) {
      fs.writeFileSync(path.join(TMP, `f${i}.png`), Buffer.from(await evaluate(`draw(${JSON.stringify(frame)})`), "base64"));
    }
    ws.close();
  } finally {
    chrome.kill();
    await new Promise((done) => (chrome.exitCode !== null || chrome.signalCode ? done() : chrome.once("exit", done)));
  }
}

async function main() {
  for (const tool of ["tmux", "nvim", "ffmpeg"]) execFileSync("/bin/sh", ["-c", `command -v ${tool}`]);
  if (!fs.existsSync(CHROME)) throw new Error(`No Chrome at ${CHROME}. Set CHROME=/path/to/chrome.`);
  if (!fs.existsSync(path.join(ROOT, "link/neoquest-link"))) throw new Error("Run `make link` first: the Duel scene needs it.");
  fs.mkdirSync(OUT, { recursive: true });
  const takes = await Promise.all(story.map(async (play) => {
    const t = new Scene();
    await play(t);
    t.over = true;
    await t.camera;
    return t.frames;
  }));

  // Frames that look the same are drawn once.
  const unique = [];
  for (const { ms, ...look } of takes.flat()) {
    const same = unique.length && JSON.stringify(unique.at(-1).look) === JSON.stringify(look);
    if (same) unique.at(-1).ms += ms; else unique.push({ look, ms });
  }
  const seconds = unique.reduce((sum, f) => sum + f.ms, 0) / 1000;
  console.log(`${seconds.toFixed(1)} s recorded, ${unique.length} different frames`);
  unique.push({ look: { card: true }, ms: CARD_MS }); // only in the MP4: the README already says all of it
  await drawFrames(unique.map((f) => f.look));

  // ffmpeg needs the last file twice to keep its length, and -t cuts the rest.
  const list = unique.map((f, i) => `file f${i}.png\nduration ${(f.ms / 1000).toFixed(3)}`);
  fs.writeFileSync(path.join(TMP, "list.txt"), `${list.join("\n")}\nfile f${unique.length - 1}.png\n`);
  const encode = (name, length, ...args) => run("ffmpeg", ["-v", "error", "-y", "-f", "concat", "-i", path.join(TMP, "list.txt"),
    "-t", length.toFixed(3), ...args, path.join(OUT, name)]);
  await Promise.all([
    encode("neoquest.mp4", seconds + CARD_MS / 1000, "-vf", "fps=30,format=yuv420p", "-c:v", "libx264", "-crf", "20", "-preset", "slow", "-movflags", "+faststart"),
    encode("neoquest.gif", seconds, "-vf", `fps=${FPS},scale=1200:-1:flags=lanczos,split[a][b];[a]palettegen=stats_mode=full[p];[b][p]paletteuse=dither=none:diff_mode=rectangle`),
  ]);
  for (const name of ["neoquest.mp4", "neoquest.gif"]) console.log(path.join(OUT, name), `${Math.round(fs.statSync(path.join(OUT, name)).size / 1024)} KB`);
}

await main();
