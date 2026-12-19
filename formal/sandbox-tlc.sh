#!/bin/bash
# Run TLC on a copy of the module inside the standard sandbox: bwrap with the
# required masks and seccomp blob, inside a capped systemd scope. The work dir
# (module + configs) is read-only inside; TLC output lands in a fresh scratch dir.
#   usage: sandbox-tlc.sh <workdir> [<cfg-name> ...]
set -u; export LC_ALL=C
HERE=$(cd "$(dirname "$0")" && pwd)
T=${FORMAL_TOOLS:-$HERE/tools}
SECCOMP=${SECCOMP_BLOB:-$HERE/seccomp-standard-x86_64.bpf}
JRE_TGZ_SHA=18f44fab9065217f3ba61d0eef8a7b5f3c3713aa7293001b0d4ac10ede3850f0
TLA_JAR_SHA=936a262061c914694dfd669a543be24573c45d5aa0ff20a8b96b23d01e050e88
SECCOMP_SHA=c034a8a3d2c7e402b4044e978471573124825481bf9ba47da94d9a802e60323c
sha_of() { /usr/bin/sha256sum "$1" | /usr/bin/awk '{print $1}'; }
for pin in "$T/jre21.tar.gz:$JRE_TGZ_SHA" "$T/tla2tools.jar:$TLA_JAR_SHA" "$SECCOMP:$SECCOMP_SHA"; do
  f=${pin%%:*}; want=${pin##*:}
  [ "$(sha_of "$f")" = "$want" ] || { echo "PIN MISMATCH $f" >&2; exit 2; }
done
WORK=$(cd "${1:?usage: sandbox-tlc.sh <workdir> [cfg ...]}" && pwd)
shift
CFGS=("$@")
[ ${#CFGS[@]} -gt 0 ] || CFGS=("ReceiptFinality.cfg" "ReceiptFinality-Safety.cfg" "ReceiptFinality-NoChallenge.cfg" "ReceiptFinality-T1.cfg" "DisputeBisection-Safety.cfg" "DisputeBisection-Steps1.cfg" "DisputeBisection-Steps8.cfg" "DisputeBisection-Tight.cfg" "DisputeBisection-Live.cfg")
SCRATCH=$(/usr/bin/mktemp -d /tmp/tlcsandbox.XXXXXX)
cleanup() { /usr/bin/find "$SCRATCH" -type d -exec /usr/bin/chmod u+w {} + 2>/dev/null; /usr/bin/rm -rf -- "$SCRATCH"; }
trap cleanup EXIT
/usr/bin/mkdir -p "$SCRATCH/work" "$SCRATCH/out" "$SCRATCH/tools"
/usr/bin/cp "$T/jre21.tar.gz" "$SCRATCH/tools/jre21.tar.gz"
/usr/bin/cp "$T/tla2tools.jar" "$SCRATCH/tools/tla2tools.jar"
[ "$(sha_of "$SCRATCH/tools/jre21.tar.gz")" = "$JRE_TGZ_SHA" ] || { echo "PIN MISMATCH copy jre21.tar.gz" >&2; exit 2; }
[ "$(sha_of "$SCRATCH/tools/tla2tools.jar")" = "$TLA_JAR_SHA" ] || { echo "PIN MISMATCH copy tla2tools.jar" >&2; exit 2; }
for m in "$WORK"/*.tla; do /usr/bin/cp "$m" "$SCRATCH/work/"; done
for c in "${CFGS[@]}"; do /usr/bin/cp "$WORK/$c" "$SCRATCH/work/"; done
/usr/bin/chmod -R a-w "$SCRATCH/work"
INNER='set -u; export PATH=/usr/bin:/bin HOME=/tmp LC_ALL=C
mkdir -p /tmp/jre /tmp/t /tmp/tools
/usr/bin/tar -xzf /tmp/tools/jre21.tar.gz -C /tmp/jre --strip-components=1 || exit 3
for c in /tmp/work/*.cfg; do
  n=$(basename "$c" .cfg)
  m=${n%%-*}
  (cd /tmp/t && /tmp/jre/bin/java -Xmx512m -XX:+UseSerialGC -cp /tmp/tools/tla2tools.jar tlc2.TLC -metadir "/tmp/t/states-$n" -config "$c" "/tmp/work/$m.tla") > "/tmp/out/$n.log" 2>&1
  echo "$n rc=$?" >> /tmp/out/rcs
done'
/usr/bin/systemd-run --user --scope -q -p MemoryMax=1200M -p MemoryHigh=1000M -p RuntimeMaxSec=900 -- \
  /usr/bin/bwrap --unshare-all --unshare-user --disable-userns \
    --ro-bind / / --tmpfs /run --tmpfs /tmp --tmpfs /var/tmp --tmpfs /var/crash --tmpfs "$HOME" \
    --unshare-ipc --unshare-pid --proc /proc --dev /dev --die-with-parent --new-session --clearenv \
    --setenv PATH /usr/bin:/bin --setenv HOME /tmp \
    --ro-bind "$SCRATCH/tools/jre21.tar.gz" /tmp/tools/jre21.tar.gz \
    --ro-bind "$SCRATCH/tools/tla2tools.jar" /tmp/tools/tla2tools.jar \
    --ro-bind "$SCRATCH/work" /tmp/work \
    --bind "$SCRATCH/out" /tmp/out \
    --seccomp 3 3<"$SECCOMP" \
    -- /bin/bash -c "$INNER"
rc=$?
/usr/bin/cat "$SCRATCH/out/rcs" 2>/dev/null
for f in "$SCRATCH"/out/*.log; do [ -e "$f" ] && /usr/bin/cat "$f"; done
exit $rc
