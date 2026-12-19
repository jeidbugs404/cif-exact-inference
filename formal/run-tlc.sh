#!/bin/bash
# Run TLC over the ReceiptFinality, DisputeBisection and AttesterBond configurations inside the standard
# sandbox (sandbox-tlc.sh: bwrap + seccomp + capped scope), and fail unless each
# prints "No error has been found". Tools are pinned inside sandbox-tlc.sh.
set -u; export LC_ALL=C
HERE=$(cd "$(dirname "$0")" && pwd)
rc=0
for name in ReceiptFinality ReceiptFinality-Safety ReceiptFinality-NoChallenge ReceiptFinality-T1 DisputeBisection-Safety DisputeBisection-Steps1 DisputeBisection-Steps8 DisputeBisection-Tight DisputeBisection-Live AttesterBond-Safety AttesterBond-Slash AttesterBond-Tight HubEquivocation-Safety; do
  out=$(/bin/bash "$HERE/sandbox-tlc.sh" "$HERE" "$name.cfg" 2>&1)
  if printf '%s' "$out" | /usr/bin/grep -q "$name rc=0" &&
     printf '%s' "$out" | /usr/bin/grep -q 'Model checking completed. No error has been found.'; then
    echo "$name PASS"
  else
    echo "$name FAIL"
    printf '%s\n' "$out" | /usr/bin/tail -6
    rc=1
  fi
done
exit $rc
