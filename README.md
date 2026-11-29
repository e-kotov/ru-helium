# ru-helium

Профиль «ru» в браузере [Helium](https://helium.computer) на macOS для
российских сайтов. Скрипт добавляет сертификат Минцифры (Russian Trusted Root
CA) только в этот профиль и только для сайтов в зонах `.ru`, `.рф` и `.su` и
нескольких сайтов российских банков на `.com` (список ниже). Остальные профили Helium, связка ключей macOS и другие программы не
затрагиваются.

## Установка

1. Откройте программу «Терминал»: нажмите <kbd>⌘ Command</kbd> + <kbd>Пробел</kbd>,
   введите «Терминал» (или «Terminal») и нажмите <kbd>Return</kbd>. Другой
   способ: Finder → Программы → Утилиты → Терминал.

   ![Command + Пробел, «Терминал», Return](docs/step1-spotlight.svg)

2. Скопируйте команду ниже, вставьте её в окно Терминала
   (<kbd>⌘ Command</kbd> + <kbd>V</kbd>) и нажмите <kbd>Return</kbd>:

   ```bash
   curl -fsSL https://github.com/e-kotov/ru-helium/releases/latest/download/install.sh -o "$TMPDIR/ru-helium.sh" && bash "$TMPDIR/ru-helium.sh"
   ```

3. Если Helium не установлен, скрипт предложит установить его; если Helium
   открыт — спросит, можно ли его закрыть. В обоих случаях нажмите
   <kbd>Return</kbd> (это значит «да»). Пока скрипт работает (около минуты), не
   открывайте Helium. Когда появится «Готово», Терминал можно закрыть. При
   первом запуске Helium macOS может спросить, открыть ли его, — нажмите
   «Открыть».

   ![Команда в Терминале, ответ, «Готово»](docs/step2-terminal.svg)

Команда загружает последнюю проверенную версию скрипта со страницы
[Releases](https://github.com/e-kotov/ru-helium/releases). Запускать так
скрипты из интернета обычно не стоит. Здесь весь код открыт — прочитайте
[install.sh](install.sh) перед запуском.

Профиль «ru» выбирается кнопкой профиля в правом верхнем углу окна Helium.

## Обновление

Чтобы получить новую версию (например, новый список разрешённых сайтов),
выполните ту же команду ещё раз. Она обновит профиль «ru» и все другие профили,
в которые сертификат уже добавлен, — например, если вы переименовали «ru».
Имена, цвета и настройки этих профилей не меняются.

Добавить или обновить сертификат в любом другом профиле можно по его имени — так,
как оно написано в меню профилей Helium (здесь «Мой профиль»):

```bash
curl -fsSL https://github.com/e-kotov/ru-helium/releases/latest/download/install.sh -o "$TMPDIR/ru-helium.sh" && bash "$TMPDIR/ru-helium.sh" --profile="Мой профиль"
```

Так меняется только сертификат в этом профиле; имя, цвет и другие настройки
остаются как были.

## При первом открытии профиля «ru»

Helium покажет свою страницу приветствия. Скрипт её не заполняет: поисковик
Helium выбрать из скрипта не даёт (эта настройка защищена от изменений
извне), а согласие на сервисы Helium — ваше решение. Нажмите «Настроить»,
чтобы выбрать сами (кнопка «По умолчанию» включает все сервисы Helium,
в том числе автоматические обновления). Рекомендуем:

- **Поисковая система** — например, Startpage: показывает результаты Google и
  Bing, не передавая им ваши данные (по словам Startpage).
- **Сервисы Helium** — включить: через них загружаются и обновляются
  расширения, обновляются списки фильтров uBlock Origin и сам Helium. Без
  них Helium не делает никаких запросов, но и эти функции не работают.
- **!bangs** (быстрый поиск на сайтах, например `!w` для Википедии) — по
  желанию.

## Что делает скрипт

- Если Helium не установлен, спрашивает, установить ли его. Если есть
  [Homebrew](https://brew.sh), ставит Helium через него. Если нет — скачивает
  Helium с [официальной страницы на GitHub](https://github.com/imputnet/helium-macos/releases/latest)
  (на неё ведёт [helium.computer](https://helium.computer)), проверяет, что он
  подписан разработчиком Helium (imput LLC) и одобрен Apple, и копирует его в
  «Программы» (или в «Программы» вашей личной папки, если в общие нет доступа).
  Если вы ответили «нет» или загрузка не удалась, объясняет, как установить
  Helium вручную с helium.computer.
- Скачивает сертификат с [gu-st.ru](https://gu-st.ru/content/lending/russian_trusted_root_ca_pem.crt)
  и сверяет отпечаток SHA-256:
  `d26d2d0231b7c39f92cc738512ba54103519e4405d68b5bd703e9788ca8ecf31`.
- Создаёт в Helium профиль «ru» красного цвета.
- Добавляет сертификат только в этот профиль — так же, как это делается вручную
  в `helium://certificate-manager`: «доверять» и только для имён в `.ru`,
  `.рф` (`xn--p1ai`) и `.su`, а также для сайтов (и их поддоменов)
  `sberbank.com`, `sberbank-cib.com`, `vtb.com`, `alfabank.com`,
  `alfa-bank.com`, `bspb.com` и `moex.com` — российских банков и Московской
  биржи, которые используют сертификаты Минцифры и на `.com` (проверено
  29.11.2026). Сертификат не подойдёт для других сайтов,
  например google.com, и для адресов вида `https://1.2.3.4` (технически
  разрешён лишь служебный адрес 192.0.2.0, который в интернете не
  используется). Его можно увидеть в `helium://certificate-manager` профиля
  «ru». Если в Helium уже есть другие профили, они остаются как были.

Helium закрывается на несколько секунд; открытые вкладки вернутся, только если
в настройках Helium при запуске выбрано «Ранее открытые вкладки». Если Helium
был открыт, он откроется снова с профилем, которым вы пользовались последним.
Окна других профилей Helium открывает снова, только если в их настройках при
запуске выбрано «Ранее открытые вкладки» (по умолчанию — нет); их можно открыть
через меню «Профили». Если профиль «ru» уже есть и создан не этим скриптом,
скрипт его не трогает. Сам скрипт не запрашивает пароль администратора; он
может понадобиться Homebrew при установке Helium. Helium обновляется как
обычно.

## Важно

- Если переименовать профиль «ru», повторный запуск обновит в нём сертификат,
  а имя оставит. Новый профиль «ru» рядом с переименованным скрипт создаст,
  только если вы ответите «y» на его вопрос.
- Ссылки из других программ Helium открывает в окне, которым вы пользовались
  последним. Если это было окно профиля «ru», ссылка откроется в нём.

## Удаление

В Helium: меню «Профили» → «Настроить профили Helium» → у профиля «ru» меню
«⋮» → «Удалить». Остальные профили не меняются.

## English

Adds a red Helium profile "ru" on macOS for Russian websites. The script adds
the Russian Trusted Root CA to this profile only, and only for names under .ru,
.рф and .su plus the Russian banks' sites sberbank.com, sberbank-cib.com,
vtb.com, alfabank.com, alfa-bank.com, bspb.com and moex.com (and their
subdomains); other profiles, the macOS Keychain and other apps are untouched. To install,
open Terminal (Command+Space, type "Terminal", Return), paste the command above
with Command+V and press Return. If Helium is missing, the script offers to
install it (with Homebrew if present, otherwise from Helium's official GitHub
release after checking its signature and Apple notarization), verifies the certificate fingerprint, creates the profile, and writes
the certificate with its domain limits into that profile's own certificate
store, as helium://certificate-manager would. Messages follow the macOS language
(Russian or English). To update, run the same command again: it updates "ru"
and every other profile that already has the certificate (e.g. a renamed "ru"),
keeping their names and settings, and asks before making a new "ru" next to a
renamed one. `--profile="Name"` adds or updates the certificate only in the
profile with that name in Helium's profile menu. To remove: menu Profiles → Manage Helium profiles →
"ru" → ⋮ → Delete.

## Лицензия

MIT
