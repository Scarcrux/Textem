#!/bin/bash
# Runs INSIDE the textem-sequoia-qa VM (never on the owner's Mac). Launches the
# DEBUG Textem.app with the VM harness for each check, once clean and once with
# that check's planted defect, and prints one verdict line per run:
#   CHECK <name> plant=<none|name> RESULT=<pass|fail> <why>
# A check is valid only if it passes clean AND fails with its plant.
# Pure bash + plutil (no python, jq or Xcode in the guest).
set -uo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
APP="$here/Textem.app"; FIXTURE="$here/fixture.html"
H="$HOME/textem-vm-harness"; BUNDLE=com.scarcrux.textem

cmd() {   # cmd '<json without id>' -> waits for and prints the reply JSON file path
  # The counter lives in a file: cmd usually runs inside $(...), a subshell,
  # so a shell variable would never advance and every call would reuse c1
  # (and read c1's stale reply).
  n=$(( $(cat "$H/.n" 2>/dev/null || echo 0) + 1 )); echo "$n" > "$H/.n"; local id="c$n"
  printf '{"id":"%s",%s}' "$id" "$1" > "$H/in/.$id.tmp" && mv "$H/in/.$id.tmp" "$H/in/$id.json"
  for _ in $(seq 1 80); do [ -f "$H/out/$id.json" ] && { echo "$H/out/$id.json"; return 0; }; sleep 0.25; done
  echo "TIMEOUT $id" >&2; return 1
}
field() { plutil -extract "$2" raw -o - "$1" 2>/dev/null; }    # field <json file> <key>
js() { cmd "\"op\":\"js\",\"source\":\"$1\""; }   # sources use single quotes only
event_count() {
  local count
  count=$(grep -c "\"event\":\"$1\"" "$H/events.jsonl" 2>/dev/null) || true
  printf '%s\n' "${count:-0}"
}
wait_event() {  # wait_event <event> [seconds] -> 0 when one is logged
  for _ in $(seq 1 $(( ${2:-10} * 4 ))); do [ "$(event_count "$1")" -gt 0 ] && return 0; sleep 0.25; done; return 1
}
last_event() { grep "\"event\":\"$1\"" "$H/events.jsonl" | tail -1; }

launch() {  # launch <plant|none> <locked:0|1>  (fresh preferences)
  pkill -x Textem 2>/dev/null; sleep 1
  defaults delete "$BUNDLE" >/dev/null 2>&1
  defaults write "$BUNDLE" hasSeenOnboarding -bool true
  defaults write "$BUNDLE" requireAppUnlock -bool "$([ "$2" = 1 ] && echo true || echo false)"
  [ "${GLOBAL_COPY_CODE:-0}" = 1 ] && defaults write "$BUNDLE" globalCopyCode -bool true
  if [ -n "${CUSTOMIZATION_FOLDER:-}" ]; then
    defaults write "$BUNDLE" autoCopyCodes -bool true
    defaults write "$BUNDLE" downloadLocation -string folder
    defaults write "$BUNDLE" downloadFolder -string "$CUSTOMIZATION_FOLDER"
  fi
  relaunch "$1"
}
relaunch() {  # relaunch <plant|none>  (keeps preferences, as a real quit and reopen)
  pkill -x Textem 2>/dev/null; sleep 1
  rm -rf "$H"; mkdir -p "$H/in" "$H/out"
  local plant_env=(); [ "$1" != none ] && plant_env=(--env "TEXTEM_PLANT=$1")
  open -n "$APP" --env TEXTEM_VM_HARNESS=1 --env "TEXTEM_VM_HARNESS_DIR=$H" \
    --env "TEXTEM_VM_FIXTURE=$FIXTURE" ${plant_env[@]+"${plant_env[@]}"}
  wait_event started 20 || { echo "launch failed"; return 1; }
  # Wait until the fixture document is in place: the first script can land on
  # the initial about:blank before loadHTMLString replaces it, and is lost.
  local ready=""
  for _ in $(seq 1 40); do
    ready=$(field "$(js "typeof fixture")" result)
    [ "$ready" = object ] && break; sleep 0.25
  done
  [ "$ready" = object ] || { echo "fixture never loaded"; return 1; }
  sleep 2   # let the bridge report its first snapshot
}
verdict() { echo "CHECK $1 plant=$2 RESULT=$3 $4"; }

