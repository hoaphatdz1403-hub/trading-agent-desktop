# Конфиденциальность Trading Agent Desktop

Обновлено 27 декабря 2026 года · macOS и Windows 11

**Для чтения учебных примеров и котировок не нужны регистрация, банковский счёт, ключи API или доступ к брокеру.** Приложение не размещает поручения, не подключается к инвестиционному счёту и не собирает телеметрию для разработчика. Оно обращается к указанным ниже сервисам за данными и по вашему запросу к выбранным моделям. Разработчик не получает копии запросов, ключей или отчётов.

## Что остаётся на устройстве

- В macOS ключи находятся в Связке ключей (служба `local.tradingagent.mac`), настройки в локальных предпочтениях приложения, а история в `~/Library/Application Support/TradingAgentMac/Reports`.
- В версии Windows с установщиком EXE данные находятся в `%LOCALAPPDATA%\TradingAgent\Data`. В сборке MSIX используется отдельная папка `LocalState\TradingAgent\Data` пакета. Профили и ключи защищены средствами Windows DPAPI для текущего пользователя. Кэш WebView2 хранится в профиле приложения.
- История содержит инструменты, вопросы, ответы, результаты расчётов и сведения о расходах. Файлы истории, DOCX и XLSX не зашифрованы приложением. Экспорт идёт в «Загрузки → Trading Agent» или выбранную вами папку. Синхронизируемые папки и резервные копии зависят от настроек вашей системы.

## Когда данные уходят в сеть

| Ваше действие | Что передаётся и кому |
|---|---|
| Учебный пример или экспорт сохранённого отчёта | Приложение использует локальные данные. Для этих операций оно не запрашивает котировки и не вызывает модели. |
| Поиск, проверка источников, котировки или анализ | Код или название инструмента, рынок и диапазон дат получают соответствующие источники. Запросы российских бумаг идут к Московской бирже. При сбое возможны обращения к TradeAlmanac и Т-Инвестициям. Для поиска используется также Smart-Lab, для бумаг США — Yahoo Finance. Проверка доступности может использовать контрольный инструмент. При явно настроенном SSH в Windows запросы к ISS могут пройти через выбранный вами сервер. |
| Новости и обсуждения | При включённых источниках запросы об инструменте могут получить Google News, Smart-Lab, Stocktwits и Reddit. Отдельно разрешённый поиск в X передаёт запрос о бумаге в xAI. |
| Список моделей, проверка подключения | Выбранный провайдер получает запрос и при необходимости свой ключ авторизации. |
| Анализ с ИИ, вопрос, пересчёт | Провайдеры выбранных ролей получают необходимые для задачи данные о бумаге, цены, фрагменты публикаций, инструкции, вопросы и контекст, в том числе результаты других ролей. Облачные модели могут тарифицироваться. При смешанных настройках результаты локальной роли могут попасть в облако. |
| Открытие внешней ссылки или формы обратной связи | Внешний сайт откроется в браузере с его настройками. Текст отчёта и ключи к ссылке обращения не добавляются. Вы сами решаете, что публиковать. |

При сетевом соединении сервисы видят технические данные, в том числе IP-адрес и заголовки запроса. Передача к удалённым API выполняется по HTTPS. Обмен с локальной моделью на этом компьютере возможен по HTTP. Интерфейс Windows использует Microsoft Edge WebView2, у которого есть собственные механизмы обновления и диагностики. Политики системных компонентов, браузера, магазина и внешних сервисов действуют отдельно.

## Как управлять данными

