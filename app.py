"""Веб-приложение «Мигом»"""


import os
from contextlib import contextmanager
from datetime import date, datetime
from decimal import Decimal

from urllib.parse import unquote, urlparse

import pg8000.dbapi as pg
from flask import Flask, abort, flash, redirect, render_template, request, url_for

from tables import TABLES

app = Flask(__name__)
app.secret_key = os.environ.get('SECRET_KEY', 'dev-secret')
DATABASE_URL = os.environ.get('DATABASE_URL',
                              'postgres://postgres:postgres@localhost:5432/migom')


def connect():
    u = urlparse(DATABASE_URL)
    return pg.connect(user=unquote(u.username or 'postgres'),
                      password=unquote(u.password or ''),
                      host=u.hostname or 'localhost', port=u.port or 5432,
                      database=(u.path or '/migom').lstrip('/'))


@contextmanager
def cursor(conn):
    cur = conn.cursor()
    try:
        yield cur
    finally:
        cur.close()


def query_dicts(conn, sql, params=None):
    """Выполнить SELECT и вернуть список словарей {столбец: значение}."""
    cur = conn.cursor()
    try:
        cur.execute(sql, params or [])
        names = [d[0] if isinstance(d[0], str) else d[0].decode() for d in cur.description]
        return [dict(zip(names, row)) for row in cur.fetchall()]
    finally:
        cur.close()


def get_table(name):
    if name not in TABLES:
        abort(404)
    return TABLES[name]


DOMAIN_HINTS = {
    'd_phone': 'Телефон должен быть в формате +7 XXX XXX-XX-XX.',
    'd_email': 'Некорректный адрес e-mail.',
    'd_passport': 'Паспорт должен быть в формате «7101 123456».',
    'd_money': 'Денежная сумма не может быть отрицательной.',
    'd_qty_pos': 'Значение должно быть больше нуля.',
    'd_qty': 'Значение не может быть отрицательным.',
    'd_name': 'Текстовое поле не может быть пустым.',
    'd_order_status': 'Недопустимый статус заказа.',
    'd_pay_status': 'Недопустимый статус оплаты.',
    'employee_age': 'Сотруднику на момент найма должно быть не менее 18 лет.',
    'promo_percent': 'Процентная скидка должна быть от 0 до 100.',
    'promo_dates': 'Дата окончания промокода не может быть раньше даты начала.',
    'order_delivery_time': 'Фактическое время доставки не может быть раньше создания заказа.',
}


def human_error(e, op=None):
    """Понятное сообщение из ошибки PostgreSQL."""
    info = e.args[0] if e.args and isinstance(e.args[0], dict) else {}
    msg = (info.get('M') or str(e)).strip()
    code = info.get('C') or ''
    detail = info.get('D') or ''
    if code == '23505':
        return f'Такое значение уже есть (нарушена уникальность). {detail}'
    if code == '23503':
        if op == 'delete':
            return f'Нельзя удалить: на запись ссылаются другие таблицы. {detail}'
        return f'Указана несуществующая связанная запись. {detail}'
    if code == '23502':
        return f'Не заполнено обязательное поле «{info.get("c", "")}».'
    for dom, text in DOMAIN_HINTS.items():
        if dom in msg:
            return text
    if code == '23514':
        return f'Значение не проходит ограничение базы данных: {msg}'
    if code.startswith('22'):
        return f'Недопустимое значение поля: {msg}'
    return msg  # сообщения наших триггеров (RAISE EXCEPTION) читаемы как есть


def select_sql(meta, table, where=''):
    """SELECT со всеми столбцами и подстановкой названий."""
    cols, joins = ['t.id'], []
    for i, c in enumerate(meta['columns']):
        cols.append(f't.{c["name"]}')
        if c['type'] == 'fk':
            a = f'r{i}'
            ref = TABLES[c['ref']]
            disp = ref['display'].format(a=a)
            joins.append(f'LEFT JOIN {c["ref"]} {a} ON {a}.id = t.{c["name"]}')
            cols.append(f'({disp}) AS "{c["name"]}__label"')
    return f'SELECT {", ".join(cols)} FROM {table} t {" ".join(joins)} {where} ORDER BY t.id'


def fk_options(conn):
    """Варианты для выпадающих списков"""
    opts = {}
    with cursor(conn) as cur:
        for meta in TABLES.values():
            for c in meta['columns']:
                if c['type'] == 'fk' and c['ref'] not in opts:
                    ref = TABLES[c['ref']]
                    cur.execute(f'SELECT a.id, {ref["display"].format(a="a")} '
                                f'FROM {c["ref"]} a ORDER BY 2')
                    opts[c['ref']] = cur.fetchall()
    return opts


def fmt(value, ctype):
    """Значение для поля формы."""
    if value is None:
        return ''
    if ctype == 'datetime' and isinstance(value, datetime):
        return value.strftime('%Y-%m-%dT%H:%M')
    if ctype == 'date' and isinstance(value, (date, datetime)):
        return value.isoformat()
    return value


