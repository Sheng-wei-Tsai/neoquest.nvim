#!/usr/bin/env node
/**
 * Records a real 27-second Computer-in-Use terminal demo of NeoQuest.nvim:
 *   1. Spawns REAL Neovim with NeoQuest loaded inside an isolated tmux pane
 *      (116x34, 24-bit truecolor Catppuccin Mocha palette, isolated XDG_DATA_HOME).
 *   2. Drives real Vim commands and keystrokes (`:NeoQuest`, `:NeoQuest chapters`,
 *      `:NeoQuest chapter 3`, `dd`, `yyp`, `:NeoQuest stats`).
 *   3. Captures real ANSI terminal frames (`tmux capture-pane -e -p`), converts
 *      24-bit ANSI SGR escapes into faithful terminal HTML, screenshots via
 *      headless Chrome (1280x800), and encodes H.264 24fps faststart MP4 with ffmpeg.
 *
 * Outputs:
 *   - docs/demo/neoquest-demo.mp4
 *   - docs/demo/neoquest-poster.png
 */
import { spawnSync } from "node:child_process";
import fs from "node:fs";
import os from "node:os";
import path from "node:path";

const ROOT = process.cwd();
const TMUX = "/opt/homebrew/bin/tmux";
const NVIM = "/opt/homebrew/bin/nvim";
const CHROME = "/Applications/Google Chrome.app/Contents/MacOS/Google Chrome";
const FFMPEG = "/opt/homebrew/bin/ffmpeg";
const SESSION = `neoquest_demo_${process.pid}`;
const COLS = 114;
const ROWS = 33;

const tmpDir = fs.mkdtempSync(path.join(os.tmpdir(), "neoquest-demo-"));
const xdgData = path.join(tmpDir, "xdg-data");
const xdgState = path.join(tmpDir, "xdg-state");
const framesDir = path.join(tmpDir, "frames");
fs.mkdirSync(xdgData, { recursive: true });
fs.mkdirSync(xdgState, { recursive: true });
fs.mkdirSync(framesDir, { recursive: true });

function sleep(ms) {
  Atomics.wait(new Int32Array(new SharedArrayBuffer(4)), 0, 0, ms);
}

function tmux(args) {
  const res = spawnSync(TMUX, args, { encoding: "utf8" });
  if (res.status !== 0 && res.stderr) {
    throw new Error(`tmux ${args.join(" ")} failed: ${res.stderr}`);
  }
  return res.stdout;
}

const ANSI_16 = [
  "#45475a", "#f38ba8", "#a6e3a1", "#f9e2af",
  "#89b4fa", "#f5c2e7", "#94e2d5", "#bac2de",
  "#585b70", "#f38ba8", "#a6e3a1", "#f9e2af",
  "#89b4fa", "#f5c2e7", "#94e2d5", "#cdd6f4",
];

function xterm256ToHex(n) {
  if (n < 16) return ANSI_16[n];
  if (n >= 232) {
    const v = 8 + (n - 232) * 10;
    const h = v.toString(16).padStart(2, "0");
    return `#${h}${h}${h}`;
  }
  const idx = n - 16;
  const r = Math.floor(idx / 36);
  const g = Math.floor((idx % 36) / 6);
  const b = idx % 6;
  const steps = [0, 95, 135, 175, 215, 255];
  return (
    "#" +
    steps[r].toString(16).padStart(2, "0") +
    steps[g].toString(16).padStart(2, "0") +
    steps[b].toString(16).padStart(2, "0")
  );
}

function escapeHtml(s) {
  return s.replace(/&/g, "&amp;").replace(/</g, "&lt;").replace(/>/g, "&gt;");
}

