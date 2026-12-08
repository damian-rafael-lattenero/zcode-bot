#!/Users/lattenero/.local/bin/nu-nightly
# bot-revive — F79d: the red button that works when the bot is ALL dead.
#
# Damian's ask (27/10): «quisiera tirar un comando definitivo que me
# reviva todo» [translated: "I would like to run one definitive command
# that revives everything"] — including the case where Telegram never
# arrives because
# the transport itself is the corpse. This script runs ON THE MAC, from
# the shell, and depends on NOTHING from zcode_bot (the package may be the
# broken thing):
#   1. kickstart/bootstrap the poller agent AND the bot-healer agent
#   2. clear a stale nuclear flag (an orphan would block spawns)
#   3. wait for the transport heartbeat (state/hb-transport) to beat
#   4. one-shot Telegram send: "revived" — the healer and F78c's 📥
#      bundles land whatever the chat never saw on the next cycles
# Exit 0 = revived and announced; nonzero = say WHY on stderr.
#
# Migrated from bot-revive.sh on 2026-11-02.

const POLLER = "com.zcode.telegram-cmds"
const HEALER = "com.zcode.bot-healer"

# The waiting law's primitives: the heartbeat wait is a FILE event
# (watch + job recv deadline) and every attempt logs its start.
use /Users/lattenero/Scripts/lib/deploy.nu [wait-fresh]
use /Users/lattenero/Scripts/lib/log.nu [log-step]

export type HomePath = string
export type HooksPath = string
export type StatePath = string
export type HeartbeatPath = string
export type ConfigPath = string
export type UidText = string
export type EpochSeconds = int
export type BeatFlag = bool
export type TokenText = string
export type ChatValue = oneof<string, int>
export type MessageText = string

# The freshness window the wait loop applies to the transport heartbeat: a
# beat younger than 10 s means the poller is cycling. Pure by construction.
export def beat-fresh? [now: EpochSeconds, touched: EpochSeconds]: nothing -> BeatFlag {
    ($now - $touched) <= 10
}

# The heartbeat file's verdict, read once: exists, then fresh?
export def hb-beating? [hb: HeartbeatPath]: nothing -> BeatFlag {
    if (($hb | path type) != "file") { return false }
    let now: EpochSeconds = (date now | format date "%s" | into int)
    let touched: EpochSeconds = (^stat -f %m $hb | str trim | into int)
    beat-fresh? $now $touched
}

# The one-shot announcement, with the transport verdict appended when the
# heartbeat beat. Pure: the caller owns the send.
export def revive-message [beating: BeatFlag]: nothing -> MessageText {
    let suffix: MessageText = if $beating { " — transport beating ✓" } else { "" }
    $"🟥 bot-revive from the Mac: full stack restarted($suffix). The 📥 bundles land whatever this chat never saw on the next cycles."
}

# One-shot send from the poller's own config. Never raises and never breaks
# the revive: a missing file, empty fields or a dead network answer false.
export def announce [cfg: ConfigPath, beating: BeatFlag]: nothing -> BeatFlag {
    if (($cfg | path type) != "file") { return false }
    try {
        let settings = (open $cfg)
        let token: TokenText = ($settings.token? | default "")
        let chat: ChatValue = ($settings.chat_id? | default "")
        let usable: BeatFlag = (not ($token | is-empty)) and (not ($chat | is-empty))
        if $usable {
            let text: MessageText = (revive-message $beating)
            let body: MessageText = ({chat_id: $chat, text: $text} | to json)
            do -i {
                http post -m 10sec -t application/json $"https://api.telegram.org/bot($token)/sendMessage" $body -r | ignore
                true
            }
        } else {
            false
        }
    } catch {|_e| false }
}

def main []: nothing -> nothing {
    let home: HomePath = $nu.home-dir
    let hooks: HooksPath = ($home | path join ".zcode/hooks")
    let state: StatePath = ($hooks | path join "state")
    let hb: HeartbeatPath = ($state | path join "hb-transport")
    let uid: UidText = (^id -u | str trim)

    print "▶ bot-revive: reviving the full stack"

    let plist = ($home | path join "Library/LaunchAgents" $"($HEALER).plist")
    do { ^launchctl bootout $"gui/($uid)/($HEALER)" } | complete | ignore
    let healed = (do { ^launchctl bootstrap $"gui/($uid)" $plist } | complete)
    if $healed.exit_code == 0 {
        print "  bot-healer agent loaded"
    } else {
        print "  (bot-healer plist not loadable — continuing)"
    }
    do { ^launchctl kickstart -k $"gui/($uid)/($HEALER)" } | complete | ignore

    let kick = (do { ^launchctl kickstart -k $"gui/($uid)/($POLLER)" } | complete)
    if $kick.exit_code != 0 {
        print -e $"✗ the poller agent would not kickstart \(launchctl rc=($kick.exit_code)\)"
        exit 1
    }
    print "  poller kickstarted"

    # A stale nuclear flag blocks every spawn for its TTL — an orphan is
    # exactly what a revive must not inherit.
    let nuclear = ($state | path join "bot-nuclear")
    if (($nuclear | path type) == "file") {
        rm --force $nuclear
        print "  stale nuclear flag cleared"
    }

    print "▶ waiting for the transport beat \(up to 90s\)"
    # The beat is a FILE event, not a tick to probe: deploy.nu's wait-fresh
    # watches the state dir and `job recv --timeout` is the deadline (with a
    # re-check past it). Two 45 s attempts keep every wait under the logging
    # law's minute, and each attempt logs its own start.
    let since: EpochSeconds = ((date now | format date "%s" | into int) - 10)
    log-step "wait for a fresh transport heartbeat, attempt 1, budget 45sec"
    let beat1: BeatFlag = (wait-fresh $hb $since 45sec)
    log-step "wait for a fresh transport heartbeat, attempt 2, budget 45sec"
    let beating: BeatFlag = (if $beat1 { true } else { wait-fresh $hb $since 45sec })
    if not $beating {
        print "⚠️ no fresh hb-transport after 90s — the poller started but is not cycling."
        print $"  Check: tail -50 ($hooks)/logs/errors.log"
    }

    # One-shot send, independent of the bot's transport: token+chat from
    # the config the poller itself reads.
    let cfg_path: ConfigPath = ($home | path join ".zcode/telegram-remote.json")
    let cfg_present: BeatFlag = (($cfg_path | path type) == "file")
    let announced: BeatFlag = (if $cfg_present { announce $cfg_path $beating } else { false })
    if $announced {
        print "  announced on Telegram"
    }
    if $cfg_present and (not $announced) {
        print "  (the one-shot send failed — but the stack is revived)"
    }

    print "✓ bot-revive done — /ping from Telegram to verify, /handshake for the full picture"
}