# 1. Locked banner: Reply only, no Copy Code, redacted.
check_locked_banner() {
  launch "$1" 1 || { verdict locked-banner "$1" fail "launch"; return; }
  js "fixture.receive('B','Bank Alerts','Your code is 482913')" >/dev/null
  wait_event notification 10
  local e; e=$(last_event notification)
  if [[ "$e" == *'"category":"textem.message"'* && "$e" == *'"redacted":true'* ]]; then
    verdict locked-banner "$1" pass "category=textem.message redacted"
  else verdict locked-banner "$1" fail "event: ${e:-none}"; fi
}

# 2. Notification click while locked (roadmap 32.4): unlock happens BEFORE the
#    thread opens, and the thread that opens is the one the notification came
#    from. The page starts on A, so a route of B can only come from the click.
check_open_after_unlock() {
  launch "$1" 1 || { verdict open-after-unlock "$1" fail "launch"; return; }
  js "fixture.open('A')" >/dev/null
  js "fixture.receive('B','Bank Alerts','Your statement is ready')" >/dev/null
  local before; before=$(field "$(js "fixture.state()")" result)
  cmd '"op":"open-from-notification","conversation":"B"' >/dev/null
  wait_event opened 10; sleep 1
  local auth opened o after route
  auth=$(grep -n '"event":"auth"' "$H/events.jsonl" | head -1 | cut -d: -f1)
  opened=$(grep -n '"event":"opened"' "$H/events.jsonl" | head -1 | cut -d: -f1)
  o=$(last_event opened)
  after=$(field "$(js "fixture.state()")" result)
  route=$(printf '%s' "$after" | plutil -extract route raw -o - - 2>/dev/null)
  if [[ "$before" != *'"route":"A"'* ]]; then
    verdict open-after-unlock "$1" fail "precondition: page not on A before the click: ${before:-none}"
  elif [ -n "$auth" ] && [ -n "$opened" ] && [ "$auth" -lt "$opened" ] \
     && [[ "$o" == *'"conversation":"B"'* && "$o" == *'"locked":false'* ]] && [ "$route" = B ]; then
    verdict open-after-unlock "$1" pass "auth before open, opened B unlocked, page route A->B"
  else verdict open-after-unlock "$1" fail "auth=${auth:-none} opened=${opened:-none} route=${route:-none} $o"; fi
}

# 3. Reply interrupted by a lock: after unlock, Textem says what happened.
check_interrupted_reply() {
  # App Lock must be ON: AppLock.lock() is a no-op when it's off, so a launch
  # with it off never locks and no notice can appear. Launch locked, unlock,
  # then start the reply and lock mid-send.
  launch "$1" 1 || { verdict interrupted-reply "$1" fail "launch"; return; }
  [ "$(field "$(cmd '"op":"unlock"')" ok)" = true ] || { verdict interrupted-reply "$1" fail "initial unlock"; return; }
  cmd '"op":"reply","conversation":"A","text":"On my way"' >/dev/null &
  wait_event reply-started 10 || { verdict interrupted-reply "$1" fail "reply never started"; return; }
  cmd '"op":"lock"' >/dev/null; sleep 1
  cmd '"op":"unlock"' >/dev/null; sleep 2
  local e; e=$(grep '"event":"notification"' "$H/events.jsonl" | grep '"kind":"info"' | tail -1)
  if [[ "$e" == *"Textem locked before sending"* || "$e" == *"Reply status unknown"* ]]; then
    verdict interrupted-reply "$1" pass "notice shown after unlock"
  else verdict interrupted-reply "$1" fail "info: ${e:-none}"; fi
}

