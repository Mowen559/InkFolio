import fs from 'node:fs';
import path from 'node:path';

const MAX_LINES = 500;
const ROOT = process.cwd();
const BASELINE_PATH = path.join(ROOT, 'tool', 'file-size-baseline.json');

const SCAN_DIRS = ['lib', 'android', 'ios', 'windows', 'macos', 'linux'];
const SOURCE_EXTS = new Set(['.dart', '.kt', '.java', '.swift', '.cc', '.cpp', '.h', '.js', '.ts', '.mjs']);
const SKIP_DIRS = new Set(['.git', '.cxx', 'build', '.dart_tool', '.gradle', 'Pods', 'ephemeral', 'node_modules']);

function shouldSkipFile(relPath) {
  const base = path.basename(relPath);
  if (
    base.endsWith('.g.dart') ||
    base.endsWith('.freezed.dart') ||
    base.endsWith('.bundle.js') ||
    base.startsWith('generated_') ||
    base === 'GeneratedPluginRegistrant.swift' ||
    base === 'GeneratedPluginRegistrant.java' ||
    base === 'GeneratedPluginRegistrant.h' ||
    base === 'GeneratedPluginRegistrant.m'
  ) {
    return true;
  }
  return false;
}

function collectFiles(dir, out) {
  if (!fs.existsSync(dir)) return;
  for (const entry of fs.readdirSync(dir, { withFileTypes: true })) {
    const full = path.join(dir, entry.name);
    if (entry.isDirectory()) {
      if (!SKIP_DIRS.has(entry.name)) collectFiles(full, out);
      continue;
    }
    if (!entry.isFile()) continue;
    const ext = path.extname(entry.name).toLowerCase();
    if (!SOURCE_EXTS.has(ext)) continue;
    const rel = path.relative(ROOT, full).replace(/\\/g, '/');
    if (!shouldSkipFile(rel)) out.push({ full, rel });
  }
}

function countLines(filePath) {
  const content = fs.readFileSync(filePath, 'utf8');
  return content.split(/\r\n|\n|\r/).length;
}

const baselineRaw = fs.existsSync(BASELINE_PATH)
  ? JSON.parse(fs.readFileSync(BASELINE_PATH, 'utf8'))
  : { maxLines: MAX_LINES, files: {} };
const baseline = baselineRaw.files || {};

const files = [];
for (const dir of SCAN_DIRS) {
  collectFiles(path.join(ROOT, dir), files);
}

const violations = [];
for (const { full, rel } of files) {
  const lines = countLines(full);
  if (lines <= MAX_LINES) continue;
  const limit = Object.prototype.hasOwnProperty.call(baseline, rel) ? baseline[rel] : MAX_LINES;
  if (lines > limit) {
    violations.push(
      Object.prototype.hasOwnProperty.call(baseline, rel)
        ? `${rel}: ${lines} lines (exceeds legacy ratchet baseline ${limit}, +${lines - limit})`
        : `${rel}: ${lines} lines (exceeds hard limit ${MAX_LINES})`
    );
  }
}

if (violations.length > 0) {
  console.error(`\n[file-size-gate] FAILED: ${violations.length} file(s) violate the ${MAX_LINES}-line limit:`);
  for (const v of violations) console.error(`  - ${v}`);
  console.error('\nPlease split large files into smaller focused modules/helpers before merging.\n');
  process.exit(1);
}

console.log(`[file-size-gate] PASSED: scanned ${files.length} source file(s), 0 violations (hard limit ${MAX_LINES} lines).`);
