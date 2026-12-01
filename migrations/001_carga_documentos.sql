-- ============================================================================
-- 001 · Soporte para carga de trabajos nuevos (PDF en S3) y búsqueda sin tildes
-- ----------------------------------------------------------------------------
-- Tabla: unipaz_repositorio.trabajos_grado (3121 filas al aplicar).
-- Solo AGREGA columnas e índices; no modifica ni borra datos existentes.
-- Idempotente: se puede volver a ejecutar sin efecto.
--
-- Aplicar (Data API), desde la raíz del repo database:
--   python scripts/dbq.py -f migrations/001_carga_documentos.sql
-- Aplicada en prod el 2026-12-01 (snapshot previo: prod-unipaz-pre-migracion-001-20261201-1228).
-- Cada sentencia termina en ';' al final de línea.
-- ============================================================================

CREATE EXTENSION IF NOT EXISTS unaccent SCHEMA public;

CREATE EXTENSION IF NOT EXISTS pg_trgm SCHEMA public;

-- unaccent() no es IMMUTABLE; este wrapper sí, para poder indexar.
CREATE OR REPLACE FUNCTION unipaz_repositorio.f_unaccent(text) RETURNS text
  LANGUAGE sql IMMUTABLE PARALLEL SAFE STRICT
  AS $$ SELECT public.unaccent('public.unaccent'::regdictionary, $1) $$;

-- Referencia al PDF en S3 (solo trabajos cargados desde la nueva UI) y auditoría.
-- creado_en queda NULL en las filas históricas (no se conoce su fecha de carga).
ALTER TABLE unipaz_repositorio.trabajos_grado
  ADD COLUMN IF NOT EXISTS archivo_s3_key text,
  ADD COLUMN IF NOT EXISTS creado_en timestamptz,
  ADD COLUMN IF NOT EXISTS creado_por text;

ALTER TABLE unipaz_repositorio.trabajos_grado ALTER COLUMN creado_en SET DEFAULT now();

-- Texto normalizado (minúsculas, sin tildes) para la búsqueda pública.
ALTER TABLE unipaz_repositorio.trabajos_grado
  ADD COLUMN IF NOT EXISTS busqueda text GENERATED ALWAYS AS (
    unipaz_repositorio.f_unaccent(lower(
      coalesce(titulo, '') || ' ' || coalesce(autor, '') || ' ' ||
      coalesce(palabras_clave, '') || ' ' || coalesce(programa, '') || ' ' ||
      coalesce(resumen, '')
    ))
  ) STORED;

CREATE INDEX IF NOT EXISTS trabajos_grado_busqueda_trgm
  ON unipaz_repositorio.trabajos_grado USING gin (busqueda public.gin_trgm_ops);

CREATE INDEX IF NOT EXISTS trabajos_grado_escuela_programa
  ON unipaz_repositorio.trabajos_grado (escuela, programa);

CREATE INDEX IF NOT EXISTS trabajos_grado_anio
  ON unipaz_repositorio.trabajos_grado (anio);

CREATE UNIQUE INDEX IF NOT EXISTS trabajos_grado_archivo_s3_key
  ON unipaz_repositorio.trabajos_grado (archivo_s3_key) WHERE archivo_s3_key IS NOT NULL;

-- Registro de migraciones aplicadas.
CREATE TABLE IF NOT EXISTS unipaz_repositorio.schema_migraciones (
  version     text PRIMARY KEY,
  descripcion text,
  aplicada_en timestamptz NOT NULL DEFAULT now()
);

INSERT INTO unipaz_repositorio.schema_migraciones (version, descripcion)
  VALUES ('001', 'carga_documentos: archivo_s3_key, auditoría, búsqueda sin tildes')
  ON CONFLICT (version) DO NOTHING;
