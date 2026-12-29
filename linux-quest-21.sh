#!/usr/bin/env bash
# =============================================================================
#  LINUX QUEST — Terminal Survival Guide                   BUILD proto-21
# -----------------------------------------------------------------------------
#  Progressive terminal training sandbox featuring screen clearing support,
#  Linux onboarding intro, graduated memory mode, and theme customization.
#
#  Run:              bash linux-quest.sh
#  Reset one player: bash linux-quest.sh --reset NAME
#  Reset everyone:   bash linux-quest.sh --reset      (asks first)
#  Every reset saves a backup of the progress files in ~/.linux-quest-backups
#
#  MANY PLAYERS, ONE COMPUTER (tmux panes, SSH sessions): each player ID is
#  locked while it is being played, so nobody can open, wipe or reset a game
#  someone else is using. Players can't pick an ID that is already in use.
#
#  DISCONNECTED? Just run the game again with the same ID. Progress is saved
#  after every command (level, step and folder), so the player picks up where
#  they left off. If the old window is still open (a dropped connection can
#  leave it running), the game asks "Is that you?" and moves the game over.
#
#  The game computer is pretend: pwd, ls, cat, cd and echo are built into the
#  game and only ever see the player's own sandbox folder, which looks like
#  "/" to them. Nothing the player types is run as a real shell command, and
#  the keyboard shortcuts that could reach the real computer are switched off.
#
#  WEB ACCESS (kids play in a browser through a Cloudflare tunnel), as root:
#    sudo bash linux-quest.sh setup   one time: installs the "quest" command,
#                                     the web terminal (ttyd) and cloudflared
#    quest open [MIN]   turn web access on (closes itself after MIN, default 120)
#    quest open forever no time limit: stays open until "quest close", and
#                       comes back on by itself after a reboot
#    quest close        turn it off          quest status   address, code, players
#    quest extend [MIN] add time             quest roomcode new room code
#    quest tunnel       use your own domain  quest tunnel-clear  back to test URLs
#    quest reset [NAME] erase web players' progress (type to confirm, backup
#                       first, refused while web access is open)
#    quest backup       back up everyone now ("quest close" also does this)
#    quest restore      put progress back from a backup
#  SAFETY: a long random room code; too many wrong codes (from everyone put
#  together, so reloading doesn't help) pauses new players for a few minutes;
#  the tunnel has its own powerless account; and neither the game nor the
#  tunnel can reach the home network. If that block can't be put in place,
#  web access refuses to open.
#  Until setup has run, there is no "quest" command yet: use this file's name
#  instead, e.g.  ./linux-quest18.sh setup   or   ./linux-quest18.sh help
#  Web players are saved in /home/quest (the "quest" account the game runs as).
# =============================================================================

# =============================================================================
#  🎨 THEME CONFIGURATION BLOCK (CUSTOMIZATION ZONE)
# =============================================================================
THEME_NAME="Classified Spy Agency"
FOLDER_SECRET="classified"
FILE_MISSION="mission.txt"
FILE_SECRET_KEY=".secret_key"
FOLDER_VAULT="deep_vault"
FILE_VAULT="treasure.box"
FILE_NOTES="notes.txt"
SECURE_DIR="secure"

# =============================================================================
#  GLOBAL VARIABLES & COLOR PALETTE
# =============================================================================
BUILD="proto-21"
BASE_SAVE_DIR="${HOME}/.linux-quest"
BASE_SANDBOX="${HOME}/.linux-quest-sandbox"
BACKUP_DIR="${HOME}/.linux-quest-backups"
MAX_LEVEL=10
VHOME="/home/cadet"          # the player's home folder inside the game computer
CUE_AFTER=3                  # after this many correct uses, show only the cue, not the command

# ---- Web access settings (used by "quest setup/open/close/...") ----------------
LQ_PREFIX=${LQ_PREFIX:-}                       # only for testing: a pretend "/"
LQ_LIB="$LQ_PREFIX/usr/local/lib/linux-quest"  # installed copy of this game
LQ_ETC="$LQ_PREFIX/etc/linux-quest"            # room code, tunnel token, limits
LQ_BIN="$LQ_PREFIX/usr/local/bin"              # the "quest" command
LQ_UNITS="$LQ_PREFIX/etc/systemd/system"
LQ_USER=quest                                  # the account web games run as
LQ_TUNNEL_USER=quest-tunnel                     # the account the Cloudflare tunnel runs as
LQ_NFT="$LQ_LIB/firewall.nft"                  # keeps both accounts out of the home network
LQ_GATE="$LQ_PREFIX/home/$LQ_USER/.linux-quest-gate"   # times of recent wrong room codes
GATE_MAX=60                                    # this many wrong codes, from everyone together...
GATE_WINDOW=600                                # ...within this many seconds pauses new players
LQ_PORT=7682                                   # web terminal port (CTF uses 7681)
DEFAULT_OPEN_MINUTES=120                       # quest open closes itself after this
MAX_WEB_VISITORS=80                            # browser tabs at once (test tunnel: never above 80)
WEB_MODE=0

if [[ -t 1 ]]; then
  cB=$'\e[1m'; cG=$'\e[32m'; cY=$'\e[33m'; cC=$'\e[36m'; cM=$'\e[35m'; cR=$'\e[31m'; cK=$'\e[90m'; cN=$'\e[0m'
else
  cB=; cG=; cY=; cC=; cM=; cR=; cK=; cN=
fi
# Prompt colours are wrapped in \001..\002 so readline knows they take no
# space; without this the cursor jumps around when using the Up arrow.
pG=$'\001'$cG$'\002'; pC=$'\001'$cC$'\002'; pN=$'\001'$cN$'\002'

USER_PROFILE=""
UNLOCKED=1
LEVEL=1                      # 0 = free play (every level finished)
STEP=0
declare -a STEPS_DESC STEPS_CMD STEPS_NOTE LESSON
declare -A LEVEL_PLAYS
declare -A SKILL_DONE        # command shown in a step -> times the player got it right
VCWD="$VHOME"                # current folder inside the game computer
VOLDCWD=""                   # previous folder, for cd -
LAST_PWD="$VHOME"            # folder the player last saw with pwd (for the "you moved" note)
LOCK_FD=""; LOCK_NAME=""
RESUME_LEVEL=""; RESUME_STEP=0; RESUME_DIR=""

LEVEL_TITLES=("" "Find out where you are" "See what's in your folder" "Read a file"
  "Go into a folder" "Full paths vs relative paths" "Find hidden files"
  "Go back up one folder" "Go straight home from anywhere" "Ask the computer who you are"
  "Peek into a folder without going there")
COMMANDS=(pwd ls cat cd echo clear help hint brief status level restart intro words whoami switch reset quit)
TYPO_COMMANDS=(pwd ls cat cd echo clear hint help level restart quit)   # checked for near-miss typos

# "Every time I say X, I mean Y." Each kind of command has one plain phrase.
# The steps always use that phrase; once the command is no longer shown
# (memory mode), the game first reminds the player what the phrase means.
# Keys come from vocab_key below.
declare -A VOCAB_SAID        # phrase key -> 1 once the reminder was shown
vocab_key() {   # the kind of command a step asks for
  local c=${1#!}
  case $c in
    pwd) echo pwd ;;
    "ls -a"*|"ls -A"*) echo hidden ;;
    "ls /"*) echo peek ;;
    ls*) echo ls ;;
    cat*) echo cat ;;
    "cd .."*) echo up ;;
    "cd ~"*|cd) echo home ;;
    "cd /"*) echo full ;;
    cd*) echo cd ;;
    echo*) echo who ;;
  esac
}
vocab_text() {
  case $1 in
    pwd)    echo "check where you are, I mean pwd (print working directory)" ;;
    ls)     echo "look around, I mean ls (list what's in the folder you're in)" ;;
    cat)    echo "read a file, I mean cat and the file's name" ;;
    cd)     echo "go into a folder, I mean cd and the folder's name" ;;
    full)   echo "jump with the full path, I mean cd and a path that starts with /" ;;
    hidden) echo "look for hidden files, I mean ls -a (hidden files start with a dot)" ;;
    up)     echo "step up one folder, I mean cd .. (one level back toward the parent)" ;;
    home)   echo "go home, I mean cd ~ (your starting folder, from anywhere)" ;;
    who)    echo "ask the computer who you are, I mean echo \$USER" ;;
    peek)   echo "peek without moving, I mean ls and a full path" ;;
  esac
}

# =============================================================================
#  PLAYER LOCKS (one game per ID at a time) & BACKUPS
# =============================================================================
clean_name() { local n; n=$(printf '%s' "$1" | tr -cd '[:alnum:]_-'); printf '%s' "${n:0:32}"; }

# Lock an ID for this game. Fails if another running game holds it.
# The lock is let go automatically when this game exits (even if it crashes).
lock_profile() {
  local name=$1 dir="${BASE_SAVE_DIR}/$1" fd=""
  [[ $name == "$LOCK_NAME" ]] && return 0
  mkdir -p "$dir" || return 1
  if command -v flock >/dev/null 2>&1; then
    exec {fd}>>"$dir/.lock" || return 1
    if ! flock -n "$fd"; then exec {fd}>&-; return 1; fi
  else
    profile_in_use "$name" && return 1
    echo $$ > "$dir/.lock.pid"
  fi
  unlock_profile
  echo $$ > "$dir/.owner"
  LOCK_FD=$fd; LOCK_NAME=$name
}

unlock_profile() {
  [[ -n $LOCK_FD ]] && exec {LOCK_FD}>&-
  local d="${BASE_SAVE_DIR}/$LOCK_NAME" f
  if [[ -n $LOCK_NAME ]]; then
    for f in "$d/.lock.pid" "$d/.owner"; do
      [[ -f $f && $(<"$f") == "$$" ]] && rm -f "$f"
    done
  fi
  LOCK_FD=""; LOCK_NAME=""
}