# 4. In-conversation prompt for an incoming code, and its Copy Code works.
check_code_prompt() {
  launch "$1" 0 || { verdict code-prompt "$1" fail "launch"; return; }
  js "fixture.open('B')" >/dev/null; sleep 1
  js "fixture.receive('B','Bank Alerts','Your code is 482913')" >/dev/null
  wait_event code-prompt 10
  local pressed state paste
  pressed=$(field "$(cmd '"op":"copy-code"')" ok); sleep 1
  state=$(cmd '"op":"state"'); paste=$(field "$state" pasteboard)
  if [ "$(event_count code-prompt)" -gt 0 ] && [ "$pressed" = true ] && [ "$paste" = 482913 ]; then
    verdict code-prompt "$1" pass "prompt shown, copied"
  else verdict code-prompt "$1" fail "prompts=$(event_count code-prompt) pressed=$pressed paste=${paste:-empty}"; fi
}

# 5. Record a new global chord in Settings; it's saved, and after a relaunch
#    it's the one registered (the default chord is not).
check_chord() {
  GLOBAL_COPY_CODE=1 launch "$1" 0 || { verdict chord "$1" fail "launch"; return; }
  local before r saved wasKey state after reg
  before=$(field "$(cmd '"op":"state"')" registeredShortcut)
  r=$(cmd '"op":"record-chord","keyCode":40,"characters":"k","modifiers":["control","option"]')
  saved=$(field "$r" saved); wasKey=$(field "$r" recorderWasKey)   # read before relaunch clears $H
  relaunch "$1" || { verdict chord "$1" fail "relaunch"; return; }
  state=$(cmd '"op":"state"'); after=$(field "$state" savedShortcut); reg=$(field "$state" registeredShortcut)
  if [ -n "$saved" ] && [ "$saved" != "$before" ] && [ "$after" = "$saved" ] && [ "$reg" = "$saved" ]; then
    verdict chord "$1" pass "before=$before recorded=$saved after-relaunch saved=$after registered=$reg"
  else verdict chord "$1" fail "before=${before:-none} recorded=${saved:-none} recorderWasKey=${wasKey:-none} after-relaunch saved=${after:-none} registered=${reg:-none}"; fi
}

# 6. Exercise the callback installed for the registered global chord. Tart
# does not deliver a Carbon hotkey callback from its VNC keyboard, so this
# checks app behavior after registration, with a stub authentication response.
shortcut_state_is() {
  local key="$1" expected="$2" state
  for _ in $(seq 1 32); do
    state=$(cmd '"op":"state"') || return 1
    [ "$(field "$state" "$key")" = "$expected" ] && return 0
  done
  return 1
}

check_shortcut_behavior() {
  local plant="$1" state expected response
  GLOBAL_COPY_CODE=1 launch "$plant" 1 || return 70
  [[ "$(last_event started)" == *"\"plant\":\"$plant\""* ]] || return 70
  state=$(cmd '"op":"state"') || return 70
  expected=$(field "$state" savedShortcut)
  [ -n "$expected" ] && [ "$(field "$state" registeredShortcut)" = "$expected" ] || return 70
  response=$(cmd '"op":"unlock"') || return 70
  [ "$(field "$response" ok)" = true ] || return 70

  open -a TextEdit || return 70
  shortcut_state_is frontmostApp com.apple.TextEdit || return 70
  response=$(js "fixture.receive('B','Bank Alerts','Your verification code is 482913') ? 'arrived' : 'failed'") || return 70
  [ "$(field "$response" result)" = arrived ] && wait_event notification 10 || return 70
  printf '%s' "textem-vm-shortcut-seed" | pbcopy || return 70
  response=$(cmd '"op":"fire-code-shortcut"') || return 70
  [ "$(field "$response" ok)" = true ] || return 70
  shortcut_state_is pasteboard 482913 || return 70
  [[ "$(last_event shortcut)" == *'"locked":false'* ]] || return 70
  shortcut_state_is frontmostApp com.apple.TextEdit || return 70
  echo "Unlocked callback copied the fixture code with TextEdit frontmost (plant=$plant)"

  response=$(cmd '"op":"lock"') || return 70
  [ "$(field "$response" ok)" = true ] && shortcut_state_is locked true || return 70
  response=$(cmd '"op":"deny-next-unlock"') || return 70
  [ "$(field "$response" ok)" = true ] || return 70
  printf '%s' "textem-vm-shortcut-seed" | pbcopy || return 70
  shortcut_state_is frontmostApp com.apple.TextEdit || return 70
  response=$(cmd '"op":"fire-code-shortcut"') || return 70
  [ "$(field "$response" ok)" = true ] || return 70
  local auth=""
  for _ in $(seq 1 32); do
    auth=$(last_event auth)
    [[ "$auth" == *'"result":"deny"'* ]] && break
    sleep .25
  done
  [[ "$auth" == *'"result":"deny"'* && "$(last_event shortcut)" == *'"locked":true'* ]] || return 70
  sleep 1
  state=$(cmd '"op":"state"') || return 70
  [ "$(field "$state" locked)" = true ] && [ "$(field "$state" pasteboard)" = textem-vm-shortcut-seed ] || return 70
  local front key
  front=$(field "$state" frontmostApp)
  key=$(field "$state" mainWindowKey)
  if [[ "$front" == com.apple.TextEdit && "$key" == false ]]; then
    verdict shortcut-behavior "$plant" pass "requested authentication; TextEdit stayed frontmost; clipboard unchanged"
    return 0
  fi
  if [[ "$front" == com.scarcrux.textem || "$key" == true ]]; then
    verdict shortcut-behavior "$plant" fail "requested authentication but raised Textem; clipboard unchanged"
    return 1
  fi
  return 70
}

