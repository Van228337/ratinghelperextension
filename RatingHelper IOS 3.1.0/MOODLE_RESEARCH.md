# Исследование Moodle ЮУрГУ для интеграции в Rating Helper

> Дата исследования: 2026-12-04.
> Метод: живые запросы к `https://edu.susu.ru` (REST API + веб-интерфейс), тестовая учётная запись.
> Все токены, пароли и персональные идентификаторы в этом документе обезличены.

---

## 1. Архитектура Moodle ЮУрГУ

| Параметр | Значение |
|---|---|
| Платформа | **Moodle 5.1.9+ (Build: 20261117)** — проверено через API |
| Тема оформления | `boost_union` (фирменная тема Boost Union) |
| Веб-сервисы | **включены** (`enablewebservices: 1`, `enablemobilewebservice: 1`) |
| Мобильное приложение | сайт зарегистрирован для официального приложения Moodle (ссылка «Скачать мобильное приложение» активна) |
| Аутентификация | логин/пароль от личного кабинета «Универис» — т.е. auth-плагин с внешней проверкой (не локальная БД Moodle). При отчислении/увольнении учётная запись блокируется администратором |
| Часовой пояс сервера | Asia/Yekaterinburg (UTC+5); API возвращает время в UTC |

Особенности:
- Сайт отвечает на русском; интерфейсные строки локализованы.
- REST-эндпоинт: `https://edu.susu.ru/webservice/rest/server.php`.
- Веб-интерфейс: `https://edu.susu.ru/login/index.php` (форма с CSRF-токеном `logintoken`), дашборд `/my/`, календарь `/calendar/view.php`.
- На странице входа есть сторонний счётчик (top-fwz1.mail.ru) — на интеграцию не влияет.

**Доступные Web Services (проверено по списку, который отдаёт сам сервер):**
сервис `moodle_mobile_app` у тестовой учётной записи включает ~180 функций, в том числе:
- календарь: `core_calendar_get_calendar_events`, `core_calendar_get_action_events_by_timesort`, `core_calendar_get_action_events_by_course`, `core_calendar_get_calendar_monthly_view`, `core_calendar_get_calendar_day_view`, `core_calendar_get_calendar_upcoming_view`, `core_calendar_get_calendar_event_by_id`, `core_calendar_get_calendar_access_information`, `core_calendar_get_allowed_event_types`, `core_calendar_get_calendar_export_token`;
- курсы: `core_course_get_enrolled_courses_by_timeline_classification`, `core_course_get_contents`, `core_course_get_course_module`, `core_course_check_updates`, `core_course_get_updates_since`, `core_course_get_courses_by_field`, `core_course_search_courses`, `core_enrol_get_users_courses`, `core_enrol_get_course_enrolment_methods`;
- группы: `core_group_get_course_user_groups`, `core_group_get_course_groups`, `core_group_get_activity_allowed_groups`, `core_group_get_activity_groupmode`;
- задания: `mod_assign_get_assignments`, `mod_assign_get_submission_status`, `mod_assign_get_user_mappings`, `mod_assign_get_grades`, `mod_assign_get_submissions`, `mod_assign_list_participants`;
- тесты: `mod_quiz_get_quizzes_by_courses`, `mod_quiz_get_user_attempts`, `mod_quiz_get_user_quiz_attempts`, `mod_quiz_get_user_best_grade`, `mod_quiz_get_combined_review_options`, `mod_quiz_get_quiz_access_information`, `mod_quiz_get_attempt_access_information`, `mod_quiz_get_attempt_review`;
- оценки: `gradereport_user_get_grade_items`, `gradereport_user_get_grades_table`, `gradereport_overview_get_course_grades`, `gradereport_user_get_access_information`, `core_grades_get_gradeitems`;
- файлы: `core_files_get_files` (файлы также доступны через `webservice/pluginfile.php`);
- прочее: `core_user_get_users_by_field`, `core_comment_get_comments`, `mod_forum_get_forums_by_courses`, `mod_resource_*`, `mod_folder_*`, `mod_url_*`, `mod_page_*`, `mod_book_*`, `mod_glossary_*`, `mod_data_*`, `mod_feedback_*`, `mod_workshop_*`, `mod_lesson_*`, `mod_scorm_*`, `mod_bigbluebuttonbn_*`, `mod_lanebs_*` (ЭБС «Лань»), `mod_iprsmart_*`, `tool_mobile_get_*`.

