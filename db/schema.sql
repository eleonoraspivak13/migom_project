-- =====================================================================
--  База данных сервиса доставки продуктов «Мигом»
-- =====================================================================
SET client_encoding = 'UTF8';
DROP SCHEMA IF EXISTS public CASCADE;
CREATE SCHEMA public;

-- ---------------------------------------------------------------------
-- 1. ДОМЕНЫ (повторяющиеся ограничения)
-- ---------------------------------------------------------------------
CREATE DOMAIN d_name AS varchar(100)
    CHECK (length(trim(VALUE)) > 0);
CREATE DOMAIN d_phone AS varchar(16)
    CHECK (VALUE ~ '^\+7 [0-9]{3} [0-9]{3}-[0-9]{2}-[0-9]{2}$');
CREATE DOMAIN d_email AS varchar(100)
    CHECK (VALUE ~ '^[^@[:space:]]+@[^@[:space:]]+\.[^@[:space:]]+$');
CREATE DOMAIN d_passport AS varchar(11)
    CHECK (VALUE ~ '^[0-9]{4} [0-9]{6}$');
CREATE DOMAIN d_money AS numeric(12,2)
    CHECK (VALUE >= 0);
CREATE DOMAIN d_qty AS integer
    CHECK (VALUE >= 0);
CREATE DOMAIN d_qty_pos AS integer
    CHECK (VALUE > 0);
CREATE DOMAIN d_order_status AS varchar(20)
    CHECK (VALUE IN ('новый','собирается','в доставке','доставлен','отменён'));
CREATE DOMAIN d_pay_status AS varchar(20)
    CHECK (VALUE IN ('ожидает','оплачено','возврат','отменено'));

CREATE SEQUENCE order_number_seq;

-- ---------------------------------------------------------------------
-- 2. ТАБЛИЦЫ
-- ---------------------------------------------------------------------
CREATE TABLE job_position (
    id      serial PRIMARY KEY,
    name    d_name  NOT NULL UNIQUE,
    salary  d_money NOT NULL
);

CREATE TABLE employee (
    id          serial PRIMARY KEY,
    last_name   d_name     NOT NULL,
    first_name  d_name     NOT NULL,
    middle_name d_name,
    phone       d_phone    NOT NULL UNIQUE,
    passport    d_passport NOT NULL UNIQUE,
    birth_date  date       NOT NULL CHECK (birth_date <= current_date),
    hire_date   date       NOT NULL DEFAULT current_date,
    status      varchar(20) NOT NULL DEFAULT 'работает'
                CHECK (status IN ('работает','уволен')),
    position_id integer    NOT NULL REFERENCES job_position(id) ON DELETE RESTRICT,
    CONSTRAINT employee_age CHECK (hire_date >= birth_date + INTERVAL '18 years')
);

CREATE TABLE client (
    id            serial PRIMARY KEY,
    last_name     d_name  NOT NULL,
    first_name    d_name  NOT NULL,
    phone         d_phone NOT NULL UNIQUE,
    email         d_email,
    registered_on date    NOT NULL DEFAULT current_date,
    status        varchar(20) NOT NULL DEFAULT 'активен'
                  CHECK (status IN ('активен','заблокирован'))
);

CREATE TABLE address (
    id              serial PRIMARY KEY,
    client_id       integer NOT NULL REFERENCES client(id) ON DELETE RESTRICT,
    city            d_name  NOT NULL,
    street          d_name  NOT NULL,
    house           varchar(10) NOT NULL,
    flat            varchar(10),
    entrance        varchar(10),
    floor           d_qty_pos,
    courier_comment varchar(200)
);

CREATE TABLE category (
    id    serial PRIMARY KEY,
    name  d_name NOT NULL UNIQUE
);

CREATE TABLE product (
    id              serial PRIMARY KEY,
    name            d_name  NOT NULL,
    barcode         varchar(13) NOT NULL UNIQUE CHECK (barcode ~ '^[0-9]{8,13}$'),
    category_id     integer NOT NULL REFERENCES category(id) ON DELETE RESTRICT,
    price           d_money NOT NULL,
    unit            varchar(10) NOT NULL CHECK (unit IN ('шт','кг','л','уп')),
    shelf_life_days d_qty_pos,
    producer        d_name  NOT NULL,
    weight_g        d_qty_pos NOT NULL
);

