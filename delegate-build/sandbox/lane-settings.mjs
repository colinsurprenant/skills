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
    { encoding: 'utf8', stdio: ['ignore', 'pipe', 'ignore'] },
  ).replace(/\n$/, '').split('\n');
} catch (e) {
  if (typeof e.status !== 'number') throw e; // git did not run at all
  note(`no git work tree at ${process.cwd()}, so there is no repo to write-protect`);
}

// The native realpath also restores the on-disk letter case, which Seatbelt
// compares and a case-insensitive volume does not.
for (const dir of new Set(dirs.map((d) => realpathSync.native(d)))) {
  if (roots.some((r) => within(dir, r))) {
    note(`${dir} holds a folder this lane has to write to, so it is not write-protected`);
  } else if (roots.some((r) => within(r, dir))) {
    // srt reads * ? [ ] as a glob, with no escape. Match each such character
    // with ?, and name the contents too, since a glob covers no subtree. Not
    // with a plain /**, which srt strips from the end of a path.
    const pattern = dir.replace(/[*?[\]]/g, '?');
    denyWrite.push(...(pattern.includes('?') ? [pattern, `${pattern}/**/*`] : [dir]));
  }
}

process.stdout.write(`${JSON.stringify(settings, null, 2)}\n`);
