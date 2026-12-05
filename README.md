# OpenXRay Linux Setup

Неофициальный установщик движка **OpenXRay** и лаунчер для запуска с
лицензионной копией **S.T.A.L.K.E.R. — Call of Pripyat** или **Clear Sky**
на Linux. Проект использует исходники
[OpenXRay/xray-16](https://github.com/OpenXRay/xray-16), но не является
его частью.

Проект не скачивает, не содержит и не распространяет игровые ресурсы.
Нужна легально приобретённая игра. Установщик только подключает каталоги
`levels`, `localization`, `mp`, `patches`, `resources`, которые уже есть
у пользователя.

## Что делает проект

1. Определяет дистрибутив Linux, его версию, архитектуру, libc и доступный
   пакетный менеджер.
2. Ищет готовый пакет движка для этой системы и устанавливает его штатным
   менеджером: `apt`, `dnf`, `zypper`, `pacman`, `apk`, `rpm-ostree`.
3. Если готового пакета нет или он не установился, предлагает собрать
   нативный пакет движка из исходников `xray-16` и установить его штатным
   менеджером. Если упаковка для системы недоступна, движок собирается
   локально в `~/.local/opt/openxray`.
4. Ищет лицензионные ресурсы игры в стандартных каталогах Steam/GOG и
   подключает их к движку. Если найти не удалось — просит указать путь.

`install.sh` ставит только инструменты (`setup` и `launcher`). Движок
ставится отдельно командой `setup`. Такое разделение позволяет обновлять
инструменты, движок и ресурсы независимо.

## Отношение к OpenXRay

Это независимый проект: установщик, лаунчер и сборочные скрипты для Linux.
Он не является форком, официальной частью или подпроектом
[OpenXRay/xray-16](https://github.com/OpenXRay/xray-16) и не аффилирован
с командой OpenXRay или GSC Game World.

Движок собирается из исходников репозитория `OpenXRay/xray-16` (по
умолчанию тег `2921-january-2025-rc1`) либо устанавливается из пакетов,
собранных из этих исходников. Пакеты содержат движок и его служебные
данные; игровые ресурсы в них не входят.

Права на движок и игру принадлежат GSC Game World. Лицензия движка —
`GSC Game World proprietary`: распространение бинарников разрешено без
коммерческого использования и с сохранением copyright notice и
disclaimer. Текст лицензии находится в
`dist/release/LICENSE-OpenXRay.txt`. MIT-лицензия проекта (`LICENSE`)
относится только к скриптам и документации и не перелицензирует движок
или игру.

## Требования

- Linux с `glibc` или `musl`.
- Один из пакетных менеджеров: `apt`/`dpkg`, `dnf`/`yum`/`rpm-ostree`,
  `zypper`/`rpm`, `pacman`, `apk`.
- Права на установку системного пакета: `sudo`, `doas`, `pkexec` или
  запуск от root в контейнере.
- Лицензионная копия Call of Pripyat или Clear Sky.
- Для сборки из исходников: `git`, `cmake`, `make`, компилятор C/C++,
  зависимости движка и инструменты упаковки (`dpkg-deb`/`dpkg-dev`,
  `rpmbuild`/`rpm-build`, `makepkg`/`fakeroot` или `abuild`). Установщик
  попробует поставить их сам.

`setup` не нужно запускать целиком через `sudo`: права применяются только к
отдельным командам пакетного менеджера. Запуск от root по умолчанию
запрещён.

## Быстрый старт

```sh
cd OpenXRay
./install.sh
export PATH="$HOME/.local/bin:$PATH"
setup
launcher
```

`install.sh` ставит инструменты в `~/.local`. Если этого
каталога нет в `PATH`, используйте полный путь:

```sh
~/.local/bin/setup
~/.local/bin/launcher
```

## Команды

### setup

```text
setup [опции]

--game cop|cs          Call of Pripyat (по умолчанию) или Clear Sky
--build                собрать пакет движка из исходников xray-16
--reinstall            переустановить движок
--resources PATH       каталог лицензионной игры
--uninstall            удалить установленное этим скриптом
-y, --yes              не задавать вопросов
-v                     подробный вывод
--version              версия установщика
-h, --help             справка
```

По умолчанию `setup` сначала использует уже установленный движок, затем
пробует готовый пакет, а при неудаче спрашивает разрешение на сборку из
исходников. В неинтерактивном режиме вместо вопроса выводится команда
`setup --build`.

### launcher

```text
launcher [опции] [-- аргументы движка]

--game cop|cs          Call of Pripyat (по умолчанию) или Clear Sky
-v                     подробный вывод
-h, --help             справка
```

Лаунчер ничего не устанавливает, не скачивает и не копирует. Он читает
конфиг, созданный `setup`, проверяет движок и ресурсы и запускает игру.

## Пакеты движка

Список готовых пакетов находится в
`lib/openxray/openxray-packages.tsv` (после `install.sh` —
`~/.local/share/openxray/lib/openxray/openxray-packages.tsv`). Ссылки на
пакеты вставляются в этот файл: одна строка на дистрибутив, версию и
архитектуру. `setup` сам выбирает подходящую строку и устанавливает пакет
штатным менеджером.

Формат строки (разделитель — табуляция, не `|`):

```text
id<TAB>version<TAB>arch<TAB>format<TAB>file<TAB>sha256<TAB>package
```

В реальном файле вместо `<TAB>` должен быть символ табуляции. Первая
строка файла — заголовок, `setup` её пропускает.

- `id` — `ID`, токен из `ID_LIKE`, семейство (`debian`, `fedora`, `suse`,
  `arch`, `alpine`) или `any`;
- `version` — `VERSION_ID`, кодовое имя, `rolling` или `*`;
- `arch` — `x86_64`, `amd64`, `aarch64`, `arm64`, `*` и т. п.;
- `format` — `deb`, `rpm`, `pkg.tar.zst`, `apk`;
- `file` — полный URL пакета или путь относительно списка;
- `sha256` — контрольная сумма файла; `-` отключает проверку, но это
  не рекомендуется;
- `package` — имя установленного пакета для удаления через менеджер.

Если для системы нет подходящей строки, `setup` предлагает собрать
нативный пакет из исходников. Для Debian/Ubuntu это `.deb` через CPack,
для Fedora/RHEL/openSUSE — `.rpm` через CPack, для Arch — `pkg.tar.zst`
через `makepkg`, для Alpine — `.apk` через `abuild`. Собранный пакет
ставится тем же менеджером, что и готовый.

Если нативный пакет собрать нельзя (Gentoo, NixOS, immutable-системы и
read-only `/usr`), движок собирается локально и работает из
`~/.local/opt/openxray`.

Подробности: [docs/PACKAGES.md](docs/PACKAGES.md).

## Ресурсы игры

Установщик ищет каталог, в котором есть все обязательные подкаталоги:

```text
levels  localization  mp  patches  resources
```

Поиск идёт по стандартным местам Steam, GOG, `~/Downloads` и каталогам
`GSC Game World`. Если найдено несколько вариантов, установщик предложит
выбрать. Если ничего не найдено, он попросит путь вручную.

```sh
setup --resources '/путь/к/S.T.A.L.K.E.R. - Call of Pripyat'
```

Ресурсы размещаются в:

```text
$XDG_DATA_HOME/GSC Game World/S.T.A.L.K.E.R. - Call of Pripyat
$XDG_DATA_HOME/GSC Game World/S.T.A.L.K.E.R. - Clear Sky
```

Обычно `$XDG_DATA_HOME` — это `~/.local/share`. По умолчанию создаются
символические ссылки; если файловая система их не поддерживает, данные
копируются. GOG-раскладка `localization/En/*.db` разворачивается в
`localization/*.db`.

Сохранения и `user.ltx` находятся внутри целевого каталога и не
перезаписываются:

```text
.../_appdata_/savedgames
.../_appdata_/user.ltx
```

## Поддерживаемые системы

| Семейство | Примеры | Формат | Менеджер |
| --- | --- | --- | --- |
| Debian | Debian, Ubuntu, Mint, Pop!_OS, Kali | `deb` | `apt`, `dpkg` |
| Fedora | Fedora, RHEL, Rocky, Alma, Nobara | `rpm` | `dnf`, `yum`, `rpm` |
| openSUSE | openSUSE, SLES | `rpm` | `zypper`, `rpm` |
| Arch | Arch, Manjaro, EndeavourOS, Omarchy | `pkg.tar.zst` | `pacman` |
| Alpine | Alpine, postmarketOS | `apk` | `apk` |
| Immutable Fedora | Silverblue, Kinoite, Bazzite | `rpm` | `rpm-ostree` + перезагрузка |
| Gentoo | Gentoo, Funtoo | — | локальная сборка |
| NixOS | NixOS | — | локальная сборка |

Готовые пакеты собраны для конкретных поколений дистрибутивов и версий
`glibc`; точные версии и различия ABI библиотек перечислены в
[docs/SUPPORT-MATRIX.md](docs/SUPPORT-MATRIX.md).

Для Gentoo и NixOS готовый бинарный пакет не используется: эти системы
сами собирают пакеты из исходников, поэтому `setup --build` собирает
движок локально в `~/.local/opt/openxray`. На immutable-системах
(например, Silverblue или SteamOS) готовый rpm ставится через
`rpm-ostree`, а сборка из исходников выполняется локально. На системах с
обычным записываемым `/usr` (Debian, Fedora, openSUSE, Arch, Alpine)
`setup --build` создаёт и устанавливает нативный пакет через штатный
менеджер.

Подробная матрица: [docs/SUPPORT-MATRIX.md](docs/SUPPORT-MATRIX.md).

## Куда устанавливается

| Что | Путь |
| --- | --- |
| Инструменты | `~/.local/bin/setup`, `~/.local/bin/launcher` |
| Библиотеки установщика | `~/.local/share/openxray/lib/openxray` |
| Конфиг лаунчера | `$XDG_CONFIG_HOME/openxray/config` |
| Состояние установки | `$XDG_STATE_HOME/openxray/state` |
| Журнал | `$XDG_STATE_HOME/openxray/install.log` |
| Кэш пакетов | `$XDG_CACHE_HOME/openxray/packages` |
| Движок из пакета (готового или собранного) | `/usr`, ставится менеджером |
| Локальная сборка без упаковки | `~/.local/opt/openxray` |
| Ресурсы игры | `$XDG_DATA_HOME/GSC Game World/...` |

## Удаление

Сначала удалите движок и ссылки на ресурсы, затем инструменты:

```sh
setup --uninstall
./install.sh --uninstall
```

`setup --uninstall` удаляет только то, что установил сам: системный пакет
движка, управляемые ссылки, ярлык, иконку, конфиг и состояние. Игровые
данные и сохранения не удаляются.

## Документация

- [docs/ARCHITECTURE.md](docs/ARCHITECTURE.md) — устройство проекта и поток
  установки.
- [docs/SUPPORT-MATRIX.md](docs/SUPPORT-MATRIX.md) — дистрибутивы, форматы и
  ограничения.
- [docs/PACKAGES.md](docs/PACKAGES.md) — список пакетов и требования к ним.
- [docs/TROUBLESHOOTING.md](docs/TROUBLESHOOTING.md) — диагностика ошибок.

## Лицензия

Скрипты, документация и упаковка проекта распространяются по MIT
(`LICENSE`). Это не относится к движку: он распространяется по лицензии
GSC Game World proprietary (`dist/release/LICENSE-OpenXRay.txt`), без
коммерческого использования и с сохранением copyright notice и
disclaimer. Игровые ресурсы, торговые марки и права на игру принадлежат
GSC Game World и в проект не входят.
