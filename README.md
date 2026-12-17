# «Мигом» — сервис доставки продуктов


## 1. Подключение к базе

| Параметр | Значение по умолчанию |
|---|---|
| Хост | `localhost` |
| Порт | `5432` |
| Имя базы | `migom` |
| Пользователь | `postgres` |
| Пароль | задаётся при установке PostgreSQL |

Строка подключения (переменная окружения `DATABASE_URL`):

```
postgres://postgres:ВАШ_ПАРОЛЬ@localhost:5432/migom
```

Если переменная не задана, используется `postgres://postgres:postgres@localhost:5432/migom`.

Создать пустую базу:

```bash
psql -U postgres -c "CREATE DATABASE migom"
```

## 2. Создание таблиц

Файл `db/schema.sql` создаёт домены, 11 таблиц, триггеры и процедуры и
заполняет таблицы учебными данными:

```bash
psql -U postgres -d migom -f db/schema.sql
```

Повторный запуск стирает схему `public` и создаёт её заново.

Если команда `psql` не находится (Windows), укажите полный путь, например:

```powershell
& "C:\Program Files\PostgreSQL\16\bin\psql.exe" -U postgres -d migom -f db/schema.sql
```

(номер `16` — версия вашего PostgreSQL). Либо создайте базу `migom` в pgAdmin
и выполните `db/schema.sql` через Query Tool.

## 3. Запуск приложения

Установка зависимостей (Flask и pg8000 — обе чисто python-библиотеки):

```bash
python -m pip install -r requirements.txt
```

Запуск, Windows PowerShell:

```powershell
$env:DATABASE_URL="postgres://postgres:ВАШ_ПАРОЛЬ@localhost:5432/migom"
python app.py
```

Запуск, Linux / macOS:

```bash
export DATABASE_URL=postgres://postgres:ВАШ_ПАРОЛЬ@localhost:5432/migom
python app.py
```

Приложение откроется по адресу <http://127.0.0.1:5000>.

## Структура проекта

```
app.py            маршруты (универсальный CRUD) и обработка ошибок БД
tables.py         описание таблиц и полей для интерфейса
templates/        страницы (главная, список, форма)
static/style.css  оформление
db/schema.sql     домены, таблицы, триггеры, процедуры, учебные данные
requirements.txt  зависимости
```
