#!/usr/bin/env bash
# Usage: run.sh today | YYYY-MM-DD
# Runs every test binary twice. For a date, the system clock is set to noon
# UTC of that day first and put back before this script ends (a job that ends
# with the clock still moved never reports its result).
set -u

AT="$1"
OUT=/tmp/out
mkdir -p "$OUT"

real0=$(date +%s)
up0=$(cut -d' ' -f1 /proc/uptime)
moved=0

restore() {
  if [ "$moved" = 1 ]; then
    up1=$(cut -d' ' -f1 /proc/uptime)
    # date -s does not change the boot-time clock, so the real time is
    # the real time at the start plus the uptime that has passed.
    sudo date -u -s "@$(awk -v r="$real0" -v a="$up0" -v b="$up1" 'BEGIN { printf "%d", r + (b - a) }')" > /dev/null
    sudo systemctl start chrony 2> /dev/null
    sudo timedatectl set-ntp true 2> /dev/null
    moved=0
  fi
}
trap restore EXIT

echo "clock before: $(date -u +%FT%TZ)" | tee "$OUT/clock.txt"
if [ "$AT" != today ]; then
  sudo timedatectl set-ntp false
  sudo systemctl stop systemd-timesyncd chrony 2> /dev/null
  sudo date -u -s "$AT 12:00:00" > /dev/null
  moved=1
fi
echo "clock during the tests: $(date -u +%FT%TZ) | $(/tmp/bin/probe)" | tee -a "$OUT/clock.txt"

for pass in 1 2; do
  mkdir -p "$OUT/pass$pass"
  while IFS=$'\t' read -r i pkg dir; do
    (cd "$dir" && timeout 400 "/tmp/bin/$i.test" -test.v -test.count=1 -test.timeout=360s) \
      > "$OUT/pass$pass/$i.txt" 2>&1 < /dev/null
    printf '%s\t%s\n' "$?" "$pkg" >> "$OUT/pass$pass/exit-codes.tsv"
  done < /tmp/bin/list.tsv
  echo "clock after pass $pass: $(date -u +%FT%TZ)" | tee -a "$OUT/clock.txt"
done

restore
echo "clock put back: $(date -u +%FT%TZ)" | tee -a "$OUT/clock.txt"

# Summary: count tests and subtests by their result lines, list what failed.
{
  echo "certificates: $(tr '\n' ' ' < "$OUT/certificates.txt" 2> /dev/null)"
  for pass in 1 2; do
    p=$(cat "$OUT/pass$pass"/[0-9]*.txt | grep -cE '^\s*--- PASS: ')
    f=$(cat "$OUT/pass$pass"/[0-9]*.txt | grep -cE '^\s*--- FAIL: ')
    s=$(cat "$OUT/pass$pass"/[0-9]*.txt | grep -cE '^\s*--- SKIP: ')
    x=$(awk -F'\t' '$1 != 0' "$OUT/pass$pass/exit-codes.tsv" | wc -l)
    echo "RESULT at=$AT pass=$pass: $p pass, $f fail, $s skip, test binaries with a non-zero exit: $x of $(wc -l < /tmp/bin/list.tsv)"
    while IFS=$'\t' read -r i pkg dir; do
      grep -E '^\s*--- FAIL: ' "$OUT/pass$pass/$i.txt" | sed -E "s|^\s*--- FAIL: (\S+).*|  FAIL ${pkg#helm.sh/helm/v4/} \1|"
    done < /tmp/bin/list.tsv | sort
    awk -F'\t' '$1 != 0 { print "  exit " $1 " " $2 }' "$OUT/pass$pass/exit-codes.tsv"
    if [ "$f" != 0 ] || [ "$x" != 0 ]; then touch "$OUT/failed"; fi
  done
  echo "error lines that name a certificate (pass 1, first 12):"
  cat "$OUT/pass1"/[0-9]*.txt | grep -E 'x509: ' | sed -E 's/127\.0\.0\.1:[0-9]+/127.0.0.1:PORT/g' | sort | uniq -c | sort -rn | head -12
} | tee "$OUT/summary.txt"

{
  echo '```'
  cat "$OUT/summary.txt"
  echo '```'
} >> "${GITHUB_STEP_SUMMARY:-/dev/null}"

if [ -e "$OUT/failed" ]; then exit 1; fi
