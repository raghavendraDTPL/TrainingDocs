# lab-create-users.sh: the logic behind each line

This note explains the final version of the script, the one that **adjusts itself** to the server's timezone and `shadow` version. Run it with `sudo bash lab-create-users.sh`.

## What the script does, in one paragraph

`EMAILS` holds 14 email addresses. For each one, the script takes the part before the `@` as the Linux username. If that account does not exist, it creates it **already blocked**, sets the shared first password, marks the password as "must change at next login", and only then opens the account. If a run stops halfway, the next run **resumes** that account. It never touches an account that was not left half-finished by this script.

## 1. Start of the script

```bash
#!/usr/bin/env bash
```
Tells Linux to run the file with Bash. `env bash` finds Bash wherever it is installed.

```bash
set -euo pipefail
```
Three safety switches in one line.

| Switch | What it does | Example in this script |
|---|---|---|
| `-e` | Stops the script when a command fails. Commands used as an `if` test are exempt. | If `useradd` fails, the script stops. |
| `-u` | Treats an unset variable as an error. | A typo such as `$INITIAL_PAS` stops the script instead of using an empty password. |
| `-o pipefail` | A pipeline (`a \| b`) fails if **either** side fails. | If `chpasswd` fails in `printf ... \| chpasswd`, the failure is noticed. |

In Bash, **exit status 0 means success** and anything else means failure. `if`, `||` and `set -e` all read these statuses.

```bash
[ "$EUID" -eq 0 ] || { echo "Run with sudo"; exit 1; }
```
- `$EUID` is the user ID the script runs as. Root is `0`.
- `-eq` means "numerically equal".
- `||` means "run the right side only if the left side failed".
- `{ ...; }` groups two commands. `exit 1` stops the script with a failure status.

If you forgot `sudo`, the script prints `Run with sudo` and stops before changing anything.

## 2. The settings you edit

```bash
INITIAL_PASS='Support@123#'
```
The first password for everyone. **Single quotes** matter: they stop Bash from treating `#` as the start of a comment or `@` and `!` as special.

```bash
EMAILS=( aditya.e@driveittech.in ... )
```
A Bash **array**: a list of 14 values. Add or remove emails here and nothing else needs to change.

## 3. The lock

```bash
exec 9>/run/lab-create-users.lock
flock -x 9
```
- `exec 9>file` opens the file and keeps it open as "file number 9" for the whole script.
- `flock -x 9` takes an exclusive lock on it.

If someone starts a second copy of the script, it **waits** until the first finishes. This stops two runs from setting up the same account at the same time. The lock is released when the script ends. `/run` is writable by root and cleared at reboot.

## 4. Today's date in the unit Linux uses

```bash
today=$(( $(date +%s) / 86400 ))
```
- `date +%s` gives seconds since 1 January 1970.
- Dividing by 86400 (seconds in a day) gives **days since 1970**.

The `shadow` file stores dates as "days since 1970", so the script needs today in the same unit to compare.

## 5. The helper that reads the password record

```bash
read_shadow() {
  local entry
  entry=$(getent -s files shadow "$1")
  IFS=: read -r _ pw_hash _ _ _ _ _ pw_expire _ <<< "$entry"
}
```
A function. `$1` is the username it is given.

- `getent -s files shadow "$1"` prints the user's line from the local password-aging file. `-s files` means "local files only".
- `IFS=:` tells `read` to split the line at colons.
- The line has 9 fields. The script keeps two and skips the rest with `_`:

| Field | Name | Used? |
|---|---|---|
| 1 | username | skipped |
| 2 | password hash | saved as `pw_hash` |
| 3 to 7 | last change, min, max, warn, inactive | skipped |
| 8 | **account expiry** (days since 1970) | saved as `pw_expire` |
| 9 | reserved | skipped |

- `<<< "$entry"` feeds the text into `read`. `-r` keeps backslashes as they are.
- `pw_hash` and `pw_expire` are deliberately **not** `local`, so the loop can read them after the function returns.

A hash that starts with `!` or `*`, or is empty, means **no usable password yet**. An empty `pw_expire` means **the account never expires**.

## 6. The loop: one email at a time

```bash
for e in "${EMAILS[@]}"; do
  u="${e%@*}"
  u="${u,,}"
  pending_comment="lab-create-users pending $e"
```

| Code | Meaning | Example |
|---|---|---|
| `"${EMAILS[@]}"` | Every array item, each kept as one value | one email per pass |
| `${e%@*}` | Remove the shortest ending that matches `@*` (the `@` and what follows) | `pratap.r@driveittech.in` becomes `pratap.r` |
| `${u,,}` | Convert to lowercase | `Aditya.E` would become `aditya.e` |
| `pending_comment` | A marker text stored in the account's comment field | `lab-create-users pending pratap.r@driveittech.in` |

Linux usernames cannot have capital letters, so the lowercase step protects you. The list above is already lowercase.

The **pending marker** is how the script recognises an account that **it** created and has not finished.

## 7. Decide: new, existing, or resuming

```bash
if account_entry=$(getent -s files passwd "$u"); then
```
Looks for the user in the local account file. The `if` uses the exit status: found means the block runs. Because it is a test, `set -e` does not stop the script when the user is not found.

```bash
  IFS=: read -r _ _ _ _ account_comment _ _ <<< "$account_entry"
```
The account line has 7 fields. The fifth one is the **comment** (stored as `account_comment`).

