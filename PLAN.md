# carat — план: установка поверх запущенного приложения (Windows) и динамические библиотеки

Статус: реализовано в рабочем дереве, 2026-12-27 (§1, §2, §3; файлы
`libs.cr`, `processes.cr`, `build.cr`, `global_installer.cr`,
`project_installer.cr`, `prebuilt.cr`, `deploy.cr`, `apps.cr`,
`remover.cr`, `paths.cr`, `shard_meta.cr`, `cli.cr`, README). Проверено
на darwin end-to-end (synthetic shard с настоящей `.dylib`): system-проверка
отказывает с dlerror, ship → `shards/<name>/bin/` + symlink + rpath
`@loader_path`, запуск из другого cwd, project-режим, `.app`-бандл с
библиотекой, guard на запущенном бинарнике (PID), собственный exe
исключён, ship исчез в новой версии → возврат в `carat/bin`, remove чистит
всё. Windows-ветка компилируется (`--no-codegen --target
x86_64-pc-windows-msvc`); прогон PATH-скрипта/`.old`-танца на Windows-хосте —
после коммита. Переработан из v1: вместо `lib/<shard>` + wrapper-main +
dependency audit — одна схема `libs:` с двумя видами библиотек (system /
ship) и одним каталогом на шард.
Источник — разбор установки kodkod на Windows (`carat update` поверх
запущенного редактора) и падение `Kodkod::Voice::Sqlite::Error`.

## 0. Симптомы (kodkod 0.1.4, Windows 11, пользователь с не-ASCII профилем)

1. `LINK : fatal error LNK1201: ... kodkod.exe.pdb` при `carat update`,
   пока kodkod запущен. Crystal вызывает `cl /Fe ...\kodkod.exe.new`;
   PDB-имя выводится из базового имени → `kodkod.exe.pdb`, и он пишется
   в `~/.carat/bin` — туда, где лежит PDB установленного (и запущенного)
   приложения. `build_one` (`src/carat/build.cr:283`) компилирует прямо в
   `bin_dir`, стадирование через `.new` покрывает только exe; побочные
   файлы компилятора (`.pdb`, `_main.o3.obj`, DLL от `copy_dlls`)
   остаются в PATH-каталоге и конфликтуют с тем, что там уже есть.
2. `WARNING: OVERWRITING WITH NEW BINARY` печатается **до** сборки
   (`build.cr:290`) — при упавшей сборке вводит в заблуждение.
3. После успешного update запущенный старый процесс продолжает работать
   со старым бинарником (и с переименованным `.pdb`), пользователь не
   понимает, почему «ничего не поменялось».
4. `Kodkod::Voice::Sqlite::Error: libsqlite3 недоступна` на старте:
   `LoadLibraryA` с UTF-8 путём под CP1251 — починен в kodkod `fc55623`
   (`LoadLibraryExW`). Осталось: `sqlite3.dll` рядом с exe оказалась
   случайно (Crystal `copy_dlls`), контракта на это нет; dlopen-библиотеки
   (`kodkod_rec.dll`, `gigastt_ffi.dll`) с приложением не доставляются
   вовсе; под лаунчером cwd = `$HOME`, относительные пути не резолвятся.

## 1. Сборка в staging, в `bin_dir` — только готовые файлы (P1)

`build_one`:

- `crystal build -o <Paths.tmp_dir>/build-<name>-<hex>/<artifact>` —
  компилятор пишет exe, PDB и всё остальное в закрытый каталог (по
  каталогу на задачу: пул собирает конкурентно).
- После magic-bytes проверки — exe + компаньоны (§3, ship) в `out_dir`:
  `FileUtils.cp` (tmp и `--system`-каталог могут быть на разных
  устройствах) с существующим replace-танцем `build.cr:313-326` (delete →
  rename `.old` → rename staged), применённым к **каждому** перенесённому
  файлу (запущенный образ на Windows нельзя удалить, но можно
  переименовать).
