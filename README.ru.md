<p align="center">
  <img src="Ghostgram/Features/Interface/Assets/AppIcons/Ghostgram-v2-banner.png" width="760" alt="Ghostgram v2">
</p>

<div align="center">
<p>
  Реворк от <b>Fuilex</b> (<a href="https://t.me/frayserboy1">@frayserboy1</a>)<br>
  Неофициальный клиент Telegram на iOS на базе Telegram 13.5 и Ghostgram
</p>

<p>
  <a href="https://github.com/Fuilex/GhostGram-v2/releases/latest">
    <img src="https://img.shields.io/github/v/release/Fuilex/GhostGram-v2?style=for-the-badge&logo=apple&logoColor=white&label=Release&color=111318" alt="Latest Release">
  </a>
  <a href="https://github.com/Fuilex/GhostGram-v2/releases">
    <img src="https://img.shields.io/github/downloads/Fuilex/GhostGram-v2/total?style=for-the-badge&label=Downloads&color=2AABEE" alt="Downloads">
  </a>
  <a href="https://t.me/frayserboy1">
    <img src="https://img.shields.io/badge/Telegram-@frayserboy1-26A5E4?style=for-the-badge&logo=telegram&logoColor=white" alt="Developer">
  </a>
  <a href="LICENSE">
    <img src="https://img.shields.io/badge/License-GPL%20v2-30363D?style=for-the-badge" alt="License">
  </a>
</p>

<p>
  <a href="README.md">English</a>
  &nbsp;|&nbsp;
  <b>Русский</b>
</p>

<p>
  <a href="https://github.com/Fuilex/GhostGram-v2/releases/latest"><b>Скачать IPA</b></a>
  &nbsp;|&nbsp;
  <a href="GHOSTGRAM_V2.md">Настройка пушей (Sideload)</a>
  &nbsp;|&nbsp;
  <a href="https://t.me/frayserboy1">Написать мне</a>
</p>

</div>

<br>

> [!TIP]
> Все настройки мода лежат в **Настройки -> Ghostgram** (работает и в обычных настройках, и в Settings v2 прямо под строкой **Мой профиль**)

## Что добавил и переделал в v2

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>Мини-плеер в док-баре и плейлист Apple Music (Бета)</h3>
      <code>Настройки -> Ghostgram -> Оформление -> Панели</code>
      <br><br>
      Таббар при скролле сворачивается в компактный плеер из жидкого стекла и открывает редизайн плейлиста в стиле Apple Music на чистом OLED черном фоне со 120Hz ProMotion пружинным морфом, встроенным плавающим Liquid Glass мини-управлением снизу (сворачивается в пилюлю при скролле), акцентным цветом, поиском, безлимитной подгрузкой и скачиванием всех треков в оффлайн
    </td>
    <td width="50%" valign="top">
      <h3>Полноценный локальный Premium</h3>
      <code>Настройки -> Ghostgram -> Оформление -> Профиль и Настройки</code>
      <br><br>
      Локальный Premium теперь реально применяет и сохраняет на устройстве эмодзи-статус (включая статус с таймером), цвет сообщений и ответов, фоновые эмодзи ответов и профиля, цветные теги папок и личные обои чатов без сброса после синка, плюс гибкие тумблеры (значок, иконки, аватарки, HD сторис, папки, ссылки, без рекламы, убрать новости) и кнопка сброса
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>Уведомления на sideload и студия аватарок</h3>
      <code>Настройки -> Ghostgram -> Еще -> Уведомления (Sideload)</code>
      <br><br>
      Локальные уведомления через легкий фоновый Keep-Alive (автоочистка прочитанного, фильтры, фикс открытия ТГК по тапу на пуш без «Ответов» и без спама <code>You have a new message</code>) или Web Push релей (<code>token_type = 10</code>), плюс настройка аватарки и иконки приложения на пуше с живым превью и оптимизация батареи
    </td>
    <td width="50%" valign="top">
      <h3>Плеер в профиле + освещение от NFT</h3>
      <code>Настройки -> Ghostgram -> Оформление -> Профиль и Настройки</code>
      <br><br>
      Большая карточка трека для обычного профиля и Profile v2 с обложкой, стилями (Telegram, жидкое стекло, блюр, градиент), освещением от NFT подарков в Profile v2 в стиле жидкого стекла, узорами из подарков/эмодзи и анимациями под звук
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>Размытие за контекстным меню</h3>
      <code>Настройки -> Ghostgram -> Оформление -> Панели -> Контекстное меню</code>
      <br><br>
      Ползунок настройки реального блюра за меню при зажатии сообщения от <code>0%</code> (вообще без блюра) до <code>150%</code>, сразу с реальным превью на твоих обоях и теме чата
    </td>
    <td width="50%" valign="top">
      <h3>Иконки в стиле жидкого стекла</h3>
      <code>Настройки -> Ghostgram -> Оформление -> Иконки -> Иконка приложения</code>
      <br><br>
      Переделал экран иконок в стиле жидкого стекла Apple с категориями (<code>Ghost</code>, <code>V2</code>, <code>Peek</code>, <code>Telegram</code>), плавными анимациями и 13 встроенными иконками Ghostgram плюс все иконки Telegram
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>Бейджик под Dynamic Island</h3>
      <code>Настройки -> Ghostgram -> Оформление -> Бейдж под островом</code>
      <br><br>
      Отдельный раздел с превью: лого + текст, только лого, твой <code>@username</code> или свой текст, настройка размера, логотипа, шрифта, цветов, подгонка ровно под островок (включена по умолчанию) и скрытие в панели задач
    </td>
    <td width="50%" valign="top">
      <h3>Список чатов, плашка бота и обновления</h3>
      <code>Оформление -> Список чатов</code> / <code>Еще -> О приложении</code>
      <br><br>
      Можно убрать серый фон у закрепленных чатов и архива или настроить его интенсивность от <code>0%</code> до <code>100%</code>, скрыть верхнюю плашку бота в чатах, убрать красный <code>!</code> в уведомлениях и проверять обновления с GitHub прямо под версией
    </td>
  </tr>