function ansiToHtml(ansi) {
  const lines = ansi.replace(/\r/g, "").split("\n").slice(0, ROWS);
  while (lines.length < ROWS) lines.push("");

  return lines
    .map((line) => {
      let fg = null;
      let bg = null;
      let bold = false;
      let italic = false;
      let underline = false;
      let reverse = false;
      let out = "";
      let i = 0;

      const emit = (text) => {
        if (!text) return;
        const effFg = reverse ? (bg || "#1e1e2e") : fg;
        const effBg = reverse ? (fg || "#cdd6f4") : bg;
        const styles = [];
        if (effFg) styles.push(`color:${effFg}`);
        if (effBg) styles.push(`background:${effBg}`);
        if (bold) styles.push("font-weight:700");
        if (italic) styles.push("font-style:italic");
        if (underline) styles.push("text-decoration:underline");
        const safe = escapeHtml(text);
        out += styles.length ? `<span style="${styles.join(";")}">${safe}</span>` : safe;
      };

      let buf = "";
      while (i < line.length) {
        if (line[i] === "\x1b" && line[i + 1] === "[") {
          emit(buf);
          buf = "";
          const end = line.indexOf("m", i + 2);
          if (end === -1) break;
          const rawCodes = line.slice(i + 2, end);
          const codes = rawCodes === "" ? [0] : rawCodes.split(";").map((c) => Number(c || 0));
          for (let k = 0; k < codes.length; k++) {
            const c = codes[k];
            if (c === 0) {
              fg = null; bg = null; bold = false; italic = false; underline = false; reverse = false;
            } else if (c === 1) bold = true;
            else if (c === 3) italic = true;
            else if (c === 4) underline = true;
            else if (c === 7) reverse = true;
            else if (c === 22) bold = false;
            else if (c === 23) italic = false;
            else if (c === 24) underline = false;
            else if (c === 27) reverse = false;
            else if (c >= 30 && c <= 37) fg = ANSI_16[c - 30];
            else if (c >= 90 && c <= 97) fg = ANSI_16[c - 90 + 8];
            else if (c === 39) fg = null;
            else if (c >= 40 && c <= 47) bg = ANSI_16[c - 40];
            else if (c >= 100 && c <= 107) bg = ANSI_16[c - 100 + 8];
            else if (c === 49) bg = null;
            else if (c === 38 || c === 48) {
              const isFg = c === 38;
              if (codes[k + 1] === 5 && k + 2 < codes.length) {
                const hex = xterm256ToHex(codes[k + 2]);
                if (isFg) fg = hex; else bg = hex;
                k += 2;
              } else if (codes[k + 1] === 2 && k + 4 < codes.length) {
                const hex =
                  "#" +
                  codes[k + 2].toString(16).padStart(2, "0") +
                  codes[k + 3].toString(16).padStart(2, "0") +
                  codes[k + 4].toString(16).padStart(2, "0");
                if (isFg) fg = hex; else bg = hex;
                k += 4;
              }
            }
          }
          i = end + 1;
        } else {
          buf += line[i++];
        }
      }
      emit(buf);
      return out || " ";
    })
    .join("\n");
}

function renderTerminalFrame(ansiText, caption, badge, outPng) {
  const htmlFile = outPng.replace(/\.png$/, ".html");
  const body = ansiToHtml(ansiText);
  const html = `<!doctype html>
<html>
<head>
<meta charset="utf-8" />
<style>
  * { box-sizing: border-box; margin: 0; padding: 0; }
  body {
    width: 1280px; height: 800px;
    background: radial-gradient(circle at 20% 15%, #23243a 0%, #11111b 65%, #0c0c14 100%);
    display: flex; flex-direction: column; align-items: center; justify-content: center;
    font-family: "JetBrains Mono", "SF Mono", "Menlo", monospace;
    color: #cdd6f4;
    padding: 18px 28px;
  }
  .window {
    width: 1220px;
    background: #1e1e2e;
    border: 1px solid #313244;
    border-radius: 12px;
    box-shadow: 0 24px 60px rgba(0,0,0,0.65);
    overflow: hidden;
  }
  .titlebar {
    height: 36px;
    background: #181825;
    border-bottom: 1px solid #313244;
    display: flex; align-items: center; padding: 0 14px; gap: 8px;
    font-size: 12px; color: #a6adc8;
  }
  .dot { width: 11px; height: 11px; border-radius: 50%; }
  .r { background: #f38ba8; } .y { background: #f9e2af; } .g { background: #a6e3a1; }
  .title { margin-left: 10px; font-weight: 600; color: #cdd6f4; }
  .badge {
    margin-left: auto;
    padding: 3px 9px;
    border-radius: 999px;
    background: rgba(203, 166, 247, 0.14);
    border: 1px solid rgba(203, 166, 247, 0.4);
    color: #cba6f7;
    font-size: 11px;
    font-weight: 600;
  }
  pre {
    padding: 12px 18px;
    font-size: 14.8px;
    line-height: 1.26;
    letter-spacing: 0.01em;
    white-space: pre;
    overflow: hidden;
    background: #1e1e2e;
    color: #cdd6f4;
    height: 660px;
  }
  .footer {
    width: 1220px;
    margin-top: 12px;
    display: flex; justify-content: space-between; align-items: center;
    font-size: 13px; color: #a6adc8;
  }
  .caption { color: #f5c2e7; font-weight: 600; }
  .meta { color: #7f849c; font-size: 12px; }
</style>
</head>
<body>
  <div class="window">
    <div class="titlebar">
      <span class="dot r"></span><span class="dot y"></span><span class="dot g"></span>
      <span class="title">nvim — NeoQuest.nvim (Live Neovim 0.12)</span>
      <span class="badge">${escapeHtml(badge)}</span>
    </div>
    <pre>${body}</pre>
  </div>
  <div class="footer">
    <span class="caption">${escapeHtml(caption)}</span>
    <span class="meta">github.com/Sheng-wei-Tsai/neoquest.nvim · 12 Chapters · 151 Plenary Tests</span>
  </div>
</body>
</html>`;
  fs.writeFileSync(htmlFile, html, "utf8");
  const chromeRes = spawnSync(
    CHROME,
    [
      "--headless=new",
      "--disable-gpu",
      "--no-sandbox",
      "--hide-scrollbars",
      "--force-device-scale-factor=1",
      "--window-size=1280,888",
      `--screenshot=${outPng}`,
      `file://${htmlFile}`,
    ],
    { stdio: "pipe" }
  );
  if (chromeRes.status !== 0) {
    throw new Error(`Chrome screenshot failed: ${chromeRes.stderr?.toString()}`);
  }
}

