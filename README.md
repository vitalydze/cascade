# Cascade VPN

WireGuard до российского VPS, VLESS + REALITY + XHTTP до зарубежного. Российские сайты открываются через российский VPS.

## Установка

Нужны два VPS с Ubuntu 22.04 или 24.04 и доступом root по SSH. Выполни на российском VPS от root:

```bash
wget -O /usr/local/bin/cascade https://raw.githubusercontent.com/vitalydze/cascade/main/cascade.sh &&
  chmod +x /usr/local/bin/cascade
read -rp 'IP зарубежного VPS: ' exit_ip
cascade install "$exit_ip"
```

Для переезда повтори `cascade install` с новым IP. Клиентские конфиги сохранятся.

## Клиенты и проверка

| Команда на российском VPS | Что делает |
|---|---|
| `cascade add iphone` | Создаёт `/root/cascade/iphone.conf` и показывает QR-код для WireGuard |
| `cascade list` | Показывает клиентов и время последнего рукопожатия |
| `cascade del iphone` | Удаляет клиента |
| `cascade status` | Показывает состояние Xray и WireGuard на российском VPS |
| `cascade test` | Проверяет выход через зарубежный VPS, параллельные запросы и скорость |
| `cascade log iphone` | Показывает журнал клиента в реальном времени |

На устройстве отсканируй QR-код в WireGuard или импортируй файл `.conf` через SFTP.

## Диагностика обрывов

На российском VPS запусти проверку на 24 часа. После выхода из SSH она продолжит работать.

```sh
wget -O /root/cascade-probe.sh https://raw.githubusercontent.com/vitalydze/cascade/main/cascade-probe.sh &&
  sh /root/cascade-probe.sh start
```

| Команда | Что показывает или делает |
|---|---|
| `sh /root/cascade-probe.sh status` | Состояние проверки и последние записи |
| `sh /root/cascade-probe.sh log` | Журнал в реальном времени (`/root/cascade-probe.log`) |
| `sh /root/cascade-probe.sh stop` | Завершает проверку досрочно |

Если у Xray статус `failed`, выполни на соответствующем VPS `journalctl -u xray -n 60 --no-pager`.