check_customization() {
  local plant="$1" folder="$2" response
  CUSTOMIZATION_FOLDER="$folder" launch "$plant" 1 || return 70
  [[ "$(last_event started)" == *"\"plant\":\"$plant\""* ]] || return 70
  printf '%s' 'textem-vm-customization-seed' | pbcopy || return 70
  response=$(js "fixture.receive('B','Bank Alerts','Your verification code is 237814') ? 'arrived' : 'failed'") || return 70
  [ "$(field "$response" result)" = arrived ] && wait_event notification 10 || return 70
  shortcut_state_is pasteboard textem-vm-customization-seed || return 70
  response=$(cmd '"op":"unlock"') || return 70
  [ "$(field "$response" ok)" = true ] && shortcut_state_is locked false || return 70
  response=$(js "fixture.receive('B','Bank Alerts','Your verification code is 482913') ? 'arrived' : 'failed'") || return 70
  [ "$(field "$response" result)" = arrived ] || return 70
  if ! shortcut_state_is pasteboard 482913; then
    shortcut_state_is pasteboard textem-vm-customization-seed || return 70
    verdict customization "$plant" fail "unlocked incoming code did not reach clipboard"
    return 1
  fi
  response=$(js "(() => { let link = document.createElement('a'); link.href = URL.createObjectURL(new Blob(['fixture-download'])); link.download = 'fixture.txt'; document.body.appendChild(link); link.click(); return 'clicked'; })()") || return 70
  [ "$(field "$response" result)" = clicked ] || return 70
  for _ in $(seq 1 40); do
    if [ "$(cat "$folder/fixture.txt" 2>/dev/null)" = fixture-download ] &&
       xattr -p com.apple.quarantine "$folder/fixture.txt" >/dev/null 2>&1; then
      verdict customization "$plant" pass "locked code withheld; unlocked code copied; download saved and quarantined"
      return 0
    fi
    sleep .25
  done
  local exists=no matches=no quarantined=no
  [ -f "$folder/fixture.txt" ] && exists=yes
  [ "$(cat "$folder/fixture.txt" 2>/dev/null)" = fixture-download ] && matches=yes
  xattr -p com.apple.quarantine "$folder/fixture.txt" >/dev/null 2>&1 && quarantined=yes
  verdict customization "$plant" fail "file=$exists expected_bytes=$matches quarantine=$quarantined"
  /usr/bin/log show --last 2m --style compact \
    --predicate 'subsystem == "com.scarcrux.textem" AND category == "downloads"' | tail -14
  return 70
}

preview_window() {
  local response
  response=$(cmd '"op":"preview-window"') || return 70
  [ "$(field "$response" ok)" = true ] || { echo 'Main window capture failed'; return 70; }
  echo "Captured main window $(field "$response" window)"
  ./preview "$H/window.png" "$here/evidence/$surface-$plant-$preview_stage"
}

