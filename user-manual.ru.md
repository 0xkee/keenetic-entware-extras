# keenetic-entware-extras — Руководство пользователя

> ⚠️ **Это независимый проект сообщества.** Он **не** связан с компанией [Keenetic Ltd](https://keenetic.com), не одобрен и не поддерживается ею. «Keenetic» — товарный знак Keenetic Ltd.

## Что это такое

**keenetic-entware-extras** — базовый пакет проекта. Содержит общие shell-библиотеки и CLI-утилиту `kee-status` для агрегированной диагностики всех установленных модулей.

### Состав

| Компонент | Описание |
|-----------|----------|
| `lib/common.sh` | Логирование, валидация, определение IP роутера, JSON-хелперы |
| `lib/ip.sh` | IP/интерфейс утилиты: CIDR-агрегация, определение ISP, DNS-резолвер |
| `lib/lists.sh` | Обработка списков (@include, дедупликация) |
| `lib/status.sh` | Общие check/show функции для диагностики сервисов |
| `lib/geo.sh` | Гео-данные: 40+ союзов/альянсов (EAEU, BRICS, CIS, SCO…), работа с зонами |
| `lib/zones.txt` | Метки зон: полный ISO 3166-1 alpha-2 справочник (249 стран/территорий) |
| `kee-status` | CLI команда — агрегированный статус всех подпакетов |
| `bug-report.sh` | Сбор диагностики для баг-репортов (безопасный, без паролей/ключей) |

### Зачем нужен

Этот пакет **обязателен** для работы всех остальных модулей проекта (geo-split, smartdns-geo-conf, smartdns-redirect, net-check, webui, sys-tune, entware-care). Устанавливается первым.

---

## Требования

- Роутер Keenetic с установленным **Entware** — [инструкция по установке Entware](https://help.keenetic.com/hc/ru/articles/360021214160)
- **KeeneticOS 5.0+**
- **RAM:** 128 МБ поддерживается, рекомендуется 256 МБ и больше. На роутерах со 128 МБ настоятельно рекомендуется установить `sys-tune`

### Программные зависимости

| Пакет | Назначение |
|-------|-----------|
| `curl` | Скрипт установки и API-запросы (не входит в базовый Entware) |
| `cron` | Планировщик задач (обновление данных по расписанию) |

---

## Установка

### Быстрая установка (рекомендуется)

Скрипт установки требует `curl` (не входит в базовый Entware). Установите его:

```sh
opkg update && opkg install curl
```

Одна команда — настраивает opkg-фид, устанавливает HTTPS-поддержку и предлагает меню выбора пакетов:

```sh
curl -fsSL https://raw.githubusercontent.com/0xkee/keenetic-entware-extras/master/scripts/install.sh | sh
```

Установить конкретные пакеты:

```sh
curl -fsSL https://raw.githubusercontent.com/0xkee/keenetic-entware-extras/master/scripts/install.sh | sh -s -- geo-split webui
```

Установить все:

```sh
curl -fsSL https://raw.githubusercontent.com/0xkee/keenetic-entware-extras/master/scripts/install.sh | sh -s -- --all
```

### Ручная установка

#### Подключение opkg-репозитория

```sh
cat >> /opt/etc/opkg.conf << EOF
src/gz kee https://0xkee.github.io/keenetic-entware-extras/stable
src/gz aggr6 https://0xkee.github.io/aggregate6/stable/$(opkg print-architecture | awk '$3 == 150 { print $2 }')
EOF
opkg update
```

Доступны два канала:
- **stable** (рекомендуемый) — протестированные релизы
- **dev** — последние сборки

Переключение канала:

```sh
entware-care channel dev        # или stable
```

То же делают настройки карточки **Entware Care** в WebUI и пункт `C` установщика. Без `entware-care`:

```sh
sed -i -E '/^src\/gz (kee|aggr6) /s#/stable(/|$)#/dev\1#' /opt/etc/opkg.conf
opkg update
```

При переходе с dev на stable установленные версии остаются, пока stable их не догонит: `opkg` версии не понижает. Вернуть их сразу — `entware-care downgrade`, см. [руководство entware-care](entware-care/docs/user-manual.ru.md#каналы-stable-и-dev).

### Установка пакетов

```sh
opkg install keenetic-entware-extras
```

Устанавливается в `/opt/keenetic-entware-extras/`. Зависимость `cron` подтягивается автоматически.

---

## Использование

### kee-status — агрегированная диагностика

После установки доступна команда `kee-status` (`/opt/bin/kee-status`), которая запускает `status.sh` каждого установленного подпакета и показывает сводку.

```sh
kee-status
```

Пример вывода (все сервисы работают):

```
keenetic-entware-extras status:
  geo-split            Alive
  smartdns-geo-conf    Alive
  smartdns-redirect    Alive
  webui                Alive
```

Пример вывода (есть проблемы):

```
keenetic-entware-extras status:
  geo-split            Alive
  smartdns-geo-conf    FAIL
    Service:
      Ports:       none listening ✗
  smartdns-redirect    Alive
  webui                Disabled
```

При сбое показываются только строки с `✗`, сгруппированные по секциям.

### Флаги

| Флаг | Описание |
|------|----------|
| `-d` / `--details` | Показать полный вывод status для каждого пакета |
| `-n` / `--no-color` | Отключить ANSI-цвета (plain text для логов) |
| `-c` / `--color=always` | Принудительные цвета (для `kee-status \| less -R`) |
| `-h` / `--help` | Справка |

Также поддерживается переменная окружения `NO_COLOR=1`.

### Exit code

| Код | Значение |
|-----|----------|
| `0` | Все пакеты `Alive` или `Disabled` |
| `1` | Хотя бы один пакет `FAIL` |

### bug-report.sh — сбор диагностики для баг-репортов

Скрипт собирает полную информацию о системе для отправки в форум/тикет. Вывод **очищен от паролей, ключей и WAN-IP** — безопасен для публичной вставки.

```sh
/opt/keenetic-entware-extras/scripts/bug-report.sh
```

Собирает:
- Версия прошивки, ядро, архитектура
- Память и диск
- Установленные kee-пакеты (версии)
- Полный `kee-status --details`
- ip rules, route tables
- Cron, NDM hooks
- Конфиги (без секретов)

Вывод можно скопировать и вставить в сообщение на форуме — или сохранить в файл:
```sh
/opt/keenetic-entware-extras/scripts/bug-report.sh > /tmp/bug-report.txt
```

---

## Порядок установки проекта

После подключения репозитория (см. выше), установите пакеты:

```sh
# 1. Базовый пакет (обязательно первым)
opkg install keenetic-entware-extras

# 2. Данные (опционально, для быстрого старта geo-split)
opkg install geo-split-data

# 3. Модули (в любом порядке)
opkg install geo-split
opkg install smartdns-geo-conf
opkg install smartdns-redirect
opkg install net-check
opkg install webui
opkg install sys-tune   # системные твики, сейчас это zram-swap
opkg install entware-care   # обновления пакетов с автоматическим откатом
```

### Зависимости между модулями

```
keenetic-entware-extras  ← обязательная база для всех
  ├── geo-split          ← требует geo-split-data
  │     └── geo-split-data
  ├── smartdns-geo-conf
  ├── smartdns-redirect
  ├── net-check
  ├── webui
  ├── sys-tune
  └── entware-care
```

---

## Обновление

Перезапустите установочный скрипт — он определяет уже установленные пакеты и обновляет их:

```sh
curl -fsSL https://raw.githubusercontent.com/0xkee/keenetic-entware-extras/master/scripts/install.sh | sh
```

Обновить установленные пакеты без меню:

```sh
curl -fsSL https://raw.githubusercontent.com/0xkee/keenetic-entware-extras/master/scripts/install.sh | sh -s -- --upgrade
```

Принудительная переустановка конкретных пакетов:

```sh
curl -fsSL https://raw.githubusercontent.com/0xkee/keenetic-entware-extras/master/scripts/install.sh | sh -s -- --force geo-split webui
```

Системные пакеты Entware (busybox, curl, nginx и другие) обновляются отдельно: пункт `S` в меню установщика или команда

```sh
curl -fsSL https://raw.githubusercontent.com/0xkee/keenetic-entware-extras/master/scripts/install.sh | sh -s -- --upgrade-system
```

В меню можно выбрать несколько пунктов сразу, например `s p 7`: обновятся системные пакеты, затем наши, затем установится пакет 7. Пункты выполняются в том порядке, в котором введены. В скобках у пункта — сколько пакетов он затронет.

Пункты со словами «Extras packages» (`P`, `A`, `F`, `U`) относятся только к нашим пакетам, системные пакеты Entware они не трогают. Обновить всё сразу — `s a`.

Если пакет не скачался, установщик попробует ещё раз. Причина ошибки видна в строке с ❌; чтобы повторить, запустите установщик снова.

Перед обновлением системных пакетов меню показывает их список с версиями и просит подтверждения; с флагом `--upgrade-system` обновление начинается сразу. Затем установщик перезапускает webui и SmartDNS, если обновились nginx или smartdns, и оставляет штатный nginx из Entware выключенным. Остальные службы перейдут на новые версии после перезапуска, поэтому потом лучше перезагрузить роутер.

Если установлен [entware-care](entware-care/docs/user-manual.ru.md), обновлять можно из WebUI или командами `entware-care update` (наши пакеты) и `entware-care update entware` (пакеты Entware). Неудачное обновление он откатит сам. Можно включить и автоматическое обновление раз в день, неделю или месяц.

Или всё сразу вручную через opkg:

```sh
opkg update && opkg upgrade
```

Библиотеки обновляются на месте. Все модули продолжают использовать обновлённые версии `lib/*.sh` автоматически.

---

## Удаление

Одна команда — удаляет все пакеты и opkg-фид:

```sh
curl -fsSL https://raw.githubusercontent.com/0xkee/keenetic-entware-extras/master/scripts/install.sh | sh -s -- --uninstall
```

Или вручную:

```sh
# Удалить модули
opkg remove entware-care sys-tune webui net-check smartdns-redirect smartdns-geo-conf geo-split geo-split-data aggregate6

# Удалить базовый пакет (последним)
opkg remove keenetic-entware-extras

# Удалить репозиторий
sed -i '/kee/d' /opt/etc/opkg.conf
```

> ⚠️ Перед удалением базового пакета удалите все зависящие модули — без `lib/*.sh` они не смогут работать.
