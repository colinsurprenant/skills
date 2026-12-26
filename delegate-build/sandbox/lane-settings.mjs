// lane-settings.mjs <srt settings file>: print those settings with a write block
// on the repo under review, the one the current directory belongs to.
//
// Temp space is writable in every review lane, and a branch is often built in a
// worktree there, so without this the reviewer could change the code it judges.
// Covers the work tree and, for a linked worktree, the main clone's .git too.
// The one exception: a repo that is or holds a folder the lane has to write to
// gets a notice on stderr instead.
//
// Node because srt itself runs on it. Any failure exits non-zero with nothing
// useful on stdout, and the wrapper then starts no review.
import { execFileSync } from 'node:child_process';
import { lstatSync, readFileSync, realpathSync } from 'node:fs';
import { homedir } from 'node:os';
import path from 'node:path';

const note = (text) => console.error(`lane-settings: ${text}`);
const refuse = (text) => { note(`refused: ${text}`); process.exit(1); };
const within = (dir, p) => {
  const rel = path.relative(dir, p);
  return rel !== '..' && !rel.startsWith(`..${path.sep}`);
};
// The real path, also of a folder that does not exist yet: a missing state
// folder under a symlink belongs where the link points.
const real = (p) => {
  try {
    return realpathSync.native(p);
  } catch (e) {
    if (e.code !== 'ENOENT') throw e;
    if (lstatSync(p, { throwIfNoEntry: false })) refuse(`${p} is a link to something that does not exist`);
    return path.join(real(path.dirname(p)), path.basename(p));
  }
};

const settings = JSON.parse(readFileSync(process.argv[2], 'utf8'));
const { allowWrite, denyWrite } = settings.filesystem;
const roots = allowWrite.map((p) => real(p.replace(/^~(?=\/|$)/, homedir())));

// Without the caller's GIT_* variables, which can name another repo or hide this
// one; past mount points, so that a disk mounted inside a checkout still leads to
// it; and in English, for the check on the message below.
const env = Object.fromEntries(Object.entries(process.env).filter(([k]) => !k.startsWith('GIT_')));
env.GIT_DISCOVERY_ACROSS_FILESYSTEM = '1';
env.LC_ALL = 'C';

const cwd = realpathSync.native(process.cwd());
let dirs = [];
try {
  dirs = execFileSync(
    'git',
    ['rev-parse', '--show-toplevel', '--git-common-dir'],
    { encoding: 'utf8', stdio: ['ignore', 'pipe', 'pipe'], env },
  ).replace(/\n$/, '').split('\n');
} catch (e) {
  // Only git's own "no repository here" means there is nothing to protect. Any
  // other failure (unsafe ownership, a broken config) can hide a writable repo,
  // and can quote a path, so the match is on the start of the message alone.
  const why = (e.stderr || e.message).trim();
  if (!/^fatal: not a git repository \(or any of the parent directories\)/.test(why)) refuse(`git could not name the repo here: ${why}`);
  note(`no git repo at ${cwd}, so there is nothing to write-protect`);
}
// A newline in a path or a core.worktree setting makes the answer name something
// other than the checkout we are in.
if (dirs.length && (dirs.length !== 2 || !within(real(dirs[0]), cwd))) {
  refuse(`git's answer does not name the checkout at ${cwd}`);
}

// The native realpath also restores the on-disk letter case, which Seatbelt
// compares and a case-insensitive volume does not, and it takes the common .git
// from the current directory, which git may name it relative to.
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