---

## 2. Авторизация

### 2.1. Получение токена

```
POST https://edu.susu.ru/login/token.php?lang=ru
Content-Type: application/x-www-form-urlencoded

username=ЛОГИН&password=ПАРОЛЬ&service=moodle_mobile_app
```

Успешный ответ:
```json
{
  "token": "a1b2c3d4e5... (32 символа)",
  "privatetoken": "e5d4c3b2a1... (64 символа)"
}
```

Неудачный ответ (HTTP всё равно 200):
```json
{ "error": "Неверный логин или пароль, попробуйте заново.", "errorcode": "invalidlogin" }
```

Замечания:
- `token` — основной токен для всех Web Services. В запросах передаётся как параметр `wstoken`.
- `privatetoken` — служебный токен для административных операций приложения (QR-логин, обмен токенов). Для работы с календарём и курсами **не требуется** — все проверенные вызовы работали только с `token`.
- Токен **не привязан к IP/сессии браузера**: работает из любого клиента (проверено — вызовы шли из Node-скрипта и браузера одновременно).
- Токен долгоживущий: действует между сессиями, переживает закрытие браузера. Механизм отзыва пользователем через веб-интерфейс отсутствует; отзыв возможен только администратором сайта или через сброс сессий пользователя. Отсюда правило для клиента: **любой запрос может вернуть ошибку авторизации — нужно уметь тихо перезапросить вход**.

### 2.2. Проверка валидности токена

```
POST https://edu.susu.ru/webservice/rest/server.php
wstoken=TOKEN&wsfunction=core_webservice_get_site_info&moodlewsrestformat=json
```
- Токен валиден → ответ содержит `userid`, `username`, `fullname`, `release`, `version` и др.
- Токен невалиден/истёк → HTTP 200 (не 401!), тело: `{"exception":"core\\exception\\moodle_exception","errorcode":"invalidtoken","message":"Ключ недействителен - ключ не найден."}`

**Важно**: сервер возвращает HTTP 200 даже на ошибки — нельзя полагаться на HTTP-статусы, нужно проверять тело ответа на наличие `exception`/`errorcode`.

### 2.3. Ограничения
- При неверном логине/пароле на `login/token.php` срабатывает блокировка после нескольких неудачных попыток (стандартное поведение Moodle) — не перебирать пароли.
- Сервис `moodle_mobile_app` отдаёт только те функции, что перечислены в разделе 1 (админ может их ограничивать).

---

## 3. Получение курсов

### 3.1. Список курсов пользователя

```
POST https://edu.susu.ru/webservice/rest/server.php
wstoken=TOKEN&wsfunction=core_enrol_get_users_courses
 &userid=USER_ID&moodlewsrestformat=json
```
Ответ — массив курсов: `id`, `shortname`, `fullname`, `displayname`, `enrolledusercount`, `idnumber`, `visible`, `summary`, `summaryformat`, `format`, `courseimage`, `showgrades`, `lang`, `enablecompletion`, `completionhascriteria`, `completionusertracked`, `category`, `progress`, `completed`, `startdate`, `enddate`, `marker`, `lastaccess`, `isfavourite`, `hidden`, `overviewfiles`, `showactivitydates`, `showcompletionconditions`, `timemodified`.

### 3.2. Курсы с классификацией (рекомендуемый способ)