# The game window (process) that holds an ID right now, if we can tell.
# Only trusted if that process really has the ID's lock file open, so a
# stale or reused number can never point at some other program.
lock_owner() {
  local name=$1 d="${BASE_SAVE_DIR}/$1" pid lf fd
  pid=$(cat "$d/.owner" 2>/dev/null)
  [[ $pid =~ ^[0-9]+$ ]] && (( pid != $$ )) && kill -0 "$pid" 2>/dev/null || return 1
  if [[ -d /proc/$pid/fd ]] && command -v flock >/dev/null 2>&1; then
    lf=$(readlink -f "$d/.lock")
    for fd in /proc/"$pid"/fd/*; do
      [[ $(readlink -f "$fd" 2>/dev/null) == "$lf" ]] && { echo "$pid"; return 0; }
    done
    return 1
  fi
  echo "$pid"
}

# Move a game here from a window that is still open (e.g. after a dropped
# connection). Asks the old window to save and close, then takes the ID.
take_over() {
  local name=$1 pid i
  pid=$(lock_owner "$name") || return 1
  kill -HUP "$pid" 2>/dev/null
  for (( i=1; i<=20; i++ )); do
    sleep 0.25
    lock_profile "$name" && return 0
    (( i == 12 )) && kill -KILL "$pid" 2>/dev/null
  done
  return 1
}

# The old window gets this when its game is moved to a new window, or when
# the connection drops. Progress is already saved after every command.
on_hangup() {
  trap - HUP TERM
  save_state
  echo -e "\n${cY}This game is closing: it was opened in another window (or the connection dropped).${cN}" 2>/dev/null
  echo "Your progress is saved." 2>/dev/null
  exit 0
}

profile_in_use() {
  local dir="${BASE_SAVE_DIR}/$1" fd old
  if command -v flock >/dev/null 2>&1; then
    [[ -e $dir/.lock ]] || return 1
    exec {fd}>>"$dir/.lock" || return 0
    if flock -n "$fd"; then exec {fd}>&-; return 1; fi
    exec {fd}>&-; return 0
  fi
  [[ -f $dir/.lock.pid ]] && old=$(<"$dir/.lock.pid") && [[ $old =~ ^[0-9]+$ ]] \
    && (( old != $$ )) && kill -0 "$old" 2>/dev/null
}

# backup_saves LABEL NAME... -> copies those players' progress into a dated
# .tar.gz in BACKUP_DIR. Backups are never deleted by the game.
backup_saves() {
  local label=$1; shift
  local -a have=(); local n
  for n in "$@"; do [[ -f $BASE_SAVE_DIR/$n/progress ]] && have+=("$n/progress"); done
  (( ${#have[@]} )) || return 0
  mkdir -p "$BACKUP_DIR" && chmod 700 "$BACKUP_DIR" || return 1
  local f="$BACKUP_DIR/progress-$(date +%Y%m%d-%H%M%S)-$label" i=1 out
  out="$f.tar.gz"; while [[ -e $out ]]; do out="$f-$((++i)).tar.gz"; done
  tar -czf "$out" -C "$BASE_SAVE_DIR" "${have[@]}" || { echo "Backup failed - nothing was erased."; return 1; }
  BACKUP_MADE=$out
}

# =============================================================================
#  SETUP & PROFILE MANAGEMENT FUNCTIONS
# =============================================================================
# Clear the screen WITHOUT losing what was on it: push it up into the
# scrollback (kids can scroll back to it), then start again at the top.
# (A plain "clear" code erases the lines, and the web terminal can't scroll
# back to erased lines.)
clear_screen() {
  [[ -t 1 ]] || return 0
  local rows i; rows=$(tput lines 2>/dev/null); [[ $rows =~ ^[0-9]+$ ]] || rows=24
  for (( i=1; i<rows; i++ )); do printf '\n'; done
  printf '\033[H'
}

show_banner() {
  clear_screen
  echo -e "${cM}${cB}"
  echo "   ╔═══════════════════════════════════════╗"
  echo "   ║         L I N U X   Q U E S T         ║"
  echo "   ║     Master the command line basics    ║"
  echo "   ╚═══════════════════════════════════════╝${cN}"
  echo -e "   Theme: ${cC}$THEME_NAME${cN} | Build: $BUILD\n"
}

# The intro page: what this is, how to play, and the hacker's promise.
show_intro() {
  echo -e "${cB}What is this?${cN}"
  echo "  A pretend Linux computer. You type commands, it answers."
  echo "  Mistakes can't break anything here. Trying, failing and trying again is how you learn."
  echo -e "${cB}How to play${cN}"
  echo -e "  Type a command, press ${cC}Enter${cN}.   Stuck? ${cC}hint${cN}   Lost? ${cC}help${cN}   Start a level over? ${cC}restart${cN}"
  echo -e "  ${cC}TAB${cN} finishes names for you.   ${cC}Up arrow${cN} brings back your last command."
  echo -e "  Scroll up to see what you did before."
  echo -e "${cY}🛡  The hacker's promise:${cN} only explore computers you have permission to use,"
  echo -e "   and use what you learn to help and protect - never to snoop or break things."
  echo
}

# Ask for an ID until we get one nobody else is playing right now.
choose_profile() {
  show_banner
  show_intro
  local want clean
  while true; do
    read -r -p "Enter your unique ID (e.g. word-name or number-name, like blue-scott): " want || { echo; exit 0; }
    clean=$(clean_name "$want")
    if [[ -z $clean ]]; then
      echo "  Type an ID using letters, numbers, - or _ (like blue-scott)."; continue
    fi
    lock_profile "$clean" && break
    echo -e "  ${cR}'$clean' is already open in another window.${cN}"
    if lock_owner "$clean" >/dev/null; then
      echo "  If that's YOU and you got disconnected, type yes to bring your game here."
      read -r -p "  Otherwise just press Enter and pick a different ID: " ans || { echo; exit 0; }
      if [[ ${ans,,} == y || ${ans,,} == yes ]]; then
        if take_over "$clean"; then echo -e "  ${cG}Got it! Your game moved to this window.${cN}"; sleep 1; break; fi
        echo "  Sorry, that didn't work. Ask your teacher for help, or pick a different ID."
      fi
    else
      echo "  Pick a different ID so you don't mess up their game."
    fi
  done
  use_profile "$clean"
}

use_profile() {
  USER_PROFILE=$1
  SAVE_DIR="${BASE_SAVE_DIR}/${USER_PROFILE}"
  SAVE="$SAVE_DIR/progress"
  SANDBOX="${BASE_SANDBOX}/${USER_PROFILE}"
  init_sandbox
  load_save
}

init_sandbox() {
  [[ -n $USER_PROFILE ]] || return 1
  rm -rf "$SANDBOX"
  local H="$SANDBOX$VHOME"
  mkdir -p "$H/$FOLDER_SECRET/$FOLDER_VAULT"
  mkdir -p "$H/locked_room"
  mkdir -p "$SANDBOX/etc/$SECURE_DIR"
  mkdir -p "$SANDBOX/var/log"

  # Populate real files in sandbox home
  echo "Welcome to Linux Quest ($THEME_NAME)!" > "$H/welcome.sh"
  echo "Reminder: Always check your permissions." > "$H/$FILE_NOTES"
  echo "KEY{THEME_MASTER_2026}" > "$H/$FILE_SECRET_KEY"

  # Place mission file directly in home for Level 3 accessibility
  echo "----------------------------------------" > "$H/$FILE_MISSION"
  echo " INTEL BRIEFING: The override code is 42" >> "$H/$FILE_MISSION"
  echo "----------------------------------------" >> "$H/$FILE_MISSION"

  # Populate classified folder for Level 4+
  echo "passcode=9988" > "$H/$FOLDER_SECRET/passcodes.cfg"
  echo " treasure box contents: secure data" > "$H/$FOLDER_SECRET/$FOLDER_VAULT/$FILE_VAULT"
  echo "root:x:0:0:root:/root:/bin/bash" > "$SANDBOX/etc/passwd"
  echo "master_key_xyz" > "$SANDBOX/etc/$SECURE_DIR/master.key"
  echo "system secure flag active" > "$SANDBOX/etc/$SECURE_DIR/system_flag.txt"
}

load_save() {
  mkdir -p "$SAVE_DIR"
  UNLOCKED=1
  LEVEL_PLAYS=(); SKILL_DONE=(); VOCAB_SAID=()
  RESUME_LEVEL=""; RESUME_STEP=0; RESUME_DIR=""
  [[ -f $SAVE ]] || { write_save; return 0; }
  while read -r a b c; do
    case $a in
      unlocked) [[ $b =~ ^[0-9]+$ ]] && UNLOCKED=$b ;;
      play)     [[ $b =~ ^[0-9]+$ && $c =~ ^[0-9]+$ ]] && LEVEL_PLAYS[$b]=$c ;;
      skill)    [[ $b =~ ^[0-9]+$ && -n $c ]] && SKILL_DONE[$c]=$b ;;
      current)  [[ $b =~ ^[0-9]+$ && $c =~ ^[0-9]+$ ]] && { RESUME_LEVEL=$b; RESUME_STEP=$c; } ;;
      folder)   [[ $b == /* ]] && RESUME_DIR=$b ;;
      vocab)    [[ $b =~ ^[a-z]+$ ]] && VOCAB_SAID[$b]=1 ;;
    esac
  done < "$SAVE"
}

# Progress file, one fact per line:
#   unlocked N | play LEVEL TIMES | skill TIMES COMMAND | vocab KEY | current LEVEL STEP | folder PATH
# Written to a temp file first, so a game killed mid-write never leaves half a save.
write_save() {
  mkdir -p "$SAVE_DIR"
  {
    echo "unlocked $UNLOCKED"
    for l in "${!LEVEL_PLAYS[@]}"; do
      echo "play $l ${LEVEL_PLAYS[$l]}"
    done
    for k in "${!SKILL_DONE[@]}"; do
      echo "skill ${SKILL_DONE[$k]} $k"
    done
    for k in "${!VOCAB_SAID[@]}"; do
      echo "vocab $k"
    done
    echo "current $LEVEL $STEP"
    echo "folder $VCWD"
  } > "$SAVE.tmp" && mv -f "$SAVE.tmp" "$SAVE"
}

save_state() { [[ -n $USER_PROFILE && -n $SAVE_DIR ]] && write_save 2>/dev/null; }

# =============================================================================
#  CURRICULUM LEVEL DEFINITIONS (10 Core Linux Terminal Skills)
#  STEPS_CMD is the command shown to the player. Close equivalents also count
#  (see step_check): "cd classified/" for "cd classified", "ls -la" for "ls -a".
#  A command starting with ! is MEANT to fail: the step is done when the
#  player runs it and sees the error (failing is part of learning).
#  STEPS_NOTE[i] = one short teaching line shown after step i is done.
#  LESSON = a few short lines shown before step 1 of the level.
# =============================================================================
load_level_data() {
  local l=$1
  STEP=0
  STEPS_DESC=()
  STEPS_CMD=()
  STEPS_NOTE=()
  LESSON=()

  case $l in
    1)
      STEPS_DESC=("Check where you are")
      STEPS_CMD=("pwd")
      ;;
    2)
      STEPS_DESC=("Check where you are" "Look around")
      STEPS_CMD=("pwd" "ls")
      ;;
    3)
      STEPS_DESC=("Check where you are" "Look around" "Read the mission file")
      STEPS_CMD=("pwd" "ls" "cat $FILE_MISSION")
      ;;
    4)
      STEPS_DESC=("Check where you are" "Look around" "Go into the secret folder" "Check where you are" "Look around")
      STEPS_CMD=("pwd" "ls" "cd $FOLDER_SECRET" "pwd" "ls")
      STEPS_NOTE[2]="📘 '$FOLDER_SECRET' is a RELATIVE path: it starts from the folder you're in."
      ;;
    5)
      LESSON=("📘 A path is directions to a folder. There are two kinds:"
              "   FULL path (also called ABSOLUTE): starts with /, the very top. Works from anywhere."
              "   RELATIVE path: no / at the start. It only looks in the folder you're in now.")
      STEPS_DESC=("Check where you are"
                  "Try a RELATIVE path to the $SECURE_DIR folder"
                  "Jump there with the FULL path, starting from the top"
                  "Check where you are"
                  "Look around"
                  "Jump straight to your secret folder with its full path"
                  "Check where you are")
      STEPS_CMD=("pwd" "!cd $SECURE_DIR" "cd /etc/$SECURE_DIR" "pwd" "ls" "cd $VHOME/$FOLDER_SECRET" "pwd")
      STEPS_NOTE[0]="📘 $VHOME is a FULL path: from the top (/), into home, then into ${VHOME##*/}."
      STEPS_NOTE[1]="📘 It failed, and that's OK! A relative path only looks inside the folder you're in, and '$SECURE_DIR' isn't in here."
      STEPS_NOTE[2]="📘 Every time I say full path, I mean a path that starts with / (the very top). It works from anywhere."
      STEPS_NOTE[5]="📘 Same trick: start with / and you can get anywhere, from anywhere."
      ;;
    6)
      STEPS_DESC=("Check where you are" "Look for hidden files" "Read the hidden key file")
      STEPS_CMD=("pwd" "ls -a" "cat $FILE_SECRET_KEY")
      STEPS_NOTE[1]="📘 Every time I say hidden file, I mean a file whose name starts with a dot (like $FILE_SECRET_KEY). Plain ls skips them."
      ;;
    7)
      STEPS_DESC=("Go into the secret folder" "Check where you are" "Step up one folder" "Check where you are" "Look around")
      STEPS_CMD=("cd $FOLDER_SECRET" "pwd" "cd .." "pwd" "ls")
      STEPS_NOTE[2]="📘 Every time I say step up one folder, I mean moving one level back toward the parent folder, with .. (two dots)."
      ;;
    8)
      STEPS_DESC=("Go into the secret folder" "Check where you are" "Go home" "Check where you are")
      STEPS_CMD=("cd $FOLDER_SECRET" "pwd" "cd ~" "pwd")
      STEPS_NOTE[2]="📘 Every time I say your home folder, I mean ~ (the squiggle): your starting folder, no matter how deep you've wandered."
      ;;
    9)
      STEPS_DESC=("Check where you are" "Ask the computer who you are")
      STEPS_CMD=("pwd" "echo \$USER")
      ;;
    10)
      STEPS_DESC=("Check where you are" "Peek into the /etc folder without moving")
      STEPS_CMD=("pwd" "ls /etc")
      STEPS_NOTE[1]="📘 /etc is a full path, so ls can look there from anywhere, and you never moved."
      ;;
  esac
}