- Staging удаляется в `ensure`.
- `WARNING: OVERWRITING` переносится после успешной валидации артефакта.

Затрагивает: `build.cr` (`build_one`), ничего в `BuildPool`.
`Prebuilt.place_binaries` уже идёт через tmp — не трогаем.
`Deploy` собирает в свой staging — не трогаем.

Проверка: synthetic shard, `carat update` при запущенном бинарнике на
Windows — succeeds, старый exe переименован в `.old`, новый стартует,
в `bin_dir` ничего кроме exe (+ ship) не появляется.

## 2. Guard на запущенный процесс (P2)

Молчаливый kill недопустим: kodkod — редактор с несохранёнными буферами.
Только Windows: там запущенный exe не заменить, старый процесс живёт
дальше со сдвинутыми файлами, и пользователь должен решить явно. На
Unix `replace_file` — атомарный rename, старый процесс держит старый
inode и продолжает работать, guard не нужен (`Processes.guard` — no-op).
Только детект + ошибка, никакого `--kill`.

- `Carat::Processes.running(paths : Array(String)) : Array({pid, path})`
  — Windows: PowerShell `Get-Process | ? { $_.Path -eq '<bin>' }`
  (`-ErrorAction SilentlyContinue`: `$_.Path` бросает на protected).
  Собственный exe (`Process.executable_path`) исключается — иначе
  `carat self update` заблокирует сам себя.
- `GlobalInstaller#install/#update` и `ProjectInstaller#run`: проверка
  **до** `crystal build` (после stage/promote). Нашли → `Error`:
  `kodkod.exe is running (PID 1234): close it and rerun`.
- README: секция «Updating a running app».

## 3. Динамические библиотеки: `libs:` (P1)

Принцип: у бинарника два вида динамических зависимостей, carat
обращается с ними по-разному. Третьего нет. Всё, что нужно бинарнику
и не входит в систему, лежит **рядом с ним**, и carat гарантирует:
каталог запуска = каталог установки.

```yaml
binaries:
  kodkod:
    main: src/kodkod.cr
    libs:                            # per-OS селектор как flags:, подчиняется all:/each:
      system:                        # должна быть в системе ДО установки — carat проверяет
        linux:  [libsqlite3.so.0]
        darwin: [libsqlite3.dylib]
      ship:                          # файлы шарда — кладутся рядом с бинарником
        windows: [ext/sqlite3.dll, ext/kodkod_rec.dll, ext/gigastt_ffi.dll]
        "*":     [ext/libkodkod_rec.so]
    launchers: {menu: true, desktop: true, args: [--no-dir]}
```

| `libs:`                 | Бинарник                       | Запись в PATH                            |
| ----------------------- | ------------------------------ | ---------------------------------------- |
| нет                     | `carat/bin/<name>` (как ныне)  | сам файл                                 |
| только `system`         | `carat/bin/<name>`             | сам файл                                 |
| есть `ship` под нашу ОС | `carat/shards/<shard>/bin/`    | Unix: symlink в `carat/bin`; Windows: каталог в PATH |

### `system:` — проверка до установки, fail fast

- `ShardMeta::LibsSpec` (`system`/`ship` как `YAML::Any?`, резолв через
  `select_flag_list` per-OS).
- `Carat.check_system_libs(meta, os)` — probe **тем же способом, каким
  будет грузить приложение**: Unix `dlopen(name, RTLD_LAZY)` →
  `dlclose`; Windows `LoadLibraryW(name)` → `FreeLibrary`. Голое имя
  дополняется префиксом/расширением платформы (`lib<name>.so` / `.dylib`
  / `<name>.dll`). Не всё найдено → `Error`, ничего не ставится и не
  собирается:
  `kodkod requires system library sqlite3.dll — install it first
  (shard.yml: binaries.kodkod.libs.system.windows)`.
