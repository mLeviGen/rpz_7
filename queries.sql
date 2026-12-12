-- Студент №16, Мільков Олександр, ІПЗ-4.03.
\set ON_ERROR_STOP on
\set radius 460
\set category 'пошта'
\pset pager off

-- Завдання 1: огляд даних
\echo Завдання 1: огляд даних
SELECT category, count(*) AS objects FROM places GROUP BY category ORDER BY objects DESC, category;
SELECT kind, count(*) AS polygons FROM areas GROUP BY kind ORDER BY kind;

-- Завдання 2: площа трьома способами
\echo Завдання 2: площа трьома способами
WITH measured AS (
 SELECT id, name, ST_Area(geom) AS deg2, ST_Area(geom::geography) AS geog_m2,
        ST_Area(ST_Transform(geom,32636)) AS utm_m2
 FROM areas WHERE kind='університет'
)
SELECT name, deg2, round(geog_m2::numeric,2) AS geography_m2,
       round(utm_m2::numeric,2) AS utm_m2,
       round((utm_m2/NULLIF(geog_m2,0))::numeric,7) AS utm_to_geog
FROM measured ORDER BY geog_m2 DESC,id;

-- Завдання 3: об’єкти в радіусі варіанта
\echo Завдання 3: об’єкти в радіусі варіанта
SELECT category,count(*) AS objects
FROM places
WHERE ST_DWithin(geom,ST_GeogFromText('POINT(30.47708 50.42891)'),:radius)
GROUP BY category ORDER BY objects DESC,category;
SELECT count(*) AS total_r460 FROM places
WHERE ST_DWithin(geom,ST_GeogFromText('POINT(30.47708 50.42891)'),:radius);
SELECT count(*) AS control_r300 FROM places
WHERE ST_DWithin(geom,ST_GeogFromText('POINT(30.47708 50.42891)'),300);

-- Завдання 4: входження в полігони
\echo Завдання 4: входження в полігони
WITH counts AS (
 SELECT a.id,a.name,count(p.id) AS inside
 FROM areas a LEFT JOIN places p ON ST_Contains(a.geom,p.geom::geometry)
 GROUP BY a.id,a.name
)
SELECT name,inside FROM counts ORDER BY inside DESC,name,id LIMIT 5;
SELECT count(*) FILTER(WHERE NOT EXISTS
  (SELECT 1 FROM places p WHERE ST_Contains(a.geom,p.geom::geometry))) AS empty_polygons
FROM areas a;
SELECT p.name,p.category
FROM areas a JOIN places p ON ST_Contains(a.geom,p.geom::geometry)
WHERE a.name='Державний університет телекомунікацій'
ORDER BY p.category,p.name,p.id;

-- Контрольна помилка: без приведення geography до geometry.
\echo Завдання 4: контроль без приведення типу
\set ON_ERROR_STOP off
SELECT count(p.id)
FROM areas a LEFT JOIN places p ON ST_Contains(a.geom,p.geom)
WHERE a.name='Державний університет телекомунікацій';
\set ON_ERROR_STOP on

-- Завдання 5: п’ять найближчих об’єктів категорії варіанта
\echo Завдання 5: п’ять найближчих об’єктів категорії варіанта
WITH u AS (SELECT ST_GeogFromText('POINT(30.47708 50.42891)') AS center)
SELECT p.name,p.category,round(ST_Distance(p.geom,u.center)::numeric,2) AS distance_m
FROM places p CROSS JOIN u WHERE p.category=:'category'
ORDER BY p.geom <-> u.center,p.id LIMIT 5;

-- Завдання 6: EXPLAIN ANALYZE без і з GiST; тимчасова таблиця
\echo Завдання 6: EXPLAIN ANALYZE без і з GiST; тимчасова таблиця
BEGIN;
SET LOCAL jit=off;
SET LOCAL max_parallel_workers_per_gather=0;
SELECT setseed(0.16);
CREATE TEMP TABLE pings ON COMMIT DROP AS
SELECT i AS id,ST_SetSRID(ST_MakePoint(30.455+random()*0.045,50.415+random()*0.030),4326)::geography AS geom
FROM generate_series(1,200000) AS i;
ANALYZE pings;
EXPLAIN (ANALYZE,BUFFERS) SELECT count(*) FROM pings
WHERE ST_DWithin(geom,ST_GeogFromText('POINT(30.47708 50.42891)'),300);
\timing on
CREATE INDEX pings_geom_idx ON pings USING gist(geom);
\timing off
EXPLAIN (ANALYZE,BUFFERS) SELECT count(*) FROM pings
WHERE ST_DWithin(geom,ST_GeogFromText('POINT(30.47708 50.42891)'),300);
SELECT count(*) AS rows_found FROM pings
WHERE ST_DWithin(geom,ST_GeogFromText('POINT(30.47708 50.42891)'),300);
COMMIT;

-- Завдання 7: DBSCAN, EPSG:32636; minpoints=5
\echo Завдання 7: DBSCAN, EPSG:32636; minpoints=5
WITH eps_values(eps) AS (VALUES (50.0::double precision),(100.0),(130.0),(200.0)),
clustered AS (
 SELECT e.eps,p.id,
        ST_ClusterDBSCAN(ST_Transform(p.geom::geometry,32636),
                         eps=>e.eps,minpoints=>5)
        OVER (PARTITION BY e.eps ORDER BY p.id) AS cluster
 FROM places p CROSS JOIN eps_values e
 WHERE p.category IN ('кафе','ресторан','фастфуд','магазин')
), sizes AS (
 SELECT eps,cluster,count(*) AS n FROM clustered GROUP BY eps,cluster
)
SELECT eps,count(*) FILTER(WHERE cluster IS NOT NULL) AS clusters,
       coalesce(max(n) FILTER(WHERE cluster IS NULL),0) AS noise,
       coalesce(max(n) FILTER(WHERE cluster IS NOT NULL),0) AS biggest,
       sum(n) AS total
FROM sizes GROUP BY eps ORDER BY eps;

-- Завдання 8: Монте-Карло для парку Супутник
\echo Завдання 8: Монте-Карло для парку Супутник
SELECT setseed(0.16);
WITH park AS (
 SELECT ST_Transform(geom,32636) AS geom
 FROM areas WHERE name='Парк Супутник' ORDER BY id LIMIT 1
), bounds AS (
 SELECT geom,ST_Envelope(geom) AS env FROM park
), runs AS (
 SELECT n,trial FROM (VALUES (1000),(10000),(100000)) sizes(n)
 CROSS JOIN generate_series(1,3) AS times(trial)
), pts AS MATERIALIZED (
 SELECT r.n,r.trial,b.geom,b.env,
 ST_SetSRID(ST_MakePoint(
   ST_XMin(env)+random()*(ST_XMax(env)-ST_XMin(env)),
   ST_YMin(env)+random()*(ST_YMax(env)-ST_YMin(env))),32636) AS p
 FROM bounds b CROSS JOIN runs r CROSS JOIN LATERAL generate_series(1,r.n)
), result AS (
 SELECT n,trial,count(*) FILTER(WHERE ST_Contains(geom,p)) AS inside,
        round((count(*) FILTER(WHERE ST_Contains(geom,p)))::numeric/n*max(ST_Area(env))::numeric) AS monte_carlo_m2,
        round(max(ST_Area(geom))) AS exact_utm_m2
 FROM pts GROUP BY n,trial
)
SELECT *,max(monte_carlo_m2) OVER(PARTITION BY n)-min(monte_carlo_m2) OVER(PARTITION BY n) AS spread_m2
FROM result ORDER BY n,trial;