goto_home() { VCWD=$VHOME; VOLDCWD=""; LAST_PWD=$VHOME; cd "$SANDBOX$VHOME" 2>/dev/null; }

start_level() {
  local l=$1
  LEVEL=$l
  load_level_data "$LEVEL"
  goto_home
  print_current_prompt
}

# Start (or come back to) the game: carry on from the saved level, step and
# folder if there is one, otherwise from the highest unlocked level.
begin_play() {
  local l=$RESUME_LEVEL
  if [[ $l == 0 ]] && (( ${LEVEL_PLAYS[$MAX_LEVEL]:-0} > 0 )); then start_free_play; return; fi
  if [[ -n $l ]] && (( l >= 1 && l <= UNLOCKED && l <= MAX_LEVEL )); then
    LEVEL=$l
    load_level_data "$LEVEL"
    goto_home
    (( RESUME_STEP < ${#STEPS_CMD[@]} )) && STEP=$RESUME_STEP
    local v; v=$(vpath "${RESUME_DIR:-$VHOME}" /)
    [[ -d $SANDBOX$v ]] && { VCWD=$v; LAST_PWD=$v; cd "$SANDBOX$v" 2>/dev/null; }
    if (( STEP > 0 || LEVEL > 1 )); then
      echo -e "${cG}👋 Welcome back, $USER_PROFILE! Picking up where you left off: Level $LEVEL, step $((STEP+1)).${cN}"
    fi
    print_current_prompt
    return
  fi
  if (( ${LEVEL_PLAYS[$MAX_LEVEL]:-0} > 0 )); then start_free_play; else start_level "$UNLOCKED"; fi
}

start_free_play() {
  LEVEL=0; STEP=0; STEPS_DESC=(); STEPS_CMD=()
  goto_home
  print_current_prompt
}

print_current_prompt() {
  echo
  if (( LEVEL == 0 )); then
    echo -e "${cM}${cB}══ Profile: ${cY}$USER_PROFILE${cM} | Free play ══${cN}"
    echo -e "🏆 All $MAX_LEVEL levels done! Explore the computer freely,"
    echo -e "   or type ${cC}level${cN} to replay one from memory."
    return
  fi
  local plays=${LEVEL_PLAYS[$LEVEL]:-0}
  echo -e "${cM}${cB}══ Profile: ${cY}$USER_PROFILE${cM} | Level $LEVEL/$MAX_LEVEL: ${LEVEL_TITLES[$LEVEL]} ══${cN}"

  # On Level 1, provide the Linux onboarding explanation
  if (( LEVEL == 1 && STEP == 0 )); then
    echo -e "${cC}Welcome to your virtual Linux computer!${cN}"
    echo -e "Unlike a graphical desktop with windows and mice, a Linux terminal relies on text commands"
    echo -e "to navigate folders, run programs, and manage files. Let's start by figuring out where you are.\n"
  fi

  # The level's short lesson, before step 1.
  if (( STEP == 0 && ${#LESSON[@]} )); then
    local ln; for ln in "${LESSON[@]}"; do echo -e "${cC}$ln${cN}"; done
    echo
  fi

  local desc="${STEPS_DESC[$STEP]}"
  local cmd="${STEPS_CMD[$STEP]}" shown fails=""
  shown=${cmd#!}
  [[ $cmd == '!'* ]] && fails=" ${cK}(it won't work - that's the point!)${cN}"

  # Memory mode: a replayed level, or a command the player has already got
  # right CUE_AFTER times, shows only the cue - not the command to type.
  # The first time a kind of command goes cue-only, say what the cue means.
  if (( plays >= 1 || ${SKILL_DONE[$cmd]:-0} >= CUE_AFTER )); then
    local vk; vk=$(vocab_key "$cmd")
    if [[ -n $vk && -z ${VOCAB_SAID[$vk]} && $cmd != '!'* ]]; then
      echo -e "${cY}📖 From now on, every time I say $(vocab_text "$vk").${cN}"
      VOCAB_SAID[$vk]=1
    fi
  fi
  if (( plays >= 1 )); then
    echo -e "👉 ${cB}Step $((STEP+1))/${#STEPS_CMD[@]}: $desc${cN}$fails"
    echo -e "${cK}(Type 'hint' if you need a reminder of the command)${cN}"
  elif (( ${SKILL_DONE[$cmd]:-0} >= CUE_AFTER )); then
    echo -e "👉 ${cB}Step $((STEP+1))/${#STEPS_CMD[@]}: $desc${cN}$fails"
    echo -e "${cK}(You know this one! Type 'hint' if you forget.)${cN}"
  else
    echo -e "👉 ${cB}Step $((STEP+1))/${#STEPS_CMD[@]}: $desc: Type ${cC}$shown${cN}$fails"
  fi
}

list_levels() {
  echo -e "\n${cB}Levels:${cN}"
  local l mark
  for (( l=1; l<=MAX_LEVEL; l++ )); do
    if (( ${LEVEL_PLAYS[$l]:-0} > 0 )); then mark="${cG}✔${cN}"
    elif (( l <= UNLOCKED )); then mark="${cY}→${cN}"
    else mark="${cK}🔒${cN}"; fi
    printf '  %b %2d  %s\n' "$mark" "$l" "${LEVEL_TITLES[$l]}"
  done
  echo -e "Type ${cC}level N${cN} to play one (finished levels are played from memory, no commands shown)."
}

# =============================================================================
#  THE PRETEND COMPUTER: paths and built-in commands
#  Every path the player types is turned into a clean path inside the game
#  ("/etc/secure", "/home/cadet/classified") and then looked up inside the
#  player's own sandbox folder. ".." can never climb above the game's "/".
# =============================================================================
# vpath PATH [BASE] -> clean absolute path inside the game computer
vpath() {
  local p=$1 base=${2:-$VCWD} seg
  case $p in
    "~"|"~/"*) p="$VHOME${p:1}" ;;
    /*) ;;
    *) p="$base/$p" ;;
  esac
  local -a parts out=()
  IFS=/ read -ra parts <<< "$p"
  for seg in "${parts[@]}"; do
    case $seg in
      ""|.) ;;
      ..) (( ${#out[@]} )) && unset 'out[-1]' ;;
      *) out+=("$seg") ;;
    esac
  done
  local IFS=/
  printf '/%s\n' "${out[*]}"
}

show_path() {   # how the prompt shows the current folder
  if [[ $VCWD == "$VHOME" ]]; then printf '~'
  elif [[ $VCWD == "$VHOME"/* ]]; then printf '~%s' "${VCWD#"$VHOME"}"
  else printf '%s' "$VCWD"; fi
}

game_var() {
  case $1 in
    USER|LOGNAME) printf '%s' "$USER_PROFILE" ;;
    HOME)  printf '%s' "$VHOME" ;;
    PWD)   printf '%s' "$VCWD" ;;
    SHELL) printf '/bin/bash' ;;
  esac
}

tip() { echo -e "${cY}💡 $*${cN}"; }

# pwd, plus a note when the player is somewhere new since the last pwd.
run_pwd() {
  echo "$VCWD"
  local was=$LAST_PWD now=$VCWD n
  LAST_PWD=$now
  [[ -z $was || $was == "$now" ]] && return 0
  if [[ $now == "$VHOME" ]]; then
    echo -e "${cC}📍 You moved! You're back in your home folder.${cN}"
  elif [[ $now == "$was"/* || $was == / ]]; then
    n=$(tr -cd / <<< "${now#"$was"}" | wc -c)
    (( n == 1 )) && n="one folder" || n="$n folders"
    echo -e "${cC}📍 You moved! You're now inside '${now##*/}' - $n deeper than before.${cN}"
  elif [[ $was == "$now"/* || $now == / ]]; then
    n=$(tr -cd / <<< "${was#"$now"}" | wc -c)
    (( n == 1 )) && n="one folder" || n="$n folders"
    echo -e "${cC}📍 You moved! You went back up $n, to '${now##*/}'.${cN}"
  else
    echo -e "${cC}📍 You moved! You jumped to $now - a different part of the computer.${cN}"
  fi
  return 0
}

# ---- "So close!" helpers -------------------------------------------------------
# osa A B -> how many letters are different (a swap of two letters counts as 1)
osa() {
  local a=$1 b=$2 la=${#1} lb=${#2} i j c x y z w W=$(( ${#2} + 1 ))
  (( la > 30 || lb > 30 )) && { echo 99; return; }
  local -a d
  for (( i=0; i<=la; i++ )); do d[i*W]=$i; done
  for (( j=0; j<=lb; j++ )); do d[j]=$j; done
  for (( i=1; i<=la; i++ )); do
    for (( j=1; j<=lb; j++ )); do
      [[ ${a:i-1:1} == "${b:j-1:1}" ]] && c=0 || c=1
      x=$(( d[(i-1)*W+j] + 1 )); y=$(( d[i*W+j-1] + 1 )); z=$(( d[(i-1)*W+j-1] + c ))
      (( y < x )) && x=$y; (( z < x )) && x=$z
      if (( i > 1 && j > 1 )) && [[ ${a:i-1:1} == "${b:j-2:1}" && ${a:i-2:1} == "${b:j-1:1}" ]]; then
        w=$(( d[(i-2)*W+j-2] + 1 )); (( w < x )) && x=$w
      fi
      d[i*W+j]=$x
    done
  done
  echo "${d[la*W+lb]}"
}

# A file or folder name wasn't found: point at what the player probably meant.
suggest_path() {
  local t=$1 dir="" name="" prefix=""
  name=$t
  [[ -z $t || $t == "-" ]] && return
  if [[ $t == */* ]]; then prefix="${t%/*}/"; dir=${t%/*}; name=${t##*/}; [[ -z $dir ]] && dir=/; fi
  if [[ $t != /* && $t != "~"* && $t != .* && -e $SANDBOX$(vpath "/$t") ]]; then
    tip "So close! To start from the very top of the computer, begin with a slash: /$t"; return
  fi
  [[ -z $name ]] && return
  local vdir; vdir=$(vpath "${dir:-.}"); local rdir="$SANDBOX$vdir"
  [[ $vdir == / ]] && rdir=$SANDBOX
  [[ -d $rdir ]] || return
  if [[ -e $rdir/.$name ]]; then tip "So close! Hidden files start with a dot: ${prefix}.$name"; return; fi
  local e en best="" bestd=99 dd
  for e in "$rdir"/* "$rdir"/.[!.]*; do
    [[ -e $e ]] || continue
    en=${e##*/}
    if [[ $en == "$name".* || ( ${#name} -ge 3 && $en == "$name"* ) ]]; then best=$en; bestd=0; break; fi
    dd=$(osa "${name,,}" "${en,,}")
    (( dd < bestd )) && { bestd=$dd; best=$en; }
  done
  if [[ -n $best ]] && (( bestd <= 2 && (bestd <= 1 || ${#name} >= 4) )); then
    tip "So close! Did you mean ${cB}${prefix}$best${cY}? (Check the spelling, or press TAB to fill it in.)"
  fi
}

run_cd() {
  local t=$1 v
  if [[ -z $t ]]; then v=$VHOME
  elif [[ $t == "-" ]]; then
    [[ -n $VOLDCWD ]] || { echo "cd: OLDPWD not set"; return 1; }
    v=$VOLDCWD; echo "$v"
  else v=$(vpath "$t"); fi
  local r="$SANDBOX$v"
  if [[ ! -e $r ]]; then echo "cd: $t: No such file or directory"; suggest_path "$t"; return 1; fi
  if [[ ! -d $r ]]; then echo "cd: $t: Not a directory"; tip "That's a file, not a folder. To read it, use: cat $t"; return 1; fi
  VOLDCWD=$VCWD; VCWD=$v
  cd "$r" 2>/dev/null
  return 0
}

run_ls() {
  local -a flags=() paths=(); local a
  for a in "$@"; do
    if [[ $a == -?* ]]; then
      if [[ ! $a =~ ^-[alAhF1]+$ ]]; then
        echo "ls: Linux Quest knows these options: -a -l -A -h -F -1  (try: ls -a)"; return 1
      fi
      flags+=("$a")
    else paths+=("$a"); fi
  done
  (( ${#paths[@]} )) || paths=(.)
  local p v r rc=0 n=${#paths[@]} first=1
  for p in "${paths[@]}"; do
    v=$(vpath "$p"); r="$SANDBOX$v"
    if [[ ! -e $r ]]; then
      echo "ls: cannot access '$p': No such file or directory"; rc=2
      if [[ $p =~ ^[alAh]+$ ]]; then tip "So close! Options start with a dash: ls -$p"
      else suggest_path "$p"; fi
      continue
    fi
    if [[ -d $r ]]; then
      if (( n > 1 )); then (( first )) || echo; echo "$p:"; fi
      ( cd "$r" && command ls "${flags[@]}" )
    else
      ( cd "${r%/*}" && command ls -d "${flags[@]}" -- "${r##*/}" )
    fi
    first=0
  done
  return $rc
}

run_cat() {
  (( $# )) || { echo "cat: tell it which file to read, like: cat $FILE_MISSION"; return 1; }
  local p v r rc=0
  for p in "$@"; do
    if [[ $p == -* ]]; then echo "cat: no options needed here - just: cat FILENAME"; rc=1; continue; fi
    v=$(vpath "$p"); r="$SANDBOX$v"
    if [[ ! -e $r ]]; then echo "cat: $p: No such file or directory"; suggest_path "$p"; rc=1
    elif [[ -d $r ]]; then echo "cat: $p: Is a directory"; tip "That's a folder. Look inside with: ls $p   or go in with: cd $p"; rc=1
    else command cat -- "$r"; fi
  done
  return $rc
}

run_echo() {   # $1 = everything after "echo"
  local s=$1 out="" m
  if [[ ${#s} -ge 2 && $s == \'*\' ]]; then printf '%s\n' "${s:1:${#s}-2}"; return 0; fi
  s=${s//\"/}
  while [[ $s =~ \$\{?([A-Za-z_][A-Za-z0-9_]*)\}? ]]; do
    m=${BASH_REMATCH[0]}
    out+="${s%%"$m"*}$(game_var "${BASH_REMATCH[1]}")"
    s=${s#*"$m"}
  done
  printf '%s\n' "$out$s"
}

# =============================================================================
#  TAB COMPLETION (works on the pretend computer, never the real disk)
# =============================================================================
common_prefix() {
  local p=$1 s; shift
  for s in "$@"; do while [[ ${s:0:${#p}} != "$p" ]]; do p=${p:0:${#p}-1}; done; done
  printf '%s' "$p"
}

lq_complete() {
  local pre=${READLINE_LINE:0:READLINE_POINT} post=${READLINE_LINE:READLINE_POINT}
  local word=${pre##*[[:space:]]}
  local head=${pre:0:${#pre}-${#word}}
  local -a cands=(); local c e name
  if [[ $head =~ ^[[:space:]]*$ ]]; then
    for c in "${COMMANDS[@]}"; do [[ $c == "$word"* ]] && cands+=("$c "); done
  else
    local cmd=${head#"${head%%[![:space:]]*}"}; cmd=${cmd%%[[:space:]]*}
    case $cmd in ls|cat|cd) ;; *) return ;; esac
    if [[ $word == "~" ]]; then cands=("~/")
    else
      local dirpart="" base=$word vdir
      if [[ $word == */* ]]; then dirpart="${word%/*}/"; base=${word##*/}; vdir=$(vpath "$dirpart")
      else vdir=$VCWD; fi
      local rdir="$SANDBOX$vdir"; [[ $vdir == / ]] && rdir=$SANDBOX
      [[ -d $rdir ]] || return
      for e in "$rdir"/* "$rdir"/.[!.]* "$rdir"/..?*; do
        [[ -e $e ]] || continue
        name=${e##*/}
        [[ $name == "$base"* ]] || continue
        if [[ -d $e ]]; then cands+=("$dirpart$name/")
        elif [[ $cmd != cd ]]; then cands+=("$dirpart$name "); fi
      done
    fi
  fi
  (( ${#cands[@]} )) || return
  local ins
  if (( ${#cands[@]} == 1 )); then ins=${cands[0]}
  else
    ins=$(common_prefix "${cands[@]}")
    if (( ${#ins} <= ${#word} )); then       # nothing more to fill in: show the choices
      echo
      for c in "${cands[@]}"; do c=${c% }; c=${c#"$dirpart"}; printf '%s  ' "$c"; done
      echo
      return
    fi
  fi
  READLINE_LINE="$head$ins$post"
  READLINE_POINT=$(( ${#head} + ${#ins} ))
}

# =============================================================================
#  STEP CHECKING: did the command the player ran finish the current step?
# =============================================================================
step_check() {   # step_check CMD FOLDER_BEFORE ARGS...
  local cmd=$1 before=$2; shift 2
  local -a exp; read -ra exp <<< "${STEPS_CMD[$STEP]}"
  [[ $cmd == "${exp[0]}" ]] || return 1
  local a want got
  case $cmd in
    pwd) return 0 ;;
    ls)
      local want_a=0 got_a=0; local -a wp=() gp=()
      for a in "${exp[@]:1}"; do if [[ $a == -* ]]; then [[ $a == *[aA]* ]] && want_a=1; else wp+=("$a"); fi; done
      for a in "$@"; do if [[ $a == -* ]]; then [[ $a == *[aA]* ]] && got_a=1; else gp+=("$a"); fi; done
      (( want_a && !got_a )) && return 1
      (( ${#gp[@]} <= 1 )) || return 1
      [[ $(vpath "${wp[0]:-.}" "$before") == "$(vpath "${gp[0]:-.}" "$before")" ]]
      ;;
    cat)
      want=$(vpath "${exp[1]}" "$before")
      for a in "$@"; do [[ $(vpath "$a" "$before") == "$want" ]] && return 0; done
      return 1
      ;;
    cd)
      local w=${exp[1]} g=$1
      [[ $VCWD == "$(vpath "$w" "$before")" ]] || return 1
      # The lesson is HOW you got there, so keep the style of the shown command.
      if [[ $w == /* ]]; then [[ $g == /* ]]
      elif [[ $w == *..* ]]; then [[ $g == *..* ]]
      elif [[ $w == "~"* ]]; then [[ -z $g || $g == "~"* ]]
      fi
      ;;
    echo)
      want="${exp[*]:1}"; got="$*"
      want=${want//[\{\}]/}; got=${got//[\{\}]/}
      [[ $got == "$want" ]]
      ;;
    *) return 1 ;;
  esac
}

# A step that is MEANT to fail (its command starts with !): done when the
# player ran that command at that place and it failed.
fail_check() {   # fail_check CMD FOLDER_BEFORE ARGS...
  local cmd=$1 before=$2; shift 2
  local -a exp; read -ra exp <<< "${STEPS_CMD[$STEP]#!}"
  [[ $cmd == "${exp[0]}" ]] || return 1
  [[ $(vpath "${1:-.}" "$before") == "$(vpath "${exp[1]:-.}" "$before")" ]]
}

step_done() {
  echo -e "  ${cG}✔ Step $((STEP+1)) Complete!${cN}"
  [[ -n ${STEPS_NOTE[$STEP]} ]] && echo -e "  ${cC}${STEPS_NOTE[$STEP]}${cN}"
  local shown=${STEPS_CMD[$STEP]}
  SKILL_DONE[$shown]=$(( ${SKILL_DONE[$shown]:-0} + 1 ))
  (( STEP++ ))

  if (( STEP < ${#STEPS_CMD[@]} )); then print_current_prompt; return; fi

  local plays=${LEVEL_PLAYS[$LEVEL]:-0}
  (( plays++ ))
  LEVEL_PLAYS[$LEVEL]=$plays

  echo
  echo -e "${cG}${cB}🎉 Awesome job! Level $LEVEL Completed! 🔓${cN}"
  sleep 1.0

  if (( LEVEL < MAX_LEVEL )); then
    local next_lvl=$(( LEVEL + 1 ))
    (( next_lvl > UNLOCKED )) && UNLOCKED=$next_lvl
    write_save
    start_level "$next_lvl"
  else
    write_save
    echo -e "\n${cG}${cB}🏆 Congratulations, $USER_PROFILE! You have mastered all $MAX_LEVEL Linux Quest levels!${cN}"
    echo -e "${cY}🛡  Remember the hacker's promise: only explore computers you have permission to use,${cN}"
    echo -e "${cY}   and use your skills to help and protect.${cN}"
    start_free_play
  fi
}

unknown_cmd() {   # unknown_cmd WORD REST-OF-LINE
  local c=$1 rest=$2 low=${1,,} k glued="" near=() d
  local with=${rest:+ $rest}
  if [[ $c == /* || $c == "~"* || $c == .* ]]; then
    echo -e "${cR}'$c' is a place, not a command.${cN} To go there, type: ${cC}cd $c${cN}"
    [[ $(vpath "$c") == /etc/security && $SECURE_DIR != security ]] && \
      echo -e "${cY}💡 Did you mean ${cB}/etc/$SECURE_DIR${cY}?${cN}"
    return
  fi
  # Forgot the space?  ls-a  cd..  catmission.txt  cdclassified
  for k in ls cd cat pwd echo; do
    [[ $c == "$k"?* ]] || continue
    local tail=${c#"$k"}
    if [[ $tail == [-./~\$]* || -e $SANDBOX$(vpath "$tail") ]]; then glued="$k $tail$with"; break; fi
  done
  if [[ -n $glued ]]; then
    echo -e "${cY}💡 So close! Put a space after the command: ${cB}$glued${cN}"
  elif [[ $low != "$c" && " ${COMMANDS[*]} " == *" $low "* ]]; then
    echo -e "${cY}💡 Linux cares about capital letters. Try: ${cB}$low$with${cN}"
  else
    for k in "${TYPO_COMMANDS[@]}"; do
      d=$(osa "$low" "$k")
      (( d <= 1 || (d == 2 && ${#k} >= 4 && ${#low} >= 4) )) && near+=("$k$with")
    done
    if (( ${#near[@]} == 1 )); then
      echo -e "${cY}💡 So close! Did you mean: ${cB}${near[0]}${cN}"
    elif (( ${#near[@]} > 1 )); then
      local opts; printf -v opts "'%s' or " "${near[@]}"
      echo -e "${cY}💡 So close! Did you mean ${opts% or }?${cN}"
    else
      echo -e "${cR}'$c' isn't a command in Linux Quest.${cN} Type ${cC}help${cN} to see the ones you can use."
    fi
  fi
  echo -e "${cK}Tip: Press the Up arrow (↑) to cycle through your command history and fix typos! Type 'hint' if stuck.${cN}"
}

# The command worked but didn't finish the step. If it was close, say how.
close_but() {   # close_but CMD FOLDER_BEFORE ARGS...
  local cmd=$1 before=$2; shift 2
  local -a exp; read -ra exp <<< "${STEPS_CMD[$STEP]}"
  local w=${exp[1]}
  if [[ $cmd == cd && ${exp[0]} == cd && $VCWD == "$(vpath "$w" "$before")" ]]; then
    if [[ $w == /* ]]; then tip "You got there! But this step wants the FULL path - the one that starts with /"
    elif [[ $w == *..* ]]; then tip "You got there! But this step wants you to use ${cB}..${cY} (two dots) to go back up one folder."
    elif [[ $w == "~"* ]]; then tip "You got there! But this step wants the home shortcut: ${cB}~${cY} (the squiggle key)."
    fi
    tip "Type ${cB}restart${cY} to try this level again that way."
    return 0
  fi
  if [[ $cmd == echo && ${exp[0]} == echo && "${exp[*]}" == *'$'* && "$*" != *'$'* ]]; then
    tip "So close! Variables start with a dollar sign: ${cB}\$${w#\$}"; return 0
  fi
  if [[ $cmd == ls && ${exp[0]} == ls && $w == -*a* && "$*" != *-*[aA]* ]]; then
    tip "So close! Hidden files only show up with the -a option."; return 0
  fi
  return 1
}

# =============================================================================
#  COMMAND PARSER & EXECUTOR
# =============================================================================
do_cmd() {
  local line=$1
  line="${line#"${line%%[![:space:]]*}"}"
  line="${line%"${line##*[![:space:]]}"}"
  [[ -z $line ]] && return

  local cmd=${line%% *}; local rest=""; [[ $line == *" "* ]] && rest=${line#* }
  rest="${rest#"${rest%%[![:space:]]*}"}"
  local -a args=(); read -ra args <<< "$rest"
  (( ${#args[@]} )) && args=("${args[@]//[\"\']/}")

  case $cmd in
    help|\?)
      echo -e "\n${cB}Available Commands in Linux Quest:${cN}"
      echo "  pwd                Print working directory"
      echo "  ls [-a] [folder]   List directory contents"
      echo "  cat <file>         Display file contents"
      echo "  cd <dir>           Change directory (supports .., ~, -, absolute paths)"
      echo "  echo <text>        Print text or variables (e.g., echo \$USER)"
      echo "  clear              Clear the screen (scroll up to see previous lines)"
      echo "  hint               Show a hint for the current step"
      echo "  brief / status     Re-display current mission objective"
      echo "  restart            Start this level again from step 1"
      echo "  level [N]          List the levels, or replay level N"
      echo "  whoami             Show current student profile"
      echo "  switch <name>      Switch to another student profile"
      echo "  intro              Show the intro page again"
      echo "  words              What the step phrases mean (\"look around\" = ls ...)"
      echo "  reset              Erase ALL your progress (you must type your ID to confirm)"
      echo "  quit               Exit game"
      echo "  Press TAB to finish a command or file name for you."
      echo
      return
      ;;
    clear)
      clear_screen
      echo -e "${cK}Screen cleared. Scroll up to see what you did before.${cN}"
      print_current_prompt
      return
      ;;
    status|brief|mission)
      print_current_prompt
      return
      ;;
    hint)
      if (( LEVEL == 0 )); then echo -e "${cY}💡 No step right now.${cN} Type ${cC}level${cN} to pick a level to replay."
      else echo -e "${cY}💡 Hint for Step $((STEP+1)):${cN} Type ${cB}${STEPS_CMD[$STEP]#!}${cN}"; fi
      return
      ;;
    level|levels)
      local n=${args[0]}
      if [[ -z $n ]]; then list_levels
      elif [[ ! $n =~ ^[0-9]+$ ]] || (( n < 1 || n > MAX_LEVEL )); then echo "Pick a level from 1 to $MAX_LEVEL, like: level 3"
      elif (( n > UNLOCKED )); then echo -e "${cK}🔒 Level $n is locked. Finish level $UNLOCKED first.${cN}"
      else start_level "$n"; fi
      return
      ;;
    whoami) echo "Current user profile: ${cY}$USER_PROFILE${cN} (Unlocked up to level $UNLOCKED)"; return ;;
    switch)
      local new; new=$(clean_name "$rest")
      if [[ -z $new ]]; then
        echo "Usage: switch <username>"
      elif [[ $new == "$USER_PROFILE" ]]; then
        echo "You are already playing as $USER_PROFILE."
      elif save_state; lock_profile "$new"; then
        show_banner
        use_profile "$new"
        begin_play
      else
        echo -e "${cR}Someone is playing as '$new' right now.${cN} You can't switch to a game that's in use."
      fi
      return
      ;;
    intro)
      show_intro
      return
      ;;
    words)
      local k shown=0
      echo -e "\n${cB}Every time I say...${cN}"
      for k in pwd ls cat cd full hidden up home who peek; do
        [[ -n ${VOCAB_SAID[$k]} ]] || continue
        echo "  ...$(vocab_text "$k")"; shown=1
      done
      (( shown )) || echo "  (Nothing yet. Phrases show up here as you learn them.)"
      echo
      return
      ;;
    reset)
      # Hard to do by accident: the player must type their own ID.
      echo -e "${cR}${cB}⚠  This erases ALL your levels and starts you over at level 1.${cN}"
      echo "   (Just want to redo this level? Type restart instead.)"
      read -r -p "   To erase everything, type your ID ($USER_PROFILE). To cancel, press Enter: " confirm
      if [[ $confirm == "$USER_PROFILE" ]]; then
        backup_saves "$USER_PROFILE" "$USER_PROFILE" || return
        UNLOCKED=1; LEVEL_PLAYS=(); SKILL_DONE=(); VOCAB_SAID=()
        write_save
        init_sandbox
        start_level 1
        echo "${cY}Progress reset for profile '$USER_PROFILE'.${cN}"
      else
        echo "Reset canceled. Nothing was erased."
      fi
      return
      ;;
    restart)
      if (( LEVEL == 0 )); then echo -e "Nothing to restart right now. Type ${cC}level${cN} to pick a level."; return; fi
      clear_screen
      echo -e "${cK}🔄 Starting level $LEVEL again from step 1. (Your other levels are kept.)${cN}"
      start_level "$LEVEL"
      return
      ;;
    quit|exit) echo "Progress saved for $USER_PROFILE. Goodbye!"; exit 0 ;;
  esac

  # ---- Linux commands: always run them, then see if they finished the step
  local before=$VCWD rc
  case $cmd in
    pwd)  run_pwd ;;
    ls)   run_ls "${args[@]}" ;;
    cat)  run_cat "${args[@]}" ;;
    cd)   if (( ${#args[@]} > 1 )); then echo "cd: too many arguments"; false; else run_cd "${args[0]}"; fi ;;
    echo) run_echo "$rest" ;;
    *)    unknown_cmd "$cmd" "$rest"; return ;;
  esac
  rc=$?

  (( LEVEL == 0 )) && return          # free play: nothing to check

  # A step that is meant to fail: done when the right command fails.
  if [[ ${STEPS_CMD[$STEP]} == '!'* ]]; then
    if (( rc != 0 )) && fail_check "$cmd" "$before" "${args[@]}"; then step_done
    else echo -e "${cK}  (Step $((STEP+1)) is: ${STEPS_DESC[$STEP]}. Type 'hint' if stuck.)${cN}"; fi
    return
  fi

  if (( rc == 0 )) && step_check "$cmd" "$before" "${args[@]}"; then
    step_done
  elif (( rc != 0 )); then
    if [[ $cmd == cd && $(vpath "${args[0]}" "$before") == /etc/security && $SECURE_DIR != security ]]; then
      echo -e "${cY}💡 Did you mean ${cB}/etc/$SECURE_DIR${cY}? Try again and use the Up arrow (↑) to fix your history!${cN}"
    else
      echo -e "${cK}Tip: Press the Up arrow (↑) to fix the line, or press TAB to finish names for you. Type 'hint' if stuck.${cN}"
    fi
  elif ! close_but "$cmd" "$before" "${args[@]}"; then
    echo -e "${cK}  (That worked! But step $((STEP+1)) is still: ${STEPS_DESC[$STEP]}. Type 'hint' if stuck.)${cN}"
  fi
}

# =============================================================================
#  COMMAND-LINE OPTIONS (for the teacher)
# =============================================================================
cli_reset() {
  local -a names=() busy=(); local n d
  if [[ -n $1 ]]; then
    n=$(clean_name "$1")
    [[ -n $n && -d $BASE_SAVE_DIR/$n ]] || { echo "No saved game for '$1'."; return 1; }
    names=("$n")
  else
    for d in "$BASE_SAVE_DIR"/*/; do [[ -d $d ]] && { d=${d%/}; names+=("${d##*/}"); }; done
    (( ${#names[@]} )) || { echo "No saved games to reset."; return 0; }
  fi
  for n in "${names[@]}"; do profile_in_use "$n" && busy+=("$n"); done
  if (( ${#busy[@]} )); then
    echo "These players are in a game right now: ${busy[*]}"
    echo "Ask them to type quit first. Nothing was erased."
    return 1
  fi
  # Hard to do by accident: type the player's ID, or ERASE for everyone.
  if [[ -z $1 ]]; then
    echo "This erases the progress of ALL ${#names[@]} players: ${names[*]}"
    read -r -p "A backup is saved first. Type ERASE to go ahead (Enter = cancel): " confirm
    [[ $confirm == ERASE ]] || { echo "Reset canceled. Nothing was erased."; return 0; }
  else
    read -r -p "Erase all progress for '$n'? A backup is saved first. Type $n to go ahead (Enter = cancel): " confirm
    [[ $confirm == "$n" ]] || { echo "Reset canceled. Nothing was erased."; return 0; }
  fi
  backup_saves "${1:-all}" "${names[@]}" || return 1
  for n in "${names[@]}"; do
    rm -f "$BASE_SAVE_DIR/$n/progress"
    rm -rf "${BASE_SANDBOX:?}/$n"
  done
  [[ -n $BACKUP_MADE ]] && echo "Backup saved: $BACKUP_MADE"
  echo "Progress erased for: ${names[*]}"
}

# cli_backup LABEL: save every player's progress now (used by "quest close"
# at the end of each lesson, and by "quest backup").
cli_backup() {
  local -a names=(); local d
  for d in "$BASE_SAVE_DIR"/*/; do [[ -f $d/progress ]] && { d=${d%/}; names+=("${d##*/}"); }; done
  (( ${#names[@]} )) || { echo "No progress to back up yet."; return 0; }
  BACKUP_MADE=""
  backup_saves "$(clean_name "${1:-manual}")" "${names[@]}" || return 1
  echo "Backup saved: $BACKUP_MADE (${#names[@]} players)"
}

# cli_restore: bring back progress from a backup. Lists the backups, asks
# which one, saves the current progress first, then puts the old one back.
cli_restore() {
  local -a files=() names=() entries=() busy=(); local f i e pick c
  mapfile -t files < <(ls -1t "$BACKUP_DIR"/progress-*.tar.gz 2>/dev/null)
  (( ${#files[@]} )) || { echo "No backups found in $BACKUP_DIR"; return 1; }
  echo "Backups, newest first:"
  for i in "${!files[@]}"; do
    (( i >= 20 )) && { echo "  (older ones not shown)"; break; }
    printf '  %2d) %s   players: %s\n' $(( i + 1 )) "${files[i]##*/}" \
      "$(tar -tzf "${files[i]}" 2>/dev/null | cut -d/ -f1 | sort -u | tr '\n' ' ')"
  done
  read -r -p "Restore which number? (Enter = cancel): " pick
  [[ $pick =~ ^[0-9]+$ ]] && (( pick >= 1 && pick <= ${#files[@]} && pick <= 20 )) || { echo "Canceled. Nothing changed."; return 0; }
  f=${files[pick-1]}
  # Only plain "NAME/progress" entries are ever taken out of a backup.
  while read -r e; do
    [[ $e =~ ^([A-Za-z0-9_-]+)/progress$ ]] && { entries+=("$e"); names+=("${BASH_REMATCH[1]}"); }
  done < <(tar -tzf "$f" 2>/dev/null)
  (( ${#names[@]} )) || { echo "That backup has no progress in it."; return 1; }
  for e in "${names[@]}"; do profile_in_use "$e" && busy+=("$e"); done
  if (( ${#busy[@]} )); then
    echo "These players are in a game right now: ${busy[*]}"
    echo "Ask them to type quit first. Nothing changed."; return 1
  fi
  echo "This puts back the saved progress of: ${names[*]}"
  read -r -p "Their progress right now is backed up first. Type RESTORE to go ahead (Enter = cancel): " c
  [[ $c == RESTORE ]] || { echo "Canceled. Nothing changed."; return 0; }
  backup_saves before-restore "${names[@]}" || return 1
  for e in "${names[@]}"; do mkdir -p "$BASE_SAVE_DIR/$e"; done
  tar -xzf "$f" -C "$BASE_SAVE_DIR" --no-same-owner "${entries[@]}" || { echo "Restore failed."; return 1; }
  [[ -n $BACKUP_MADE ]] && echo "Progress before the restore was saved in: $BACKUP_MADE"
  echo "Restored: ${names[*]}"
}

# =============================================================================
#  KEYBOARD LOCKDOWN
#  The prompt uses readline (for the Up arrow and TAB). Bash adds readline
#  shortcuts that reach the REAL computer: Esc Ctrl-E and Ctrl-X Ctrl-E run
#  commands, Esc Esc completes real file names. All of those are switched off;
#  TAB goes to the game's own completion.
# =============================================================================
lock_readline() {
  local m f
  for m in emacs vi-insert vi-command; do
    for f in shell-expand-line edit-and-execute-command vi-edit-and-execute-command \
             alias-expand-line history-expand-line history-and-alias-expand-line \
             glob-expand-word glob-list-expansions glob-complete-word \
             complete possible-completions insert-completions menu-complete \
             menu-complete-backward old-menu-complete vi-complete complete-into-braces \
             complete-filename possible-filename-completions complete-username \
             possible-username-completions complete-hostname possible-hostname-completions \
             complete-command possible-command-completions complete-variable \
             possible-variable-completions spell-correct-word tilde-expand vi-tilde-expand \
             vi-editing-mode re-read-init-file; do
      bind -m "$m" -u "$f" 2>/dev/null
    done
  done
  bind -x '"\t": lq_complete' 2>/dev/null
}

# =============================================================================
#  WEB ACCESS — the teacher's "quest" commands (run as root)
#
#    kid's browser -> Cloudflare -> cloudflared (quest-tunnel service)
#      -> ttyd on 127.0.0.1:7682 (quest-web service, runs as user "quest")
#      -> this game with --web (asks for the room code first)
#
#  Everything is OFF until "quest open", and it closes itself after a while.
#  Web access is closed after every reboot, unless it was opened with
#  "quest open forever" (then both services are enabled until "quest close").
# =============================================================================
# How to type the teacher command right now: "quest" once setup has made it,
# otherwise this file's own name (like ./linux-quest18.sh).
q_cmd() {
  if command -v quest >/dev/null 2>&1; then echo quest
  elif [[ $0 == */* ]]; then echo "$0"
  else echo "bash $0"; fi
}

need_root() { (( EUID == 0 )) || { echo "Run this as root:  sudo $(q_cmd) $1"; exit 1; }; }

admin_help() {
  local q; q=$(q_cmd)
  if [[ $q != quest ]]; then
    echo "FIRST TIME? Run:  $q setup"
    echo "That installs everything and creates the 'quest' command. Until then, type"
    echo "$q in place of quest below."
    echo
  fi
  cat <<EOF
Linux Quest web access ($BUILD). Run as root.
  quest setup            install or update everything (safe to run again)
  quest open [MIN]       turn web access on; closes itself after MIN minutes (default $DEFAULT_OPEN_MINUTES, max 480)
  quest open forever     turn it on with NO time limit; stays on (also after a reboot) until quest close.
                         If it's already open, this just removes the time limit (nobody is disconnected).
  quest close            turn web access off (and back up everyone's progress)
  quest status           open or closed, address, room code, players connected
  quest extend [MIN]     add MIN minutes (default 30) without disconnecting anyone
  quest roomcode         make a new room code (works at once; nobody is kicked)
  quest tunnel           use your own domain (paste a tunnel token from Cloudflare)
  quest tunnel-clear     forget the token; go back to random test addresses
  quest backup           back up every player's progress now
  quest restore          put progress back from a backup (you pick which)
  quest reset [NAME]     erase one player, or everyone (type to confirm; backup first;
                         not while web access is open)
EOF
}

# Room codes look like sunny-brave-otter-4821: over 2 billion possibilities, so
# it doesn't matter that these lists are public.
LQ_WORDS=(amber bold brave breezy bright bubbly calm cheery clever cosmic cozy crisp curly daring dizzy eager
  early fancy fluffy frosty funny fuzzy gentle giant glad golden grand happy helpful icy jazzy jolly
  kind lively loud lucky lunar magic merry mighty minty neat nimble noble orange peppy plucky polite
  proud purple quick quiet rapid royal shiny silly silver snowy solar speedy sunny swift tidy witty)
LQ_NOUNS=(acorn anchor apple badger banana beaver bridge camel candle castle cloud comet cookie cricket dolphin dragon
  eagle falcon forest fox garden gecko guitar hammer island jaguar kettle kitten koala ladder lemon lion
  lizard lynx magnet mango meadow moose muffin narwhal ocean otter owl panda parrot pebble pencil penguin
  planet pocket puffin rabbit river robot rocket spider tiger tulip turtle violin walrus whale window yak)

rand_below() {   # rand_below N -> REPLY = 0..N-1, from the system's secure random source
  REPLY=$(od -An -N4 -tu4 /dev/urandom 2>/dev/null | tr -d '[:space:]')
  [[ $REPLY =~ ^[0-9]+$ ]] || return 1
  REPLY=$(( REPLY % $1 ))
}

new_roomcode() {
  local code=""
  rand_below ${#LQ_WORDS[@]} && code="${LQ_WORDS[REPLY]}" \
    && rand_below ${#LQ_WORDS[@]} && code+="-${LQ_WORDS[REPLY]}" \
    && rand_below ${#LQ_NOUNS[@]} && code+="-${LQ_NOUNS[REPLY]}" \
    && rand_below 9000 && code+="-$(( REPLY + 1000 ))" \
    || { echo "Could not make a random room code. The old one (if any) still works." >&2; return 1; }
  install -d -m 750 -g "$LQ_USER" "$LQ_ETC" 2>/dev/null || install -d -m 750 "$LQ_ETC"
  printf '%s\n' "$code" > "$LQ_ETC/roomcode" || return 1
  chgrp "$LQ_USER" "$LQ_ETC/roomcode" 2>/dev/null; chmod 640 "$LQ_ETC/roomcode"
  rm -f "$LQ_GATE"               # a new code also ends a pause
  echo "Room code: $code"
}

# Keep the game and the tunnel out of the home network. The rules go by
# account, so nothing else on this machine is affected, and they live in a
# table of their own, so other firewall rules stay as they are.
write_firewall() {
  cat > "$LQ_NFT" <<EOF
# Written by "quest setup". Changes here are lost the next time it runs.
table inet linux_quest
delete table inet linux_quest
table inet linux_quest {
  chain output {
    type filter hook output priority 0; policy accept;
    meta skuid "$LQ_USER" jump game
    meta skuid "$LQ_TUNNEL_USER" jump tunnel
  }
  # The game: may only answer the tunnel on this machine. Nothing else.
  chain game {
    oifname "lo" tcp sport $LQ_PORT tcp flags & (syn | ack) != syn accept
    counter reject
  }
  # The tunnel: the game, name lookups, and Cloudflare. No private addresses.
  # (IPv6 is refused because home devices can have public IPv6 addresses.)
  chain tunnel {
    oifname "lo" tcp dport $LQ_PORT accept
    meta l4proto { tcp, udp } th dport 53 accept
    meta nfproto ipv6 counter reject
    ip daddr { 0.0.0.0/8, 10.0.0.0/8, 100.64.0.0/10, 127.0.0.0/8, 169.254.0.0/16, 172.16.0.0/12, 192.168.0.0/16, 224.0.0.0/3 } counter reject
    tcp dport { 443, 7844 } accept
    udp dport 7844 accept
    counter reject
  }
}
EOF
}

firewall_active() { nft list table inet linux_quest 2>/dev/null | grep -q 'jump tunnel'; }

firewall_on() {
  [[ -s $LQ_NFT ]] || { echo "Run  $(q_cmd) setup  first." >&2; return 1; }
  nft -f "$LQ_NFT" && firewall_active && return 0
  echo "Could not block the game from your home network, so web access won't open." >&2
  return 1
}

cloudflared_ok() {   # installed and at least 2026.10.2 (older ones trust revoked certificates)
  local v; v=$(cloudflared --version 2>/dev/null | awk '{print $3}')
  [[ -n $v ]] && dpkg --compare-versions "$v" ge 2026.10.2 2>/dev/null
}

install_cloudflared() {   # Cloudflare's own apt repository, so apt keeps it up to date
  cloudflared_ok && return 0
  echo "Installing cloudflared from Cloudflare's package list..."
  install -d -m 755 /usr/share/keyrings
  curl -fsSL https://pkg.cloudflare.com/cloudflare-main.gpg -o /usr/share/keyrings/cloudflare-main.gpg \
    || { echo "Could not download Cloudflare's key. Check the internet connection." >&2; return 1; }
  echo 'deb [signed-by=/usr/share/keyrings/cloudflare-main.gpg] https://pkg.cloudflare.com/cloudflared any main' \
    > /etc/apt/sources.list.d/cloudflared.list
  LC_ALL=C.UTF-8 apt-get update -qq && LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive apt-get install -y -qq cloudflared >/dev/null
  cloudflared_ok || { echo "cloudflared is missing or older than 2026.10.2." >&2; return 1; }
}

install_ttyd() {   # ttyd = a web page that is really a terminal (not in Debian's main list)
  [[ -x $LQ_BIN/ttyd ]] && return 0
  local f
  case "$(uname -m)" in
    x86_64) f=ttyd.x86_64 ;; aarch64) f=ttyd.aarch64 ;;
    *) echo "This CPU type isn't supported for web access." >&2; return 1 ;;
  esac
  curl -fL -o "$LQ_BIN/ttyd" "https://github.com/tsl0922/ttyd/releases/latest/download/$f" \
    || { echo "Could not download ttyd." >&2; return 1; }
  chmod 755 "$LQ_BIN/ttyd"
}

admin_setup() {
  need_root setup
  local self; self=$(readlink -f "$0")
  if command -v apt-get >/dev/null; then
    LC_ALL=C.UTF-8 DEBIAN_FRONTEND=noninteractive apt-get install -y -qq curl ca-certificates nftables >/dev/null 2>&1 || true
  fi
  # The account web games run as: no password, no login shell.
  if ! id "$LQ_USER" >/dev/null 2>&1; then
    useradd --system --create-home --home-dir "$LQ_PREFIX/home/$LQ_USER" --shell /usr/sbin/nologin "$LQ_USER" \
      || { echo "Could not create the '$LQ_USER' account." >&2; return 1; }
  fi
  # The tunnel's own account: no home folder, and it can't read the game's files.
  if ! id "$LQ_TUNNEL_USER" >/dev/null 2>&1; then
    useradd --system --user-group --no-create-home --home-dir /nonexistent --shell /usr/sbin/nologin "$LQ_TUNNEL_USER" \
      || { echo "Could not create the '$LQ_TUNNEL_USER' account." >&2; return 1; }
  fi
  install -d -m 755 "$LQ_LIB" "$LQ_BIN" "$LQ_UNITS"
  [[ $self == "$(readlink -f "$LQ_LIB/linux-quest.sh" 2>/dev/null)" ]] || install -m 755 "$self" "$LQ_LIB/linux-quest.sh"
  printf '#!/bin/bash\nexec bash %s/linux-quest.sh "$@"\n' "$LQ_LIB" > "$LQ_BIN/quest"; chmod 755 "$LQ_BIN/quest"
  # Some shells (e.g. some container consoles) don't search /usr/local/bin.
  # Then also put a link where every shell looks, so "quest" just works.
  if [[ -z $LQ_PREFIX && ":$PATH:" != *":$LQ_BIN:"* ]]; then ln -sf "$LQ_BIN/quest" /usr/bin/quest; fi
  install -d -m 750 -g "$LQ_USER" "$LQ_ETC"
  # Codes from build 20 and older (like happy-otter-42) were easy to guess.
  if grep -qxE '[a-z]+-[a-z]+-[0-9]{2}' "$LQ_ETC/roomcode" 2>/dev/null; then
    new_roomcode >/dev/null || return 1
    echo "Your old room code was easy to guess, so it was replaced. The new one is below."
  fi
  [[ -s $LQ_ETC/roomcode ]] || new_roomcode >/dev/null || return 1
  [[ -s $LQ_ETC/maxweb ]] || echo "$MAX_WEB_VISITORS" > "$LQ_ETC/maxweb"
  install_ttyd || return 1
  install_cloudflared || return 1

  # start-web.sh runs as the quest account. -i lo = only this machine can
  # connect (the tunnel is on this machine). -W = visitors may type.
  # -m = most browser tabs at once. -P 30 = keep-alive ping every 30 s.
  cat > "$LQ_LIB/start-web.sh" <<EOF
#!/bin/bash
max=\$(cat $LQ_ETC/maxweb.now 2>/dev/null || echo 80)
case "\$max" in ''|*[!0-9]*) max=80 ;; esac
exec $LQ_BIN/ttyd -i lo -p $LQ_PORT -W -m "\$max" -P 30 -t fontSize=18 -t titleFixed="Linux Quest" -t scrollback=5000 \\
  bash $LQ_LIB/linux-quest.sh --web
EOF
  # start-tunnel.sh: your own domain if a token is saved, else a free test tunnel.
  # systemd reads the token and passes it on, so the token file stays root-only.
  cat > "$LQ_LIB/start-tunnel.sh" <<EOF
#!/bin/bash
if [ -n "\${TUNNEL_TOKEN:-}" ]; then
  export TUNNEL_TOKEN
  exec cloudflared tunnel --no-autoupdate run
else
  exec cloudflared tunnel --no-autoupdate --url http://localhost:$LQ_PORT
fi
EOF
  chmod 755 "$LQ_LIB/start-web.sh" "$LQ_LIB/start-tunnel.sh"
  write_firewall
  # Both services need the firewall: if it can't load, they don't start.
  cat > "$LQ_UNITS/quest-firewall.service" <<EOF
[Unit]
Description=Keep Linux Quest out of the home network
After=nftables.service
[Service]
Type=oneshot
RemainAfterExit=yes
ExecStart=$(command -v nft || echo /usr/sbin/nft) -f $LQ_NFT
EOF
  # Not enabled by setup: nothing starts at boot unless "quest open forever"
  # enables them ("quest close" disables them again).
  cat > "$LQ_UNITS/quest-web.service" <<EOF
[Unit]
Description=Linux Quest web terminal
After=network.target quest-firewall.service
Requires=quest-firewall.service
[Service]
User=$LQ_USER
Group=$LQ_USER
Environment=HOME=$LQ_PREFIX/home/$LQ_USER
WorkingDirectory=$LQ_PREFIX/home/$LQ_USER
ExecStart=$LQ_LIB/start-web.sh
NoNewPrivileges=yes
CapabilityBoundingSet=
RestrictSUIDSGID=yes
RestrictNamespaces=yes
LockPersonality=yes
Restart=on-failure
[Install]
WantedBy=multi-user.target
EOF
  cat > "$LQ_UNITS/quest-tunnel.service" <<EOF
[Unit]
Description=Linux Quest Cloudflare tunnel
After=network-online.target quest-web.service quest-firewall.service
Requires=quest-firewall.service
[Service]
User=$LQ_TUNNEL_USER
Group=$LQ_TUNNEL_USER
EnvironmentFile=-$LQ_ETC/tunnel.env
NoNewPrivileges=yes
CapabilityBoundingSet=
RestrictSUIDSGID=yes
RestrictNamespaces=yes
LockPersonality=yes
ExecStart=$LQ_LIB/start-tunnel.sh
Restart=on-failure
[Install]
WantedBy=multi-user.target
EOF
  systemctl daemon-reload
  if ! firewall_on; then
    systemctl stop quest-tunnel quest-web 2>/dev/null
    echo "Setup did not finish, and web access is closed." >&2
    return 1
  fi
  if systemctl is-active --quiet quest-web || systemctl is-active --quiet quest-tunnel; then
    echo "Web access is open: restarting it to use this version (kids reload)."
    [[ -s $LQ_ETC/tunnel.env ]] || echo "The free test address changes too: run  quest status  in 10 seconds."
    systemctl restart quest-web quest-tunnel || { echo "It did not restart. Look at:  journalctl -u quest-web -u quest-tunnel" >&2; return 1; }
  fi
  echo "Linux Quest $BUILD is set up. Room code: $(cat "$LQ_ETC/roomcode")"
  echo "Next:  quest open        (free test address)   or first  quest tunnel  (your own domain)"
}

web_url() {   # the address kids open, if we know it
  if [[ -s $LQ_ETC/hostname ]]; then echo "https://$(cat "$LQ_ETC/hostname")"; return; fi
  systemctl is-active --quiet quest-tunnel || return 0
  # Only look at the log since the tunnel last started: older lines hold old,
  # dead addresses from earlier sessions.
  local since started
  started=$(systemctl show -p ActiveEnterTimestamp --value quest-tunnel 2>/dev/null)
  since=$(date -d "$started" +%s 2>/dev/null) && since="--since=@$since" || since=""
  timeout 5 journalctl -u quest-tunnel $since --no-pager 2>/dev/null \
    | grep -o 'https://[a-z0-9-]*\.trycloudflare\.com' | tail -1 || true
}

admin_status() {
  local u t left n
  u=$(web_url)
  if systemctl is-active --quiet quest-tunnel; then echo "*** LINUX QUEST WEB ACCESS IS OPEN ***"; else echo "Linux Quest web access is closed."; fi
  echo "Web terminal : $(systemctl is-active quest-web 2>/dev/null || true)"
  echo "Tunnel       : $(systemctl is-active quest-tunnel 2>/dev/null || true)   ($([[ -s $LQ_ETC/tunnel.env ]] && echo "your own domain" || echo "free test address"))"
  echo "Address      : ${u:-(not available: closed, or still starting)}"
  echo "Room code    : $(cat "$LQ_ETC/roomcode" 2>/dev/null || echo '(none yet: run quest setup)')"
  echo "Home network : $(if (( EUID != 0 )); then echo "(run as root to check)"; elif firewall_active; then echo "blocked for the game and the tunnel"; else echo "NOT BLOCKED. Run:  $(q_cmd) setup"; fi)"
  if (( EUID == 0 )); then
    n=$(gate_count)
    echo "Wrong codes  : $n in the last $(( GATE_WINDOW / 60 )) minutes$( (( n >= GATE_MAX )) && echo "  (NEW PLAYERS ARE PAUSED;  $(q_cmd) roomcode  lets them in again)")"
  fi
  # Count the games (each starts with "bash"), not the web terminal itself.
  n=$(pgrep -u "$LQ_USER" -fc '^bash .*linux-quest\.sh --web' 2>/dev/null || true)
  echo "Players now  : ${n:-0}"
  if [[ -e $LQ_ETC/open-forever ]] && systemctl is-active --quiet quest-tunnel; then
    echo "Auto-close   : never (no time limit; stays open until  $(q_cmd) close , also after a reboot)"
  elif [[ -s $LQ_ETC/closes-at ]] && systemctl is-active --quiet quest-tunnel; then
    t=$(cat "$LQ_ETC/closes-at"); left=$(( (t - $(date +%s) + 59) / 60 ))
    (( left > 0 )) && echo "Auto-close   : at $(date -d "@$t" +%H:%M), in $left minute(s)" || echo "Auto-close   : any moment now"
  fi
}

schedule_close() {   # schedule_close SECONDS: one countdown only, ever
  systemctl stop quest-autoclose.timer 2>/dev/null || true
  systemctl reset-failed quest-autoclose.service 2>/dev/null || true
  if systemd-run --quiet --unit=quest-autoclose --on-active="${1}s" "$LQ_BIN/quest" close; then
    echo $(( $(date +%s) + $1 )) > "$LQ_ETC/closes-at"
  else
    rm -f "$LQ_ETC/closes-at"
    echo "WARNING: could not schedule the automatic close. Remember:  quest close" >&2
  fi
}

cancel_close() {   # no countdown at all
  systemctl stop quest-autoclose.timer 2>/dev/null || true
  systemctl reset-failed quest-autoclose.service 2>/dev/null || true
  rm -f "$LQ_ETC/closes-at"
}

# "Forever" = no countdown, and both services start again after a reboot.
set_forever() {
  touch "$LQ_ETC/open-forever"
  if ! grep -q '^\[Install\]' "$LQ_UNITS/quest-web.service" 2>/dev/null \
     || ! systemctl enable quest-web quest-tunnel >/dev/null 2>&1; then
    echo "WARNING: it's open with no time limit, but it will NOT come back after a reboot." >&2
    echo "Run  $(q_cmd) setup  once, then  $(q_cmd) open forever  again." >&2
  fi
}
unset_forever() {
  rm -f "$LQ_ETC/open-forever"
  systemctl disable quest-web quest-tunnel >/dev/null 2>&1 || true
}

admin_open() {
  need_root open
  local mins=${1:-$DEFAULT_OPEN_MINUTES} forever=0 max
  [[ ${mins,,} == forever ]] && { forever=1; mins=0; }
  if (( ! forever )); then
    [[ $mins =~ ^[0-9]+$ ]] && (( mins >= 1 && mins <= 480 )) || { echo "Minutes must be a whole number from 1 to 480, or the word forever."; return 1; }
  fi
  [[ -f $LQ_UNITS/quest-web.service ]] || { echo "Run  $(q_cmd) setup  first."; return 1; }
  firewall_on || return 1
  # Already open and asked for "forever": just drop the time limit. Nobody is disconnected.
  if (( forever )) && systemctl is-active --quiet quest-web && systemctl is-active --quiet quest-tunnel; then
    cancel_close; set_forever
    echo "Web access stays open with no time limit. Nobody was disconnected."
    admin_status
    return
  fi
  [[ -s $LQ_ETC/roomcode ]] || new_roomcode >/dev/null || return 1
  max=$(cat "$LQ_ETC/maxweb" 2>/dev/null); [[ $max =~ ^[0-9]+$ ]] || max=80
  [[ -s $LQ_ETC/tunnel.env ]] || (( max <= 80 )) || max=80   # test tunnels stay at 80
  echo "$max" > "$LQ_ETC/maxweb.now"; chmod 644 "$LQ_ETC/maxweb.now"
  systemctl restart quest-web && systemctl restart quest-tunnel \
    || { systemctl stop quest-tunnel quest-web 2>/dev/null; echo "It did not start, so web access is closed. Look at:  journalctl -u quest-web -u quest-tunnel" >&2; return 1; }
  if (( forever )); then cancel_close; set_forever
  else unset_forever; schedule_close $(( mins * 60 )); fi
  echo "Opening... (takes about 10 seconds)"; sleep "${LQ_OPEN_WAIT:-10}"
  admin_status
}

admin_close() {
  cancel_close
  unset_forever
  systemctl stop quest-tunnel 2>/dev/null || true
  systemctl stop quest-web 2>/dev/null || true
  echo "Linux Quest web access is CLOSED. Nothing is reachable from the internet."
  # End of the lesson: keep a copy of everyone's progress, just in case.
  as_quest --backup end-of-lesson 2>/dev/null | sed 's/^Backup saved/End-of-lesson backup saved/' || true
}

# Run this game as the quest account, with its saves (web players live there).
as_quest() {
  [[ -x $LQ_LIB/linux-quest.sh || -f $LQ_LIB/linux-quest.sh ]] || { echo "Run  $(q_cmd) setup  first."; return 1; }
  runuser -u "$LQ_USER" -- env HOME="$LQ_PREFIX/home/$LQ_USER" LQ_PREFIX="$LQ_PREFIX" bash "$LQ_LIB/linux-quest.sh" "$@"
}

# No erasing or restoring while a lesson is running (web access open).
not_during_lesson() {
  if systemctl is-active --quiet quest-tunnel || systemctl is-active --quiet quest-web; then
    echo "A lesson is running (web access is open). Close it first:  $(q_cmd) close"
    return 1
  fi
}

admin_extend() {
  need_root extend
  local add=${1:-30} t left
  [[ $add =~ ^[0-9]+$ ]] && (( add >= 1 && add <= 480 )) || { echo "Minutes must be a whole number from 1 to 480."; return 1; }
  systemctl is-active --quiet quest-tunnel || { echo "Web access is closed. Use  quest open  instead."; return 1; }
  if [[ -e $LQ_ETC/open-forever ]]; then echo "It's open with no time limit (quest open forever), so there's nothing to extend."; return 0; fi
  t=$(cat "$LQ_ETC/closes-at" 2>/dev/null); [[ $t =~ ^[0-9]+$ ]] || t=$(date +%s)
  left=$(( t - $(date +%s) )); (( left < 0 )) && left=0
  schedule_close $(( left + add * 60 ))
  echo "Added $add minute(s)."; admin_status | grep -E 'Auto-close' || true
}

admin_tunnel() {
  need_root tunnel
  local tok host
  install_cloudflared || { echo "The tunnel was NOT saved." >&2; return 1; }
  echo "In the Cloudflare dashboard: create a tunnel, copy ONLY its token (do not run its install command),"
  echo "and add a route: your hostname -> HTTP -> localhost:$LQ_PORT"
  read -r -p "Paste the tunnel token: " tok
  read -r -p "Hostname you set up (like quest.example.com): " host
  tok=$(printf '%s' "$tok" | tr -d '[:space:]'); host=$(printf '%s' "$host" | tr -d '[:space:]')
  [[ $tok =~ ^[A-Za-z0-9._=+/-]{40,}$ ]] || { echo "That doesn't look like a tunnel token. Nothing was saved."; return 1; }
  host=${host#https://}; host=${host%%/*}
  [[ $host =~ ^[A-Za-z0-9.-]+\.[A-Za-z]{2,}$ ]] || { echo "That doesn't look like a hostname. Nothing was saved."; return 1; }
  install -d -m 750 "$LQ_ETC"
  ( umask 077; printf "TUNNEL_TOKEN='%s'\n" "$tok" > "$LQ_ETC/tunnel.env" )
  echo "$host" > "$LQ_ETC/hostname"
  echo "Saved. Address: https://$host"
  if systemctl is-active --quiet quest-tunnel; then systemctl restart quest-tunnel; echo "Tunnel restarted with the new token."; else echo "Turn it on with:  quest open"; fi
}

admin_tunnel_clear() {
  need_root tunnel-clear
  rm -f "$LQ_ETC/tunnel.env" "$LQ_ETC/hostname"
  echo "Back to free test addresses."
  systemctl is-active --quiet quest-tunnel && { systemctl restart quest-tunnel; echo "Tunnel restarted: run  quest status  for the new address."; }
  return 0
}

admin_cmd() {
  case $1 in
    setup)        admin_setup ;;
    open)         admin_open "$2" ;;
    close)        need_root close; admin_close ;;
    status|web)   admin_status ;;
    extend)       admin_extend "$2" ;;
    roomcode)     need_root roomcode; new_roomcode ;;
    tunnel)       admin_tunnel ;;
    tunnel-clear) admin_tunnel_clear ;;
    reset)        need_root reset; not_during_lesson && as_quest --reset "$2" ;;
    restore)      need_root restore; not_during_lesson && as_quest --restore ;;
    backup)       need_root backup; as_quest --backup manual ;;
    *)            admin_help ;;
  esac
}

# Wrong room codes are counted for everyone together, in a file, so reloading
# the page or opening more tabs doesn't give anyone extra tries.
gate_recent() {   # -> RECENT = times of the wrong codes inside the window
  local now t; now=$(date +%s); RECENT=()
  while read -r t; do
    [[ $t =~ ^[1-9][0-9]{0,11}$ ]] && (( t <= now && now - t < GATE_WINDOW )) && RECENT+=("$t")
  done 2>/dev/null < "$LQ_GATE"
  return 0
}
gate_count() { local RECENT=(); [[ -f $LQ_GATE ]] && gate_recent; echo "${#RECENT[@]}"; }

# gate_try GUESS CODE -> 0 right, 1 wrong, 2 paused (nothing is checked then, so
# a right code is refused too). One at a time, and any problem counts as paused.
gate_try() {
  local fd rc RECENT=()
  { exec {fd}>>"$LQ_GATE"; } 2>/dev/null || return 2
  flock -w 10 "$fd" || { exec {fd}>&-; return 2; }
  gate_recent
  if (( ${#RECENT[@]} >= GATE_MAX )); then rc=2
  else
    if [[ $1 == "$2" ]]; then rc=0; else rc=1; RECENT+=("$(date +%s)"); fi
    printf '%s\n' "${RECENT[@]}" 2>/dev/null > "$LQ_GATE" || rc=2
  fi
  exec {fd}>&-
  return $rc
}

# Web players type the room code before anything else (3 tries per visit).
web_gate() {
  local want got try
  want=$(tr -d '[:space:]' < "$LQ_ETC/roomcode" 2>/dev/null); want=${want,,}
  if [[ -z $want ]]; then echo "Linux Quest isn't ready for the web yet. Ask your teacher."; sleep 5; exit 1; fi
  show_banner
  for try in 1 2 3; do
    read -r -t 180 -p "Room code (your teacher has it): " got || exit 0
    got=$(printf '%s' "$got" | tr -d '[:space:]'); got=${got,,}
    gate_try "$got" "$want"
    case $? in
      0) return 0 ;;
      1) echo "That's not the room code. Check it and try again."; sleep 3 ;;
      *) echo "Too many wrong codes were typed, so new players have to wait."
         echo "Try again in $(( GATE_WINDOW / 60 )) minutes, or ask your teacher."; sleep 5; exit 1 ;;
    esac
  done
  echo "That was 3 tries. Check the code with your teacher, then reload the page."; sleep 5; exit 1
}

# =============================================================================
#  MAIN EXECUTION ENTRYPOINT
# =============================================================================
case ${1:-} in
  --reset)   cli_reset "$2"; exit ;;
  --restore) cli_restore; exit ;;
  --backup)  cli_backup "$2"; exit ;;
  --web)   WEB_MODE=1 ;;
  setup|open|close|status|web|extend|roomcode|tunnel|tunnel-clear|reset|restore|backup|help|-h|--help)
           admin_cmd "$@"; exit ;;
  "")      ;;
  *)       echo "Unknown option '$1'. To play: bash ${0##*/}   For web access: $(q_cmd) help"; exit 1 ;;
esac

trap 'save_state; unlock_profile' EXIT
trap on_hangup HUP TERM
trap '' TSTP                       # Ctrl-Z would freeze the game
if (( WEB_MODE )); then
  trap '' INT                      # Ctrl-C does nothing in the browser (type quit to leave)
  web_gate
fi
choose_profile
[[ -t 0 ]] && lock_readline
begin_play

while true; do
  if ! read -e -r -p "${pG}${USER_PROFILE}@linux-quest:${pC}$(show_path)${pN}\$ " line; then echo; break; fi
  [[ -n $line ]] && history -s -- "$line"
  do_cmd "$line"
  save_state                     # so a dropped connection never loses more than one command
done