</table>

## Где что найти

| Функция | Где в настройках |
| :--- | :--- |
| Мини-плеер в док-баре, плейлист Apple Music (Бета) и оффлайн треки | `Настройки -> Ghostgram -> Оформление -> Панели` |
| Размытие за контекстным меню (`0%..150%`) | `Настройки -> Ghostgram -> Оформление -> Панели -> Контекстное меню` |
| Плеер в профиле и освещение NFT в Profile v2 | `Настройки -> Ghostgram -> Оформление -> Профиль и Настройки` |
| Локальный Premium (статус, цвета, теги папок, обои, сброс) | `Настройки -> Ghostgram -> Оформление -> Профиль и Настройки` |
| Серый фон закрепленных чатов и интенсивность | `Настройки -> Ghostgram -> Оформление -> Список чатов` |
| Убрать плашку бота в чатах | `Настройки -> Ghostgram -> Оформление -> Список чатов` |
| Экран иконок в стиле жидкого стекла | `Настройки -> Ghostgram -> Оформление -> Иконки -> Иконка приложения` |
| Бейдж под Dynamic Island | `Настройки -> Ghostgram -> Оформление -> Бейдж под островом` |
| Sideload уведомления, аватарка пушей и скрыть красный `!` | `Настройки -> Ghostgram -> Еще -> Уведомления (Sideload)` |
| Автопроверка и ручная проверка обновлений | `Настройки -> Ghostgram -> Еще -> О приложении` |

<details>
<summary><b>Базовые фишки Ghostgram</b></summary>
<br>

- **Приватность** (`Настройки -> Ghostgram -> Приватность`): режим призрака (не читать сообщения и сторис, скрыть печатает и онлайн, читать при действиях, исключения), отложенная отправка, анонимный режим, локальная подмена номера и профиля
- **Сообщения** (`Настройки -> Ghostgram -> Сообщения`): сохранение удаленных сообщений и истории правок с медиа, копирование и скрины в защищенных чатах, сохранение самоуничтожающихся медиа, перевод перед отправкой, автозамена слов, закладки, экспорт чатов в HTML и JSON
- **Безопасность** (`Настройки -> Ghostgram -> Безопасность`): пароль или Face ID на отдельные чаты, секретная папка, скрытие чатов на скринах, Face ID при смене аккаунта
- **Медиа и звонки** (`Настройки -> Ghostgram -> Медиа и звонки`): смена голоса и эквалайзер, расшифровка голосовых и кружков без Premium, AR маски, запись звонков, ускорение загрузок
- **Оформление** (`Настройки -> Ghostgram -> Оформление`): AMOLED тема и клавиатура, кастомные пузыри, свои шрифты, анимированный фон, снег, паки иконок, ID, DC и дата регистрации в профилях
- **Встроенный VPN** (`Настройки -> Ghostgram -> Еще`): VLESS подписки и серверы на Xray-core
- **Фиксы**: починил отправку файлов из Файлов, меню Поделиться и вставку медиа из буфера обмена

</details>

## Как поставить

1. Открываешь [Releases](https://github.com/Fuilex/GhostGram-v2/releases/latest) и качаешь последний `GhostGram-*.ipa`
2. Подписываешь и ставишь через **GBox**, **ESign**, **Feather** или любой другой сайдлоадер своим сертификатом
3. Чтобы настроить уведомления заходишь в **Настройки -> Ghostgram -> Еще -> Уведомления (Sideload)** или читаешь [GHOSTGRAM_V2.md](GHOSTGRAM_V2.md)

<details>
<summary><b>Сборка из исходников</b></summary>
<br>

Нужен macOS с Xcode и Python 3 (Bazel скачается сам) либо просто запускаешь `.github/workflows/build-ghostgram-v2.yml`

```sh
git clone --recursive -j8 https://github.com/Fuilex/GhostGram-v2.git
cd GhostGram-v2
cp build-system/ghostgram-configuration.example.json build-system/ghostgram-configuration.json
build-system/GGBuildRelease.sh 20021
```

</details>

## Ссылки

- Разработчик реворка: [@frayserboy1](https://t.me/frayserboy1) (Fuilex)
- Канал оригинального Ghostgram: [@ghostgrama](https://t.me/ghostgrama)
- Чат: [@ghostgramchat](https://t.me/ghostgramchat)
- Форум: [@ghostgramforum](https://t.me/ghostgramforum)

## Лицензия

[GNU GPL v2](LICENSE), как и исходники Telegram iOS, никак не связано с Telegram