```bash
  if [[ "$account_comment" != "$pending_comment" ]]; then
    printf 'exists   %s (password left unchanged)\n' "$u"
    continue
  fi
  printf 'resuming %s\n' "$u"
```
- If the comment is **not** our marker, the account is someone's real account (or finished). The script prints `exists` and `continue` jumps to the next email. Nothing is changed.
- If the comment **is** our marker, the account is half-finished from an earlier run. The script prints `resuming` and carries on below.

```bash
elif id "$u" &>/dev/null; then
  printf 'exists   %s (password left unchanged)\n' "$u"
  continue
```
The user is not in the local file, but the system can find them somewhere else (a company directory, for example). Never create a local twin of that account. `&>/dev/null` throws away all output, because only the yes or no matters.

```bash
else
  useradd -m -s /bin/bash -c "$pending_comment" -e 1970-01-02 "$u"
fi
```
The user does not exist anywhere, so create it.

| Option | Meaning |
|---|---|
| `-m` | Create the home folder |
| `-s /bin/bash` | Login shell is Bash |
| `-c "$pending_comment"` | Store the pending marker as the comment |
| `-e 1970-01-02` | Account expiry in the past, so the account is **blocked from the start** |

A new account created this way has a locked password (`!`) and an expired date, so nobody can log in during setup.

## 8. Work out what still needs doing

```bash
read_shadow "$u"
expired_now=no
if [[ $pw_expire =~ ^[0-9]+$ ]] && (( pw_expire <= today )); then
  expired_now=yes
fi
```
- `=~ ^[0-9]+$` checks that `pw_expire` is a whole number (not empty).
- `(( pw_expire <= today ))` checks that the date is **today or earlier**.

So `expired_now=yes` means "the account is blocked". The script accepts **any** past day (0, 1, or anything else). That is why it adjusts to different servers: it no longer expects exactly `1`.

```bash
if [[ -z $pw_hash || $pw_hash == '!'* || $pw_hash == '*'* ]]; then
  if [[ $expired_now == no ]]; then
    chage -E 0 "$u"
  fi
  setup_needed=yes
elif [[ $expired_now == yes ]]; then
  setup_needed=yes
else
  setup_needed=no
fi
```

| Situation | What the script concludes |
|---|---|
| No password yet (hash empty, or starts with `!` or `*`) | Setup has not started. If the account is not blocked (the date was stored oddly), `chage -E 0` blocks it now. Setup is needed. |
| Password exists but account is still blocked | An earlier run stopped partway. Setup is needed. |
| Password exists and account is not blocked | Setup finished earlier. Only the final comment is missing. No setup needed. |

The third row is the important one: the user may already have logged in and **changed their password**, so the script must not reset it.

## 9. The setup itself

```bash
if [[ $setup_needed == yes ]]; then
  if ! printf '%s:%s\n' "$u" "$INITIAL_PASS" | chpasswd ||
     ! chage -d 0 "$u" ||
     ! chage -E -1 "$u"; then
    printf 'setup failed for %s. Rerun the script to resume.\n' "$u" >&2
    exit 1
  fi
fi
```
Three steps, **in this order on purpose**:

| Step | What it does | Why this order |
|---|---|---|
| `printf '%s:%s\n' "$u" "$INITIAL_PASS" \| chpasswd` | Sends `username:password` to `chpasswd`, which sets the password. The pipe keeps the password off the screen. | First, so the account has a password. |
| `chage -d 0 "$u"` | Sets "last password change" to day 0, which means **password must be changed at next login**. | After `chpasswd`, because `chpasswd` would reset this date to today. |
| `chage -E -1 "$u"` | Removes the expiry, so the account is **open**. | Last, so nobody can log in before the first two steps are done. |

- `!` in front of each command means "if this **fails**".
- `||` chains them: if **any** one fails, the message is printed and the script stops.
- `>&2` sends the message to the error stream.
- A failed account keeps its pending marker, so the next run says `resuming` and tries again.

## 10. Finish the account

```bash
usermod -c "$e" "$u"
printf 'ready    %s\n' "$u"
done
```
`usermod -c` replaces the pending marker with the person's email address. From this point the account looks like any normal account, and future runs print `exists` for it. `done` ends the loop.

## 11. What each output word means

| Output | Meaning |
|---|---|
| `ready  pratap.r` | Created and set up on this run |
| `exists  pratap.r (password left unchanged)` | Already there and not left unfinished by this script; untouched |
| `resuming  pratap.r` | An earlier run stopped; finishing it now |
| `setup failed for pratap.r` | A password step failed; fix the cause and rerun |

## 12. Check the result

```bash
sudo chage -l pratap.r
getent passwd | grep driveittech
```
For a new account, `chage -l` should show **Last password change: password must be changed** and **Account expires: never**. Run the script a second time: every line should say `exists`.

## 13. What the first login looks like

The user runs `ssh pratap.r@<server-ip>`, types `Support@123#`, and is told the password has expired. They enter the old password once more, then a new one twice. The new password cannot be the same as the old one and must meet the server's password rules.

## 14. Safety notes

- The password is **readable in the script**. Delete the script after use: `shred -u lab-create-users.sh`.
- All 14 accounts share one password **until each person logs in and changes it**. Until then anyone who knows it can use any of them. Keep port 22 limited to your own network (`sudo ufw allow from <your-subnet> to any port 22`).
- Password login must be enabled in SSH for this step. Check with `sudo sshd -T | grep -i passwordauthentication`.
- Accounts made by an older version of the script have no pending marker. This script skips them. If one was left incomplete, set its password by hand and force the change:
  ```bash
  sudo passwd aditya.e
  sudo chage -d 0 aditya.e
  ```
