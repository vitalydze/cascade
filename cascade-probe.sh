#!/usr/bin/env bash
set -euo pipefail
export LC_ALL=C

usage() {
  printf '%s\n' \
    'Usage: cascade-probe.sh EXIT_IPV4 LOG [DURATION_SECONDS [INTERVAL_SECONDS]]' \
    '       cascade-probe.sh --summary LOG'
}

summarize() {
  awk -F '\t' '
    $3 == "start" { start = $1 }
    $3 == "finish" { finish = $1 }
    $3 == "fresh" && $6 == "ok" {
      if ($4 == 1) single[$2] = 1
      if ($4 <= 4) four[$2] = 1
      eight[$2] = 1
    }
    $3 == "control" && $6 == "ok" { control[$2] = 1 }
    $3 == "https" && $6 == "ok" { https[$2, $4] = 1 }
    $3 == "fixed" { fixed[$2, $5] = $6; ports[$5] = 1 }
    $3 == "round" {
      rounds++
      single_ok += single[$2]; four_ok += four[$2]; eight_ok += eight[$2]
      control_ok += control[$2]
      ipify_ok += https[$2, 1]; aws_ok += https[$2, 2]
      for (port in ports) {
        result = fixed[$2, port]
        totals[port, result]++
        if (result != "ok" && result != "timeout") continue
        if (port in previous && previous[port] != result) changes[port]++
        previous[port] = result
      }
    }
    END {
      printf "Start: %s\nFinish: %s\nRounds: %d\n", start, (finish ? finish : "pending"), rounds
      printf "TCP 1/4/8: %d/%d, %d/%d, %d/%d\n", single_ok, rounds, four_ok, rounds, eight_ok, rounds
      printf "Control TCP: %d/%d\nHTTPS ipify/AWS: %d/%d, %d/%d\n", control_ok, rounds, ipify_ok, rounds, aws_ok, rounds
      print "Source port\tOK\tTimeout\tError\tChanges"
      for (port = 1; port <= 65535; port++) {
        if (port in ports)
          printf "%d\t%d\t%d\t%d\t%d\n", port, totals[port, "ok"], totals[port, "timeout"], totals[port, "error"], changes[port]
      }
    }
  ' < "$1"
}

if [[ ${1:-} == --summary && $# == 2 ]]; then
  summarize "$2"
  exit
fi
if [[ ${1:-} == --help && $# == 1 ]]; then
  usage
  exit
fi
if (( $# < 2 || $# > 4 )); then
  usage >&2
  exit 2
fi

target=$1
log=$2
duration=${3:-86400}
interval=${4:-120}
if [[ ! $target =~ ^([0-9]{1,3}\.){3}[0-9]{1,3}$ ||
      ! $duration =~ ^[1-9][0-9]{0,8}$ ||
      ! $interval =~ ^[1-9][0-9]{0,8}$ ]] || (( interval < 10 )); then
  printf '%s\n' 'Use an IPv4 address, a positive duration and an interval of at least 10 seconds.' >&2
  exit 2
fi
for command in ip nc curl awk; do
  command -v "$command" >/dev/null || { printf 'Missing command: %s\n' "$command" >&2; exit 1; }
done

route=$(ip -4 route get "$target")
source_ip=$(awk '{for (i=1; i<NF; i++) if ($i=="src") {print $(i+1); exit}}' <<< "$route")
if [[ -z $source_ip ]]; then
  printf 'Cannot find local IPv4 for %s\n' "$target" >&2
  exit 1
fi

umask 077
set -o noclobber
exec 3>"$log"
set +o noclobber
fixed_ports=(39688 42840 42841 42843 42845 42847 42849 42851 42903 42912 42923 42927)
round=0

record() {
  printf '%(%FT%T%z)T\t%d\t%s\t%s\t%s\t%s\t%s\t%s\n' -1 "$round" "$@" >&3
}

tcp_probe() {
  local kind=$1 slot=$2 port=$3 destination=$4
  local start=${EPOCHREALTIME/./} end status details
  if details=$(nc -4 -nzv -w 2 -s "$source_ip" -p "$port" "$destination" 443 2>&1); then
    status=ok
  elif [[ $details == *'timed out'* ]]; then
    status=timeout
  else
    status=error
  fi
  end=${EPOCHREALTIME/./}
  record "$kind" "$slot" "$port" "$status" "$(( (end - start) / 1000 ))" "${details//$'\n'/ }"
}

https_probe() {
  local slot=$1 url=$2 response body metadata status=error rc=0
  response=$(curl -q -fsS --noproxy '' --max-time 5 --socks5-hostname 127.0.0.1:10808 \
    --write-out $'\n%{http_code} %{time_total}' "$url" 2>/dev/null) || rc=$?
  metadata=${response##*$'\n'}
  body=${response%$'\n'*}
  if (( rc == 0 )) && [[ ${metadata%% *} == 200 && ${body%$'\n'} == "$target" ]]; then
    status=ok
  fi
  record https "$slot" - "$status" - "$url curl=$rc http=${metadata%% *} seconds=${metadata#* }"
}

record start - - - - "source=$source_ip target=$target duration=$duration interval=$interval"
start_seconds=$SECONDS
while (( SECONDS - start_seconds < duration )); do
  round=$((round + 1))
  unset used_ports
  declare -A used_ports=()
  pids=()
  for slot in {1..9}; do
    while :; do
      port=$((49152 + RANDOM % 16384))
      [[ -v used_ports[$port] ]] || break
    done
    used_ports[$port]=1
    if (( slot == 9 )); then
      tcp_probe control 1 "$port" 1.1.1.1 &
    else
      tcp_probe fresh "$slot" "$port" "$target" &
    fi
    pids+=("$!")
  done
  https_probe 1 https://api.ipify.org &
  pids+=("$!")
  https_probe 2 https://checkip.amazonaws.com &
  pids+=("$!")

  for port in "${fixed_ports[@]}"; do
    tcp_probe fixed - "$port" "$target" &
    pids+=("$!")
  done
  for pid in "${pids[@]}"; do
    wait "$pid"
  done
  record round - - - - -
  next=$((round * interval))
  (( next < duration )) || next=$duration
  delay=$((start_seconds + next - SECONDS))
  if (( delay > 0 )); then
    sleep "$delay"
  fi
done
record finish - - - - -