- Вызов — после stage, до `install_dependencies` и Prebuilt/build (как
  `check_writable_dir`). Почему dlopen, а не `ldconfig`/поиск по
  каталогам: проверяем ровно то, что увидит приложение (rpath, PATH,
  System32, версия).

### `ship:` — каталог на шард, бинарник + библиотеки вместе

```
~/.carat/shards/<shard>/bin/         user — стабильный, НЕ по версии
/usr/local/lib/carat/<shard>/bin/    --system
./.carat/bin/                        project — один проект, DLL рядом, отдельный каталог не нужен
```

- Список per-OS — записи трёх видов: путь (`ext/foo.dll`, файл шарда,
  нет — ошибка автора), **имя** (`sqlite3.dll` — требование: файл обязан
  оказаться рядом, его даёт `copy_dlls` или prebuilt-архив; carat
  проверяет ДО укладки — нет → Error, архив без него → откат на сборку),
  глоб (`ext/*gigastt_ffi*`, опционально).
- Авто (Windows): link-time DLL, которые crystal `copy_dlls` положил в
  staging рядом с exe, уходят в ship; необъявленные тоже. С §1
  тривиально — staging чистый.
- Запись в PATH:
  - **Unix**: symlink `carat/bin/<name>` → `../shards/<shard>/bin/<name>`;
    при source-сборке carat добавляет `-Wl,-rpath,$ORIGIN` в link_flags —
    `ld.so`/`dyld` резолвят реальный путь, `$ORIGIN` = каталог с
    библиотеками; покрывает и link-time, и `dlopen` по имени. Автору
    помнить не надо.
  - **Windows**: symlink не помогает (лоадер ищет относительно пути
    **запуска**, не реального файла) и требует прав → каталог
    `shards\<shard>\bin` добавляется в user PATH (Machine для
    `--system`) — тем же идемпотентным PowerShell, что
    `after_system_install` для `carat\bin`. Exe запускается прямо
    оттуда, DLL рядом: каталог exe первый в поиске, работают и
    link-time (sqlite3.dll), и dlopen по имени.
- Все каналы — через одну функцию `Carat.place_binary(exe, companions,
  dest_dir)`:
  - `build_one` (после §1): exe + ship → dest.
  - `Prebuilt`: `<name>` + `*.dll/*.so/*.dylib` рядом (или в `lib/`
    архива) → dest.
  - `Deploy`: в `<release>/`, rpath `$ORIGIN`; `current`-симлинк —
    ld.so берёт реальный путь.
  - `Apps` (`launchers:`): лаунчеры ссылаются на **реальный** exe в
    каталоге шарда; `.app` — копия exe + ship в `Contents/MacOS/`
    (`@loader_path` = MacOS); в `.lnk` добавляется
    `$s.WorkingDirectory = <каталог exe>`, в `.desktop` — `Path=`
    (закрывает «не видит файлов» под лаунчером).
  - `Remover`: `rm -rf shards/<shard>/bin` (sources в identity-каталогах
    не трогаются), symlink, Windows PATH-запись — детерминированно: PS
    вырезает ровно этот каталог из User (или Machine для `--system`)
    PATH, тем же скриптом, что добавляет.
- В новой версии `ship` исчез — install удаляет старый
  `shards/<shard>/bin`, symlink и PATH-запись, бинарник возвращается в
  `carat/bin`. `place_binary` всегда приводит раскладку к текущему `libs:`.
- Update поверх запущенного exe на Windows — существующий `.old`-танец
  (`build.cr:317-324`); symlink/PATH не меняются, каталог стабильный.
- Windows PATH: запись видна только новым процессам (`SetEnvironmentVariable`
  шлёт `WM_SETTINGCHANGE`, открытые терминалы — нет). carat добавляет
  каталог и в `ENV["PATH"]` текущего процесса и печатает «restart your
  shell». PATH — разделяемый ресурс: чужой `setx` может обрезать;
  повторный `carat install` восстанавливает (скрипт идемпотентен).

### Ограничения — ответственность автора, в README