CREATE TABLE stock (
    id          serial PRIMARY KEY,
    product_id  integer NOT NULL REFERENCES product(id) ON DELETE RESTRICT,
    quantity    d_qty   NOT NULL,
    received_on date    NOT NULL DEFAULT current_date
);

CREATE TABLE promo (
    id             serial PRIMARY KEY,
    code           varchar(30) NOT NULL UNIQUE,
    discount_type  varchar(15) NOT NULL CHECK (discount_type IN ('процент','фиксированная')),
    discount_value d_money NOT NULL,
    min_order_sum  d_money NOT NULL DEFAULT 0,
    starts_on      date    NOT NULL,
    ends_on        date    NOT NULL,
    usage_limit    d_qty_pos NOT NULL,
    CONSTRAINT promo_dates   CHECK (ends_on >= starts_on),
    CONSTRAINT promo_percent CHECK (discount_type <> 'процент' OR discount_value <= 100)
);

CREATE TABLE orders (
    id              serial PRIMARY KEY,
    order_number    varchar(12) NOT NULL UNIQUE
                    DEFAULT ('М-' || lpad(nextval('order_number_seq')::text, 6, '0')),
    created_at      timestamp NOT NULL DEFAULT now(),
    planned_at      timestamp,
    delivered_at    timestamp,
    status          d_order_status NOT NULL DEFAULT 'новый',
    client_id       integer NOT NULL REFERENCES client(id)   ON DELETE RESTRICT,
    address_id      integer NOT NULL REFERENCES address(id)  ON DELETE RESTRICT,
    courier_id      integer REFERENCES employee(id) ON DELETE RESTRICT,
    promo_id        integer REFERENCES promo(id)    ON DELETE RESTRICT,
    subtotal        d_money NOT NULL DEFAULT 0,
    discount_amount d_money NOT NULL DEFAULT 0,
    delivery_cost   d_money NOT NULL DEFAULT 0,
    total           d_money NOT NULL DEFAULT 0,
    CONSTRAINT order_delivery_time CHECK (delivered_at IS NULL OR delivered_at >= created_at)
);

CREATE TABLE order_item (
    id         serial PRIMARY KEY,
    order_id   integer NOT NULL REFERENCES orders(id)  ON DELETE CASCADE,
    product_id integer NOT NULL REFERENCES product(id) ON DELETE RESTRICT,
    quantity   d_qty_pos NOT NULL,
    unit_price d_money   NOT NULL,
    CONSTRAINT order_item_unique UNIQUE (order_id, product_id)
);

CREATE TABLE payment (
    id          serial PRIMARY KEY,
    order_id    integer NOT NULL UNIQUE REFERENCES orders(id) ON DELETE RESTRICT,
    paid_at     timestamp,
    method      varchar(20) NOT NULL CHECK (method IN ('карта','наличные','СБП')),
    amount      d_money NOT NULL,
    status      d_pay_status NOT NULL DEFAULT 'ожидает',
    is_prepaid  boolean NOT NULL DEFAULT false
);

CREATE INDEX idx_orders_client  ON orders(client_id);
CREATE INDEX idx_orders_courier ON orders(courier_id);
CREATE INDEX idx_item_order     ON order_item(order_id);
CREATE INDEX idx_product_name   ON product(lower(name));

-- ---------------------------------------------------------------------
-- 3. ПРОЦЕДУРЫ И ТРИГГЕРЫ (ограничения, которые не выразить CHECK-ом)
-- ---------------------------------------------------------------------

-- 3.1. Заказ: проверки, смена статусов, склад, расчёт суммы.
--      Формула: итог = max(0, сумма_товаров − скидка) + доставка;
--      доставка = 0 при сумме товаров >= 3000, иначе 150 руб.
CREATE FUNCTION fn_orders_check() RETURNS trigger AS $$
DECLARE
    v_client   client%ROWTYPE;
    v_promo    promo%ROWTYPE;
    v_courier  employee%ROWTYPE;
    v_sub      numeric := 0;
    v_disc     numeric := 0;
    v_deliv    numeric := 0;
    v_cnt      integer;
    v_need     integer;
    v_take     integer;
    r          record;
    s          record;
