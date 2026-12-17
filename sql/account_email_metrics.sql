-- Analiza rejestracji kont i metryk e-mailowych (Google BigQuery)
-- Cel: Zestawienie dziennej liczby nowych kont oraz wysłanych, otwartych
--      i klikniętych wiadomości z rankingiem Top 10 krajów.

WITH
-- Dane na poziomie konta: pierwsza sesja jako data rejestracji + atrybuty
acc_info AS (
    SELECT
        a.id AS account_id,
        CAST(MIN(s.date) AS DATE) AS created_date,
        ANY_VALUE(sp.country) AS country,
        a.send_interval,
        a.is_verified,
        a.is_unsubscribed
    FROM `DA.account` AS a
    JOIN `DA.account_session` AS acs
        ON a.id = acs.account_id
    JOIN `DA.session` AS s
        ON acs.ga_session_id = s.ga_session_id
    JOIN `DA.session_params` AS sp
        ON acs.ga_session_id = sp.ga_session_id
    GROUP BY 1, 4, 5, 6
),

-- Dzienna agregacja liczby utworzonych kont według wymiarów analitycznych
acc_grouped AS (
    SELECT
        created_date AS date,
        country,
        send_interval,
        is_verified,
        is_unsubscribed,
        COUNT(account_id) AS account_cnt
    FROM acc_info
    GROUP BY 1, 2, 3, 4, 5
),

-- Deduplikacja identyfikatorów wiadomości przed złączeniem (ochrona przed fan-outem)
mail_open_distinct_id AS (
    SELECT DISTINCT id_message
    FROM `DA.email_open`
),

mail_visit_distinct_id AS (
    SELECT DISTINCT id_message
    FROM `DA.email_visit`
),

-- Dzienna agregacja aktywności e-mailowej (wysłane, unikalne otwarcia i kliknięcia)
mail_grouped AS (
    SELECT
        DATE_ADD(a.created_date, INTERVAL es.sent_date DAY) AS date,
        a.country,
        a.send_interval,
        a.is_verified,
        a.is_unsubscribed,
        COUNT(es.id_message) AS sent_msg,
        COUNT(eo.id_message) AS open_msg,
        COUNT(ev.id_message) AS visit_msg
    FROM `DA.email_sent` AS es
    JOIN acc_info AS a
        ON es.id_account = a.account_id
    LEFT JOIN mail_open_distinct_id AS eo
        ON es.id_message = eo.id_message
    LEFT JOIN mail_visit_distinct_id AS ev
        ON es.id_message = ev.id_message
    GROUP BY 1, 2, 3, 4, 5
),

-- Połączenie obu strumieni zdarzeń (konta + maile) bez utraty rekordów
acc_and_mail AS (
    SELECT
        date,
        country,
        send_interval,
        is_verified,
        is_unsubscribed,
        account_cnt,
        0 AS sent_msg,
        0 AS open_msg,
        0 AS visit_msg
    FROM acc_grouped

    UNION ALL

    SELECT
        date,
        country,
        send_interval,
        is_verified,
        is_unsubscribed,
        0 AS account_cnt,
        sent_msg,
        open_msg,
        visit_msg
    FROM mail_grouped
),

-- Konsolidacja do jednego wiersza na kombinację daty i wymiarów + sumy krajowe
total_values_for_country AS (
    SELECT
        date,
        country,
        send_interval,
        is_verified,
        is_unsubscribed,
        SUM(account_cnt) AS account_cnt,
        SUM(sent_msg) AS sent_msg,
        SUM(open_msg) AS open_msg,
        SUM(visit_msg) AS visit_msg,
        SUM(SUM(account_cnt)) OVER (PARTITION BY country) AS total_country_account_cnt,
        SUM(SUM(sent_msg)) OVER (PARTITION BY country) AS total_country_sent_cnt
    FROM acc_and_mail
    GROUP BY 1, 2, 3, 4, 5
),

-- Ranking krajów pod względem liczby kont oraz liczby wysłanych wiadomości
final AS (
    SELECT
        date,
        country,
        send_interval,
        is_verified,
        is_unsubscribed,
        account_cnt,
        sent_msg,
        open_msg,
        visit_msg,
        total_country_account_cnt,
        total_country_sent_cnt,
        DENSE_RANK() OVER (ORDER BY total_country_account_cnt DESC) AS rank_total_country_account_cnt,
        DENSE_RANK() OVER (ORDER BY total_country_sent_cnt DESC) AS rank_total_country_sent_cnt
    FROM total_values_for_country
)

-- Wynik końcowy: Top 10 krajów według liczby kont lub wolumenu wysyłek
SELECT
    date,
    country,
    send_interval,
    is_verified,
    is_unsubscribed,
    account_cnt,
    sent_msg,
    open_msg,
    visit_msg,
    total_country_account_cnt,
    total_country_sent_cnt,
    rank_total_country_account_cnt,
    rank_total_country_sent_cnt
FROM final
WHERE rank_total_country_account_cnt <= 10
   OR rank_total_country_sent_cnt <= 10
ORDER BY 1, 2;
