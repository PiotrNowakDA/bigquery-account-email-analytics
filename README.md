# Analiza rejestracji kont i kampanii e-mailowych (Google BigQuery)

## Cel biznesowy

Projekt przygotowuje zunifikowany zbiór danych analitycznych gotowy pod raportowanie w narzędziach BI, który pozwala zespołom produktu i marketingu monitorować w czasie:

* dynamikę rejestracji nowych kont użytkowników,
* wolumen oraz skuteczność komunikacji e-mailowej (liczba wysłanych wiadomości, unikalnych otwarć oraz kliknięć/wizyt),
* różnice w zaangażowaniu według kraju, częstotliwości wysyłki (`send_interval`), statusu weryfikacji (`is_verified`) oraz rezygnacji z subskrypcji (`is_unsubscribed`).

Zestaw wynikowy ogranicza zakres do **Top 10 rynków** pod względem łącznej liczby utworzonych kont lub łącznej liczby wysłanych wiadomości (z uwzględnieniem remisów).

## Technologie

* **Google BigQuery (SQL)** — CTE (`WITH`), deduplikacja przed `LEFT JOIN`, `UNION ALL`, `DATE_ADD`, funkcje okienkowe (`SUM(SUM(...)) OVER`, `DENSE_RANK()`).

## Wykorzystane tabele źródłowe

Zapytanie operuje na schemacie `DA`:

| Tabela | Rola w analizie |
| :--- | :--- |
| `DA.account` | Atrybuty kont (`id`, `send_interval`, `is_verified`, `is_unsubscribed`). |
| `DA.account_session` | Tabela mapująca łącząca konta z sesjami (`account_id`, `ga_session_id`). |
| `DA.session` | Daty sesji użytkowników — najwcześniejsza sesja wyznacza datę utworzenia konta. |
| `DA.session_params` | Parametry sesji, w tym kraj użytkownika (`country`). |
| `DA.email_sent` | Wysłane wiadomości (`id_message`, `id_account`, przesunięcie dniowe `sent_date`). |
| `DA.email_open` | Zdarzenia otwarcia wiadomości (`id_message`). |
| `DA.email_visit` | Zdarzenia kliknięcia / przejścia z wiadomości na stronę (`id_message`). |

## Kluczowe decyzje techniczne

1. **Ochrona przed duplikacją wierszy (fan-out):** Przed wykonaniem `LEFT JOIN` z tabelą `DA.email_sent` wyodrębniono unikalne `id_message` z `DA.email_open` oraz `DA.email_visit` (`SELECT DISTINCT`). Dzięki temu wielokrotne otwarcia lub kliknięcia tej samej wiadomości nie zawyżają `sent_msg`, a `open_msg` i `visit_msg` mierzą unikalne otwarcia/kliknięcia.
2. **Łączenie tabel o różnej ziarnistości przez `UNION ALL`:** Rejestracje kont (`acc_grouped`) i wysyłki e-maili (`mail_grouped`) agregowane są oddzielnie, a następnie łączone przez `UNION ALL` i scalane jednym `GROUP BY`. Pozwala to uniknąć złożonego `FULL OUTER JOIN` i zachowuje spójne sumy dla dat, w których wystąpił tylko jeden typ zdarzenia.
3. **Datowanie wysyłek:** Data wysłania wiadomości jest wyliczana relatywnie względem daty rejestracji konta za pomocą `DATE_ADD(a.created_date, INTERVAL es.sent_date DAY)`.
4. **Agregacja w jednym przebiegu (`SUM(SUM(...)) OVER`):** Funkcje okienkowe obliczają łączny wolumen kont i maili dla każdego kraju bezpośrednio po zgrupowaniu dziennym, bez dodatkowych złączeń z podzapytaniami.
5. **Użycie `DENSE_RANK()` zamiast `ROW_NUMBER()`:** Zapewnia poprawne uwzględnienie remisów podczas filtrowania Top 10 (`rank_total_country_account_cnt <= 10 OR rank_total_country_sent_cnt <= 10`).

## Schemat tabeli wynikowej

| Kolumna | Opis |
| :--- | :--- |
| `date` | Data zdarzenia (rejestracji konta lub wysłania wiadomości). |
| `country` | Kraj przypisany do konta użytkownika. |
| `send_interval` | Zadeklarowany interwał wysyłki wiadomości. |
| `is_verified` | Flaga weryfikacji konta. |
| `is_unsubscribed` | Flaga rezygnacji z subskrypcji e-mailowej. |
| `account_cnt` | Liczba kont utworzonych danego dnia w danej segmentacji. |
| `sent_msg` | Liczba wysłanych wiadomości. |
| `open_msg` | Liczba unikalnych otwartych wiadomości. |
| `visit_msg` | Liczba wiadomości, z których nastąpiło przejście na stronę. |
| `total_country_account_cnt` | Łączna liczba kont w danym kraju w całym okresie. |
| `total_country_sent_cnt` | Łączna liczba wysłanych wiadomości w danym kraju w całym okresie. |
| `rank_total_country_account_cnt` | Pozycja kraju w rankingu liczby kont (`DENSE_RANK`). |
| `rank_total_country_sent_cnt` | Pozycja kraju w rankingu liczby wysłanych wiadomości (`DENSE_RANK`). |