BEGIN
    IF TG_OP = 'INSERT' AND NEW.status <> 'новый' THEN
        RAISE EXCEPTION 'Новый заказ должен создаваться со статусом «новый»';
    END IF;

    -- клиент не заблокирован, адрес принадлежит клиенту
    IF TG_OP = 'INSERT' OR NEW.client_id IS DISTINCT FROM OLD.client_id
                        OR NEW.address_id IS DISTINCT FROM OLD.address_id THEN
        SELECT * INTO v_client FROM client WHERE id = NEW.client_id;
        IF v_client.status = 'заблокирован' THEN
            RAISE EXCEPTION 'Клиент % % заблокирован и не может оформить заказ',
                v_client.last_name, v_client.first_name;
        END IF;
        IF NOT EXISTS (SELECT 1 FROM address
                       WHERE id = NEW.address_id AND client_id = NEW.client_id) THEN
            RAISE EXCEPTION 'Адрес доставки не принадлежит выбранному клиенту';
        END IF;
    END IF;

    -- промокод: срок действия и лимит использований
    IF NEW.promo_id IS NOT NULL
       AND (TG_OP = 'INSERT' OR NEW.promo_id IS DISTINCT FROM OLD.promo_id) THEN
        SELECT * INTO v_promo FROM promo WHERE id = NEW.promo_id;
        IF current_date NOT BETWEEN v_promo.starts_on AND v_promo.ends_on THEN
            RAISE EXCEPTION 'Промокод «%» не действует в текущую дату', v_promo.code;
        END IF;
        SELECT count(*) INTO v_cnt FROM orders
         WHERE promo_id = NEW.promo_id AND status <> 'отменён' AND id <> NEW.id;
        IF v_cnt >= v_promo.usage_limit THEN
            RAISE EXCEPTION 'Лимит использований промокода «%» исчерпан', v_promo.code;
        END IF;
    END IF;

    -- курьер: должность «Курьер», работает, назначается на «собирается»
    IF NEW.courier_id IS NOT NULL
       AND (TG_OP = 'INSERT' OR NEW.courier_id IS DISTINCT FROM OLD.courier_id) THEN
        SELECT e.* INTO v_courier FROM employee e
          JOIN job_position p ON p.id = e.position_id
         WHERE e.id = NEW.courier_id AND p.name = 'Курьер';
        IF NOT FOUND THEN
            RAISE EXCEPTION 'Назначить можно только сотрудника с должностью «Курьер»';
        END IF;
        IF v_courier.status <> 'работает' THEN
            RAISE EXCEPTION 'Сотрудник % уволен', v_courier.last_name;
        END IF;
        IF NEW.status <> 'собирается' THEN
            RAISE EXCEPTION 'Курьера можно назначить только на заказ в статусе «собирается»';
        END IF;
    END IF;

    -- смена статуса
    IF TG_OP = 'UPDATE' AND NEW.status IS DISTINCT FROM OLD.status THEN
        IF NOT ( (OLD.status = 'новый'      AND NEW.status IN ('собирается','отменён'))
              OR (OLD.status = 'собирается' AND NEW.status IN ('в доставке','отменён'))
              OR (OLD.status = 'в доставке' AND NEW.status = 'доставлен') ) THEN
            RAISE EXCEPTION 'Недопустимый переход статуса заказа: «%» -> «%»',
                OLD.status, NEW.status;
        END IF;

        IF OLD.status = 'новый' AND NEW.status = 'собирается' THEN
            -- итоговые суммы пересчитаются ниже, но проверки нужны на свежих цифрах
            SELECT COALESCE(SUM(quantity * unit_price), 0), count(*)
              INTO v_sub, v_cnt FROM order_item WHERE order_id = NEW.id;
            IF v_cnt = 0 THEN
                RAISE EXCEPTION 'В заказе нет ни одной строки';
            END IF;
            IF v_sub < 200 THEN
                RAISE EXCEPTION 'Минимальная сумма заказа — 200 руб. (сейчас %)', v_sub;
            END IF;
            IF NEW.promo_id IS NOT NULL THEN
                SELECT * INTO v_promo FROM promo WHERE id = NEW.promo_id;
                IF v_sub < v_promo.min_order_sum THEN
                    RAISE EXCEPTION 'Сумма заказа меньше минимальной для промокода «%» (% руб.)',
                        v_promo.code, v_promo.min_order_sum;
                END IF;
            END IF;
            -- списание остатков со склада (старые партии первыми)
            FOR r IN SELECT oi.product_id, oi.quantity, p.name
                       FROM order_item oi JOIN product p ON p.id = oi.product_id
                      WHERE oi.order_id = NEW.id LOOP
                v_need := r.quantity;
                FOR s IN SELECT id, quantity FROM stock
                          WHERE product_id = r.product_id AND quantity > 0
                          ORDER BY received_on, id FOR UPDATE LOOP
                    v_take := LEAST(s.quantity, v_need);
                    UPDATE stock SET quantity = quantity - v_take WHERE id = s.id;
                    v_need := v_need - v_take;
                    EXIT WHEN v_need = 0;
                END LOOP;
                IF v_need > 0 THEN
                    RAISE EXCEPTION 'Недостаточно товара «%» на складе', r.name;
                END IF;
            END LOOP;
        END IF;

        IF NEW.status = 'в доставке' THEN
            IF NEW.courier_id IS NULL THEN
                RAISE EXCEPTION 'Нельзя передать в доставку заказ без курьера';
            END IF;
            IF EXISTS (SELECT 1 FROM orders WHERE courier_id = NEW.courier_id
                        AND status = 'в доставке' AND id <> NEW.id) THEN
                RAISE EXCEPTION 'Курьер уже ведёт другой заказ';
            END IF;
        END IF;

        IF NEW.status = 'доставлен' AND NEW.delivered_at IS NULL THEN
            NEW.delivered_at := now();
        END IF;

        IF NEW.status = 'отменён' THEN
            IF OLD.status = 'собирается' THEN      -- вернуть товар на склад
                INSERT INTO stock(product_id, quantity)
                SELECT product_id, quantity FROM order_item WHERE order_id = NEW.id;
            END IF;
            UPDATE payment SET status = 'возврат'  WHERE order_id = NEW.id AND status = 'оплачено';
            UPDATE payment SET status = 'отменено' WHERE order_id = NEW.id AND status = 'ожидает';
        END IF;
    END IF;

    -- расчёт сумм (пока заказ можно менять)
    IF TG_OP = 'INSERT' OR OLD.status = 'новый' THEN
        SELECT COALESCE(SUM(quantity * unit_price), 0) INTO v_sub
          FROM order_item WHERE order_id = NEW.id;
        IF NEW.promo_id IS NOT NULL THEN
            SELECT * INTO v_promo FROM promo WHERE id = NEW.promo_id;
            IF v_sub >= v_promo.min_order_sum THEN
                IF v_promo.discount_type = 'процент' THEN
                    v_disc := round(v_sub * v_promo.discount_value / 100, 2);
                ELSE
                    v_disc := v_promo.discount_value;
                END IF;
            END IF;
        END IF;
        v_disc  := LEAST(v_disc, v_sub);
        v_deliv := CASE WHEN v_sub = 0 OR v_sub >= 3000 THEN 0 ELSE 150 END;
        NEW.subtotal        := v_sub;
        NEW.discount_amount := v_disc;
        NEW.delivery_cost   := v_deliv;
        NEW.total           := GREATEST(0, v_sub - v_disc) + v_deliv;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_orders_check
    BEFORE INSERT OR UPDATE ON orders
    FOR EACH ROW EXECUTE FUNCTION fn_orders_check();