function main() {
  const initLua = path.join(tmpDir, "demo_init.lua");
  fs.writeFileSync(
    initLua,
    `
vim.opt.runtimepath:prepend(${JSON.stringify(ROOT)})
vim.opt.termguicolors = true
vim.opt.number = true
vim.opt.relativenumber = true
vim.opt.signcolumn = "yes"
vim.opt.laststatus = 2
vim.opt.cmdheight = 1
vim.opt.swapfile = false
vim.opt.shada = ""
vim.api.nvim_set_hl(0, "Normal",      { fg = "#cdd6f4", bg = "#1e1e2e" })
vim.api.nvim_set_hl(0, "NormalFloat", { fg = "#cdd6f4", bg = "#181825" })
vim.api.nvim_set_hl(0, "FloatBorder", { fg = "#585b70", bg = "#181825" })
vim.api.nvim_set_hl(0, "CursorLine",  { bg = "#313244" })
vim.api.nvim_set_hl(0, "LineNr",      { fg = "#585b70", bg = "#1e1e2e" })
vim.api.nvim_set_hl(0, "StatusLine",  { fg = "#cdd6f4", bg = "#181825" })
vim.api.nvim_set_hl(0, "VertSplit",   { fg = "#313244", bg = "#1e1e2e" })
vim.api.nvim_set_hl(0, "WinSeparator",{ fg = "#313244", bg = "#1e1e2e" })
vim.cmd("runtime plugin/neoquest.lua")
require("neoquest").setup()
`,
    "utf8"
  );

  const nvimCmd = `TERM=xterm-256color COLORTERM=truecolor XDG_DATA_HOME=${JSON.stringify(xdgData)} XDG_STATE_HOME=${JSON.stringify(xdgState)} ${JSON.stringify(NVIM)} -i NONE -u ${JSON.stringify(initLua)}`;

  console.log("1. Launching real Neovim + NeoQuest inside tmux...");
  tmux(["new-session", "-d", "-s", SESSION, "-x", String(COLS), "-y", String(ROWS), nvimCmd]);
  sleep(1000);

  const shots = [];
  let idx = 0;

  function capture(caption, badge, durationSec) {
    sleep(350);
    const ansi = tmux(["capture-pane", "-e", "-p", "-t", SESSION]);
    const outPng = path.join(framesDir, `frame-${String(++idx).padStart(3, "0")}.png`);
    renderTerminalFrame(ansi, caption, badge, outPng);
    shots.push({ file: outPng, duration: durationSec, caption });
    console.log(`   Captured [${idx}] ${caption} (${durationSec}s)`);
    return outPng;
  }

  function send(keys, waitMs = 450) {
    tmux(["send-keys", "-t", SESSION, ...keys]);
    sleep(waitMs);
  }

  try {
    // Scene 1: :NeoQuest Dashboard
    send([":NeoQuest", "Enter"], 700);
    const posterSrc = capture(
      "01 / :NeoQuest — RPG Dashboard, XP bar, daily quest & skill chapters",
      "DASHBOARD",
      4.0
    );

    // Scene 2: :NeoQuest chapters
    send(["Escape"], 300);
    send([":NeoQuest chapters", "Enter"], 700);
    capture(
      "02 / :NeoQuest chapters — 12 progressive chapters (Survival → Master Missions)",
      "12 CHAPTERS",
      3.5
    );

    // Scene 3: Jump into Chapter 3 Mission 3.1 (Delete the Line — YAML deploy config)
    send(["Escape"], 300);
    send([":NeoQuest chapter 3", "Enter"], 900);
    capture(
      "03 / Mission 3.1 — Real YAML buffer + floating brief + live keystroke HUD (PAR 2)",
      "ACTIVE MISSION",
      4.0
    );

    // Scene 4: Execute `dd` to delete `debug: true` -> instant validator + completion overlay!
    send(["d", "d"], 900);
    capture(
      "04 / Pressed `dd` (2/2 par) — TextChanged validator triggers 100% efficiency + XP!",
      "MISSION COMPLETE",
      4.5
    );

    // Scene 5: Wait for completion overlay auto-dismiss, then show Chapter 1 Survival Mode
    sleep(3600);
    capture(
      "05 / Auto-advances to next mission — real nginx.conf buffer + updated XP & streak HUD",
      "LIVE PROGRESSION",
      4.0
    );

    // Scene 6: Open :NeoQuest stats screen Tab 1 (Overview)
    send([":NeoQuest stats", "Enter"], 700);
    capture(
      "06 / :NeoQuest stats — live efficiency analytics, XP progress & completed missions",
      "STATS OVERVIEW",
      4.0
    );

    // Scene 7: Switch to Tab 3 (Keystroke Heatmap) inside Stats
    send(["3"], 600);
    capture(
      "07 / Stats Tab [3] — live keystroke frequency heatmap & personal records",
      "KEY HEATMAP",
      4.5
    );

    // Save poster & encode MP4
    fs.mkdirSync(path.join(ROOT, "docs", "demo"), { recursive: true });
    // Crop poster cleanly to exact 1280x800 (removes macOS headless chrome bottom bar)
    const posterDest = path.join(ROOT, "docs", "demo", "neoquest-poster.png");
    spawnSync(FFMPEG, ["-y", "-i", posterSrc, "-vf", "crop=1280:800:0:0", posterDest], { stdio: "pipe" });

    console.log("2. Encoding smooth 24fps H.264 MP4 with ffmpeg...");
    const args = ["-y"];
    for (const s of shots) {
      args.push("-loop", "1", "-t", String(s.duration), "-i", s.file);
    }
    const fadeDur = 0.35;
    const filters = [];
    for (let i = 0; i < shots.length; i++) {
      filters.push(`[${i}:v]crop=1280:800:0:0[c${i}]`);
    }
    let offset = 0;
    let prev = "c0";
    for (let i = 0; i < shots.length - 1; i++) {
      offset += shots[i].duration - fadeDur;
      const out = i === shots.length - 2 ? "vout" : `v${i + 1}`;
      filters.push(`[${prev}][c${i + 1}]xfade=transition=fade:duration=${fadeDur}:offset=${offset.toFixed(2)}[${out}]`);
      prev = out;
    }

    const outMp4 = path.join(ROOT, "docs", "demo", "neoquest-demo.mp4");
    args.push(
      "-filter_complex", filters.join(";"),
      "-map", "[vout]",
      "-r", "24",
      "-c:v", "libx264",
      "-pix_fmt", "yuv420p",
      "-crf", "23",
      "-preset", "medium",
      "-movflags", "+faststart",
      outMp4
    );

    const ff = spawnSync(FFMPEG, args, { stdio: "pipe" });
    if (ff.status !== 0) {
      console.error(ff.stderr?.toString());
      throw new Error(`ffmpeg exited with status ${ff.status}`);
    }

    const stat = fs.statSync(outMp4);
    console.log(`✅ Demo recorded: ${outMp4} (${(stat.size / 1024).toFixed(1)} KB)`);
    console.log(`✅ Poster image:  ${posterDest}`);
  } finally {
    try { spawnSync(TMUX, ["kill-session", "-t", SESSION], { stdio: "ignore" }); } catch { /* ignore */ }
    try { fs.rmSync(tmpDir, { recursive: true, force: true }); } catch { /* ignore */ }
  }
}

main();
