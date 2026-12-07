# bootstrap.nu — the retired Python bot's runtime prep. Unit: the only pure
# decision, the venv/python path derivation. E2E: the real script against a
# fixture HOME (a fake venv python) and a stub `uv`, so nothing touches the
# network or the live ~/.zcode/hooks.
# kind: unit
# kind: e2e
use std/assert
use ../../bootstrap.nu runtime-layout

export type PathText = string
export type Paths = list<PathText>
export type ExitCode = int
export type OutputText = string
export type RunResult = record<exit_code: ExitCode, stdout: OutputText, stderr: OutputText>
export type Layout = record<venv: PathText, py: PathText>

# ── unit: the layout is home-relative, absolute and deterministic ─────────
let home: PathText = (mktemp -d)
let layout: Layout = (runtime-layout $home)
assert equal $layout.venv ($home | path join '.zcode/hooks/venv')
assert equal $layout.py ($home | path join '.zcode/hooks/venv/bin/python3')
assert equal ($layout.py | path basename) 'python3'
assert equal (runtime-layout $home) $layout "the derivation is a function of home alone"
^rm -rf $home

# ── e2e: the real script, fixture HOME + stub uv ─────────────────────────
let root: PathText = (mktemp -d)
let e2eHome: PathText = ($root | path join 'home')
let e2eBin: PathText = ($root | path join 'bin')
let venvBin: PathText = ($e2eHome | path join '.zcode/hooks/venv/bin')
mkdir $e2eBin $venvBin
let nuExe: PathText = ($nu.current-exe | into string)

# Fixture python: the venv exists already, so the script skips `uv venv`.
$"#!($nuExe)\nprint 'Python 3.13.0'\n" | save -f ($venvBin | path join 'python3')
^chmod +x ($venvBin | path join 'python3')

# Stub uv: every subcommand answers cleanly; the script only needs exit 0.
$"#!($nuExe)\nprint 'uv stub'\n" | save -f ($e2eBin | path join 'uv')
^chmod +x ($e2eBin | path join 'uv')

const HERE: PathText = (path self)
let script: PathText = ($HERE | path dirname | path dirname | path dirname | path join 'bootstrap.nu')
let e2ePath: Paths = ($env.PATH | prepend $e2eBin)
let run: RunResult = (with-env { HOME: $e2eHome, PATH: $e2ePath } { ^$nu.current-exe -n $script } | complete)
assert equal $run.exit_code 0 $run.stderr
assert ($run.stdout | str contains 'Python 3.13') $run.stdout
assert ($run.stdout | str contains 'runtime ready') $run.stdout
assert ($run.stdout | str contains 'Python 3.13.0') "the fixture venv python answered"

# The missing-uv door: no uv on PATH -> the one honest error, exit 1.
let noUv: RunResult = (with-env { HOME: $e2eHome, PATH: ['/usr/bin' '/bin'] } { ^$nu.current-exe -n $script } | complete)
assert equal $noUv.exit_code 1 "without uv the script must stop"
assert ($noUv.stderr | str contains 'uv is not installed') $noUv.stderr

^rm -rf $root
print 'bootstrap.nu ok — layout unit, fixture e2e (ready + missing uv)'
