// lane-settings.mjs <srt settings file>: print those settings with a write block
// on the repo under review, the one the current directory belongs to.
//
// Temp space is writable in every review lane, and a branch is often built in a
// worktree there, so without this the reviewer could change the code it judges.
// Covers the work tree and, for a linked worktree, the main clone's .git too.
//
// Node because srt itself runs on it. Any failure exits non-zero with nothing
// useful on stdout, and the wrapper then starts no review.
import { execFileSync } from 'node:child_process';
import { readFileSync, realpathSync } from 'node:fs';
import { homedir } from 'node:os';
import path from 'node:path';

const note = (text) => console.error(`lane-settings: ${text}`);
const refuse = (text) => { note(text); process.exit(1); };
const within = (dir, p) => {
  const rel = path.relative(dir, p);
  return rel !== '..' && !rel.startsWith(`..${path.sep}`);
};
const realOr = (p) => {
  try { return realpathSync.native(p); } catch { return path.resolve(p); }
};

const settings = JSON.parse(readFileSync(process.argv[2], 'utf8'));
const { allowWrite, denyWrite } = settings.filesystem;
const roots = allowWrite.map((p) => realOr(p.replace(/^~(?=\/|$)/, homedir())));

let dirs = [];
try {
  dirs = execFileSync(
    'git',
    ['rev-parse', '--path-format=absolute', '--show-toplevel', '--git-common-dir'],
    { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], env: { ...process.env, LC_ALL: 'C' } },
  ).replace(/\n$/, '').split('\n');
} catch (e) {
  // Only git's own "no repository here" means there is nothing to protect. Any
  // other failure (unsafe ownership, a broken config) can hide a writable repo.
  const why = (e.stderr || e.message).trim();
  if (!/^fatal: not a git repository \(or any/m.test(why)) refuse(`git could not name the repo here: ${why}`);
  note(`no git repo at ${process.cwd()}, so there is nothing to write-protect`);
}

// The native realpath also restores the on-disk letter case, which Seatbelt
// compares and a case-insensitive volume does not.
for (const dir of new Set(dirs.map((d) => realpathSync.native(d)))) {
  if (roots.some((r) => within(dir, r))) {
    note(`${dir} is or holds a folder this lane has to write to, so no write block is added`);
  } else if (roots.some((r) => within(r, dir))) {
    // srt reads these as a glob, with no escape, and a glob entry protects
    // neither the subtree nor the parent folders' names.
    if (/[*?[\]]/.test(dir)) refuse(`srt cannot write-protect a path with * ? [ or ] in it, move the repo: ${dir}`);
    denyWrite.push(dir);
  }
}

process.stdout.write(`${JSON.stringify(settings, null, 2)}\n`);