-- 3.2. Строка заказа: цена из каталога, наличие, правка только у нового заказа
CREATE FUNCTION fn_item_before() RETURNS trigger AS $$
DECLARE
    v_status text;
    v_have   bigint;
    v_oid    integer;
BEGIN
    v_oid := CASE WHEN TG_OP = 'DELETE' THEN OLD.order_id ELSE NEW.order_id END;
    SELECT status INTO v_status FROM orders WHERE id = v_oid;
    IF FOUND AND v_status <> 'новый' THEN
        RAISE EXCEPTION 'Состав заказа можно менять только в статусе «новый»';
    END IF;
    IF TG_OP = 'DELETE' THEN RETURN OLD; END IF;

    IF NEW.unit_price IS NULL THEN
        SELECT price INTO NEW.unit_price FROM product WHERE id = NEW.product_id;
    END IF;
    SELECT COALESCE(SUM(quantity), 0) INTO v_have FROM stock WHERE product_id = NEW.product_id;
    IF v_have < NEW.quantity THEN
        RAISE EXCEPTION 'Товара нет в нужном количестве (на складе %, нужно %)',
            v_have, NEW.quantity;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_item_before
    BEFORE INSERT OR UPDATE OR DELETE ON order_item
    FOR EACH ROW EXECUTE FUNCTION fn_item_before();