- Windows: PATH нужен только для **запуска** exe по имени; DLL ищется в
  каталоге exe (первый в поиске), от PATH не зависит — поэтому схема
  устойчива к чужим `sqlite3.dll` в PATH.
- macOS, link-time shipped `.dylib`: exe помнит install name библиотеки,
  вшитый при её сборке. Автор должен собрать её с
  `-install_name @rpath/<name>.dylib`, иначе exe ищет абсолютный путь
  машины автора. Для `dlopen` по имени не важно.
- Linux, link-time shipped `.so`: exe помнит SONAME (`libfoo.so.1`) —
  файл рядом с exe должен называться так же (или симлинк `.so.1` → `.so`).
- macOS symlink: `Process.executable_path` может вернуть путь симлинка
  (`carat/bin/<name>`), не реальный. Приложению, ищущему ассеты
  относительно exe — `File.real_path(Process.executable_path)`.
- Prebuilt-архив без DLL — проблема CI автора; пользователь может
  `--build`. Конвенция: `<name>` + библиотеки рядом (или `lib/`).
- `system:` проверяется dlopen'ом из carat — для системных библиотек это
  тот же поиск, что у приложения (rpath приложения не нужен).
- README: секция «Dynamic libraries: `libs:`» — system vs ship,
  три случая из таблицы, portable-конвенция остаётся для ассетов.

### Что сознательно НЕ делаем

- Общий `carat/lib` на все шарды — version hell (libssl 1.1 vs 3, icu),
  чьё-файл-при-uninstall (refcount), DLL planting между приложениями.
- DLL в `carat/bin` — коллизии имён между шардами, последний выиграл.
- wrapper-main / `SetDllDirectoryW` — не нужен: каталог exe первый в
  поиске.
- Dependency audit (PE/ELF/Mach-O парсеры) — `system` проверяется
  dlopen'ом, link-time на Windows покрывается `copy_dlls`-автодетектом.
- Отказ для Windows link-time DLL — просто шипим рядом.

## 4. Порядок и стиль

§1 → §3 → §2. §1 маленький и даёт чистый staging для автодетекта §3.
Коммиты — по одному на пункт, в стиле репозитория (длинное английское
описание: что было сломано → что изменено → как проверено). Проверка
каждого пункта — synthetic shard; §1 и Windows-часть §3 — на
Windows-хосте.

## Сделано

- Windows-ярлыки: путь `.lnk` без кавычек в PowerShell → `ps_quote`
  возвращает PS-литерал, `created.clear` при неудаче (`bf821e0`).

## Открытые вопросы

- macOS `Process.executable_path` через symlink может вернуть путь
  симлинка, не реальный: CLI с ассетами относительно exe без
  `File.real_path` ищет в `carat/bin`. GUI не затронуты (лаунчеры →
  реальный путь). README: используйте `File.real_path`.
- Issue с Windows (упомянут автором 2026-12-27): через API не виден —
  0 issues/PR в `OrelSokolov/carat.cr`. Добавить сюда, когда появится.
- kodkod CI (`fc55623`): Windows и Linux джобы красные и на предыдущем
  коммите — Windows падает на шаге Install Crystal (`build.yml:104`),
  Linux — рано в `Build & pack`; до компиляции не доходит, к `dl.cr` не
  относится. Логи без `gh`/токена недоступны.
- `Pointer(Void).new(-1)` deprecation в kodkod `src/voice/sqlite.cr:29` —
  предупреждение компилятора, kodkod-сторона.
- `libgigastt_ffi not found in C:/Users/Олег/.carat/shards/kodkod/gigastt`
  — `GIGASTT_DIR` в Rakefile kodkod относительный; вопрос kodkod: путь
  надо резолвить относительно `Process.executable_path`, не cwd.
- `\2022` → `022`, `\10` → `0` в путях MSVC в логе — артефакт вставки в
  терминале (съеденные `\2`/`\1`), не баг carat.
