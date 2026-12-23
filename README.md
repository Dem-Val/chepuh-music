<div align="center">

<img src="assets/icon.png" alt="ChePuh Music" width="180" />

# ChePuh Music

### Музыкальный лаунчер для Windows с умной «Моей волной», тёмным OLED-дизайном, плавными переходами и совместным прослушиванием

<p>
  <a href="https://github.com/Dem-Val/chepuh-music/releases/latest"><img src="https://img.shields.io/github/v/release/Dem-Val/chepuh-music?style=for-the-badge&color=9b59ff&label=Релиз" alt="Последний релиз" /></a>
  <a href="https://github.com/Dem-Val/chepuh-music/releases"><img src="https://img.shields.io/github/downloads/Dem-Val/chepuh-music/total?style=for-the-badge&color=2b2d30&label=Скачиваний" alt="Скачивания" /></a>
  <a href="#лицензия"><img src="https://img.shields.io/badge/Лицензия-AGPLv3-2b2d30?style=for-the-badge" alt="Лицензия: AGPLv3" /></a>
</p>
<p>
  <img src="https://img.shields.io/badge/Windows%2010%2F11-0078D6?style=flat-square&logo=windows&logoColor=white" alt="Windows 10/11" />
  <img src="https://img.shields.io/badge/Flutter-02569B?style=flat-square&logo=flutter&logoColor=white" alt="Flutter" />
  <img src="https://img.shields.io/badge/Dart-0175C2?style=flat-square&logo=dart&logoColor=white" alt="Dart" />
</p>

[Скачать](#скачать) · [Возможности](#возможности) · [Совместное прослушивание](#совместное-прослушивание) · [Автообновление](#автообновление) · [Сборка из исходников](#сборка-из-исходников)

</div>

---

## Скачать

**[⬇️ Скачать ChePuhMusic-Setup.exe (последняя версия)](https://github.com/Dem-Val/chepuh-music/releases/latest/download/ChePuhMusic-Setup.exe)**

- **Один файл-установщик** — всё нужное уже внутри.
- **Без прав администратора** — ставится в `%LocalAppData%\Programs\ChePuh Music`.
- **Ярлыки** на рабочем столе и в меню «Пуск» с фирменной иконкой ChePuh Music.
- **Встроенные автообновления** — новые версии скачиваются и ставятся прямо из приложения.

Все версии и описания изменений доступны на странице [Releases](https://github.com/Dem-Val/chepuh-music/releases).

---

## Возможности

<table>
  <tr>
    <td width="50%" valign="top">
      <h3>«Моя волна» v3 и библиотека</h3>
      <ul>
        <li>Умный подбор треков по вкусу на основе SoundCloud, YouTube Music и ReccoBeats</li>
        <li>Режимы волны, запуск <b>«Волны по треку»</b> и фильтрация шума / неподходящих версий</li>
        <li>Кнопка <b>«Не нравится»</b> и автоматический учёт быстрых скипов</li>
        <li>Импорт плейлистов из <b>Яндекс Музыки</b>, Spotify, Apple Music, YouTube и CSV</li>
        <li>Кэширование, офлайн-загрузка треков и история прослушиваний</li>
      </ul>
    </td>
    <td width="50%" valign="top">
      <h3>Звук и плавные переходы (PulseSync)</h3>
      <ul>
        <li>Аудиодвижок <a href="https://github.com/ales-drnz/mpv_audio_kit"><code>mpv_audio_kit</code></a> (libmpv + FFmpeg DSP)</li>
        <li>Плавный crossfade с предзагрузкой следующего трека</li>
        <li>Плавное затухание в конце трека, на паузе, перемотке и при скипе</li>
        <li>10-полосный эквалайзер, выбор аудиоустройства и настройка скорости/тональности</li>
        <li>Таймер сна и режим запрета засыпания экрана</li>
      </ul>
    </td>
  </tr>
  <tr>
    <td width="50%" valign="top">
      <h3>Фирменное OLED-оформление</h3>
      <ul>
        <li>Фирменная тёмная <b>OLED-тема</b> по умолчанию + 5 дополнительных стилей на выбор</li>
        <li>Живой FFT-шейдер волны (30 / 60 / 120 FPS) с настройкой интенсивности</li>
        <li>Визуализатор <b>NCS Ring</b> и автоматическое затемнение ярких обложек (Auto-Blackout)</li>
        <li>Плавная смена обложек, полноэкранный режим с горячими клавишами (<code>Space</code>, <code>←</code>/<code>→</code>, <code>Z</code>, <code>F</code>, <code>Esc</code>)</li>
        <li>Локальный профиль (ник и своя аватарка) и синхронизированные тексты песен</li>
      </ul>
    </td>
    <td width="50%" valign="top">
      <h3>Десктоп-фишки для Windows</h3>
      <ul>
        <li>Удобный мини-плеер поверх окон с изменением размера, лайком и запоминанием позиции</li>
        <li>Живое превью и кнопки управления прямо в окне на панели задач Windows</li>
        <li>Глобальные горячие клавиши и управление из системного трея</li>
        <li>Чистый <b>Discord Rich Presence</b> с названием <b>ChePuh Music</b></li>
        <li>Встроенный <b>OBS-оверлей</b> (<code>http://127.0.0.1:&lt;порт&gt;/obs</code>)</li>
      </ul>
    </td>
  </tr>
</table>

---

## Совместное прослушивание

Слушай музыку синхронно с другом или компанией прямо в разделе **«Совместно»**:

- **Через интернет без своего сервера:** создаётся комната с 6-значным кодом, весь трафик защищён сквозным шифрованием (**AES-256-GCM**).
- **Напрямую в локальной сети:** поддержка LAN, **Radmin VPN** и **Tailscale** с автоматическим обходом прокси.
- Синхронизация очереди, воспроизведения и позиции трека, управление правами участников, чат и живые реакции на экране.

---

## Автообновление

ChePuh Music автоматически проверяет свежие релизы на GitHub при запуске:

1. При выходе новой версии появляется окно **«Доступно обновление»** со списком изменений.
2. Загруженный установщик проверяется по контрольной сумме **SHA-256** из `update.json`.
3. Нажмите **«Скачать и установить»** — приложение само закроется, обновится поверх текущей установки и снова запустится.

---

## Сборка из исходников

Требования: Flutter (Windows desktop), Inno Setup 6 (`ISCC.exe`), GitHub CLI (`gh`) для публикации релизов.

```powershell
# Локальная сборка Windows Release
flutter build windows --release

# Полный цикл релиза: сборка -> синхронизация папки -> установщик -> update.json -> GitHub Release
powershell -ExecutionPolicy Bypass -File "scripts\publish_release.ps1" -Version "2.1.1" -Notes "Описание изменений"
```

---

## Лицензия

Проект распространяется по лицензии **GNU AGPL-3.0**. ChePuh Music основан на открытом исходном коде [BeatBoss](https://github.com/TheVolecitor/BeatBoss).

> Все треки, обложки и медиаматериалы принадлежат их правообладателям. Приложение предназначено исключительно для некоммерческого использования.