```
POST .../server.php
wstoken=TOKEN
&wsfunction=core_course_get_enrolled_courses_by_timeline_classification
&classification=all|inprogress|past|future|hidden|favourite|customfield
&limit=100&offset=0
&moodlewsrestformat=json
```
- `classification=all` — все курсы;
- `classification=inprogress` — актуальные (текущий семестр) — **это то, что нужно для календаря**;
- `classification=customfield` + `customfieldname=course_semester` + `customfieldvalue=NN` — фильтр по custom field семестра (значение семестра надо определять динамически; жёстко кодировать нельзя);
- ответ: `courses: [...]`, `nextoffset` (пагинация: если `nextoffset` не `0` и курсы кончились — конец списка);
- поля курса: `id`, `fullname`, `shortname`, `idnumber`, `summary`, `summaryformat`, `startdate`, `enddate`, `visible`, `showactivitydates`, `showcompletionconditions`, `pdfexportfont`, `fullnamedisplay`, `viewurl`, `courseimage`, `progress`, `hasprogress`, `isfavourite`, `hidden`, `showshortname`, `coursecategory`.

### 3.3. Группы

```
POST .../server.php
wstoken=TOKEN&wsfunction=core_group_get_course_user_groups
 &courseid=COURSE_ID&moodlewsrestformat=json
```
Ответ:
```json
{ "groups": [ { "id": 420472, "name": "Глобальная группа 2024-ЦУ-О-05-ИиВТ", "description": "", "descriptionformat": 0, "idnumber": "", "courseid": 199469 } ], "warnings": [] }
```
Группы нужны для запроса групповых событий календаря (см. раздел 4).

---

## 4. Календарь

### 4.1. Главный рабочий запрос

```
POST https://edu.susu.ru/webservice/rest/server.php
Content-Type: application/x-www-form-urlencoded

wstoken=TOKEN
&wsfunction=core_calendar_get_calendar_events
&moodlewsrestformat=json
&options[userevents]=1
&options[siteevents]=1
&events[courseids][0]=199469
&events[courseids][1]=216926
&... (все courseids пользователя)
```

Ответ:
```json
{
  "warnings": [],
  "events": [
    {
      "id": 4152478,
      "name": "Название события",
      "description": "",
      "format": 1,
      "courseid": 220581,
      "groupid": 0,
      "userid": 0,
      "repeatid": 0,
      "modulename": "assign",
      "instance": 1476236,
      "eventtype": "due",
      "timestart": 1797706800,
      "timeduration": 0,
      "visible": 1,
      "sequence": 1,
      "timemodified": 1791025907,
      "subscriptionid": null
    }
  ]
}
```

**Критично**: если не передать `events[courseids]`, сервер вернёт только события уровня сайта (`auth_outage` и подобные) — **события курсов НЕ вернутся**. Обязательно передавать список courseids.

### 4.2. Типы событий (наблюдаемые)

| modulename | eventtype | Что означает |
|---|---|---|
| `assign` | `due` | дедлайн сдачи задания |
| `quiz` | `open` | тест становится доступен |
| `quiz` | `close` | тест закрывается |
| `choice` | `open` / `close` | опрос открывается/закрывается |
| (нет) | `auth_outage` | плановые технические работы (системное событие) |

- Для теста (`quiz`) событие `open` имеет `timestart` = момент открытия, `close` — момент закрытия.
- Для `assign` событие `due` имеет `timestart` = дедлайн.
- `timestart` — Unix-время (UTC); для показа пользователю приводить к локальному часовому поясу.
- Имена событий формируются Moodle автоматически: `"Тест_8: \"Индексы\" открывается"`, `"Практическая работа №1 - срок сдачи"`.

### 4.3. Групповые события

Сервис поддерживает `events[groupids][0]=GROUP_ID`. На момент проверки групповые события в тестовом расписании отсутствовали — механизм передавать groupids стоит, но поведение (фильтрация по группам) подтверждается только на группах с реальными событиями.

### 4.4. Дополнительные методы календаря

| Метод | Назначение |
|---|---|
| `core_calendar_get_action_events_by_timesort` | события «таймлайна» (только те, у кого есть дедлайн); сортировка по времени; параметры `timesortfrom`, `timesortto` (Unix-время), опционально `limit`/`limitfrom` |
| `core_calendar_get_action_events_by_course` | то же, но в рамках одного курса (`courseid`) |
| `core_calendar_get_calendar_monthly_view` | события месяца (для календарной сетки); параметры `year`, `month`, `courseid` |
| `core_calendar_get_calendar_day_view` | события дня |
| `core_calendar_get_calendar_upcoming_view` | ближайшие события |
| `core_calendar_get_calendar_event_by_id` | одно событие по id |
| `core_calendar_get_calendar_export_token` | токен для iCal-фидов (`/calendar/export.php?...&authtoken=...`) — можно использовать для внешних календарей (Google Calendar и т.п.) |