1. Работайте в «Учебном» режиме без сетевых запросов приложения или в «Котировках» без ИИ. Для локальной генерации выберите локальную модель для **всех** ролей и выключите поиск в X. Проверьте, что ваш сервер сам не обращается к облаку. Получение рыночных данных и новостей по-прежнему использует интернет.
2. Измените назначения и отключите ненужные источники в настройках. Остановите текущий анализ, если он больше не нужен. Отмена не отзывает уже отправленные запросы. Не вводите секреты, данные счёта и персональные данные в вопросы, название модели или адрес сервиса.
3. Для доступа к истории откройте список прогонов. Экспортируйте нужные документы до удаления приложения. Чтобы убрать ключ, воспользуйтесь [инструкцией](INSTALL.md#как-удалить-ключ-модели). Отдельно отзовите ключ у поставщика. Для удаления сохранённых отчётов закройте приложение и удалите нужные файлы из папки Reports. Удалите ненужные выгрузки и копии также из синхронизируемых папок. Удаление EXE или приложения Mac может сохранить локальные данные. При удалении MSIX Windows может удалить данные пакета.
4. За сроками хранения и удалением ранее переданных данных обращайтесь к соответствующему провайдеру. Обработка зависит от тарифа, региона, договора API и выбранных настроек. Проект не управляет этими сервисами.

## Документы внешних сервисов

- Рыночные данные и новости — [Московская биржа](https://www.moex.com/ru/documents/7800), [TradeAlmanac](https://tradealmanac.com/ru/privacy), [Т-Банк](https://www.tbank.ru/about/documents/), [Smart-Lab](https://smart-lab.ru/page/privacy/), [Yahoo](https://legal.yahoo.com/us/en/yahoo/privacy/index.html), [Google](https://policies.google.com/privacy), [Stocktwits](https://stocktwits.com/about/legal/privacy), [Reddit](https://www.reddit.com/policies/privacy-policy).
- Модели и маршрутизаторы — [xAI API](https://spacexsi.com/legal/faq-enterprise), [OpenAI](https://openai.com/policies/privacy-policy/), [Anthropic](https://www.anthropic.com/legal/privacy), [Gemini API](https://ai.google.dev/gemini-api/terms), [DeepSeek](https://cdn.deepseek.com/policies/en-US/deepseek-privacy-policy.html), [OpenRouter](https://openrouter.ai/privacy), [Groq](https://groq.com/privacy-policy), [Mistral](https://legal.mistral.ai/terms/privacy-policy/), [Together AI](https://www.together.ai/privacy), [Fireworks](https://fireworks.ai/privacy-policy).
- Планы и локальные инструменты — [OpenCode](https://opencode.ai/legal/privacy-policy), [MiniMax](https://platform.minimax.io/protocol/privacy-policy), [NanoGPT](https://nano-gpt.com/privacy), [Synthetic](https://synthetic.new/policies/privacy), [Ollama](https://ollama.com/privacy), [LM Studio](https://lmstudio.ai/app-privacy). Для произвольного адреса API проверьте правила его владельца.
- Платформа и поддержка — [Microsoft](https://privacy.microsoft.com/privacystatement), [GitHub](https://docs.github.com/en/site-policy/privacy-policies/github-general-privacy-statement).

## Связь с разработчиком

[Задать вопрос о конфиденциальности](https://github.com/hoaphatdz1403-hub/trading-agent-desktop/issues) · [Сообщить о неприемлемом ответе ИИ](https://github.com/hoaphatdz1403-hub/trading-agent-desktop/issues/new?template=ai-output.yml)

Обращения на GitHub публичны, в них видны ваш профиль и текст сообщения. Опишите проблему общими словами. Не публикуйте личные данные, ключи, портфель, исходный отчёт или снимок экрана с такими сведениями. Сопровождающий рассматривает сообщения, проверяет воспроизводимость и при необходимости меняет приложение или инструкции по использованию.

## English summary

Trading Agent Desktop is a local research tool. No developer account, brokerage access or API key is required for quotes or offline examples. There is no developer telemetry. Online quotes, optional news and user-selected AI providers receive the relevant queries and network metadata directly. AI calls may include questions, market data, excerpts and other agents' replies. Choose offline examples to avoid application network requests. Keys are stored in macOS Keychain or protected with Windows DPAPI. History and exports are local, unencrypted files. Remove keys in settings, revoke them with their providers and remove reports and exports separately. Review the linked providers' terms above. GitHub support is public. Never post private information or reports.
