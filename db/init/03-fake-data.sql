-- Fake but repeatable data: the seed makes every fresh database look the same,
-- so screenshots and docs stay comparable. Delivery dates are relative to the
-- day the database was created (last 180 days).
SELECT setseed(0.42);

-- Dealers: every customer has dealers in every province. Big cities get more,
-- so that demo users such as DNN-34-0012 and NST-35-0004 always exist.
INSERT INTO dealer (code, customer_code, plate, seq, name, opened_on)
SELECT dc.customer_code || '-' || lpad(dc.plate::text, 2, '0') || '-' || lpad(s::text, 4, '0'),
       dc.customer_code,
       dc.plate,
       s,
       dc.province_name || ' Dealer ' || s,
       date '2018-01-01' + floor(random() * 2500)::int
FROM (
    SELECT c.code AS customer_code,
           p.plate,
           p.name AS province_name,
           CASE p.plate
               WHEN 34 THEN 12                     -- İstanbul
               WHEN  6 THEN 6  WHEN 35 THEN 6      -- Ankara, İzmir
               WHEN 16 THEN 4                      -- Bursa
               WHEN  1 THEN 3  WHEN  7 THEN 3      -- Adana, Antalya
               WHEN 27 THEN 3  WHEN 42 THEN 3      -- Gaziantep, Konya
               ELSE 1 + floor(random() * 2)::int   -- 1 or 2 elsewhere
           END AS dealer_count
    FROM customer c
    CROSS JOIN province p
    ORDER BY c.code, p.plate
) dc
CROSS JOIN LATERAL generate_series(1, dc.dealer_count) AS s;

-- Deliveries: for each dealer and each day (Mon–Sat) of the last 180 days,
-- roughly a 60 % chance of one delivery of one of that customer's products.
-- The random numbers are drawn per row in the CTE; an uncorrelated
-- "LATERAL (SELECT random())" would be evaluated only once.
WITH dealer_day AS (
    SELECT d.code AS dealer_code,
           d.customer_code,
           d.plate,
           day::date  AS delivered_on,
           random()   AS r_happens,
           random()   AS r_product,
           random()   AS r_quantity,
           random()   AS r_status
    FROM dealer d
    CROSS JOIN generate_series(current_date - 179, current_date, interval '1 day') AS day
    ORDER BY d.code, day
)
INSERT INTO delivery (customer_code, dealer_code, sku, delivered_on, quantity, amount_try, status)
SELECT x.customer_code,
       x.dealer_code,
       pr.sku,
       x.delivered_on,
       q.quantity,
       q.quantity * pr.unit_price,
       CASE WHEN x.r_status < 0.03 THEN 'RETURNED'
            WHEN x.r_status < 0.10 THEN 'LATE'
            ELSE 'DELIVERED' END
FROM dealer_day x
JOIN LATERAL (
    SELECT p.sku, p.unit_price
    FROM product p
    WHERE p.customer_code = x.customer_code
    ORDER BY p.sku
    OFFSET floor(x.r_product * (SELECT count(*) FROM product p2 WHERE p2.customer_code = x.customer_code))::int
    LIMIT 1
) pr ON true
CROSS JOIN LATERAL (
    SELECT ((10 + floor(x.r_quantity * 90))
            * CASE WHEN x.plate IN (6, 34, 35) THEN 2 ELSE 1 END)::int AS quantity
) q
WHERE x.r_happens < 0.6
  AND extract(isodow FROM x.delivered_on) < 7;

ANALYZE;