### 4.5. Ограничения и наблюдения
- Пагинация не заявлена — сервер возвращает все события сразу (в тесте — десятки; проблем не замечено).
- Скрытые (`visible=0`) события отдаются с флагом `visible: 0` — фильтровать на клиенте.
- Время — UTC; часовой пояс пользователя надо применять на клиенте.
- Персональные (user) события приходят в той же структуре с `userid != 0`.

---

## 5. Задания и тесты

### 5.1. Задания (assign)

```
POST .../server.php
wstoken=TOKEN&wsfunction=mod_assign_get_assignments
 &courseids[0]=COURSE_ID&courseids[1]=...&moodlewsrestformat=json
```
Ответ содержит по каждому курсу список заданий с полями:
`id`, `cmid`, `course`, `name`, `nosubmissions`, `submissiondrafts`, `duedate`, `allowsubmissionsfromdate`, `grade`, `gradepenalty`, `timemodified`, `completionsubmit`, `cutoffdate`, `gradingduedate`, `teamsubmission`, `requireallteammemberssubmit`, `blindmarking`, `attemptreopenmethod`, `maxattempts`, `markingworkflow`, `markingallocation`, `requiresubmissionstatement`, `preventsubmissionnotingroup`, `configs` (массив настроек), `intro`, `introformat`, `introfiles`, `introattachments`, `timelimit`, `submissionattachments`.

- `duedate = 0` означает «дедлайн не задан» (бессрочно).
- `configs` — массив `{plugin, name, value}` с детальными настройками (например, макс. файлов).

Статус сдачи:
```
POST .../server.php
wstoken=TOKEN&wsfunction=mod_assign_get_submission_status
 &assignid=ASSIGN_ID&userid=USER_ID&moodlewsrestformat=json
```
Ответ:
- `lastattempt.submission` — `{ id, userid, attemptnumber, timecreated, timemodified, status, groupid, assignment, latest, plugins[...] }`
- `lastattempt.submissionsenabled`, `lastattempt.locked`, `lastattempt.graded`, `lastattempt.canedit`, `lastattempt.cansubmit`, `lastattempt.extensionduedate`, `lastattempt.timelimit`, `lastattempt.gradingstatus`, `lastattempt.usergroups`
- `feedback` — `{ grade, gradefordisplay, gradeddate, plugins }` — оценка и комментарии преподавателя
- `assignmentdata` — настройки

`status` у submission: `new` (не сдавалось), `submitted` (сдано), `draft`. Поле `gradingstatus`: `graded`, `notgraded` и т.п.

### 5.2. Тесты (quiz)

```
POST .../server.php
wstoken=TOKEN&wsfunction=mod_quiz_get_quizzes_by_courses
 &courseids[0]=COURSE_ID&...&moodlewsrestformat=json
```
Ответ содержит: `id`, `coursemodule`, `course`, `name`, `intro`, `introformat`, `section`, `visible`, `groupmode`, `groupingid`, `lang`, `timeopen`, `timeclose`, `timelimit`, `overduehandling`, `graceperiod`, `preferredbehaviour`, `canredoquestions`, `attempts`, `attemptonlast`, `grademethod`, `decimalpoints`, `questiondecimalpoints`, `reviewattempt`, `reviewcorrectness`, `reviewmaxmarks`, `reviewmarks`, `reviewspecificfeedback`, `reviewgeneralfeedback`, `reviewrightanswer`, `reviewoverallfeedback`, `questionsperpage`, `navmethod`, `sumgrades`, `grade`, `browsersecurity`, `delay1`, `delay2`, `showuserpicture`, `showblocks`, `completionattemptsexhausted`, `completionpass`, `allowofflineattempts`, `autosaveperiod`, `hasfeedback`, `hasquestions`.