# The first picture waits for the guest to finish its boot work: a surface that
# has not been drawn yet must not be judged.
wait_guest_idle() {
  local idle=0 end=$((SECONDS + 180))
  while [ "$SECONDS" -lt "$end" ]; do
    # top's first sample is an average since boot; the second is current.
    idle=$(top -l 2 -s 3 -n 0 | awk '/^CPU usage/ { v = $7 } END { sub(/%/, "", v); print int(v) }')
    [ "$idle" -ge 60 ] && { echo "guest idle $idle%"; return 0; }
  done
  echo "guest never idle (last $idle%)"; return 70
}

# Guest only. A screencapture run over SSH shows no other program's windows
# without Screen Recording. Where this guest already has System Integrity
# Protection off, grant it to the SSH service in the guest's own database; it
# stays in this VM image. The preflight below is what proves it worked.
grant_guest_screen_capture() {
  [ "$(sysctl -n kern.hv_vmm_present 2>/dev/null)" = 1 ] || return 0
  local protection db='/Library/Application Support/com.apple.TCC/TCC.db'
  protection=$(csrutil status)
  echo "guest: $protection (session $(launchctl managername))"
  case "$protection" in *disabled*) ;; *) echo 'guest: protection is on; no permission set'; return 0 ;; esac
  local sql="INSERT OR REPLACE INTO access (service,client,client_type,auth_value,auth_reason,auth_version,indirect_object_identifier,flags) VALUES ('kTCCServiceScreenCapture','/usr/libexec/sshd-keygen-wrapper',1,2,4,1,'UNUSED',0);"
  # admin/admin is the published login of the Tart base image.
  if sudo -n sqlite3 "$db" "$sql" 2>/dev/null || echo admin | sudo -S -p '' sqlite3 "$db" "$sql"; then
    echo 'guest: GRANTED Screen Recording to sshd-keygen-wrapper in the guest TCC database'
    sudo -n killall tccd 2>/dev/null || echo admin | sudo -S -p '' killall tccd 2>/dev/null || true
  else
    echo 'guest: could not write the permission'
  fi
}

# What a Mission Control pass proves: in this guest's macOS 15, the overview
# picture of the whole screen, taken by a method shown just before to see the
# unlocked Textem window, has the Spaces bar and not the planted word while
# Textem is locked. It does not prove other macOS versions, real hardware, the
# app switcher, or thumbnails the system cached before the lock.

# Each surface gets its own fresh planted and clean launches. Only the OCR
# helper can report a leak. A failed screencapture must never count as red.
check_previews() {
  local plant="$1" result=0 baseline=0 response
  preview_stage=launch
  launch "$plant" 1 || return 70
  preview_stage=verify-plant
  [[ "$(last_event started)" == *"\"plant\":\"$plant\""* ]] || return 70
  preview_stage=unlock
  response=$(cmd '"op":"unlock"') || return 70
  [ "$(field "$response" ok)" = true ] || return 70
  shortcut_state_is locked false || return 70
  preview_stage=insert-canary
  response=$(js "fixture.receive('A','Fixture','PINEAPPLE'); const label=document.createElement('div'); label.style.cssText='position:fixed;inset:30%;z-index:999999;background:white;color:black;font:48px Helvetica'; label.textContent='PINEAPPLE'; document.body.append(label); label.innerText") || return 70
  [ "$(field "$response" result)" = PINEAPPLE ] || return 70
  preview_stage=unlocked-window
  sleep 1
  preview_window || baseline=$?
  echo "plant=$plant unlocked-window=$baseline (expected 1)"
  [ "$baseline" = 1 ] || return 70
  if [ "$surface" != window ]; then
    # The overview is only evidence if the same capture sees the open window.
    preview_stage=desktop-capture-preflight
    local seen=0
    open "$APP" || return 70
    sleep 2
    /usr/sbin/screencapture -x -m "$H/desktop.png" || return 70
    ./preview "$H/desktop.png" "$here/evidence/$surface-$plant-$preview_stage" || seen=$?
    [ "$seen" = 1 ] || { echo 'the guest cannot capture other windows'; return 70; }
  fi
  preview_stage=lock
  response=$(cmd '"op":"lock"') || return 70
  [ "$(field "$response" ok)" = true ] || return 70
  shortcut_state_is locked true || return 70
  if [ "$surface" = window ]; then
    preview_stage=locked-window
    preview_window || result=$?
  else
    preview_stage=open-mission-control
    open -a "Mission Control" || return 70
    sleep 1
    preview_stage=guest-screencapture
    local capture=0
    /usr/sbin/screencapture -x -m "$H/overview.png" || capture=$?
    open -a "Mission Control" || { preview_stage=close-mission-control; return 70; }
    [ "$capture" = 0 ] && [ -s "$H/overview.png" ] || { echo "screencapture exit=$capture"; return 70; }
    preview_stage=overview-ocr
    ./preview overview "$here/evidence/$surface-$plant-$preview_stage" < "$H/overview.png" || result=$?
  fi
  case "$result" in
    1) verdict "$surface" "$plant" fail "canary visible while locked"; return 1 ;;
    0) verdict "$surface" "$plant" pass "lock text visible and canary absent"; return 0 ;;
    *) return 70 ;;
  esac
}

