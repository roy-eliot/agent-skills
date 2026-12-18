#!/usr/bin/env bash
# Self-test for envq with stub ssh/kubectl/mysql (no real cluster). Run: bash scripts/envq.test.sh
set -uo pipefail
here=$(cd "$(dirname "$0")" && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
mkdir -p "$t/bin" "$t/cfg/meego-bug-triage"
export XDG_CONFIG_HOME=$t/cfg PATH="$t/bin:$PATH" HOME=$t
printf 'k.kubeconfig=%s/kc\nk.tenant_id=T1\nk.user_id=U1\ns.ssh=root@h\ns.tenant_id=T2\ns.user_id=U2\n' "$t" > "$t/cfg/meego-bug-triage/env"

# kubectl stub: exec runs the command after "--" locally; port-forward prints a port and sleeps.
cat > "$t/bin/kubectl" <<'EOF'
#!/usr/bin/env bash
case " $* " in
  *" port-forward "*) echo "Forwarding from 127.0.0.1:4242 -> 1"; exec sleep 30 ;;
  *" exec "*) while [ "$1" != -- ]; do shift; done; shift; MYSQL_ROOT_PASSWORD=rootpw exec "$@" ;;
esac
EOF
# mysql stub: shows its args, the password source and stdin.
cat > "$t/bin/mysql" <<'EOF'
#!/usr/bin/env bash
echo "args:$*|pwd:${MYSQL_PWD:-}|kc:${KUBECONFIG:-}"; cat
EOF
# curl stub: echoes method/url/headers/body, writes a status line to the -D file.
cat > "$t/bin/curl" <<'EOF'
#!/usr/bin/env bash
out=""; while [ $# -gt 0 ]; do case $1 in -D) printf 'HTTP/1.1 %s X\r\n' "${STUB_CODE:-200}" > "$2"; shift 2 ;;
  --data-binary) out="$out body=$(cat)"; shift 2 ;; *) out="$out $1"; shift ;; esac; done; echo "$out"
EOF
# ssh stub: -O check fails unless STUB_MASTER; reports how auth was provided; runs the script locally.
cat > "$t/bin/ssh" <<'EOF'
#!/usr/bin/env bash
for a in "$@"; do [ "$a" = -O ] && { [ -n "${STUB_MASTER:-}" ]; exit; }; done
case " $* " in *BatchMode=yes*) [ -n "${STUB_MASTER:-}" ] || { echo "Permission denied" >&2; exit 255; } ;; esac
[ -n "${SSH_ASKPASS:-}" ] && echo "askpass gave: $("$SSH_ASKPASS" "pw?")" >&2
bash -s
EOF
chmod +x "$t/bin"/*
command -v sshpass >/dev/null && echo "note: real sshpass on PATH, askpass path not exercised" >&2

pass=0 fail=0
check() { if printf '%s' "$2" | grep -qF -- "$3"; then pass=$((pass+1)); else fail=$((fail+1)); echo "FAIL $1: want [$3] in:"; printf '%s\n' "$2"; fi; }
E=$here/envq

out=$("$E" k sql hibot -t <<< "select 'a b', \"q\";" 2>&1)
check sql-args "$out" "utf8mb4 hibot -t|pwd:rootpw|kc:$t/kc"
check sql-stdin "$out" "select 'a b', \"q\";"
out=$("$E" k api gateway POST '/?Action=ListTasks' '{"x":"it'"'"'s"}' 2>&1)
check api-version "$out" "http://127.0.0.1:4242/?Action=ListTasks&Version=2026-08-13"
check api-headers "$out" "X-Top-Tenant-Id: T1 -H X-Top-User-Id: U1"
check api-body "$out" "body={\"x\":\"it's\"}"
check api-status "$out" "HTTP/1.1 200 X"
out=$(USER_ID=U9 STUB_CODE=404 "$E" k api bff GET '/api/v1/x?a=1&b=2' 2>&1); rc=$?
check api-user-override "$out" "X-Top-User-Id: U9"
check api-no-version-for-bff "$out" "http://127.0.0.1:4242/api/v1/x?a=1&b=2 "
check api-http-error-exit "rc=$rc" "rc=22"
out=$("$E" k sh <<< 'echo "ns=$NS"; read -r x || echo stdin-closed' 2>&1)
check sh-ns "$out" "ns=vke-system"
check sh-stdin-closed "$out" "stdin-closed"
out=$(ENVQ_PRINT=1 "$E" s sql hibot <<< "select 1" 2>&1)
check print-only "$out" "__envq </dev/null"
out=$("$E" s sh <<< 'echo hi' 2>&1); rc=$?
check ssh-no-password "$out rc=$rc" "ask the user for the password"
out=$(SSHPASS=s3cr3t "$E" s sh <<< 'echo hi' 2>&1)
check ssh-askpass "$out" "askpass gave: s3cr3t"
check ssh-ran "$out" "hi"
out=$(STUB_MASTER=1 "$E" s sh <<< 'echo reused' 2>&1)
check ssh-reuse-master "$out" "reused"
out=$("$E" nope sql x </dev/null 2>&1)
check unknown-env "$out" "no nope.ssh or nope.kubeconfig"

echo "envq: $pass passed, $fail failed"
[ "$fail" = 0 ]