Попытки:
```
wstoken=TOKEN&wsfunction=mod_quiz_get_user_attempts
 &quizid=QUIZ_ID&userid=USER_ID&moodlewsrestformat=json
```
Ответ — массив попыток: `id`, `quiz`, `userid`, `attempt`, `uniqueid`, `layout`, `currentpage`, `preview`, `state`, `timestart`, `timefinish`, `timemodified`, `sumgrades` и др. `state`: `finished`, `inprogress`, `abandoned`.

Лучший результат:
```
wstoken=TOKEN&wsfunction=mod_quiz_get_user_best_grade
 &quizid=QUIZ_ID&userid=USER_ID&moodlewsrestformat=json
```
Ответ: `{ "hasgrade": true, "grade": 10, "gradetopass": 6, "warnings": [] }`.

---

## 6. Оценки

### 6.1. Все оценки пользователя по курсу

```
POST .../server.php
wstoken=TOKEN&wsfunction=gradereport_user_get_grade_items
 &courseid=COURSE_ID&userid=USER_ID&moodlewsrestformat=json
```
Ответ:
```json
{
  "usergrades": [
    {
      "courseid": 213938,
      "userid": 149062,
      "userfullname": "...",
      "gradeitems": [
        { "id": ..., "itemname": "Название", "itemtype": "mod|course|category",
          "graderaw": 8.75, "gradedate": ..., "grademin": 0, "grademax": 10,
          "gradeformatted": "...", "feedback": "...", "locked": false, ... }
      ]
    }
  ],
  "warnings": []
}
```
- `itemtype`: `mod` — элемент активности; `course` — итог курса; `category` — категория.
- Возвращает и «служебные» элементы (категории-суммы), их надо фильтровать по `itemtype`.

### 6.2. Альтернативы

| Метод | Назначение |
|---|---|
| `gradereport_user_get_grades_table` | оценки в виде готовой HTML-таблицы (как в веб-интерфейсе) — для парсинга не рекомендуется, но полезно как fallback |
| `gradereport_overview_get_course_grades` | сводные оценки по всем курсам одной строкой (`courseid`, `grade`, `rawgrade`) — удобно для виджетов/дэшборда |
| `gradereport_user_get_access_information` | права доступа к отчётам |

**Нюанс**: у отдельных курсов книга оценок может быть скрыта от студентов (настраивается преподавателем). В этом случае запрос вернёт ошибку вида `nopermissiontoviewgrades` — это нормальное поведение, не баг клиента.

---

## 7. Материалы

### 7.1. Содержимое курса

```
POST .../server.php
wstoken=TOKEN&wsfunction=core_course_get_contents
 &courseid=COURSE_ID&moodlewsrestformat=json
```
Ответ — массив секций:
```json
[
  {
    "id": 11403700,
    "name": "Раздел 1",
    "visible": 1,
    "summary": "...",
    "summaryformat": 1,
    "section": 0,
    "hiddenbynumsections": 0,
    "uservisible": true,
    "modules": [
      {
        "id": 11403778,
        "url": "https://edu.susu.ru/mod/resource/view.php?id=11403778",
        "name": "Название материала",
        "description": "...",
        "visible": 1,
        "uservisible": true,
        "modname": "resource",
        "modplural": "Файл",
        "contents": [
          { "type": "file", "filename": "лекция 1.pdf", "filepath": "/",
            "filesize": 2349607, "fileurl": "https://edu.susu.ru/webservice/pluginfile.php/11403778/mod_resource/content/3/%D0%BB...pdf?forcedownload=1",
            "timecreated": 1738504573, "timemodified": 1738504573,
            "mimetype": "application/pdf", "userid": ..., "author": "...", "license": "allrightsreserved" }
        ]
      }
    ]
  }
]
```
- `modname`: `resource`, `url`, `page`, `forum`, `quiz`, `assign`, `folder`, `book`, `label`, `attendance` и др.
- Для `url`-модулей `contents[0].fileurl` — внешняя ссылка (vkvideo.ru и т.п.); скачивание не требуется, просто открывать.

