# Онлайн через VPS по портам — Руководство по развёртыванию и подключению

> Используйте доверенную LAN или зашифрованную VPN. Сетевой протокол игры передаёт код комнаты, токен переподключения и игровые данные без шифрования. UDP-порт ограничьте адресами участников или VPN-подсетью.

В **Tabletop Dungeon Quest (v0.2.0 Pre-Release)** встроен полноценный авторитетный сетевой транспорт на базе **Godot High-Level Multiplayer (`ENetMultiplayerPeer`)**. Он работает поверх **UDP**, не требует сторонних облачных сервисов или матчмейкинга и позволяет поднять один или несколько закрытых столов для друзей на любом Linux VPS по прямым портам.

---

## 1. Схема сети и используемые порты

```
[ Игрок 1 (ПК) ] ──┐
[ Игрок 2 (ПК) ] ──┼──► VPN (ENet / UDP порт 24770) ──► [ Linux VPS: Headless Godot Server ]
[ Игрок 3 (ПК) ] ──┤                                           ├─ Авторитетное ядро RulesEngine
[ Игрок 4 (ПК) ] ──┘                                           ├─ Закрытое сохранение host_last_match_save.json
                                                               └─ Рассылка персональных проекций по местам
```

| Параметр | Значение по умолчанию | Примечание |
|---|---|---|
| **Транспортный протокол** | **UDP** (ENet) | **Важно:** открывать на VPS нужно именно **UDP** (не только TCP)! |
| **Базовый порт стола** | `24770 / UDP` | Задаётся флагом `--port=<ЧИСЛО>` (диапазон `1024–65535`) |
| **Несколько столов на 1 VPS** | `24770–24775 / UDP` | Один процесс = один изолированный стол на своём UDP-порту |
| **Код доступа к комнате** | 20–128 символов | Случайный код из переменной окружения `TDQ_ROOM_CODE` |
| **Максимум игроков за столом** | `2–4` участника | Места привязаны к локальному токену переподключения игрока |

---

## 2. Подготовка Linux VPS (Ubuntu / Debian)

Для выделенного сервера подойдёт даже минимальный VPS (**1 vCPU, 512 МБ – 1 ГБ RAM**, Ubuntu 22.04 / 24.04 LTS), так как в режиме `--headless` 3D-рендер и аудио полностью отключены.

### Шаг 1. Установка Godot 4.7 Headless на VPS
Подключитесь к VPS по SSH и скачайте официальный Linux-бинарь Godot 4.7 (либо экспортированный Linux Server билд проекта):

```bash
sudo apt update && sudo apt install -y unzip curl ufw libfontconfig1

sudo mkdir -p /opt/godot /opt/tdq-server
cd /opt/godot

# Скачайте Linux x86_64 бинарь Godot 4.7.2 (или загрузите свой экспорт сервера)
# После распаковки сделайте бинарь исполняемым и создайте симлинк:
sudo chmod +x /opt/godot/Godot_v4.7.2-stable_linux.x86_64
sudo ln -sf /opt/godot/Godot_v4.7.2-stable_linux.x86_64 /usr/local/bin/godot
```

Скопируйте файлы проекта (или экспортированный `.pck` пакет) на VPS в `/opt/tdq-server`:
```bash
# С вашего Mac на VPS:
rsync -avz --exclude '.godot' "/Users/sharzhukov/Developer/CPP Cmake/Munchkin Quest/" user@YOUR_VPS_IP:/opt/tdq-server/
```

---

## 3. Открытие UDP-портов на VPS (Firewall)

ENet работает по **UDP**. Частая ошибка — открыть порт по TCP, оставив UDP закрытым. Выполните настройку как внутри ОС VPS, так и в панели вашего хостинг-провайдера (Hetzner Cloud Firewall, AWS Security Groups, DigitalOcean, Timeweb, Selectel и т.д.).

### Вариант А: `ufw` (Ubuntu / Debian)
```bash
# Разрешаем SSH, чтобы не потерять доступ к серверу:
sudo ufw allow 22/tcp

# Открываем порт для одного стола (24770/UDP):
sudo ufw allow from 10.8.0.0/24 to any port 24770 proto udp comment "Tabletop Dungeon Quest Room 1"

# ИЛИ сразу диапазон под 5 параллельных столов (24770..24774/UDP):
sudo ufw allow from 10.8.0.0/24 to any port 24770:24774 proto udp comment "Tabletop Dungeon Quest Tables"

sudo ufw enable
sudo ufw status verbose
```

### Вариант Б: `iptables` / `nftables`
```bash
sudo iptables -A INPUT -p udp -s 10.8.0.0/24 --dport 24770:24774 -j ACCEPT
```

### Вариант В: Панель облачного провайдера
В разделе **Cloud Firewall / Security Groups** вашего VPS добавьте входящее правило (**Inbound Rule**):
- **Protocol:** `UDP`
- **Port range:** `24770` (или `24770-24774`)
- **Source** — ваша VPN-подсеть. В примерах ниже и выше замените `10.8.0.0/24` на её фактический диапазон.

---

## 4. Запуск выделенного сервера на VPS

