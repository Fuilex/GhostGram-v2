<div align="center">

<img src="Ghostgram/Features/Interface/Assets/AppIcons/Ghost-readme.png" width="116" height="116" alt="GhostGram v2">

<h1>GhostGram v2</h1>

<p>
  реворк от <b>Fuilex</b> (<a href="https://t.me/frayserboy1">@frayserboy1</a>)<br>
  неофициальный клиент telegram на ios на базе telegram 13.5 и ghostgram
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
> все настройки мода лежат в **Настройки -> Ghostgram** (работает и в обычных настройках, и в Settings v2 прямо под строкой **Мой профиль**)

## что добавил и переделал в v2

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>мини плеер в док баре</h3>
      <code>Настройки -> Ghostgram -> Оформление -> Панели</code>
      <br><br>
      таббар при скролле плавно сворачивается в компактный плеер из жидкого стекла, а плейлист открывается и закрывается пружинной анимацией, в настройках можно выбрать стандартный размер док бара, анимацию и размер плейлиста
    </td>
    <td width="50%" valign="top">
      <h3>плеер в профиле + освещение от nft</h3>
      <code>Настройки -> Ghostgram -> Оформление -> Профиль и Настройки</code>
      <br><br>
      большая карточка трека для обычного профиля и profile v2 с обложкой, стилями (telegram, жидкое стекло, блюр, градиент), освещением от nft подарков в profile v2 в стиле жидкого стекла, узорами из подарков/эмодзи и анимациями под звук
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>размытие за контекстным меню</h3>
      <code>Настройки -> Ghostgram -> Оформление -> Панели -> Контекстное меню</code>
      <br><br>
      ползунок настройки реального блюра за меню при зажатии сообщения от <code>0%</code> (вообще без блюра) до <code>150%</code>, сразу с реальным превью на твоих обоях и теме чата
    </td>
    <td width="50%" valign="top">
      <h3>иконки в стиле жидкого стекла</h3>
      <code>Настройки -> Ghostgram -> Оформление -> Иконки -> Иконка приложения</code>
      <br><br>
      переделал экран иконок в стиле жидкого стекла apple с категориями (<code>Ghost</code>, <code>V2</code>, <code>Peek</code>, <code>Telegram</code>), плавными анимациями и 13 встроенными иконками ghostgram плюс все иконки telegram
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>уведомления на sideload и батарея</h3>
      <code>Настройки -> Ghostgram -> Еще -> Уведомления (Sideload)</code>
      <br><br>
      локальные уведомления через легкий фоновый keep alive (с аватарками, автоочисткой прочитанного, фильтрами и без спама <code>You have a new message</code>) или web push релей (<code>token_type = 10</code>) в bark, ntfy и webhook, плюс оптимизация нагрева и батареи
    </td>
    <td width="50%" valign="top">
      <h3>бейджик под dynamic island</h3>
      <code>Настройки -> Ghostgram -> Оформление -> Бейдж под островом</code>
      <br><br>
      отдельный раздел с превью: лого + текст, только лого, твой <code>@username</code> или свой текст, настройка размера, логотипа, шрифта, цветов, подгонка ровно под островок (включена по умолчанию) и скрытие в панели задач
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>список чатов и плашка бота</h3>
      <code>Настройки -> Ghostgram -> Оформление -> Список чатов</code>
      <br><br>
      можно полностью убрать серый фон у закрепленных чатов и архива или настроить его интенсивность от <code>0%</code> до <code>100%</code>, плюс тумблер чтобы убрать верхнюю плашку бота в чатах
    </td>
    <td width="50%" valign="top">
      <h3>локальный premium и обновления</h3>
      <code>Оформление -> Профиль и Настройки</code> / <code>Еще -> О приложении</code>
      <br><br>
      гибкий локальный premium по тумблерам (значок, иконки, аватарки, hd сторис, папки, ссылки, без рекламы, убрать новости), скрытие красного <code>!</code> в настройках уведомлений и проверка обновлений с github прямо под версией
    </td>
  </tr>
</table>

## где что найти

