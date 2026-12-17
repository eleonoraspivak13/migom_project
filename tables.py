"""Описание таблиц для веб-интерфейса.
Типы полей: text, int, num, date, datetime, select, bool, fk.
display — SQL-выражение, которым строка таблицы показывается в списках выбора
({a} подставляется алиасом таблицы)."""

STATUS_ORDER = ['новый', 'собирается', 'в доставке', 'доставлен', 'отменён']

TABLES = {
    'job_position': {
        'title': 'Должности', 'display': "{a}.name",
        'columns': [
            {'name': 'name',   'label': 'Название', 'type': 'text', 'required': True},
            {'name': 'salary', 'label': 'Оклад, руб.', 'type': 'num', 'required': True},
        ],
    },
    'employee': {
        'title': 'Сотрудники', 'display': "{a}.last_name || ' ' || {a}.first_name",
        'columns': [
            {'name': 'last_name',   'label': 'Фамилия', 'type': 'text', 'required': True},
            {'name': 'first_name',  'label': 'Имя', 'type': 'text', 'required': True},
            {'name': 'middle_name', 'label': 'Отчество', 'type': 'text'},
            {'name': 'phone',       'label': 'Телефон', 'type': 'text', 'required': True,
             'hint': 'Формат: +7 912 345-67-89'},
            {'name': 'passport',    'label': 'Паспорт', 'type': 'text', 'required': True,
             'hint': 'Формат: 7101 123456'},
            {'name': 'birth_date',  'label': 'Дата рождения', 'type': 'date', 'required': True},
            {'name': 'hire_date',   'label': 'Дата найма', 'type': 'date',
             'hint': 'Пусто — сегодня'},
            {'name': 'status',      'label': 'Статус', 'type': 'select',
             'choices': ['работает', 'уволен']},
            {'name': 'position_id', 'label': 'Должность', 'type': 'fk', 'ref': 'job_position',
             'required': True},
        ],
    },
    'client': {
        'title': 'Клиенты', 'display': "{a}.last_name || ' ' || {a}.first_name",
        'columns': [
            {'name': 'last_name',  'label': 'Фамилия', 'type': 'text', 'required': True},
            {'name': 'first_name', 'label': 'Имя', 'type': 'text', 'required': True},
            {'name': 'phone',      'label': 'Телефон', 'type': 'text', 'required': True,
             'hint': 'Формат: +7 912 345-67-89'},
            {'name': 'email',      'label': 'E-mail', 'type': 'text'},
            {'name': 'registered_on', 'label': 'Дата регистрации', 'type': 'date',
             'hint': 'Пусто — сегодня'},
            {'name': 'status',     'label': 'Статус', 'type': 'select',
             'choices': ['активен', 'заблокирован']},
        ],
    },
    'address': {
        'title': 'Адреса доставки',
        'display': ("{a}.city || ', ул. ' || {a}.street || ', ' || {a}.house || "
                    "' (' || (SELECT c.last_name FROM client c WHERE c.id = {a}.client_id) || ')'"),
        'columns': [
            {'name': 'client_id', 'label': 'Клиент', 'type': 'fk', 'ref': 'client', 'required': True},
            {'name': 'city',      'label': 'Город', 'type': 'text', 'required': True},
            {'name': 'street',    'label': 'Улица', 'type': 'text', 'required': True},
            {'name': 'house',     'label': 'Дом', 'type': 'text', 'required': True},
            {'name': 'flat',      'label': 'Квартира', 'type': 'text'},
            {'name': 'entrance',  'label': 'Подъезд', 'type': 'text'},
            {'name': 'floor',     'label': 'Этаж', 'type': 'int'},
            {'name': 'courier_comment', 'label': 'Комментарий курьеру', 'type': 'text'},
        ],
    },
    'category': {
        'title': 'Категории товаров', 'display': "{a}.name",
        'columns': [
            {'name': 'name', 'label': 'Название', 'type': 'text', 'required': True},
        ],
    },
    'product': {
        'title': 'Товары', 'display': "{a}.name",
        'columns': [
            {'name': 'name',        'label': 'Название', 'type': 'text', 'required': True},
            {'name': 'barcode',     'label': 'Штрихкод', 'type': 'text', 'required': True,
             'hint': '8–13 цифр'},
            {'name': 'category_id', 'label': 'Категория', 'type': 'fk', 'ref': 'category', 'required': True},
            {'name': 'price',       'label': 'Цена, руб.', 'type': 'num', 'required': True},
            {'name': 'unit',        'label': 'Ед. изм.', 'type': 'select',
             'choices': ['шт', 'кг', 'л', 'уп'], 'required': True},
            {'name': 'shelf_life_days', 'label': 'Срок годности, дн.', 'type': 'int'},
            {'name': 'producer',    'label': 'Производитель', 'type': 'text', 'required': True},
            {'name': 'weight_g',    'label': 'Вес, г', 'type': 'int', 'required': True},
        ],
    },
    'stock': {
        'title': 'Склад (остатки)',
        'display': "(SELECT p.name FROM product p WHERE p.id = {a}.product_id) || ' — ' || {a}.quantity",
        'columns': [
            {'name': 'product_id',  'label': 'Товар', 'type': 'fk', 'ref': 'product', 'required': True},
            {'name': 'quantity',    'label': 'Количество', 'type': 'int', 'required': True},
            {'name': 'received_on', 'label': 'Дата поступления', 'type': 'date',
             'hint': 'Пусто — сегодня'},
        ],
    },
    'promo': {
        'title': 'Промокоды', 'display': "{a}.code",
        'columns': [
            {'name': 'code',           'label': 'Код', 'type': 'text', 'required': True},
            {'name': 'discount_type',  'label': 'Тип скидки', 'type': 'select',
             'choices': ['процент', 'фиксированная'], 'required': True},
            {'name': 'discount_value', 'label': 'Размер скидки', 'type': 'num', 'required': True,
             'hint': '% (0–100) или рубли'},
            {'name': 'min_order_sum',  'label': 'Мин. сумма заказа', 'type': 'num',
             'hint': 'Пусто — 0'},
            {'name': 'starts_on',      'label': 'Начало', 'type': 'date', 'required': True},
            {'name': 'ends_on',        'label': 'Окончание', 'type': 'date', 'required': True},
            {'name': 'usage_limit',    'label': 'Лимит использований', 'type': 'int', 'required': True},
        ],
    },
    'orders': {
        'title': 'Заказы', 'display': "{a}.order_number",
        'columns': [
            {'name': 'order_number', 'label': 'Номер', 'type': 'text', 'readonly': True},
            {'name': 'created_at',   'label': 'Создан', 'type': 'datetime', 'readonly': True},
            {'name': 'planned_at',   'label': 'Планируемая доставка', 'type': 'datetime'},
            {'name': 'delivered_at', 'label': 'Фактическая доставка', 'type': 'datetime',
             'hint': 'Заполняется при статусе «доставлен»'},
            {'name': 'status',       'label': 'Статус', 'type': 'select', 'choices': STATUS_ORDER},
            {'name': 'client_id',    'label': 'Клиент', 'type': 'fk', 'ref': 'client', 'required': True},
            {'name': 'address_id',   'label': 'Адрес', 'type': 'fk', 'ref': 'address', 'required': True},
            {'name': 'courier_id',   'label': 'Курьер', 'type': 'fk', 'ref': 'employee',
             'hint': 'Только сотрудник с должностью «Курьер», на заказ «собирается»'},
            {'name': 'promo_id',     'label': 'Промокод', 'type': 'fk', 'ref': 'promo'},
            {'name': 'subtotal',        'label': 'Сумма товаров', 'type': 'num', 'readonly': True},
            {'name': 'discount_amount', 'label': 'Скидка', 'type': 'num', 'readonly': True},
            {'name': 'delivery_cost',   'label': 'Доставка', 'type': 'num', 'readonly': True},
            {'name': 'total',           'label': 'Итого', 'type': 'num', 'readonly': True},
        ],
    },
    'order_item': {
        'title': 'Строки заказов',
        'display': "(SELECT o.order_number FROM orders o WHERE o.id = {a}.order_id) || ' / ' || "
                   "(SELECT p.name FROM product p WHERE p.id = {a}.product_id)",
        'columns': [
            {'name': 'order_id',   'label': 'Заказ', 'type': 'fk', 'ref': 'orders', 'required': True},
            {'name': 'product_id', 'label': 'Товар', 'type': 'fk', 'ref': 'product', 'required': True},
            {'name': 'quantity',   'label': 'Количество', 'type': 'int', 'required': True},
            {'name': 'unit_price', 'label': 'Цена за единицу', 'type': 'num',
             'hint': 'Пусто — текущая цена из каталога'},
        ],
    },
    'payment': {
        'title': 'Оплаты',
        'display': "(SELECT o.order_number FROM orders o WHERE o.id = {a}.order_id)",
        'columns': [
            {'name': 'order_id',   'label': 'Заказ', 'type': 'fk', 'ref': 'orders', 'required': True},
            {'name': 'paid_at',    'label': 'Дата оплаты', 'type': 'datetime'},
            {'name': 'method',     'label': 'Способ', 'type': 'select',
             'choices': ['карта', 'наличные', 'СБП'], 'required': True},
            {'name': 'amount',     'label': 'Сумма', 'type': 'num', 'hint': 'Пусто — итог заказа'},
            {'name': 'status',     'label': 'Статус', 'type': 'select',
             'choices': ['ожидает', 'оплачено', 'возврат', 'отменено']},
            {'name': 'is_prepaid', 'label': 'Предоплата', 'type': 'bool'},
        ],
    },
}