-- после любой правки строки заказ «трогается», и BEFORE-триггер пересчитывает суммы
CREATE FUNCTION fn_item_after() RETURNS trigger AS $$
BEGIN
    IF TG_OP IN ('UPDATE','DELETE') THEN
        UPDATE orders SET subtotal = subtotal WHERE id = OLD.order_id;
    END IF;
    IF TG_OP IN ('INSERT','UPDATE') THEN
        UPDATE orders SET subtotal = subtotal WHERE id = NEW.order_id;
    END IF;
    RETURN NULL;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_item_after
    AFTER INSERT OR UPDATE OR DELETE ON order_item
    FOR EACH ROW EXECUTE FUNCTION fn_item_after();

-- 3.3. Оплата: сумма из заказа, порядок статусов, оплата после доставки/по предоплате
CREATE FUNCTION fn_payment_check() RETURNS trigger AS $$
DECLARE
    v_order orders%ROWTYPE;
BEGIN
    SELECT * INTO v_order FROM orders WHERE id = NEW.order_id;
    IF TG_OP = 'INSERT' THEN
        IF v_order.status = 'отменён' THEN
            RAISE EXCEPTION 'Для отменённого заказа оплата не создаётся';
        END IF;
        IF NEW.amount IS NULL THEN NEW.amount := v_order.total; END IF;
    ELSE
        IF NEW.status IS DISTINCT FROM OLD.status AND NOT
           ( (OLD.status = 'ожидает'  AND NEW.status IN ('оплачено','отменено'))
          OR (OLD.status = 'оплачено' AND NEW.status = 'возврат') ) THEN
            RAISE EXCEPTION 'Недопустимый переход статуса оплаты: «%» -> «%»',
                OLD.status, NEW.status;
        END IF;
    END IF;

    IF NEW.status = 'оплачено' AND (TG_OP = 'INSERT' OR OLD.status <> 'оплачено') THEN
        IF NOT NEW.is_prepaid AND v_order.status <> 'доставлен' THEN
            RAISE EXCEPTION 'Оплата без предоплаты возможна только для доставленного заказа';
        END IF;
        IF NEW.paid_at IS NULL THEN NEW.paid_at := now(); END IF;
    END IF;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

CREATE TRIGGER trg_payment_check
    BEFORE INSERT OR UPDATE ON payment
    FOR EACH ROW EXECUTE FUNCTION fn_payment_check();

-- 3.4. Отчёт: выручка по дням (вызов: SELECT * FROM report_revenue('2026-01-01','2026-12-31'))
CREATE FUNCTION report_revenue(d_from date, d_to date)
RETURNS TABLE(day date, orders_count bigint, revenue numeric) AS $$
    SELECT o.delivered_at::date, count(*), sum(o.total)
      FROM orders o JOIN payment p ON p.order_id = o.id
     WHERE p.status = 'оплачено' AND o.delivered_at::date BETWEEN d_from AND d_to
     GROUP BY 1 ORDER BY 1;
$$ LANGUAGE sql STABLE;

-- ---------------------------------------------------------------------
-- 4. УЧЕБНЫЕ ДАННЫЕ
-- ---------------------------------------------------------------------
INSERT INTO job_position(name, salary) VALUES
 ('Курьер', 45000), ('Оператор сборки', 42000), ('Менеджер каталога', 60000),
 ('Бухгалтер', 65000), ('Администратор', 70000), ('Менеджер даркстора', 80000),
 ('Специалист техподдержки', 50000), ('Директор', 150000);

INSERT INTO employee(last_name, first_name, middle_name, phone, passport, birth_date, hire_date, position_id) VALUES
 ('Иванов',  'Пётр',   'Сергеевич',   '+7 912 111-22-33', '7101 123456', '1998-03-14', '2023-02-01', 1),
 ('Сидоров', 'Антон',  'Игоревич',    '+7 912 111-22-34', '7102 234567', '2000-07-21', '2024-05-10', 1),
 ('Кузнецова','Мария', 'Андреевна',   '+7 912 111-22-35', '7103 345678', '1995-11-02', '2022-09-15', 2),
 ('Орлова',  'Елена',  'Викторовна',  '+7 912 111-22-36', '7104 456789', '1990-01-30', '2021-03-01', 3),
 ('Белов',   'Дмитрий','Олегович',    '+7 912 111-22-37', '7105 567890', '1988-06-17', '2020-01-20', 4),
 ('Громов',  'Андрей', 'Павлович',    '+7 912 111-22-38', '7106 678901', '1985-09-09', '2019-04-01', 5),
 ('Тихонова','Ольга',  'Николаевна',  '+7 912 111-22-39', '7107 789012', '1992-12-25', '2022-06-01', 6),
 ('Лебедев', 'Сергей', 'Александрович','+7 912 111-22-40','7108 890123', '1980-04-04', '2018-01-10', 8);

