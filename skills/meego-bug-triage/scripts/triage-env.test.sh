#!/usr/bin/env bash
# Self-test for triage-env. Runs on a temp copy of the skill; never touches the real config.
# usage: bash scripts/triage-env.test.sh
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
T=$(mktemp -d)
trap 'rm -rf "$T"' EXIT
mkdir -p "$T/skill/scripts" "$T/skill/references" "$T/bin"
cp "$here/triage-env" "$T/skill/scripts/"
printf '# shared\nqa.web_url=http://a:1\nqa.tenant_id=t1\n' > "$T/skill/references/env.defaults"
export XDG_CONFIG_HOME=$T/cfg
E=$T/skill/scripts/triage-env
fails=0
check() { # check <name> <expected> <actual>
  if [ "$2" = "$3" ]; then echo "ok   $1"; else echo "FAIL $1: want [$2] got [$3]"; fails=$((fails + 1)); fi
}

check "get default" "http://a:1" "$($E get qa.web_url)"
$E set qa.web_url 'http://b:2/x?a=1&b=\n' >/dev/null
check "personal override wins" 'http://b:2/x?a=1&b=\n' "$($E get qa.web_url)"
check "list marks local" "1" "$($E list qa | grep -c '^qa.web_url .*\[local\]$')"
check "shared file untouched" "qa.web_url=http://a:1" "$(grep '^qa.web_url' "$T/skill/references/env.defaults")"
$E unset qa.web_url >/dev/null
check "unset falls back" "http://a:1" "$($E get qa.web_url)"
$E set --shared qa.tenant_id t2 >/dev/null
check "shared set replaces in place" "# shared|qa.web_url=http://a:1|qa.tenant_id=t2" "$(paste -sd'|' "$T/skill/references/env.defaults")"
$E set --shared iam-dev.user_id u9 >/dev/null
check "shared set appends new key" "u9" "$($E get iam-dev.user_id)"
check "list filters by prefix" "2" "$($E list qa | wc -l | tr -d ' ')"
check "get missing fails" "1" "$($E get qa.nope 2>/dev/null; echo $?)"
for bad in qa.password qa.root_pwd qa.root_pw qa.api_token iam-dev.sk qa.ak.id qa.api_key qa.private_key qa.cookie QA.Upper noenv; do
  check "reject key $bad" "1" "$($E set "$bad" v >/dev/null 2>&1; echo $?)"
done
for good in iam-dev.bypass_url qa.ssh_key_path qa.session_id; do
  check "allow key $good" "0" "$($E set "$good" v >/dev/null 2>&1; echo $?)"
done
check "reject multi-line value" "1" "$($E set qa.x "$(printf 'a\nb')" >/dev/null 2>&1; echo $?)"
check "reject empty value" "1" "$($E set qa.x '' >/dev/null 2>&1; echo $?)"
$E set qa.order v1 --shared >/dev/null
check "--shared after the value" "1" "$(grep -c '^qa.order=v1$' "$T/skill/references/env.defaults")"
check "--shared rejected on reads" "1" "$($E get --shared qa.order >/dev/null 2>&1; echo $?)"
printf 'qa.crlf=x\r\n' >> "$XDG_CONFIG_HOME/meego-bug-triage/env"
check "strips CRLF" "x" "$($E get qa.crlf)"
check "unset missing fails" "1" "$($E unset qa.nope >/dev/null 2>&1; echo $?)"
$E set --shared iam-dev.kubeconfig '~/.kube/x' >/dev/null
check "expands leading ~/" "$HOME/.kube/x" "$($E get iam-dev.kubeconfig)"
$E set --shared common.namespace ns >/dev/null
$E set devbox.desc "my devbox" >/dev/null
check "envs skips reserved prefixes" "qa|iam-dev|devbox" "$($E envs | awk '{print $1}' | paste -sd'|' -)"
check "envs shows desc and url" "1" "$($E envs | grep -c '^qa  *(no desc)  http://a:1$')"
ln -s "$E" "$T/bin/triage-env"
check "works via symlink" "t2" "$("$T/bin/triage-env" get qa.tenant_id)"

[ "$fails" -eq 0 ] && echo "all passed" || { echo "$fails failed"; exit 1; }
