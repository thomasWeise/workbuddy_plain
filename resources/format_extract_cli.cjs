#!/usr/bin/env node
"use strict";

const { spawnSync } = require("child_process");

const CLI =
  process.env.WORKBUDDY_FORMAT_EXTRACT ||
  "/usr/local/bin/workbuddy-format-extract";
const result = spawnSync(CLI, process.argv.slice(2), { stdio: "inherit" });

if (result.error) {
  console.error(`ERROR: could not start ${CLI}: ${result.error.message}`);
  process.exit(1);
}

process.exit(result.status === null ? 1 : result.status);
