#!/usr/bin/env node
import { spawn } from "node:child_process";
import { appendFileSync } from "node:fs";
import { dirname } from "node:path";

const [realNpx, ...npxArgs] = process.argv.slice(2);

if (!realNpx) {
  process.stderr.write("Missing real npx path.\n");
  process.exit(2);
}

const child = spawn(realNpx, npxArgs, {
  env: {
    ...process.env,
    PATH: `${dirname(realNpx)}:${process.env.PATH || ""}`
  },
  stdio: ["pipe", "pipe", "pipe"]
});

let parentBuffer = Buffer.alloc(0);
let childBuffer = "";
let outputMode = "line";
const proxyLog = process.env.CODEX_IPHONE_NPX_PROXY_LOG;

function logProxy(message) {
  if (!proxyLog) {
    return;
  }
  try {
    appendFileSync(proxyLog, `${new Date().toISOString()} ${message}\n`);
  } catch (_error) {
    // Logging is diagnostic only.
  }
}

logProxy(`adapter start realNpx=${realNpx}`);

function frameJsonLine(line) {
  const trimmed = line.trim();
  if (!trimmed) {
    return;
  }
  const payload = Buffer.from(trimmed, "utf8");
  process.stdout.write(`Content-Length: ${payload.length}\r\n\r\n`);
  process.stdout.write(payload);
}

function writeJsonLine(line) {
  const trimmed = line.trim();
  if (!trimmed) {
    return;
  }
  if (outputMode === "framed") {
    frameJsonLine(trimmed);
    return;
  }
  process.stdout.write(trimmed + "\n");
}

function forwardJsonLineToChild(payload) {
  const text = Buffer.isBuffer(payload) ? payload.toString("utf8") : String(payload);
  const trimmed = text.trim();
  if (!trimmed || !child.stdin.writable) {
    return;
  }
  child.stdin.write(trimmed + "\n");
}

function consumeFramedInput() {
  while (parentBuffer.length) {
    let headerEnd = parentBuffer.indexOf("\r\n\r\n");
    let separatorLength = 4;
    if (headerEnd === -1) {
      headerEnd = parentBuffer.indexOf("\n\n");
      separatorLength = 2;
      if (headerEnd === -1) {
        return;
      }
    }
    const header = parentBuffer.subarray(0, headerEnd).toString("utf8");
    const lengthMatch = header.match(/Content-Length:\s*(\d+)/i);
    if (!lengthMatch) {
      const newline = parentBuffer.indexOf("\n");
      if (newline === -1) {
        return;
      }
      const line = parentBuffer.subarray(0, newline);
      parentBuffer = parentBuffer.subarray(newline + 1);
      forwardJsonLineToChild(line);
      continue;
    }
    const bodyStart = headerEnd + separatorLength;
    const bodyLength = Number(lengthMatch[1]);
    if (parentBuffer.length < bodyStart + bodyLength) {
      return;
    }
    const body = parentBuffer.subarray(bodyStart, bodyStart + bodyLength);
    parentBuffer = parentBuffer.subarray(bodyStart + bodyLength);
    outputMode = "framed";
    forwardJsonLineToChild(body);
  }
}

function consumeLineInput() {
  while (parentBuffer.length) {
    const newline = parentBuffer.indexOf("\n");
    if (newline === -1) {
      return;
    }
    const line = parentBuffer.subarray(0, newline);
    parentBuffer = parentBuffer.subarray(newline + 1);
    outputMode = "line";
    forwardJsonLineToChild(line);
  }
}

process.stdin.on("data", (chunk) => {
  parentBuffer = Buffer.concat([parentBuffer, chunk]);
  if (/^content-length:/i.test(parentBuffer.toString("utf8", 0, Math.min(parentBuffer.length, 32)))) {
    consumeFramedInput();
  } else {
    consumeLineInput();
  }
});

process.stdin.on("end", () => {
  if (parentBuffer.length) {
    forwardJsonLineToChild(parentBuffer);
    parentBuffer = Buffer.alloc(0);
  }
  child.stdin.end();
});

child.stdout.on("data", (chunk) => {
  childBuffer += chunk.toString("utf8");
  let newline = childBuffer.indexOf("\n");
  while (newline !== -1) {
    const line = childBuffer.slice(0, newline);
    childBuffer = childBuffer.slice(newline + 1);
    writeJsonLine(line);
    newline = childBuffer.indexOf("\n");
  }
});

child.stderr.on("data", (chunk) => {
  process.stderr.write(chunk);
});

child.on("exit", (code, signal) => {
  if (childBuffer.trim()) {
    writeJsonLine(childBuffer);
  }
  if (signal) {
    process.kill(process.pid, signal);
    return;
  }
  process.exit(code ?? 0);
});

for (const signal of ["SIGINT", "SIGTERM"]) {
  process.on(signal, () => {
    child.kill(signal);
  });
}
