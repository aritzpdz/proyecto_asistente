CREATE TABLE IF NOT EXISTS document_chunks (
    id                      SERIAL PRIMARY KEY,   -- Identificador único auto-incremental
    document_version_id     INTEGER NOT NULL,     -- Versión del documento de la que proviene este chunk
    chunk_index             INTEGER NOT NULL CHECK (chunk_index >= 0),     -- Índice de orden dentro del documento (0, 1, 2...)
    content                 TEXT NOT NULL,        -- Texto del fragmento
    metadata                JSONB,                -- Metadatos adicionales (posición, página, etc.)
    created_at              TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    
    -- Relación: un chunk pertenece a una versión de documento
    FOREIGN KEY (document_version_id) REFERENCES document_versions(id) ON DELETE CASCADE,
    
    -- Restricción: dentro de una versión, el índice debe ser único
    UNIQUE(document_version_id, chunk_index)
    );