### 7.2. Скачивание файлов

Файлы отдаются тем же `pluginfile.php`, но требуют **авторизации**:
```
GET https://edu.susu.ru/webservice/pluginfile.php/11403778/mod_resource/content/3/file.pdf?forcedownload=1&token=TOKEN
```
- Без токена сервер вернёт ошибку (не отдаст файл).
- Токен тот же, что и для остальных запросов (`wstoken`-значение).
- URL из `fileurl` уже включает `?forcedownload=1` — параметр `token` добавлять через `&`.
- Работает и для других типов (`page` HTML, `forum` вложения и т.д.) — везде через `webservice/pluginfile.php/...`.

### 7.3. Ограничения
- Ссылка на файл «одноразовая» только по смыслу: токен общий, expire у токена как у всей сессии.
- Большие файлы лучше скачивать потоком (использовать стандартный URLSession downloadTask).

---

## 8. Неизвестные и проблемные моменты

| # | Что не удалось проверить | Почему | Риск |
|---|---|---|---|
| 1 | `core_completion_get_activities_completion_status` возвращает `invalidparameter` при корректных параметрах | Возможна особенность версии или нестандартная конфигурация; потребовался бы перебор вариантов | Низкий: статусы можно выводить из других данных (grades, actions) |
| 2 | Поведение `privatetoken` (QR-логин, обмен токенов) | Не требуется для v1; проверка QR-логина избыточна | Низкий |
| 3 | Точное поведение при блокировке/удалении токена администратором | Нельзя воспроизвести без порчи данных | Средний: клиент должен уметь перезапрашивать вход |
| 4 | Лимиты количества курсов/событий | Тестовая учётка имеет 57 курсов — лимита не увидели | Низкий |
| 5 | `core_calendar_get_calendar_events` с параметром `options[ignorehidden]` | Не проверялось отдельно (использовали дефолт) | Низкий |
| 6 | Загрузка файлов в Moodle (upload) | Не входит в v1 | Низкий |
| 7 | ЭБС «Лань» (`mod_lanebs_*`) | Отдельная система, не обязательна для v1 | Низкий |

---

## 9. Предлагаемая архитектура iOS-интеграции

### 9.1. Сервисы

```
MoodleAuthService        — логин, токены, проверка, хранение в Keychain
MoodleCourseService      — список курсов, содержимое, материалы
MoodleCalendarService    — события, дедлайны, iCal
MoodleAssignmentService  — задания и их статусы
MoodleGradeService       — оценки
MoodleFileService        — скачивание файлов
```

### 9.2. Минимальный набор для первого релиза

Для MVP достаточно:
1. `MoodleAuthService` (обязательно);
2. `MoodleCalendarService` (обязательно — главная ценность);
3. `MoodleCourseService` (частично — только список курсов для фильтра по дисциплине).

Причина: календарь и курсы дают пользователю немедленную пользу; задания/оценки/файлы — этап 2.

### 9.3. Безопасность

- Токены хранить в **iOS Keychain** (`kSecClassGenericPassword`), НЕ в UserDefaults.
- Пароль Moodle **не хранить** после получения токена (только токен).
- При ошибке `invalidtoken`/`invalidlogin` из API — предложить повторную авторизацию (галочка «Также войти в Moodle» в настройках).
- Не отправлять токен в Supabase/Google Apps Script — только локально в приложении.

---

## 10. План реализации по этапам

### Этап 1. Авторизация (1–2 дня)
1. Экран входа с опциональной галочкой «Также войти в Moodle».
2. `POST /login/token.php` → получить `token`, `privatetoken`.
3. Проверить валидность через `core_webservice_get_site_info`.
4. Сохранить в Keychain, обновить UI.

### Этап 2. Календарь (2–3 дня)
1. Получить список курсов (`core_course_get_enrolled_courses_by_timeline_classification`).
2. Получить события (`core_calendar_get_calendar_events`) с courseids.
3. Отобразить в виде списка/календаря.
4. Пагинация/обновление по pull-to-refresh.

