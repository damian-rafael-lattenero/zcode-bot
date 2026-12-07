# bot-revive.nu — the Mac-side red button. Unit: the heartbeat freshness
# predicate and the announcement text; hb-beating? over real temp files.
# E2E: the real script over a fixture HOME with a stub `launchctl`, once
# revived (stale nuclear flag cleared) and once refused (kickstart fails).
# kind: unit
# kind: e2e
use std/assert
use ../bot-revive.nu [beat-fresh? revive-message hb-beating?]

export type PathText = string
export type Paths = list<PathText>
export type Seconds = int
export type ExitCode = int
export type OutputText = string
export type RunResult = record<exit_code: ExitCode, stdout: OutputText, stderr: OutputText>

const HERE: PathText = (path self)
const SCRIPT: PathText = ($HERE | path dirname | path dirname | path join 'bot-revive.nu')

# ── unit: the freshness window is inclusive at 10 s ───────────────────────
assert equal (beat-fresh? 100 100) true
assert equal (beat-fresh? 100 90) true
assert equal (beat-fresh? 100 89) false
assert equal (beat-fresh? 100 91) true

# ── unit: the announcement carries the verdict ────────────────────────────
assert ((revive-message true) | str contains 'transport beating') "beating is announced"
assert (not ((revive-message false) | str contains 'transport beating')) "silence is not"
assert ((revive-message false) | str starts-with '🟥 bot-revive from the Mac') "same voice both ways"

# ── unit: hb-beating? over real files ────────────────────────────────────
let probe: PathText = (mktemp -d)
let hb: PathText = ($probe | path join 'hb-transport')
assert equal (hb-beating? $hb) false "absent beat is not beating"
'1' | save -f $hb
assert equal (hb-beating? $hb) true "a just-written beat is beating"
^touch -t 202001010000 $hb
assert equal (hb-beating? $hb) false "an old beat is not beating"
^rm -rf $probe

# ── e2e fixtures ─────────────────────────────────────────────────────────
let root: PathText = (mktemp -d)
let bin: PathText = ($root | path join 'bin')
let binFail: PathText = ($root | path join 'bin-fail')
mkdir $bin $binFail
let nuExe: PathText = ($nu.current-exe | into string)
$"#!($nuExe)\nexit 0\n" | save -f ($bin | path join 'launchctl')
$"#!($nuExe)\nexit 1\n" | save -f ($binFail | path join 'launchctl')
^chmod +x ($bin | path join 'launchctl') ($binFail | path join 'launchctl')
let e2ePath: Paths = ($env.PATH | prepend $bin)
let failPath: Paths = ($env.PATH | prepend $binFail)

# ── e2e 1: revive — kickstart ok, stale nuclear flag cleared ─────────────
let home: PathText = ($root | path join 'home')
let state: PathText = ($home | path join '.zcode/hooks/state')
mkdir $state
'1' | save -f ($state | path join 'hb-transport')
'orphan' | save -f ($state | path join 'bot-nuclear')
let revived: RunResult = (with-env { HOME: $home, PATH: $e2ePath } { ^$nu.current-exe -n $SCRIPT } | complete)
assert equal $revived.exit_code 0 $revived.stderr
assert ($revived.stdout | str contains 'poller kickstarted') $revived.stdout
assert ($revived.stdout | str contains 'stale nuclear flag cleared') $revived.stdout
assert ($revived.stdout | str contains 'bot-revive done') $revived.stdout
assert (not (($state | path join 'bot-nuclear') | path exists)) "the nuclear flag did not survive"

# ── e2e 2: the refused kickstart is the one hard stop ───────────────────
let home2: PathText = ($root | path join 'home2')
let state2: PathText = ($home2 | path join '.zcode/hooks/state')
mkdir $state2
'1' | save -f ($state2 | path join 'hb-transport')
let refused: RunResult = (with-env { HOME: $home2, PATH: $failPath } { ^$nu.current-exe -n $SCRIPT } | complete)
assert equal $refused.exit_code 1 "a dead kickstart stops the revive"
assert ($refused.stderr | str contains 'would not kickstart') $refused.stderr

^rm -rf $root
print 'bot-revive.nu ok — freshness unit, revive + refusal e2e'
