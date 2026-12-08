#!/bin/sh
# На российском VPS: sh cascade-probe.sh start | status | log | stop
# Одна лёгкая проверка за цикл. Дополнительные запросы — только при сбое.

set -u
umask 077
unit=cascade-probe.service
log=/root/cascade-probe.log
config=/etc/cascade/env

read_peer() {
    peer=$(sed -n 's/^DE_IP=//p' "$config") || exit 1
    if [ -z "$peer" ]; then
        echo "Не найден DE_IP в $config. Запускай скрипт на российском VPS каскада." >&2
        exit 1
    fi
}

via_cascade() {
    curl -qfsS --noproxy '' --max-time 10 \
        --socks5-hostname 127.0.0.1:10808 "$1"
}

probe() {
    date -Is
    cascade list
    ip=$(via_cascade https://api.ipify.org)
    rc=$?
    if [ "$rc" -eq 0 ] && [ "$ip" = "$peer" ]; then
        echo "Каскад OK: $ip"
        return
    fi

    printf 'Сбой основной проверки: curl=%s, ответ=%s, ожидался %s\n' \
        "$rc" "${ip:-пусто}" "$peer"
    ip=$(via_cascade https://checkip.amazonaws.com)
    printf 'Второй сайт через каскад: curl=%s, ответ=%s\n' "$?" "${ip:-пусто}"

    printf 'Xray на российском VPS: '
    systemctl is-active xray
    timeout 5 bash -c 'true > "/dev/tcp/$1/443"' _ "$peer"
    echo "TCP/443 до зарубежного VPS: код $? (0 = доступен)"

    timeout 20 ssh -n -o BatchMode=yes -o ConnectTimeout=5 \
        -o StrictHostKeyChecking=yes "root@$peer" '
        printf "Xray на зарубежном VPS: "
        systemctl is-active xray
        ip=$(curl -qfsS --noproxy "*" -4 --max-time 10 https://api.ipify.org)
        printf "Прямой выход с зарубежного VPS: curl=%s, ответ=%s\n" "$?" "${ip:-пусто}"
    '
    rc=$?
    if [ "$rc" -ne 0 ]; then
        echo "Проверка по SSH не завершилась: код $rc"
    fi
}

if [ "$(id -u)" != 0 ]; then
    echo "Запусти от root на российском VPS." >&2
    exit 1
fi

case ${1:-start} in
    start)
        if systemctl is-active --quiet "$unit"; then
            echo "Наблюдатель уже работает. Лог: $log"
            exit 0
        fi
        read_peer
        script=$(readlink -f -- "$0") || exit 1
        systemd-run --unit="$unit" --collect --property=RuntimeMaxSec=24h \
            /bin/sh "$script" run || exit 1
        echo "Наблюдатель запущен на 24 часа. Лог: $log"
        ;;
    run)
        exec >> "$log" 2>&1
        read_peer
        while :; do
            probe
            sleep 60
        done
        ;;
    status)
        if systemctl is-active --quiet "$unit"; then
            echo "Наблюдатель работает."
        else
            echo "Наблюдатель остановлен."
        fi
        [ ! -f "$log" ] || tail -n 12 "$log"
        ;;
    log)
        exec tail -n 30 -F "$log"
        ;;
    stop)
        if systemctl is-active --quiet "$unit"; then
            systemctl stop "$unit" || exit 1
        fi
        echo "Наблюдатель остановлен. Лог: $log"
        ;;
    *)
        echo "Использование: sh $0 [start|status|log|stop]" >&2
        exit 2
        ;;
esac