def parse_form(meta, for_insert):
    values = {}
    for c in meta['columns']:
        if c.get('readonly'):
            continue
        if c['type'] == 'bool':
            values[c['name']] = 'on' in request.form.getlist(c['name'])
            continue
        raw = (request.form.get(c['name']) or '').strip()
        if raw == '':
            if for_insert:
                continue  # пусть сработает DEFAULT из БД (или NOT NULL отвергнет)
            values[c['name']] = None
        else:
            if c['type'] == 'num':
                raw = raw.replace(',', '.')
            values[c['name']] = raw
    return values


@app.route('/')
def index():
    conn = connect()
    try:
        cards = []
        with cursor(conn) as cur:
            for name, meta in TABLES.items():
                cur.execute(f'SELECT count(*) FROM {name}')
                cards.append({'name': name, 'title': meta['title'], 'count': cur.fetchone()[0]})
        return render_template('index.html', cards=cards)
    finally:
        conn.close()


@app.route('/<table>/')
def list_rows(table):
    meta = get_table(table)
    conn = connect()
    try:
        rows = query_dicts(conn, select_sql(meta, table))
        return render_template('list.html', table=table, meta=meta, rows=rows)
    finally:
        conn.close()


def save_form(table, meta, row_id=None):
    conn = connect()
    try:
        values = parse_form(meta, for_insert=row_id is None)
        with cursor(conn) as cur:
            if row_id is None:
                names = list(values)
                cur.execute(
                    f'INSERT INTO {table} ({", ".join(names)}) '
                    f'VALUES ({", ".join(["%s"] * len(names))})', [values[n] for n in names])
            else:
                sets = ", ".join(f'{n} = %s' for n in values)
                cur.execute(f'UPDATE {table} SET {sets} WHERE id = %s',
                            list(values.values()) + [row_id])
        conn.commit()
        flash('Запись сохранена.', 'ok')
        return None
    except pg.Error as e:
        conn.rollback()
        return human_error(e)
    finally:
        conn.close()


@app.route('/<table>/new', methods=['GET', 'POST'])
def add_row(table):
    meta = get_table(table)
    conn = connect()
    try:
        options = fk_options(conn)
    finally:
        conn.close()
    if request.method == 'POST':
        err = save_form(table, meta)
        if err is None:
            return redirect(url_for('list_rows', table=table))
        flash(err, 'error')
        data = {c['name']: request.form.get(c['name'], '') for c in meta['columns']}
        data.update({c['name']: 'on' in request.form.getlist(c['name'])
                     for c in meta['columns'] if c['type'] == 'bool'})
        return render_template('form.html', table=table, meta=meta, data=data,
                               options=options, row_id=None, fmt=fmt)
    return render_template('form.html', table=table, meta=meta, data={}, options=options,
                           row_id=None, fmt=fmt)


@app.route('/<table>/<int:row_id>/edit', methods=['GET', 'POST'])
def edit_row(table, row_id):
    meta = get_table(table)
    conn = connect()
    try:
        options = fk_options(conn)
        found = query_dicts(conn, f'SELECT * FROM {table} WHERE id = %s', [row_id])
        row = found[0] if found else None
    finally:
        conn.close()
    if row is None:
        abort(404)
    if request.method == 'POST':
        err = save_form(table, meta, row_id)
        if err is None:
            return redirect(url_for('list_rows', table=table))
        flash(err, 'error')
        data = {c['name']: request.form.get(c['name'], '') for c in meta['columns']}
        data.update({c['name']: 'on' in request.form.getlist(c['name'])
                     for c in meta['columns'] if c['type'] == 'bool'})
        data.update({c['name']: row[c['name']] for c in meta['columns'] if c.get('readonly')})
        return render_template('form.html', table=table, meta=meta, data=data,
                               options=options, row_id=row_id, fmt=fmt)
    return render_template('form.html', table=table, meta=meta, data=row, options=options,
                           row_id=row_id, fmt=fmt)


@app.route('/<table>/<int:row_id>/delete', methods=['POST'])
def delete_row(table, row_id):
    get_table(table)
    conn = connect()
    try:
        with cursor(conn) as cur:
            cur.execute(f'DELETE FROM {table} WHERE id = %s', (row_id,))
        conn.commit()
        flash('Запись удалена.', 'ok')
    except pg.Error as e:
        conn.rollback()
        flash(human_error(e, 'delete'), 'error')
    finally:
        conn.close()
    return redirect(url_for('list_rows', table=table))


@app.template_filter('show')
def show(v):
    if v is None:
        return '—'
    if isinstance(v, bool):
        return 'да' if v else 'нет'
    if isinstance(v, datetime):
        return v.strftime('%d.%m.%Y %H:%M')
    if isinstance(v, date):
        return v.strftime('%d.%m.%Y')
    if isinstance(v, Decimal):
        return f'{v:,.2f}'.replace(',', ' ')
    return v


if __name__ == '__main__':
    app.run(debug=True)
