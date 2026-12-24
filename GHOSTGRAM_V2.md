# GhostGram v2 — Фоновые уведомления для Sideload / GBox

**GhostGram v2** — чистый форк [ichmagmaus111/ghostgram](https://github.com/ichmagmaus111/ghostgram) (Telegram iOS 13.5) с полной поддержкой фоновых уведомлений при подписи личным/покупным сертификатом через **GBox / ESign / Feather / Sideloadly**.

---

## Почему уведомления не приходили в обычном Ghostgram

Серверы Telegram отправляют iOS-пуши (`token_type = 1`) **только с приватным APNs-ключом оригинального разработчика** (под его Apple Team ID и Bundle ID). При переподписи IPA вашим сертификатом в GBox Apple APNs отклоняет пуши от серверов Telegram — поэтому сообщения подтягивались только при открытии приложения.

В **GhostGram v2** добавлены сразу **три решения** — выбирайте то, что удобнее:

| Режим | Откуда приходят пуши | Нужна пересборка IPA? | Расход батареи | Работает если закрыть мод свайпом? |
|---|---|---|---|---|
| **1. `push-bridge/` (Bark / ntfy)** | Bark / ntfy → клик открывает чат в Ghostgram | **Нет (работает сегодня!)** | 0% | **Да** |
| **2. Встроенный Background Keep-Alive** | **Напрямую из самого Ghostgram** (с его иконкой) | Да (собрать IPA) | ~5–15%/день | Нет (держать в многозадачности) |
| **3. Встроенный Web Push Релей (`token_type = 10`)** | Cloudflare Worker → Bark / ntfy / Webhook | Да (собрать IPA) | **0%** | **Да** |

---

## Способ 1: Мгновенные пуши СЕГОДНЯ без пересборки IPA (`push-bridge/`)

Работает прямо с тем Ghostgram, который уже установлен у вас через GBox.
**Гарантия Ghost Mode:** скрипт работает в режиме read-only — **никогда не читает чаты** и **не переводит аккаунт в «в сети»**.

1. Установите бесплатное приложение **Bark** из App Store на iPhone, разрешите уведомления и скопируйте ваш URL вида `https://api.day.app/ВАШ_КЛЮЧ`.
2. Получите `api_id` и `api_hash` на [my.telegram.org/apps](https://my.telegram.org/apps).
3. Настройте и запустите `push-bridge` (на ПК, VPS или в Docker):

```bash
cd push-bridge
cp .env.example .env
# Заполните TG_API_ID, TG_API_HASH и BARK_URL в .env
pip install -r requirements.txt

# 1) Проверка доставки Bark (придёт пуш через 1 секунду):
python bridge.py --test-push

# 2) Запуск моста (в первый раз попросит телефон и код из Telegram):
python bridge.py
```

Или через Docker Compose:

```bash
cd push-bridge
cp .env.example .env
docker compose run --rm -it ghostgram-push-bridge   # первый вход в аккаунт
docker compose up -d                                # фоновый запуск 24/7
```

Нажатие на уведомление Bark сразу открывает нужный чат в Ghostgram через `tg://`.

---

## Способ 2: Уведомления прямо из самого GhostGram v2 (без Bark и серверов)

В iOS-клиент добавлен модуль [`Ghostgram/Features/SideloadPush`](Ghostgram/Features/SideloadPush):
- **Настройки → Ghostgram → Дополнительно → Уведомления (Sideload) → Фоновый Keep-Alive**
- Удерживает MTProto-соединение в фоне через тихую аудиосессию с `.mixWithOthers` (не перебивает музыку, YouTube и звонки; автоматически восстанавливается после звонков и останавливается в активном окне).
- `SharedWakeupManager` держит Postbox/MTProto активным, но оставляет `shouldKeepOnlinePresence = false` (**вы остаётесь оффлайн**).
- При новом сообщении мод локально показывает системное уведомление **от имени Ghostgram** (учитывает беззвучные чаты, фильтры закрепов/упоминаний и защиту скрытых чатов), а тап по нему открывает нужный чат и сообщение.

---

## Способ 3: Встроенный Web Push Релей (`token_type = 10`) — 0% батареи

Telegram официально поддерживает Web Push (`account.registerDevice` с `token_type = 10`) без загрузки APNs-сертификата. GhostGram v2 генерирует пару ключей P-256 (`CryptoKit`) прямо на iPhone и регистрирует ваш личный Cloudflare Worker.

### Деплой бесплатного Cloudflare Worker (`push-relay/`):

```bash
cd push-relay
npx wrangler login
npx wrangler kv namespace create CHANNELS
# Вставьте полученный id в push-relay/wrangler.toml
npx wrangler secret put RELAY_SECRET   # придумайте любой пароль-секрет
npx wrangler deploy
```

Альтернатива на своём сервере (Node 20+ / Docker):
```bash
cd push-relay
RELAY_SECRET=your_secret PORT=8787 node src/node-server.mjs
```

### Подключение в приложении GhostGram v2:
1. Откройте **Настройки → Ghostgram → Дополнительно → Уведомления (Sideload)**.
2. Включите **«Включить Web Push релей»**.
3. Введите:
   - **URL релея**: `https://ghostgram-v2-push-relay.<ваш-ник>.workers.dev`
   - **Секрет релея**: ваш `RELAY_SECRET`
   - **Куда доставлять**: `Bark (App Store)` (или `ntfy` / `Webhook`)
   - **Ключ Bark / URL цели**: `https://api.day.app/ВАШ_КЛЮЧ`
4. Нажмите **«Синхронизировать и зарегистрировать»**, затем **«Тест пуша через релей»**.

---

## Сборка IPA GhostGram v2

### Вариант A: Через GitHub Actions (без Mac)
1. (Рекомендуется) Добавьте секреты `TG_API_ID` и `TG_API_HASH` в **Settings → Secrets and variables → Actions** вашего репозитория.
2. Перейдите во вкладку **Actions → Build GhostGram v2 IPA (Sideload) → Run workflow**.
3. Скачайте готовый артефакт `GhostGram-v2.ipa` и подпишите его в **GBox** вашим сертификатом.

### Вариант B: Локально на Mac (Xcode + Python 3)
```bash
git clone --recursive -j8 <ваш-репозиторий>
cd GhostGram-v2
cp build-system/ghostgram-configuration.example.json build-system/ghostgram-configuration.json
# Заполните api_id, api_hash, team_id, bundle_id
build-system/GGBuildRelease.sh 20001
```

---

## Проверка автотестов

```bash
python3 Ghostgram/Strings/check.py --strict
python3 build-system/Make/PostboxImportCheck.py
node --test push-relay/test/relay.test.mjs
python3 -m unittest discover -s push-bridge -p "test_*.py" -v
```