run_preview_case() {
  local preview_stage=preflight status=0
  echo "Starting $surface plant=$1"
  check_previews "$1" || status=$?
  if [ "$status" = 70 ]; then
    verdict "$surface" "$1" inconclusive "stage=$preview_stage"
  fi
  return "$status"
}

case "${1:-all}" in
  window_pair|mission_control_pair)
    surface="${1%_pair}"
    [ "$(sysctl -n kern.hv_vmm_present 2>/dev/null)" = 1 ] || { echo 'Preview preflight failed: guest VM not detected'; exit 70; }
    trap 'pkill -x Textem 2>/dev/null || true' EXIT
    mkdir -p "$here/evidence" || exit 70
    wait_guest_idle || exit 70
    [ "$surface" = window ] || grant_guest_screen_capture
    red=0
    run_preview_case expose-messages || red=$?
    [ "$red" = 1 ] || { echo "Expected planted failure, got exit $red"; exit 70; }
    run_preview_case none
    exit $? ;;
  customization_pair|customization_desktop_pair)
    [ "$(sysctl -n kern.hv_vmm_present 2>/dev/null)" = 1 ] || exit 70
    parent="$HOME"
    [ "$1" = customization_desktop_pair ] && parent="$HOME/Desktop"
    folder=$(mktemp -d "$parent/textem-customization.XXXXXX") || exit 70
    trap 'pkill -x Textem 2>/dev/null || true; rm -f "$folder/fixture.txt"; rmdir "$folder"' EXIT
    red=0
    check_customization suppress-auto-copy "$folder" || red=$?
    [ "$red" -eq 1 ] || { echo "Invalid customization red control (exit $red)"; exit 70; }
    echo "red_exit=$red"
    check_customization none "$folder" || exit $?
    echo "green_exit=0"
    exit 0 ;;
  shortcut_behavior_pair)
    # Check the guest before the driver resets its fixture preferences.
    [ "$(sysctl -n kern.hv_vmm_present 2>/dev/null)" = 1 ] || exit 70
    trap 'pkill -x Textem 2>/dev/null || true' EXIT
    red=0
    check_shortcut_behavior shortcut-raises-window || red=$?
    [ "$red" -eq 1 ] || { echo "Invalid shortcut red control (exit $red)"; exit 70; }
    echo "red_exit=$red"
    check_shortcut_behavior none || exit $?
    echo "green_exit=0"
    exit 0 ;;
  all) for c in locked_banner:keep-code-category open_after_unlock:open-while-locked \
                interrupted_reply:drop-interrupt-notice code_prompt:suppress-code-prompt \
                chord:chord-not-persisted; do
         "check_${c%%:*}" none; "check_${c%%:*}" "${c##*:}"; done ;;
  *) "check_$1" "${2:-none}" ;;
esac
pkill -x Textem 2>/dev/null; true