INSERT INTO client(last_name, first_name, phone, email) VALUES
 ('Смирнова', 'Анна',    '+7 922 555-10-01', 'anna@example.com'),
 ('Попов',    'Илья',    '+7 922 555-10-02', 'ilya@example.com'),
 ('Ким',      'Мария',   '+7 922 555-10-03', NULL);
UPDATE client SET status = 'заблокирован' WHERE phone = '+7 922 555-10-03';

INSERT INTO address(client_id, city, street, house, flat, entrance, floor, courier_comment) VALUES
 (1, 'Тюмень', 'Республики', '10', '25', '2', 5, 'Домофон не работает, позвонить'),
 (1, 'Тюмень', 'Ленина',     '3',  '8',  '1', 2, NULL),
 (2, 'Тюмень', 'Мельникайте','100','12', '3', 9, NULL),
 (3, 'Тюмень', 'Широтная',   '20', '40', '1', 3, NULL);

INSERT INTO category(name) VALUES ('Молочные продукты'), ('Хлеб и выпечка'), ('Овощи и фрукты'), ('Напитки');

INSERT INTO product(name, barcode, category_id, price, unit, shelf_life_days, producer, weight_g) VALUES
 ('Молоко 3,2%',      '4600000000011', 1, 89.90,  'л',  10, 'Простоквашино', 1000),
 ('Кефир 1%',         '4600000000028', 1, 75.50,  'л',  7,  'Простоквашино', 900),
 ('Батон нарезной',   '4600000000035', 2, 45.00,  'шт', 3,  'Хлебозавод №1', 400),
 ('Яблоки Гала',      '4600000000042', 3, 129.00, 'кг', 14, 'Сады Кубани',   1000),
 ('Бананы',           '4600000000059', 3, 99.00,  'кг', 7,  'Эквадор',       1000),
 ('Вода негазированная 1,5 л','4600000000066', 4, 55.00, 'шт', 365, 'Святой источник', 1500),
 ('Сок яблочный 1 л', '4600000000073', 4, 120.00, 'шт', 180, 'Добрый',       1000),
 ('Сыр Российский',   '4600000000080', 1, 650.00, 'кг', 60, 'Сырная долина', 1000);

INSERT INTO stock(product_id, quantity, received_on) VALUES
 (1, 100, current_date - 3), (1, 50, current_date), (2, 80, current_date), (3, 60, current_date),
 (4, 40, current_date), (5, 40, current_date), (6, 200, current_date - 20),
 (7, 90, current_date), (8, 30, current_date);

INSERT INTO promo(code, discount_type, discount_value, min_order_sum, starts_on, ends_on, usage_limit) VALUES
 ('WELCOME10', 'процент',       10,  500, '2026-01-01', '2035-12-31', 1000),
 ('MINUS200',  'фиксированная', 200, 1000,'2026-01-01', '2035-12-31', 100);

-- заказ 1: доставлен и оплачен (с промокодом)
INSERT INTO orders(client_id, address_id, promo_id) VALUES (1, 1, 1);
INSERT INTO order_item(order_id, product_id, quantity) VALUES (1,1,4),(1,3,2),(1,8,1);
UPDATE orders SET status = 'собирается', courier_id = 1 WHERE id = 1;
UPDATE orders SET status = 'в доставке' WHERE id = 1;
UPDATE orders SET status = 'доставлен'  WHERE id = 1;
INSERT INTO payment(order_id, method) VALUES (1, 'карта');
UPDATE payment SET status = 'оплачено' WHERE order_id = 1;

-- заказ 2: на сборке
INSERT INTO orders(client_id, address_id) VALUES (2, 3);
INSERT INTO order_item(order_id, product_id, quantity) VALUES (2,4,2),(2,7,3);
UPDATE orders SET status = 'собирается', courier_id = 2 WHERE id = 2;

-- заказ 3: новый, ещё формируется
INSERT INTO orders(client_id, address_id) VALUES (1, 2);
INSERT INTO order_item(order_id, product_id, quantity) VALUES (3,6,6),(3,5,1);
