# Trading Agent Desktop для Microsoft Store

**Статус на 27 декабря 2026 года.** Сборка Windows 0.4.6.0 проверена на Windows 11 x64 в тестовом MSIX 1.4.6.0. Публикации в магазине пока нет. Для неё нужны зарезервированное название приложения и данные издателя из Partner Center.

Версия клиента и номер пакета различаются. [Microsoft требует](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msix/app-package-requirements) ненулевое первое число и оставляет последнее число за магазином. Для обновления существующей карточки сверьте номер с предыдущими отправками и при необходимости увеличьте его в сборщике и тестах.

## Как получить пакет для отправки

1. Распакуйте исходники в короткий путь на Windows 11 x64. Для сборки нужен [Node.js 24 LTS x64](https://nodejs.org/). Если берёте код с GitHub, используйте [ветку main](https://github.com/hoaphatdz1403-hub/trading-agent-desktop/archive/refs/heads/main.zip). В архиве релиза v0.4.5 этого сборщика ещё нет.
2. В [Partner Center](https://partner.microsoft.com/dashboard) откройте приложение формата MSIX. Если его ещё нет, сначала зарезервируйте доступное название. Перейдите в [Product management → Product identity](https://learn.microsoft.com/en-us/windows/apps/publish/view-app-identity-details).
3. Дважды щёлкните `scripts\rebuild-store.cmd`. При первом запуске откроется локальный файл `publisher.store-identity.json`. Вставьте значения между кавычками вместо заготовок. Сохраните в UTF-8 и закройте Блокнот. Если Блокнот уже работал и сборка завершилась до сохранения, повторите запуск. Для исправления данных откройте этот же JSON в Блокноте.
4. Сверьте `dist\windows\store\AppxManifest.xml` с карточкой. Для отправки нужен только `dist\windows\store\TradingAgentDesktop-1.4.6.0-x64-Store.msix`, созданный в успешной сборке. Контрольная сумма находится в `SHA256SUMS`. При ошибке старый файл в каталоге может сохраниться. Не отправляйте его.
5. Выполните проверки ниже. Загрузку и отправку на сертификацию выполняет владелец учётной записи.

| Поле в файле | Что скопировать |
|---|---|
| `Name` | `Package/Identity/Name` целиком. Это техническое имя пакета. |
| `Publisher` | `Package/Identity/Publisher` целиком, включая `CN=`. |
| `PublisherDisplayName` | `Package/Properties/PublisherDisplayName` с исходным регистром и пробелами. |
| `DisplayName` | Зарезервированное название приложения в этой карточке. |

Введите ровно четыре значения. Для сборки не нужны пароль, код входа, секрет провайдера, закрытый ключ или сертификат. Не добавляйте заполненный файл в Git или в общий архив. Данные издателя из манифеста будут доступны пользователям установочного пакета.

### Через терминал

Следующие команды выполняются из корня исходников в Windows PowerShell. Для командного варианта подготовьте файл заранее по [образцу](../Packaging/Windows/Store/identity.example.json).

```powershell
node --test "Windows/tests/*.test.mjs"
node scripts/windows-build.mjs --store .\publisher.store-identity.json
```

Сборщик скачивает закреплённые версии компилятора, библиотек .NET, SDK WebView2 и средств Windows SDK. Проверяет SHA-256 архивов и подпись MakeAppx, компилирует клиент, формирует и распаковывает пакет, сравнивает содержимое с оригиналами. Права администратора для сборки не нужны. Для отдельной проверки установленным Python 3.9 или новее выполните следующую команду.

```powershell
python scripts/verify-msix.py store dist/windows/store/TradingAgentDesktop-1.4.6.0-x64-Store.msix --manifest dist/windows/store/AppxManifest.xml
```

Тест подтверждает структуру пакета и его блоки SHA-256. Доступность названия и права издателя подтверждаются через Partner Center.

## Что проверить перед отправкой

[Текст карточки и подписи к снимкам](../Packaging/Windows/Store/Listing.ru-RU.md) · [Инструкция для специалиста по сертификации и обоснование runFullTrust](../Packaging/Windows/Store/Certification.en.txt)

- **Учётная запись.** Для индивидуального разработчика предусмотрена [регистрация без взноса](https://learn.microsoft.com/en-us/windows/apps/publish/whats-new-individual-developer). Используйте только подходящую категорию и регион. Проверьте публичное имя издателя. Если система предлагает оплату, прервите оформление. В приложении нет входа к брокеру и операций с деньгами. Примеры, котировки и экспорт работают без секретов. Пользователь может дополнительно подключить внешнюю модель по API. [Правила 10.8.3 и 10.14](https://learn.microsoft.com/en-us/windows/apps/publish/store-policies) учитывают обязательные секретные ключи и характер деятельности издателя. При сомнениях уточните тип аккаунта у Microsoft до отправки.
- **Конфиденциальность и ИИ.** Укажите [страницу на русском языке](https://github.com/hoaphatdz1403-hub/trading-agent-desktop/blob/main/PRIVACY.md) и [поддержку](https://github.com/hoaphatdz1403-hub/trading-agent-desktop/issues). Раскройте генерацию текста по запросу в описании и в Partner Center. Владелец рассматривает сообщения о содержимом из кнопки «Сообщить об ответе ИИ». Проверьте соответствие подключаемых моделей [правилу 11.16](https://learn.microsoft.com/en-us/windows/apps/publish/store-policies), заполните возрастную анкету по фактическим функциям. Возможность подключения сторонних моделей требует проверки их поведения. Не обещайте универсальную фильтрацию.
- **Технические сведения.** Категория для рассмотрения — Personal finance → Banking + investments. Укажите Windows 11 x64, русский язык и цену «Бесплатно». Объясните разрешение `runFullTrust`. Это обычное окно WinForms с системным Microsoft Edge WebView2, DPAPI, сохранением DOCX и XLSX и доступом к локальным моделям. Программа запускается с правами пользователя. Запросы к выбранным моделям могут тарифицироваться отдельно. Проверьте условия источников данных для выбранных стран.
- **Проверка.** Проверьте [Windows App Certification Kit](https://learn.microsoft.com/en-us/windows/uwp/debug-test-perf/windows-app-certification-kit) на окончательной сборке в тестовой среде. Затем проверьте установку из закрытой аудитории Store, запуск, обновление, сохранение файлов, ссылки и удаление. Официальный пакет получает [подпись Microsoft в процессе публикации после сертификации](https://learn.microsoft.com/en-us/windows/apps/publish/publish-your-app/msix/app-package-requirements). Эта подпись относится к пакету из магазина. Отдельный EXE на GitHub требует своей подписи.

## Локальный тест без регистрации

```powershell
node scripts/windows-build.mjs --preview
```

Пакет `*-DEV-ONLY.msix` содержит специальный идентификатор разработчика и отдельное имя `TradingAgentDesktop.DevPreview`. **Его нельзя отправлять в Microsoft Store или раздавать как обычный установщик.** Для испытаний на отдельной виртуальной машине используйте [штатный способ Microsoft](https://learn.microsoft.com/en-us/windows/msix/package/unsigned-package) в PowerShell с правами администратора. Установка исполняемого пакета может затронуть других пользователей компьютера.

```powershell
$file = Resolve-Path .\dist\windows\preview\TradingAgentDesktop-1.4.6.0-x64-DEV-ONLY.msix
Get-FileHash -Algorithm SHA256 -LiteralPath $file.Path
Add-AppxPackage -Path $file.Path -AllowUnsigned
Get-AppxPackage -Name TradingAgentDesktop.DevPreview | Select-Object Name,Version,Status,SignatureKind
```

Перед установкой сравните хеш с комплектом. Запустите «Trading Agent Desktop (тест)» из меню «Пуск». Сохраняйте нужные отчёты отдельно. При удалении Windows может очистить данные тестового профиля.

```powershell
Get-AppxPackage -Name TradingAgentDesktop.DevPreview | Remove-AppxPackage
```

Не отключайте системную защиту и не добавляйте сертификаты в доверенные. [Проверки сборки и интерфейса](WINDOWS_QA.md) · [Правила подписи](../CODE_SIGNING.md)
