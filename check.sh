#!/usr/bin/env bash
# Generic external uptime probe. Targets come ONLY from the TARGETS secret (never committed, never printed):
# one per line:
#   http  <url> <expected_code> [substring]   - HTTPS answer with code (and optional substring in body)
#   tls   <host> <port> [starttls-proto]      - TLS handshake ok and certificate valid for >= 14 days
#   mx    <domain> <expected-mx-host>         - MX of domain contains host
# Public job logs show only target numbers. Details go to Telegram (TG_TOKEN / TG_CHAT secrets) on state change.
set -u
: "${TARGETS:?TARGETS secret is empty}"
STATE_FILE=${STATE_FILE:-state/last}
mkdir -p "$(dirname "$STATE_FILE")"

retry() { local n=$1 i; shift; for i in $(seq 1 "$n"); do "$@" && return 0; sleep 20; done; return 1; }
http_ok() {
  local body code
  body=$(curl -s --max-time 20 -w '\n%{http_code}' "$1") || return 1
  code=${body##*$'\n'}
  [ "$code" = "$2" ] || return 1
  [ -z "${3:-}" ] || grep -qF -- "$3" <<<"$body"
}
tls_ok() {
  local out
  if [ -n "${3:-}" ]; then
    out=$(echo QUIT | timeout 25 openssl s_client -connect "$1:$2" -servername "$1" -starttls "$3" -verify_return_error 2>/dev/null) || return 1
  else
    out=$(echo QUIT | timeout 25 openssl s_client -connect "$1:$2" -servername "$1" -verify_return_error 2>/dev/null) || return 1
  fi
  openssl x509 -noout -checkend $((14 * 86400)) <<<"$out" >/dev/null
}
mx_ok() { dig +short MX "$1" | grep -qiF " $2."; }

failed=()
n=0
while IFS= read -r line; do
  line=${line%%#*}
  read -r kind a b c <<<"$line"
  [ -z "${kind:-}" ] && continue
  n=$((n + 1))
  case "$kind" in
    http) retry 3 http_ok "$a" "$b" "${c:-}"; r=$? ; what="$a ответ $b${c:+ / «$c»}" ;;
    tls)  retry 3 tls_ok "$a" "$b" "${c:-}"; r=$? ; what="TLS $a:$b${c:+ ($c)} (соединение/сертификат <14 дн.)" ;;
    mx)   retry 2 mx_ok "$a" "$b"; r=$? ; what="MX $a -> $b" ;;
    *)    r=1; what="неизвестный тип строки $n" ;;
  esac
  if [ "$r" -eq 0 ]; then echo "target $n: OK"; else echo "target $n: FAIL"; failed+=("$what"); fi
done <<<"$TARGETS"

prev=$(cat "$STATE_FILE" 2>/dev/null || echo ok)
if [ ${#failed[@]} -gt 0 ]; then cur="fail:$(printf '%s|' "${failed[@]}" | sha1sum | cut -c1-12)"; else cur=ok; fi
echo "$cur" > "$STATE_FILE"

tg() {
  [ -n "${TG_TOKEN:-}" ] && [ -n "${TG_CHAT:-}" ] || { echo "telegram not configured"; return 0; }
  curl -s --max-time 20 -o /dev/null -w 'telegram: %{http_code}\n' \
    --data-urlencode "chat_id=${TG_CHAT}" --data-urlencode "text=$1" \
    "https://api.telegram.org/bot${TG_TOKEN}/sendMessage" || echo "telegram send failed"
}
[ "${TEST_ALERT:-false}" = "true" ] && tg "✅ Внешний монитор подключён: проверка снаружи раз в 10 минут, сообщение придёт только при сбое и при восстановлении."
if [ "$cur" != "$prev" ]; then
  if [ "$cur" = ok ]; then
    tg "🟢 Внешний монитор: всё снова доступно снаружи."
  else
    tg "🔴 Внешний монитор (проверка снаружи, не с нашего сервера) — недоступно:
$(printf '• %s\n' "${failed[@]}")"
  fi
fi
echo "targets: $n, failed: ${#failed[@]}, state: ${cur%%:*}"
[ ${#failed[@]} -eq 0 ]
