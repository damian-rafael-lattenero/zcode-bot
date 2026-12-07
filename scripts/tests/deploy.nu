# deploy.nu — the retired Python bot's deploy pipeline. Unit: the line
# parser (launchctl list -> PID), the plist renderer and the backup stamp.
# E2E: the real script over a fixture HOME (hooks + backups + LaunchAgents)
# with stub `python3`/`launchctl`, once through the headless door and twice
# through the rollback door — no live launchd, no copy outside the fixture.
# kind: unit
# kind: e2e
use std/assert
use ../../deploy.nu [parse-pid render-plist backup-stamp]

export type PathText = string
export type Paths = list<PathText>
export type ExitCode = int
export type OutputText = string
export type RunResult = record<exit_code: ExitCode, stdout: OutputText, stderr: OutputText>
export type DirPath = string

const HERE: PathText = (path self)
const SCRIPT: PathText = ($HERE | path dirname | path dirname | path dirname | path join 'deploy.nu')
const LABEL: PathText = 'com.zcode.telegram-cmds'

# ── unit: pid parsing ────────────────────────────────────────────────────
let listing: PathText = "-\t0\tcom.example\n4242\t0\tcom.zcode.telegram-cmds\n"
assert equal (parse-pid $listing $LABEL) '4242'
assert equal (parse-pid $listing 'com.example') '-'
assert equal (parse-pid $listing 'com.absent') ''
assert equal (parse-pid "12\t0\tcom.zcode.telegram-cmds-helper\n" $LABEL) '12' "a substring label still matches (the installed shape)"
assert equal (parse-pid "  7\t0\tcom.zcode.telegram-cmds  \n" $LABEL) '7' "leading/trailing whitespace is trimmed"

# ── unit: the plist template's two placeholders ──────────────────────────
assert equal (render-plist 'bin REPO/scripts/x.py log HOME/.zcode/x' '/r' '/h') 'bin /r/scripts/x.py log /h/.zcode/x'
assert equal (render-plist 'plain' '/r' '/h') 'plain'

# ── unit: the backup stamp is the injected clock's format ────────────────
assert equal (backup-stamp 2026-01-02T03:04:05) '20260102-030405'
assert equal (backup-stamp 2025-12-31T23:59:59) '20251231-235959'

# ── e2e fixtures ─────────────────────────────────────────────────────────
let root: PathText = (mktemp -d)
let bin: PathText = ($root | path join 'bin')
mkdir $bin
let nuExe: PathText = ($nu.current-exe | into string)
$"#!($nuExe)\nexit 0\n" | save -f ($bin | path join 'python3')
$"#!($nuExe)\nexit 0\n" | save -f ($bin | path join 'launchctl')
^chmod +x ($bin | path join 'python3') ($bin | path join 'launchctl')
let e2ePath: Paths = ($env.PATH | prepend $bin)

def seed-hooks [hooks: DirPath]: nothing -> nothing {
    mkdir $hooks ($hooks | path join 'state') ($hooks | path join 'backups') ($hooks | path join 'zcode_bot')
    'old-telegram' | save -f ($hooks | path join 'zcode-telegram.py')
    'old-proto' | save -f ($hooks | path join 'zcode_proto.py')
    '(version 1)' | save -f ($hooks | path join 'nodock.sb')
    'old-module' | save -f ($hooks | path join 'zcode_bot' 'state.py')
}

# ── e2e 1: the headless door (ZCODE_BOT_RUNTIME set) ─────────────────────
let home: PathText = ($root | path join 'home')
let hooks: DirPath = ($home | path join '.zcode/hooks')
seed-hooks $hooks
mkdir ($home | path join 'Library/LaunchAgents')
let door: RunResult = (with-env { HOME: $home, PATH: $e2ePath, ZCODE_BOT_RUNTIME: '1' } { ^$nu.current-exe -n $SCRIPT } | complete)
assert equal $door.exit_code 0 $door.stderr
assert ($door.stdout | str contains 'compiled + imports + anti-dup + ritual OK') $door.stdout
assert ($door.stdout | str contains 'deploy from a headless turn') $door.stdout
assert equal (ls ($hooks | path join 'backups') | length) 1 "one backup was taken"
assert (($hooks | path join 'state/reload-now') | path exists) "the door was armed"
let plistDst: PathText = ($home | path join 'Library/LaunchAgents/com.zcode.bot-healer.plist')
assert ($plistDst | path exists) "the healer plist landed"
assert ((open --raw $plistDst) | str contains $home) "the plist carries the fixture home"
assert (not ((open --raw ($hooks | path join 'zcode-telegram.py')) == 'old-telegram')) "src replaced the live copy"

# ── e2e 2: the rollback door restores the newest backup ──────────────────
let home2: PathText = ($root | path join 'home2')
let hooks2: DirPath = ($home2 | path join '.zcode/hooks')
seed-hooks $hooks2
let bk2: DirPath = ($hooks2 | path join 'backups/20260101-000000')
mkdir ($bk2 | path join 'zcode_bot')
'good-telegram' | save -f ($bk2 | path join 'zcode-telegram.py')
'good-proto' | save -f ($bk2 | path join 'zcode_proto.py')
'(version 0)' | save -f ($bk2 | path join 'nodock.sb')
'good-module' | save -f ($bk2 | path join 'zcode_bot' 'state.py')
let back: RunResult = (with-env { HOME: $home2, PATH: $e2ePath } { ^$nu.current-exe -n $SCRIPT --rollback } | complete)
assert equal $back.exit_code 0 $back.stderr
assert ($back.stdout | str contains 'restoring') $back.stdout
assert ($back.stdout | str contains 'rollback applied and poller restarted') $back.stdout
assert equal (open --raw ($hooks2 | path join 'zcode-telegram.py')) 'good-telegram' "the backup won"

# ── e2e 3: the empty backups dir refuses, exit 1 ─────────────────────────
let home3: PathText = ($root | path join 'home3')
let hooks3: DirPath = ($home3 | path join '.zcode/hooks')
mkdir $hooks3 ($hooks3 | path join 'backups')
let empty: RunResult = (with-env { HOME: $home3, PATH: $e2ePath } { ^$nu.current-exe -n $SCRIPT --rollback } | complete)
assert equal $empty.exit_code 1 "no backups is a hard stop"
assert ($empty.stderr | str contains 'no backups found') $empty.stderr

^rm -rf $root
print 'deploy.nu ok — pid/plist/stamp unit, headless + rollback e2e'
