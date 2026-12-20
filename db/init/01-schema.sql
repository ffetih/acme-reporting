-- acme-reporting: one shared reporting schema.
-- Every customer (tenant) lives in the SAME tables and is told apart only by customer_code.
-- That is the realistic starting point, and the reason isolation has to be designed, not assumed.

CREATE TABLE customer (
    code  varchar(3) PRIMARY KEY,   -- DNN, NST: also the prefix of every dealer username
    name  text NOT NULL
);

CREATE TABLE province (
    plate   smallint PRIMARY KEY CHECK (plate BETWEEN 1 AND 81),   -- Turkish licence-plate code
    name    text NOT NULL,
    region  text NOT NULL
);

-- Dealer code = Grafana username: <customer>-<plate>-<seq>, e.g. DNN-34-0012
CREATE TABLE dealer (
    code           varchar(11) PRIMARY KEY,
    customer_code  varchar(3)  NOT NULL REFERENCES customer (code),
    plate          smallint    NOT NULL REFERENCES province (plate),
    seq            smallint    NOT NULL CHECK (seq BETWEEN 1 AND 9999),
    name           text        NOT NULL,
    opened_on      date        NOT NULL,
    UNIQUE (customer_code, plate, seq),
    UNIQUE (code, customer_code),   -- target of the composite FK below
    CHECK (code = customer_code || '-' || lpad(plate::text, 2, '0') || '-' || lpad(seq::text, 4, '0'))
);

CREATE TABLE product (
    sku            varchar(12)   PRIMARY KEY,
    customer_code  varchar(3)    NOT NULL REFERENCES customer (code),
    name           text          NOT NULL,
    category       text          NOT NULL,
    unit_price     numeric(10,2) NOT NULL CHECK (unit_price > 0),
    UNIQUE (sku, customer_code)
);

-- customer_code is repeated on every fact row on purpose: it is the tenant key
-- that Row-Level Security will filter on later. The composite foreign keys make
-- sure it can never disagree with the dealer's or the product's customer.
CREATE TABLE delivery (
    id             bigint GENERATED ALWAYS AS IDENTITY PRIMARY KEY,
    customer_code  varchar(3)    NOT NULL,
    dealer_code    varchar(11)   NOT NULL,
    sku            varchar(12)   NOT NULL,
    delivered_on   date          NOT NULL,
    quantity       integer       NOT NULL CHECK (quantity > 0),
    amount_try     numeric(12,2) NOT NULL,
    status         text          NOT NULL CHECK (status IN ('DELIVERED', 'LATE', 'RETURNED')),
    FOREIGN KEY (dealer_code, customer_code) REFERENCES dealer (code, customer_code),
    FOREIGN KEY (sku, customer_code)         REFERENCES product (sku, customer_code)
);

CREATE INDEX delivery_dealer_day   ON delivery (dealer_code, delivered_on);
CREATE INDEX delivery_customer_day ON delivery (customer_code, delivered_on);