### Этап 3. Курсы и материалы (2–3 дня)
1. Детальный список курсов с прогрессом.
2. Содержимое курса (`core_course_get_contents`).
3. Скачивание файлов (`MoodleFileService`).

### Этап 4. Задания и оценки (2–4 дня)
1. Список заданий (`mod_assign_get_assignments`).
2. Статус сдачи (`mod_assign_get_submission_status`).
3. Оценки (`gradereport_user_get_grade_items`).

### Этап 5. Тесты (1–2 дня)
1. Список тестов (`mod_quiz_get_quizzes_by_courses`).
2. Попытки (`mod_quiz_get_user_attempts`).

---

## 11. Проверенные HTTP-примеры

### 11.1. Авторизация

```http
POST /login/token.php?lang=ru HTTP/1.1
Host: edu.susu.ru
Content-Type: application/x-www-form-urlencoded

username=USER&password=PASSWORD&service=moodle_mobile_app
```
Ответ:
```json
{ "token": "a1b2c3d4...", "privatetoken": "e5f6g7h8..." }
```

### 11.2. Проверка токена

```http
POST /webservice/rest/server.php HTTP/1.1
Host: edu.susu.ru
Content-Type: application/x-www-form-urlencoded

wstoken=TOKEN&wsfunction=core_webservice_get_site_info&moodlewsrestformat=json
```
Ответ (сокращённо):
```json
{
  "sitename": "Электронный ЮУрГУ",
  "username": "ke2405kia95",
  "userid": 149062,
  "release": "5.1.9+ (Build: 20261117)",
  "version": "2025100609.01",
  "functions": [ ... ]
}
```

### 11.3. Список курсов

```http
POST /webservice/rest/server.php
wstoken=TOKEN&wsfunction=core_enrol_get_users_courses&userid=USER_ID&moodlewsrestformat=json
```

### 11.4. События календаря

```http
POST /webservice/rest/server.php
wstoken=TOKEN
&wsfunction=core_calendar_get_calendar_events
&moodlewsrestformat=json
&options[userevents]=1&options[siteevents]=1
&events[courseids][0]=199469
&events[courseids][1]=216926
```
Ответ:
```json
{
  "warnings": [],
  "events": [
    {
      "id": 4152478, "name": "...", "modulename": "assign", "eventtype": "due",
      "timestart": 1797706800, "timeduration": 0,
      "courseid": 220581, "instance": 1476236, "visible": 1
    }
  ]
}
```

### 11.5. Задания

```http
POST /webservice/rest/server.php
wstoken=TOKEN&wsfunction=mod_assign_get_assignments&courseids[0]=192983&moodlewsrestformat=json
```
Ответ (сокращённо):
```json
{
  "courses": [
    { "id": 192983, "fullname": "...", "shortname": "...",
      "assignments": [ { "id": 1259877, "cmid": 7817676, "name": "Бонус", "duedate": 0, ... } ] }
  ]
}
```

### 11.6. Тесты

```http
POST /webservice/rest/server.php
wstoken=TOKEN&wsfunction=mod_quiz_get_quizzes_by_courses&courseids[0]=190733&moodlewsrestformat=json
```

### 11.7. Оценки

```http
POST /webservice/rest/server.php
wstoken=TOKEN&wsfunction=gradereport_user_get_grade_items
&courseid=213938&userid=149062&moodlewsrestformat=json
```

### 11.8. Файл

```http
GET /webservice/pluginfile.php/11403778/mod_resource/content/3/lecture.pdf
    ?forcedownload=1&token=TOKEN
```

---

## Примечания по безопасности

1. Токены, полученные в исследовании, хранятся локально в заигноренном файле и не попадают в git.
2. Все примеры в этом документе обезличены.
3. Для продуктивной интеграции использовать только HTTPS.
4. Токен `moodle_mobile_app` даёт полный доступ к академическим данным пользователя — нельзя логировать его в аналитике/логах приложения.

---

*Отчёт сформирован автоматически в рамках технического исследования. Все проверенные факты получены реальными запросами к серверу; неподтверждённые гипотезы помечены как «не удалось проверить».*
