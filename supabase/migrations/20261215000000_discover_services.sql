-- =============================================================================
-- 20261215000000_discover_services.sql
-- Discover Tier A — everyday rider services (fuel, EV, food, dhabas, repair, puncture, spare parts,
-- hospitals/clinics, pharmacies, police, ATMs, parking, toilets, stays), served NEAR a location.
--
-- REVIEW ONLY — not applied to production. Apply only after explicit approval.
-- Additive: one new table, one index, one read policy, one read-only function. Nothing existing changes.
--
-- Why a table instead of calling Overpass: public Overpass servers ask for <~10k requests/day for a
-- whole app and steer commercial use to self-hosting; they also failed repeatedly during data work.
-- The same Geofabrik India extract used for destinations is imported here (scripts/discover/
-- load_services.sh) and refreshed on a schedule. The app never downloads this table; it asks
-- `discover_nearby_services` for what is around one point.
--
-- No PostGIS needed: a 0.1° grid (≈11 km) narrows the search, then exact great-circle distance.
-- Data © OpenStreetMap contributors, ODbL 1.0 — attribution is returned with every place.
-- =============================================================================

CREATE TABLE IF NOT EXISTS public.discover_services (
    id              TEXT PRIMARY KEY,                        -- osm-n123 / osm-w123 / osm-r123
    category        TEXT NOT NULL,                           -- Convoy PlaceCategory raw value
    name            TEXT NOT NULL,
    lat             DOUBLE PRECISION NOT NULL CHECK (lat BETWEEN -90 AND 90),
    lon             DOUBLE PRECISION NOT NULL CHECK (lon BETWEEN -180 AND 180),
    details         JSONB NOT NULL DEFAULT '{}'::jsonb,      -- brand, hours, phone, cuisine, sockets…
    cell_y          INTEGER GENERATED ALWAYS AS (floor(lat * 10)::int) STORED,
    cell_x          INTEGER GENERATED ALWAYS AS (floor(lon * 10)::int) STORED,
    source          TEXT NOT NULL DEFAULT 'osm',
    source_license  TEXT NOT NULL DEFAULT 'ODbL-1.0',
    source_extract  TEXT,                                    -- e.g. india-261213.osm.pbf
    imported_at     TIMESTAMPTZ NOT NULL DEFAULT now(),
    CONSTRAINT discover_services_category_check CHECK (category IN
        ('fuel','charging','restaurant','cafe','dhaba','service','motoShop','hospital','pharmacy',
         'police','atm','parking','toilet','hotel'))
);

CREATE INDEX IF NOT EXISTS idx_discover_services_cell
    ON public.discover_services (cell_y, cell_x, category);

ALTER TABLE public.discover_services ENABLE ROW LEVEL SECURITY;
-- Explicit grants (don't rely on project default privileges): read for signed-in riders only.
REVOKE ALL ON public.discover_services FROM anon;
GRANT SELECT ON public.discover_services TO authenticated;

-- Signed-in riders (including Convoy's anonymous sessions) may read. There is deliberately no
-- INSERT/UPDATE/DELETE policy: only the import (service role / database owner) writes.
DROP POLICY IF EXISTS discover_services_read ON public.discover_services;
CREATE POLICY discover_services_read
    ON public.discover_services FOR SELECT TO authenticated USING (true);

-- Nearest services around one point, at most p_per_category of each type, nearest first.
-- Returns a JSON array of objects the app decodes as DiscoverPlace (+ distance_km, attribution).
CREATE OR REPLACE FUNCTION public.discover_nearby_services(
    p_lat           DOUBLE PRECISION,
    p_lon           DOUBLE PRECISION,
    p_radius_km     DOUBLE PRECISION DEFAULT 15,
    p_categories    TEXT[] DEFAULT NULL,
    p_per_category  INTEGER DEFAULT 25
) RETURNS JSONB
LANGUAGE sql
STABLE
SECURITY INVOKER
SET search_path = ''
AS $$
    WITH p AS (
        SELECT greatest(1, least(coalesce(p_radius_km, 15), 100))::double precision AS r,
               greatest(1, least(coalesce(p_per_category, 25), 60))                AS k,
               111.32 * greatest(cos(radians(p_lat)), 0.2)                          AS km_per_lon
        WHERE p_lat BETWEEN -90 AND 90 AND p_lon BETWEEN -180 AND 180
    ),
    cand AS (
        SELECT s.id, s.category, s.name, s.lat, s.lon, s.details, s.source, s.source_license, p.k,
               2 * 6371 * asin(sqrt(
                   power(sin(radians(s.lat - p_lat) / 2), 2)
                 + cos(radians(p_lat)) * cos(radians(s.lat)) * power(sin(radians(s.lon - p_lon) / 2), 2))) AS d,
               p.r
        FROM p, public.discover_services s
        WHERE s.cell_y BETWEEN floor((p_lat - p.r / 111.32) * 10)::int AND floor((p_lat + p.r / 111.32) * 10)::int
          AND s.cell_x BETWEEN floor((p_lon - p.r / p.km_per_lon) * 10)::int AND floor((p_lon + p.r / p.km_per_lon) * 10)::int
          AND (p_categories IS NULL OR s.category = ANY (p_categories))
    ),
    ranked AS (
        SELECT *, row_number() OVER (PARTITION BY category ORDER BY d) AS rn
        FROM cand WHERE d <= r
    )
    SELECT coalesce(jsonb_agg(jsonb_build_object(
        'id', id, 'name', name, 'region', 'Nearby', 'category', category,
        'coord', jsonb_build_object('lat', lat, 'lon', lon),
        'summary', '', 'photos', '[]'::jsonb, 'tags', '[]'::jsonb,
        'facts', (SELECT coalesce(jsonb_agg(jsonb_build_object('label', f.label, 'value', details ->> f.key)), '[]'::jsonb)
                  FROM (VALUES ('opening_hours', 'Hours'), ('phone', 'Phone'), ('brand', 'Brand'),
                               ('cuisine', 'Cuisine'), ('fuel:diesel', 'Diesel'), ('socket:type2', 'Type 2 sockets'),
                               ('socket:ccs', 'CCS sockets'), ('subtype', 'Type'), ('local_name', 'Local name')) AS f(key, label)
                  WHERE details ? f.key),
        'fame', NULL, 'popularity', NULL, 'isClosed', false,
        'source', source, 'source_license', source_license,
        'source_url', 'https://www.openstreetmap.org/'
                      || CASE substr(id, 5, 1) WHEN 'n' THEN 'node/' WHEN 'w' THEN 'way/' ELSE 'relation/' END
                      || substr(id, 6),
        'attribution', '© OpenStreetMap contributors (ODbL)',
        'distance_km', round(d::numeric, 2)
    ) ORDER BY d), '[]'::jsonb)
    FROM ranked
    WHERE rn <= k;
$$;

REVOKE ALL ON FUNCTION public.discover_nearby_services(DOUBLE PRECISION, DOUBLE PRECISION, DOUBLE PRECISION, TEXT[], INTEGER) FROM PUBLIC, anon;
GRANT EXECUTE ON FUNCTION public.discover_nearby_services(DOUBLE PRECISION, DOUBLE PRECISION, DOUBLE PRECISION, TEXT[], INTEGER) TO authenticated;

-- Rollback:
--   DROP FUNCTION IF EXISTS public.discover_nearby_services(DOUBLE PRECISION, DOUBLE PRECISION, DOUBLE PRECISION, TEXT[], INTEGER);
--   DROP TABLE IF EXISTS public.discover_services;
