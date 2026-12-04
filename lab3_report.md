# Лабораторная работа № 3. CI/CD

Пайплайны запускают Notes Service из ЛР 2. nginx отдаёт страницу и проксирует запросы к Flask. Для проверки после деплоя скрипт обращается через nginx к `/api/whoami` и `/api/notes`. Первый запрос сверяет идентификатор версии, второй проверяет чтение из PostgreSQL.

| Плохая практика | Исправление |
| --- | --- |
| Сборка и запуск без тестов | Тесты Flask обязательны до сборки |
| Образ запускается без скана | Trivy сохраняет JSON и блокирует выпуск при любом CRITICAL |
| Плавающие версии GitHub Actions и теги `latest` | Экшены закреплены по SHA, версия приложения помечена SHA коммита, деплой использует digest |
| Сборка с `--no-cache` | Кэш pip и слоёв BuildKit |
| Локальная пересборка перед запуском | В Compose запускается тот же образ, который проверили и опубликовали в GHCR |

Логин в GHCR идёт через `GITHUB_TOKEN`. Для учебного прогона пароль БД берётся из `LAB3_DB_PASSWORD` или создаётся случайно на время прогона. Для постоянного учебного хоста пароль обязателен.

## Демонстрация

1. В ветке `Lab-3-demo-test` замените ожидаемый статус 200 в `test_health` на 201 и отправьте коммит. Должен упасть шаг **Test application**, этапы сборки и публикации будут пропущены.
2. В ветке `Lab-3-demo-cve` укажите `ARG PYTHON_BASE=python:3.12.0-bookworm` в Dockerfile и отправьте коммит. В логах шага Trivy и `trivy-summary.txt` видны реальные HIGH и CRITICAL. Эта ветка не публикует образ.
3. В `Lab-3` используется `python:3.12.16-alpine3.24`. В финальном слое обновлены пакеты Alpine. Flask обновлён до 3.1.3, клиент PostgreSQL до 2.9.13, Gunicorn до 27.0.1. Пайплайн публикует образ, тянет его из GHCR по digest и запускает в Compose на временном GitHub runner.

Для выпуска на выделенной Linux-машине можно зарегистрировать Docker runner со своим лейблом, указать его как `LAB3_DEPLOY_RUNNER` и задать репозиторный секрет `LAB3_DB_PASSWORD`. После успешного CI джоба `deploy-to-lab-host` запускает Compose на этом хосте. Сервис слушает loopback на порту 18083.

## Фактические результаты

| Образ | HIGH | CRITICAL | Результат |
| --- | ---: | ---: | --- |
| `python:3.12.0-bookworm` | 3545 | 251 | [Trivy заблокировал выпуск](https://github.com/bLamixs/4ikago-balls-/actions/runs/47402517265) |
| `python:3.12.16-slim-bookworm` | 84 | 2 | [Промежуточный образ тоже заблокирован](https://github.com/bLamixs/4ikago-balls-/actions/runs/47402487411) |
| `python:3.12.16-alpine3.24` с обновлёнными пакетами | 0 | 0 | [Тесты, сборка, публикация и деплой прошли](https://github.com/bLamixs/4ikago-balls-/actions/runs/47403264036) |

[Плохой пайплайн](https://github.com/bLamixs/4ikago-balls-/actions/runs/47402118327) поднял Compose. В [демонстрации падающего теста](https://github.com/bLamixs/4ikago-balls-/actions/runs/47402245262) Flask вернул 200, тест ожидал 201. Проверка остановила выпуск до сборки образа.

Финальный прогон получил HTTP 200 от `/api/whoami` и `/api/notes`. В [архиве прогона](https://github.com/bLamixs/4ikago-balls-/actions/runs/47403264036/artifacts/15878441940) сохранены `tests.log`, `trivy.json`, `trivy-summary.txt`, digest опубликованного образа и `deploy.log` с ответами curl.

![Красный прогон GitHub Actions: тест упал, публикация и деплой пропущены](lab3-red-run.jpg)

![Зелёный прогон GitHub Actions: тесты, Trivy, публикация в GHCR и деплой с HTTP 200](lab3-green-run.jpg)
