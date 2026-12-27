#!/bin/bash
# Host side of the Textem VM live checks. Boots ONLY the textem-sequoia-qa
# clone, headless (nothing appears on the owner's screen), copies in the DEBUG
# Textem.app, the fixture and guest-checks.sh, runs them, prints the verdicts,
# and always stops the VM. Run only inside a VM window from @commandem-coord.
#
#   Experiments/VMChecks/run-in-vm.sh [guest-checks args...]     # default: all
#   Experiments/VMChecks/run-in-vm.sh --probe                    # TCC/SIP probe only
#
# Build the debug bundle first (through a build slot): make bundle CONFIG=debug
set -uo pipefail
VM=textem-sequoia-qa
here="$(cd "$(dirname "$0")" && pwd)"; repo="$(cd "$here/../.." && pwd)"
work="$(mktemp -d "${TMPDIR:-/tmp}/textem-vm.XXXXXX")" || { echo "textem-vm FAILED: no work folder" >&2; exit 70; }
askpass="$work/askpass"; printf '#!/bin/sh\necho admin\n' > "$askpass"; chmod 700 "$askpass"
bounded() { local s="$1"; shift; perl -e '$SIG{ALRM}=sub{kill "TERM",-$$;exit 124}; alarm shift; setpgrp(0,0); exec @ARGV or exit 127' "$s" "$@"; }
fail() { echo "textem-vm FAILED at $1: $2" >&2; exit 70; }

running=$(tart list | awk '$NF=="running"' | wc -l | tr -d ' ')
[ "$running" -lt 2 ] || fail preflight "$running VMs already running (limit 2 on this Mac)"
tart list | awk -v vm="$VM" '$2==vm && $NF=="running"' | grep -q . && fail preflight "$VM is already running"
[ -d "$repo/Textem.app" ] || fail preflight "no Textem.app; run 'make bundle CONFIG=debug' through a build slot first"
strings "$repo/Textem.app/Contents/MacOS/Textem" | grep TEXTEM_VM_HARNESS >/dev/null || fail preflight "Textem.app is not a DEBUG build"

tart run --no-graphics "$VM" > "$work/tart.log" 2>&1 & vmpid=$!
stop_vm() { bounded 90 tart stop "$VM" >/dev/null 2>&1 || kill "$vmpid" 2>/dev/null; }
trap stop_vm EXIT

ip=""; for _ in $(seq 1 90); do ip=$(tart ip "$VM" 2>/dev/null) && [ -n "$ip" ] && break; sleep 2; done
[ -n "$ip" ] || fail boot "no IP after 180 s"
SSH=(ssh -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=5)
export SSH_ASKPASS="$askpass" SSH_ASKPASS_REQUIRE=force DISPLAY=none
for _ in $(seq 1 60); do bounded 10 "${SSH[@]}" "admin@$ip" true </dev/null && break; sleep 3; done
bounded 10 "${SSH[@]}" "admin@$ip" true </dev/null || fail ssh "guest never accepted ssh"

if [ "${1:-}" = --probe ]; then
  bounded 120 "${SSH[@]}" "admin@$ip" 'csrutil status; sw_vers -productVersion; who; ls /usr/bin/python3 >/dev/null 2>&1 && echo python3-present; ls "/Library/Developer/CommandLineTools" >/dev/null 2>&1 && echo clt-present || echo clt-absent; sqlite3 "/Library/Application Support/com.apple.TCC/TCC.db" "select service,client,auth_value from access" 2>&1 | head -20' </dev/null
  exit $?
fi

dest=textem-vm-checks
if [[ "${1:-}" = previews_pair || "${1:-}" = window_pair || "${1:-}" = mission_control_pair ]]; then
  xcrun clang -arch arm64 -mmacosx-version-min=14.0 -fobjc-arc -framework Cocoa -framework Vision \
    "$here/preview.m" -o "$work/preview" || fail build preview
fi
bounded 60 "${SSH[@]}" "admin@$ip" "rm -rf ~/$dest && mkdir -p ~/$dest" </dev/null || fail copy mkdir
tar -C "$repo" -czf "$work/payload.tgz" Textem.app Experiments/VMChecks/fixture.html Experiments/VMChecks/guest-checks.sh
bounded 300 scp -q -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR "$work/payload.tgz" "admin@$ip:$dest/" </dev/null || fail copy scp
if [ -x "$work/preview" ]; then
  bounded 60 scp -q -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR "$work/preview" "admin@$ip:$dest/" </dev/null || fail copy preview
fi
bounded 120 "${SSH[@]}" "admin@$ip" "cd ~/$dest && tar -xzf payload.tgz && mv Experiments/VMChecks/* . && xattr -dr com.apple.quarantine Textem.app" </dev/null || fail copy extract
run_guest() {
  local log="$1"
  shift
  bounded 1500 "${SSH[@]}" "admin@$ip" "cd ~/$dest && ./guest-checks.sh $*" </dev/null 2>&1 | tee "$log"
  local statuses=("${PIPESTATUS[@]}")
  echo "guest SSH exit=${statuses[0]} tee exit=${statuses[1]}"
  [ "${statuses[1]}" = 0 ] || fail log "$log"
  echo "verdicts saved: $log"
  # Pictures and the words read from them, whatever the verdict was.
  if [[ "$*" == *_pair ]] && [ -n "${logs:-}" ]; then
    bounded 120 scp -q -r -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
      "admin@$ip:$dest/evidence" "$logs/" </dev/null || echo "no evidence copied from the guest"
  fi
  return "${statuses[0]}"
}

# Finish and close the window log before opening Mission Control. Tart's
# experimental VNC server crashed on the first overview request (SSH 255).
case "${1:-}" in
  previews_pair|window_pair|mission_control_pair)
    logs=$(mktemp -d "$repo/.build.nosync/previews.XXXXXX") || fail log mkdir
    echo "Preview logs: $logs"
    if [ "$1" != mission_control_pair ]; then
      run_guest "$logs/window.txt" window_pair || exit $?
      grep -q '^CHECK window plant=expose-messages RESULT=fail ' "$logs/window.txt" || exit 70
      grep -q '^CHECK window plant=none RESULT=pass ' "$logs/window.txt" || exit 70
    fi
    [ "$1" != window_pair ] || exit 0
    run_guest "$logs/mission-control.txt" mission_control_pair ;;
  *) run_guest "$work/verdicts.txt" "$@" ;;
esac
