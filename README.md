# Parallax Cluster Installer

Автоматический установщик Docker Compose-кластера Parallax с поддержкой Telegram-уведомлений и ротации прокси.

## Что делает скрипт

`setup.sh` создает каталог `parallax-cluster`, генерирует `.env`, список прокси, служебные скрипты и `docker-compose.yml` для запуска нужного количества нод `gradientnetwork/parallax:latest`.

## Требования

- Linux Debian/Ubuntu
- Bash
- Docker
- Docker Compose

Если Docker не установлен, скрипт попытается установить Docker Engine и Docker Compose Plugin автоматически.

## Быстрый запуск

```bash
chmod +x setup.sh
./setup.sh
```

Скрипт запросит:

- GRAI wallet address
- количество нод
- использовать ли прокси
- список прокси, если они нужны
- Telegram Bot Token и Chat ID, если нужны уведомления

## Запуск без интерактива

```bash
./setup.sh \
  --wallet GRAI_WALLET_ADDRESS \
  --nodes 3 \
  --proxy-file proxies.txt
```

Полезные опции:

```bash
./setup.sh --help
./setup.sh --no-start
./setup.sh --no-install
```

`--no-start` только генерирует файлы и не запускает Docker Compose.
`--no-install` отключает автоматическую установку Docker.

## Формат прокси

Один прокси на строку. Поддерживаются IPv4, доменные имена и IPv6 в квадратных скобках.

```text
203.0.113.10:8080
203.0.113.10:8080:user:pass
[2001:db8::1]:8080
[2001:db8::1]:8080:user:pass
```

Прокси с авторизацией экспортируются в контейнер как валидный URL вида:

```text
http://user:pass@host:port
```

## Сгенерированные файлы

```text
parallax-cluster/
  .env
  docker-compose.yml
  proxies/
    proxies.list
  scripts/
    proxy-rotator.sh
    tg-notify.sh
```

Файлы с секретами добавлены в `.gitignore` и не должны коммититься.

## Telegram-уведомления

Уведомления включаются, если в `.env` заполнены оба значения:

```text
TG_BOT_TOKEN=...
TG_CHAT_ID=...
```

Если токена или chat ID нет, скрипт уведомлений просто пропускает отправку.

## Проверка состояния

```bash
cd parallax-cluster
docker compose ps
docker compose logs -f
```

Для остановки:

```bash
cd parallax-cluster
docker compose down
```
