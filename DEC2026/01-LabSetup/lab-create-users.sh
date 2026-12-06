#!/usr/bin/env bash
# Creates the 14 lab accounts with a first-login password change.
# Run with: sudo bash lab-create-users.sh
set -euo pipefail
[ "$EUID" -eq 0 ] || { echo "Run with sudo"; exit 1; }

INITIAL_PASS='Support@123#'

EMAILS=(
  aditya.e@driveittech.in
  anthony.r@driveittech.in
  leelaprasad.k@driveittech.in
  madhavaiah.b@driveittech.in
  pratap.r@driveittech.in
  rakesh.d@driveittech.in
  rudramsurya.g@driveittech.in
  shivatarun.b@driveittech.in
  purnachandra.s@driveittech.in
  pavansai.t@driveittech.in
  teja.p@driveittech.in
  vijayalakshmi.m@driveittech.in
  srivishnu.s@driveittech.in
  sairajesh.y@driveittech.in
)

# Keep two runs of this script from configuring the same account at once.
exec 9>/run/lab-create-users.lock
flock -x 9

today=$(( $(date +%s) / 86400 ))    # today as "days since 1970", the unit shadow uses

# Reads the shadow entry of user $1 into pw_hash and pw_expire
read_shadow() {
  local entry
  entry=$(getent -s files shadow "$1")
  IFS=: read -r _ pw_hash _ _ _ _ _ pw_expire _ <<< "$entry"
}

for e in "${EMAILS[@]}"; do
  u="${e%@*}"
  u="${u,,}"
  pending_comment="lab-create-users pending $e"

  if account_entry=$(getent -s files passwd "$u"); then
    IFS=: read -r _ _ _ _ account_comment _ _ <<< "$account_entry"
    if [[ "$account_comment" != "$pending_comment" ]]; then
      printf 'exists   %s (password left unchanged)\n' "$u"
      continue
    fi
    printf 'resuming %s\n' "$u"
  elif id "$u" &>/dev/null; then
    printf 'exists   %s (password left unchanged)\n' "$u"
    continue
  else
    # First try: create the account already expired (day 1 = 1970-01-02).
    useradd -m -s /bin/bash -c "$pending_comment" -e 1970-01-02 "$u"
  fi

  read_shadow "$u"
  expired_now=no
  if [[ $pw_expire =~ ^[0-9]+$ ]] && (( pw_expire <= today )); then
    expired_now=yes
  fi

  if [[ -z $pw_hash || $pw_hash == '!'* || $pw_hash == '*'* ]]; then
    # No password has been set yet, so setup is not done.
    # Make sure the account is blocked, whatever this server did with the date.
    if [[ $expired_now == no ]]; then
      chage -E 0 "$u"
    fi
    setup_needed=yes
  elif [[ $expired_now == yes ]]; then
    # A password exists but setup did not finish (account is still blocked).
    setup_needed=yes
  else
    # Password set and account enabled: only the final comment is missing.
    setup_needed=no
  fi

  if [[ $setup_needed == yes ]]; then
    if ! printf '%s:%s\n' "$u" "$INITIAL_PASS" | chpasswd ||
       ! chage -d 0 "$u" ||
       ! chage -E -1 "$u"; then
      printf 'setup failed for %s. Rerun the script to resume.\n' "$u" >&2
      exit 1
    fi
  fi

  usermod -c "$e" "$u"
  printf 'ready    %s\n' "$u"
done