*(Na podstawie kolumn wynikowych można bezpośrednio wyliczyć wskaźniki **Open Rate** = `open_msg / sent_msg`, **CTR** = `visit_msg / sent_msg` oraz **Click-to-Open Rate** = `visit_msg / open_msg`.)*

## Wyniki i kluczowe wnioski biznesowe

W wyniku filtrowania Top 10 (uwzględniając remis **Chin** i **Niemiec** na 8. miejscu pod względem liczby kont — po **490** użytkowników) zestawienie objęło **11 rynków** o łącznej bazie **21 327 kont**:

| Kraj | Liczba kont | Udział w Top 11 | Ranking kont | Ranking wysyłek |
| :--- | :---: | :---: | :---: | :---: |
| United States | 12 384 | 58,1% | 1 | 1 |
| India | 2 687 | 12,6% | 2 | 2 |
| Canada | 2 067 | 9,7% | 3 | 3 |
| United Kingdom | 859 | 4,0% | 4 | 4 |
| France | 553 | 2,6% | 5 | 6 |
| Spain | 536 | 2,5% | 6 | 7 |
| Taiwan | 500 | 2,3% | 7 | 9 |
| China | 490 | 2,3% | 8 | 5 |
| Germany | 490 | 2,3% | 8 | 8 |
| Italy | 386 | 1,8% | 9 | 11 |
| Singapore | 375 | 1,8% | 10 | 10 |

1. **Silna koncentracja bazy w Top 3:** Stany Zjednoczone odpowiadają za **58,1%** wszystkich kont (**12 384**), a łącznie z Indiami (**2 687**; **12,6%**) i Kanadą (**2 067**; **9,7%**) pierwsze trzy rynki generują **80,4%** całej bazy (**17 138 kont**).
2. **Wyższa intensywność komunikacji na rynkach azjatyckich:** Chiny remisują z Niemcami na **8. miejscu** pod względem liczby kont (**490**), ale awansują na **5. miejsce** w rankingu wysłanych wiadomości. Podobną zależność widać w Singapurze (**10.** w obu rankingach przy mniejszej liczbie kont niż we Włoszech — **375 vs 386**, gdzie Włochy spadają na **11. pozycję** w wysyłkach). Warto pogłębić analizę w kontekście wieku kohorty, ustawionego interwału wysyłki (`send_interval`) oraz poziomu wypisań (`is_unsubscribed`).
3. **Priorytety optymalizacyjne:** Pozostałe osiem rynków (miejsca 4–10) stanowi niespełna **20%** kont, dlatego poprawa dostarczalności i konwersji e-mailowej na rynkach USA, Indii i Kanady da największy efekt wolumenowy.

## Założenia i kierunki rozwoju (środowisko produkcyjne)

Zapytanie w pełni realizuje cel analityczny na dostarczonym schemacie `DA`. Przy przenoszeniu logiki do produkcyjnej hurtowni danych (np. dbt) warto rozważyć trzy dodatkowe zabezpieczenia:

* **Deterministyczny wybór kraju:** W przypadku kont logujących się z wielu państw zastąpienie `ANY_VALUE(sp.country)` pobraniem kraju z najwcześniejszej sesji (`ARRAY_AGG(sp.country ORDER BY s.date ASC LIMIT 1)[OFFSET(0)]`) zapewni 100% powtarzalność wyników między uruchomieniami.
* **Obsługa kont bez sesji:** Weryfikacja biznesowa, czy w bazie istnieją konta bez powiązanego wpisu w `DA.account_session` — jeśli tak, przejście z `INNER JOIN` na `LEFT JOIN`.
* **Standaryzacja pod code review / dbt:** Jawne nazwy kolumn w `GROUP BY` oraz testy jakości danych (m.in. unikalność klucza głównego i brak wartości `NULL`).


## Jak uruchomić

1. Skopiuj zawartość pliku [`sql/account_email_metrics.sql`](sql/account_email_metrics.sql) do edytora **Google BigQuery**.
2. Upewnij się, że masz dostęp do zbioru danych `DA` (w przeciwnym razie podmień nazwę datasetu).
3. Uruchom zapytanie i wyeksportuj wynik do wybranego narzędzia BI (uwaga praktyczna: przy raportowaniu na poziomie kraju używaj `SUM` na surowych metrykach `account_cnt` / `sent_msg` lub `MAX` na kolumnach okienkowych `total_country_*`, a dla rankingów ustaw agregację `MIN`/`MAX` zamiast `SUM`).
