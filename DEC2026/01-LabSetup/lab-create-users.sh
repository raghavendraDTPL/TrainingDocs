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
    # Create the account already expired. Day 1 in shadow is 1970-01-02.
    useradd -m -s /bin/bash -c "$pending_comment" -e 1970-01-02 "$u"
  fi

  shadow_entry=$(getent -s files shadow "$u")
  IFS=: read -r _ _ _ _ _ _ _ account_expiration _ <<< "$shadow_entry"

  case "$account_expiration" in
    1)
      if ! printf '%s:%s\n' "$u" "$INITIAL_PASS" | chpasswd ||
         ! chage -d 0 "$u" ||
         ! chage -E -1 "$u"; then
        printf 'setup failed for %s. Rerun the script to resume.\n' "$u" >&2
        exit 1
      fi
      ;;
    '')
      # A previous run enabled the account before saving the final comment.
      # The user may have changed their password already.
      ;;
    *)
      printf 'unexpected account expiration for %s. Check it before retrying.\n' "$u" >&2
      exit 1
      ;;
  esac

  usermod -c "$e" "$u"
  printf 'ready    %s\n' "$u"
done