| функция | где в настройках |
| :--- | :--- |
| мини плеер в док баре и анимация плейлиста | `Настройки -> Ghostgram -> Оформление -> Панели` |
| размытие за контекстным меню (`0%..150%`) | `Настройки -> Ghostgram -> Оформление -> Панели -> Контекстное меню` |
| плеер в профиле и освещение nft в profile v2 | `Настройки -> Ghostgram -> Оформление -> Профиль и Настройки` |
| гибкий локальный premium | `Настройки -> Ghostgram -> Оформление -> Профиль и Настройки` |
| серый фон закрепленных чатов и интенсивность | `Настройки -> Ghostgram -> Оформление -> Список чатов` |
| убрать плашку бота в чатах | `Настройки -> Ghostgram -> Оформление -> Список чатов` |
| экран иконок в стиле жидкого стекла | `Настройки -> Ghostgram -> Оформление -> Иконки -> Иконка приложения` |
| бейдж под dynamic island | `Настройки -> Ghostgram -> Оформление -> Бейдж под островом` |
| sideload уведомления и скрыть красный `!` | `Настройки -> Ghostgram -> Еще -> Уведомления (Sideload)` |
| автопроверка и ручная проверка обновлений | `Настройки -> Ghostgram -> Еще -> О приложении` |

<details>
<summary><b>базовые фишки ghostgram</b></summary>
<br>

- **приватность** (`Настройки -> Ghostgram -> Приватность`): режим призрака (не читать сообщения и сторис, скрыть печатает и онлайн, читать при действиях, исключения), отложенная отправка, анонимный режим, локальная подмена номера и профиля
- **сообщения** (`Настройки -> Ghostgram -> Сообщения`): сохранение удаленных сообщений и истории правок с медиа, копирование и скрины в защищенных чатах, сохранение самоуничтожающихся медиа, перевод перед отправкой, автозамена слов, закладки, экспорт чатов в html и json
- **безопасность** (`Настройки -> Ghostgram -> Безопасность`): пароль или face id на отдельные чаты, секретная папка, скрытие чатов на скринах, face id при смене аккаунта
- **медиа и звонки** (`Настройки -> Ghostgram -> Медиа и звонки`): смена голоса и эквалайзер, расшифровка голосовых и кружков без premium, ar маски, запись звонков, ускорение загрузок
- **оформление** (`Настройки -> Ghostgram -> Оформление`): amoled тема и клавиатура, кастомные пузыри, свои шрифты, анимированный фон, снег, паки иконок, id, dc и дата регистрации в профилях
- **встроенный vpn** (`Настройки -> Ghostgram -> Еще`): vless подписки и серверы на xray core
- **фиксы**: починил отправку файлов из файлов, меню поделиться и вставку медиа из буфера обмена

</details>

## как поставить

1. открываешь [Releases](https://github.com/Fuilex/GhostGram-v2/releases/latest) и качаешь последний `GhostGram-*.ipa`
2. подписываешь и ставишь через **GBox**, **ESign**, **Feather** или любой другой сайдлоадер своим сертификатом
3. чтобы настроить уведомления заходишь в **Настройки -> Ghostgram -> Еще -> Уведомления (Sideload)** или читаешь [GHOSTGRAM_V2.md](GHOSTGRAM_V2.md)

<details>
<summary><b>сборка из исходников</b></summary>
<br>

нужен macos с xcode и python 3 (bazel скачается сам) либо просто запускаешь `.github/workflows/build-ghostgram-v2.yml`

```sh
git clone --recursive -j8 https://github.com/Fuilex/GhostGram-v2.git
cd GhostGram-v2
cp build-system/ghostgram-configuration.example.json build-system/ghostgram-configuration.json
build-system/GGBuildRelease.sh 20018
```

</details>

## ссылки

- разработчик реворка: [@frayserboy1](https://t.me/frayserboy1) (Fuilex)
- канал оригинального ghostgram: [@ghostgrama](https://t.me/ghostgrama)
- чат: [@ghostgramchat](https://t.me/ghostgramchat)
- форум: [@ghostgramforum](https://t.me/ghostgramforum)

## лицензия

[GNU GPL v2](LICENSE), как и исходники telegram ios, никак не связано с telegram
