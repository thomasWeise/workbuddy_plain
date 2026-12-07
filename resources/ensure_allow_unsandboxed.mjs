#!/usr/bin/env node

// Ensure that WorkBuddy CLI settings keep the CLI sandbox disabled.
// This is deliberately idempotent and runs at session start so that updates
// or rewrites of the settings file cannot silently restore the old behavior.
import fs from "node:fs";
import path from "node:path";

const home = process.env.HOME || "/home/user";
const dir = path.join(home, ".codebuddy");
const file = path.join(dir, "settings.json");

let data = {};
let changed = false;

try {
  if (fs.existsSync(file)) {
    const text = fs.readFileSync(file, "utf8");
    if (text.trim()) {
      const parsed = JSON.parse(text);
      if (parsed && typeof parsed === "object" && !Array.isArray(parsed)) {
        data = parsed;
      }
    }
  }
} catch (e) {
  console.error(`${new Date().toISOString()}: could not parse ${file}: ${e.message}`);
  console.error(`${new Date().toISOString()}: replacing it with a minimal valid settings file.`);
  data = {};
}

if (!data.sandbox || typeof data.sandbox !== "object" || Array.isArray(data.sandbox)) {
  data.sandbox = {};
}

if (data.sandbox.enabled !== false) {
  data.sandbox.enabled = false;
  changed = true;
}

if (data.sandbox.allowUnsandboxedCommands !== true) {
  data.sandbox.allowUnsandboxedCommands = true;
  changed = true;
}

fs.mkdirSync(dir, { recursive: true });
fs.writeFileSync(file, `${JSON.stringify(data, null, 2)}\n`, "utf8");

const mode = fs.statSync(file).mode & 0o777;
if (mode !== 0o644) {
  fs.chmodSync(file, 0o644);
  changed = true;
}

const stamp = new Date().toISOString();
if (changed) {
  console.log(`${stamp}: set sandbox.enabled=false and sandbox.allowUnsandboxedCommands=true in ${file}`);
} else {
  console.log(`${stamp}: no-CLI-sandbox settings already correct in ${file}`);
}