### Ручной запуск в терминале (для быстрой игры с друзьями)
```bash
cd /opt/tdq-server
export TDQ_ROOM_CODE="TDQ-$(openssl rand -hex 12)"
godot --headless --path . -- --server --port=24770
```

В консоли появится подтверждение готовности:
```text
==========================================================
 Tabletop Dungeon Quest — VPS Dedicated Server Ready
 UDP Port   : 24770
 Pack       : tdq_test_base (0.2.0-prerelease)
==========================================================
```

### Поддерживаемые CLI-аргументы (передаются после `--`)

| Аргумент | Описание | Пример |
|---|---|---|
| `--server` | Запускает процесс в режиме выделенного авторитетного сервера | `--server` |
| `--port=<N>` | UDP-порт, который будет слушать ENet (`1024–65535`) | `--port=24770` |
| `--room-code=<КОД>` | Переопределение переменной `TDQ_ROOM_CODE`. Переменная предпочтительна, поскольку аргументы процесса могут быть видны локальным пользователям. | `--room-code=<КОД>` |
| `--resume` | Загружает автосохранение для диагностики. Сетевые сессии игроков после перезапуска пока не восстанавливаются. | `--resume` |

---

## 5. Автозапуск через `systemd` (фоновый сервис 24/7)

Создайте системного пользователя и unit-файл `/etc/systemd/system/tdq-table@.service` (шаблон `@` позволяет поднимать сколько угодно столов на разных портах!):

```bash
sudo useradd -r -m -d /var/lib/tdq -s /usr/sbin/nologin tdq || true
sudo chown -R tdq:tdq /opt/tdq-server
```

Создайте файл `/etc/systemd/system/tdq-table@.service`:
```ini
[Unit]
Description=Tabletop Dungeon Quest Dedicated Server (UDP Port %i)
After=network-online.target
Wants=network-online.target

[Service]
Type=simple
User=tdq
Group=tdq
WorkingDirectory=/opt/tdq-server
EnvironmentFile=/etc/tdq/table-%i.env
ExecStart=/usr/local/bin/godot --headless --path /opt/tdq-server -- --server --port=%i
Restart=on-failure
RestartSec=3

# Базовая изоляция процесса
NoNewPrivileges=true
PrivateTmp=true

[Install]
WantedBy=multi-user.target
```

Сохраните случайный код для стола на порту `24770` и запустите сервис.

```bash
sudo install -d -m 0700 /etc/tdq
sudo sh -c 'umask 077; set -C; printf "TDQ_ROOM_CODE=TDQ-%s\n" "$(openssl rand -hex 12)" > /etc/tdq/table-24770.env'

sudo systemctl daemon-reload
sudo systemctl enable --now tdq-table@24770

# Проверить статус и логи подключения игроков:
sudo systemctl status tdq-table@24770
sudo journalctl -u tdq-table@24770 -f
```
Хотите второй параллельный стол для другой компании на порту `24771`? Просто выполните:
```bash
sudo systemctl enable --now tdq-table@24771
```

---

## 6. Как подключаются игроки из клиента игры

1. Запустите игру и нажмите **«Хаб и создание лобби»**.
2. Справа укажите своё **Имя за столом** и цвет/класс фигурки.
3. Слева в блоке **«Онлайн для друзей: подключение к VPS по IP и UDP-порту»** введите:
   - **IP-адрес или домен VPS**: например `203.0.113.42`
   - **UDP Порт**: `24770`
   - **Код закрытой комнаты**: Значение `TDQ_ROOM_CODE`, которое передал ведущий
4. Нажмите **«Подключиться к VPS»**.
5. Первый вошедший участник получает роль **Ведущего комнаты (Место 1)**. Когда все подключившиеся друзья (`2–4` человека) нажмут **«Подтвердить готовность»**, ведущий нажимает **«Начать партию за столом»**.

### Потеря связи и переподключение (Reconnect)
- При первом запуске клиент создаёт секретный локальный токен `user://player_reconnect_token.txt`.
- Если у игрока пропал интернет или закрылась игра посреди боя/окна реакции, сервер **сохраняет за ним его место и закрытую руку** (гостям чужие карты не отдаются).
- Игроку достаточно снова открыть Хаб и нажать **«Подключиться к VPS»** с тем же IP, портом и кодом комнаты — сервер узнает его по токену и мгновенно вернёт прямо за игровой 3D-стол с его картами и текущим окном реакции.

---

## 7. Диагностика и проверка портов при проблемах со связью

1. **Проверить на самом VPS, слушает ли процесс UDP-порт:**
   ```bash
   sudo ss -ulnp | grep 24770
   ```
   Вы должны увидеть `UNCONN 0 0 0.0.0.0:24770` от процесса `godot`.
2. **Проверить доступность UDP-порта с вашего Mac / ПК:**
   ```bash
   nc -zvu YOUR_VPS_IP 24770
   ```
3. **Ошибка «Несовместимая версия пакета карт» при входе:**
   Убедитесь, что `pack_version` в `data/packs/test_pack/manifest.json` на VPS и у всех игроков совпадает (`0.2.0-prerelease`). Сервер строго сверяет версию пакета и протокола (`tdq_net_v1`) перед допуском в лобби, чтобы исключить рассинхронизацию правил.
