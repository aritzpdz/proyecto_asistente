-- ============================================
-- ESQUEMA DE BASE DE DATOS - ASISTENTE IA
-- ============================================
-- Base de datos: asistente_ia
-- Creación: 2026-06-10 (con versionado y RAG trazable)
-- ============================================
-- ============================================
-- TABLA 1: users (usuarios del sistema)
-- ============================================
-- Propósito: Almacenar información de los usuarios registrados
-- Cada documento, prompt y conversación pertenece a un usuario
-- ============================================
CREATE TABLE IF NOT EXISTS users (
    id              SERIAL PRIMARY KEY,           -- Identificador único auto-incremental
    email           VARCHAR(255) UNIQUE NOT NULL, -- Email del usuario (único, usado para login)
    password_hash   VARCHAR(255) NOT NULL,        -- Hash de la contraseña (nunca la contraseña en texto plano)
    created_at      TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP -- Fecha de registro
);
-- Comentario explicativo para la tabla
COMMENT ON TABLE users IS 'Usuarios registrados en el sistema';
COMMENT ON COLUMN users.id IS 'Identificador único del usuario';
COMMENT ON COLUMN users.email IS 'Email del usuario (único, usado para login)';
COMMENT ON COLUMN users.password_hash IS 'Hash de la contraseña (bcrypt/argon2)';
COMMENT ON COLUMN users.created_at IS 'Fecha y hora de registro del usuario';
-- ============================================
-- TABLA 2: documents (documentos subidos o creados por usuarios)
-- ============================================
-- Propósito: Almacenar documentos que los usuarios suben para usar como contexto o que usan para ---- almacenar respuestas del modelo
-- Cada documento pertenece a un usuario (user_id)
-- ============================================
CREATE TABLE IF NOT EXISTS documents (
    id              SERIAL PRIMARY KEY,           -- Identificador único auto-incremental
    user_id         INTEGER NOT NULL,             -- Usuario propietario del documento
    filename        VARCHAR(255) NOT NULL,        -- Nombre original del archivo (se mantiene entre versiones)
    created_at      TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP, -- Fecha de creación del documento 
    updated_at      TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP, -- Fecha de última modificación (NO cuando hay nueva versión)
    current_version_id  INTEGER,                  -- ID de la versión más reciente (clave foránea a document_versions)
    
    -- Relación: un documento pertenece a un usuario
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);

-- Comentarios
COMMENT ON TABLE documents IS 'Documentos lógicos (estables en el tiempo, contenedores de versiones)';
COMMENT ON COLUMN documents.id IS 'Identificador único del documento lógico';
COMMENT ON COLUMN documents.user_id IS 'Usuario propietario del documento';
COMMENT ON COLUMN documents.filename IS 'Nombre del documento (se mantiene entre versiones)';
COMMENT ON COLUMN documents.created_at IS 'Fecha de creación del documento lógico';
COMMENT ON COLUMN documents.updated_at IS 'Fecha de la última versión añadida';
COMMENT ON COLUMN documents.current_version_id IS 'ID de la versión más reciente (para acceso rápido)';
-- Índices
-- idx_documents_user_id: Optimiza búsquedas de documentos por usuario.  
CREATE INDEX IF NOT EXISTS idx_documents_user_id ON documents(user_id);
-- idx_documents_updated_at: Optimiza consultas ordenadas por fecha de actualización.
CREATE INDEX IF NOT EXISTS idx_documents_updated_at ON documents(updated_at DESC);

-- Trigger y funcion para actualizar updated_at del documento cada vez que se modifique el documento logico, el contenedor (no cuando añadimos una nueva version)
CREATE OR REPLACE FUNCTION touch_documents()  
RETURNS TRIGGER AS $$  
BEGIN  
NEW.updated_at = CURRENT_TIMESTAMP;  
RETURN NEW;  
END;  
$$ LANGUAGE plpgsql;  

DROP TRIGGER IF EXISTS trg_documents_updated_at ON documents;
CREATE TRIGGER trg_documents_updated_at  
BEFORE UPDATE ON documents  
FOR EACH ROW EXECUTE FUNCTION touch_documents();

-- Función de validación de consistencia entre documents y document_versions
-- Garantiza que el campo current_version_id en documents:  
-- 1. Apunte a una versión existente  
-- 2. Y que esa versión pertenezca al mismo documento
CREATE OR REPLACE FUNCTION validate_current_version_match()
RETURNS TRIGGER AS $$
DECLARE
    v_document_id INTEGER;
BEGIN
    IF NEW.current_version_id IS NULL THEN
        RETURN NEW;
    END IF;

    SELECT document_id
    INTO v_document_id
    FROM document_versions
    WHERE id = NEW.current_version_id;

    IF v_document_id IS NULL OR v_document_id <> NEW.id THEN
        RAISE EXCEPTION 'La versión no pertenece al documento';
    END IF;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Trigger que ejecuta la validación antes de insertar o actualizar el campo current_version_id en documents
DROP TRIGGER IF EXISTS trg_validate_current_version_match ON documents;
CREATE TRIGGER trg_validate_current_version_match  
BEFORE UPDATE OF current_version_id 
ON documents  
FOR EACH ROW  
EXECUTE FUNCTION validate_current_version_match();

-- Trigger y funcion para actualizar current_version_id del documento cada vez que se inserte una nueva fila en document_versions asociado a ese documento (Debajo de document_versions para evitar error porque falta la tabla document_versions)

-- ============================================
-- TABLA 3: document_versions (versiones de documentos)
-- ============================================
-- Propósito: Guarda cada versión del documento (inmutable)
-- Permite trazabilidad completa de cambios (quién editó, cuándo, qué cambió)
-- Fuente real de los chunks para RAG
-- ============================================
CREATE TABLE IF NOT EXISTS document_versions (
    id                  SERIAL PRIMARY KEY,       -- Identificador único auto-incremental
    document_id         INTEGER NOT NULL,         -- Documento lógico al que pertenece esta versión
    version_number      INTEGER NOT NULL CHECK (version_number > 0),         -- Número de versión (1, 2, 3... dentro del mismo documento)
    content             TEXT NOT NULL,            -- Contenido completo del documento en esta versión
    file_type           VARCHAR(50),              -- Tipo de archivo (pdf, txt, docx, md, etc.)
    created_at          TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP, -- Fecha de creación de esta versión
    
    -- Relación: una versión pertenece a un documento lógico
    FOREIGN KEY (document_id) REFERENCES documents(id) ON DELETE CASCADE,
    
    -- Restricción: la combinación document_id + version_number debe ser única
    UNIQUE(document_id, version_number)
);
-- Comentarios
COMMENT ON TABLE document_versions IS 'Versiones inmutables de documentos (trazabilidad completa)';
COMMENT ON COLUMN document_versions.document_id IS 'Documento lógico al que pertenece esta versión';
COMMENT ON COLUMN document_versions.version_number IS 'Número de versión (auto-incremental por documento)';
COMMENT ON COLUMN document_versions.content IS 'Contenido completo del documento en esta versión';
COMMENT ON COLUMN document_versions.file_type IS 'Tipo de archivo original';
COMMENT ON COLUMN document_versions.created_at IS 'Fecha de creación de esta versión';
-- Índices  
-- idx_doc_versions_document_id: Optimiza búsquedas de versiones por documento.
-- Tambien es redundante porque ya existe un indice compuesto creado por postgresql automaticamente al usar UNIQUE(document_id, version_number)
-- CREATE INDEX IF NOT EXISTS idx_doc_versions_document_id ON document_versions(document_id);

-- Trigger y funcion para actualizar current_version_id del documento cada vez que se inserte una nueva fila en document_versions asociado a ese documento

-- Función: actualiza current_version_id del documento cuando se crea una nueva versión
CREATE OR REPLACE FUNCTION update_current_document_version()
RETURNS TRIGGER AS $$
BEGIN
    UPDATE documents
    SET current_version_id = NEW.id
    WHERE id = NEW.document_id;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

-- Trigger: se ejecuta después de insertar una nueva versión
DROP TRIGGER IF EXISTS trg_update_current_document_version ON document_versions;
CREATE TRIGGER trg_update_current_document_version
AFTER INSERT ON document_versions
FOR EACH ROW
EXECUTE FUNCTION update_current_document_version();

-- ============================================
-- TABLA 4: tags (etiquetas para clasificar documentos)
-- ============================================
-- Propósito: Almacenar etiquetas que los usuarios pueden crear y asignar a documentos
-- Las tags se asignan a las versiones de los documentos
-- Las tags pertenecen a cada usuario
-- ============================================
CREATE TABLE IF NOT EXISTS tags (
    id              SERIAL PRIMARY KEY,           -- Identificador único auto-incremental
    user_id         INTEGER NOT NULL,             -- Usuario creador del tag
    name            VARCHAR(100) NOT NULL,        -- Nombre de la etiqueta (único, ej: "ia", "backend")
    created_at      TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP, -- Fecha de creación
    
    -- Relación: un tag pertenece a un usuario
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE,
    
    UNIQUE(user_id, name)
);
-- Comentarios
COMMENT ON TABLE tags IS 'Etiquetas para clasificar documentos';
COMMENT ON COLUMN tags.name IS 'Nombre de la etiqueta (único, ejemplo: "ia", "tutorial", "backend")';
COMMENT ON COLUMN tags.created_at IS 'Fecha de creación de la etiqueta';
-- Índice para búsqueda rápida de tags por nombre
-- Es redundante porque postgresql ya crea un indice automaticamente al usar unique sobre los campos, como es el caso de UNIQUE(user_id, name)
-- CREATE INDEX IF NOT EXISTS idx_tags_name ON tags(name);

-- ============================================
-- TABLA 5: document_version_tags (relación muchos-a-muchos entre documentos y tags)
-- ============================================
-- Propósito: Asociar etiquetas a documentos
-- Una version del documento puede tener muchas tags, una tag puede estar en muchas versiones de documentos, asociados a un documento.
-- La etiqueta se hereda de una version a la siguiente, pero solo se elimina de la mas reciente
-- Esta es la tabla "puente" que resuelve la relación muchos-a-muchos
-- ============================================
CREATE TABLE IF NOT EXISTS document_version_tags (
    document_version_id     INTEGER NOT NULL,          -- Referencia a la version del documento
    tag_id                  INTEGER NOT NULL,          -- Referencia a la etiqueta
    
    -- La clave primaria compuesta evita que un documento tenga la misma tag repetida
    PRIMARY KEY (document_version_id, tag_id),
    
    -- Relaciones con las tablas padre
    FOREIGN KEY (document_version_id) REFERENCES document_versions(id) ON DELETE CASCADE,
    FOREIGN KEY (tag_id) REFERENCES tags(id) ON DELETE CASCADE
);
-- Comentarios
COMMENT ON TABLE document_version_tags IS 'Etiquetas asignadas a cada versión del documento (las versiones anteriores son inmutables)';
COMMENT ON COLUMN document_version_tags.document_version_id IS 'ID de la versión del documento (clave foránea a document_versions)';
COMMENT ON COLUMN document_version_tags.tag_id IS 'ID de la etiqueta (clave foránea a tags)';
-- Índices 
-- idx_document_version_tags_document_id: Optimiza la búsqueda de etiquetas asociadas a un documento.
CREATE INDEX IF NOT EXISTS idx_document_version_tags_document_id ON document_version_tags(document_version_id);
-- idx_document_version_tags_tag_id: Optimiza la búsqueda de documentos asociados a una etiqueta.
CREATE INDEX IF NOT EXISTS idx_document_version_tags_tag_id ON document_version_tags(tag_id);

-- ============================================
-- TABLA 6: document_chunks (fragmentos de documentos para RAG)
-- ============================================
-- Propósito: Almacenar fragmentos (chunks) de cada versión de documento
-- Unidad base para recuperación RAG (búsqueda semántica)
-- Cada chunk corresponde a una versión concreta (trazabilidad completa)
-- ============================================
CREATE TABLE IF NOT EXISTS document_chunks (
    id                      SERIAL PRIMARY KEY,   -- Identificador único auto-incremental
    document_version_id     INTEGER NOT NULL,     -- Versión del documento de la que proviene este chunk
    chunk_index             INTEGER NOT NULL CHECK (chunk_index >= 0),     -- indice de orden dentro del documento (0, 1, 2...)
    content                 TEXT NOT NULL,        -- Texto del fragmento
    metadata                JSONB,                -- Metadatos adicionales (posición, página, etc.)
    created_at              TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    
    -- Relación: un chunk pertenece a una versión de documento
    FOREIGN KEY (document_version_id) REFERENCES document_versions(id) ON DELETE CASCADE,
    
    -- Restricción: dentro de una versión, el índice debe ser único
    UNIQUE(document_version_id, chunk_index)
    );
-- Comentarios
COMMENT ON TABLE document_chunks IS 'Fragmentos de documentos para búsqueda semántica (RAG)';
COMMENT ON COLUMN document_chunks.document_version_id IS 'Versión del documento de la que proviene el chunk';
COMMENT ON COLUMN document_chunks.chunk_index IS 'Orden del chunk dentro del documento (0, 1, 2...)';
COMMENT ON COLUMN document_chunks.content IS 'Texto del fragmento (lo que se usará para embeddings)';
COMMENT ON COLUMN document_chunks.metadata IS 'Metadatos JSON (posición, página, límites)';
-- Índices
-- idx_chunks_version_id: Optimiza la búsqueda de chunks pertenecientes a una versión de documento.
CREATE INDEX IF NOT EXISTS idx_chunks_version_id ON document_chunks(document_version_id);
-- idx_chunks_created_at: Optimiza consultas filtradas u ordenadas por fecha de creación.
CREATE INDEX IF NOT EXISTS idx_chunks_created_at ON document_chunks(created_at);

-- ============================================
-- TABLA 7: instruction_blocks (bloques reutilizables para prompts)
-- ============================================
-- Propósito: Almacenar bloques reutilizables que definen el comportamiento del LLM
-- Ejemplos: role, output_format, tone, style, constraints
-- Se pueden combinar en diferentes mensajes
-- ============================================
CREATE TABLE IF NOT EXISTS instruction_blocks (
    id              SERIAL PRIMARY KEY,           -- Identificador único auto-incremental
    user_id         INTEGER NOT NULL,             -- Usuario propietario del bloque
    name            VARCHAR(255) NOT NULL,        -- Nombre descriptivo (ej: "Role: Experto Python")
    category        VARCHAR(100),                 -- Categoría: 'role', 'output_format', 'tone', 'style', 'constraints'
    content         TEXT NOT NULL,                -- Contenido del bloque (texto que se inyecta en el prompt)
    created_at      TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at      TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    
    -- Relación: un bloque pertenece a un usuario
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);
-- Comentarios
COMMENT ON TABLE instruction_blocks IS 'Bloques reutilizables de instrucciones para el LLM';
COMMENT ON COLUMN instruction_blocks.user_id IS 'Usuario propietario del bloque';
COMMENT ON COLUMN instruction_blocks.name IS 'Nombre descriptivo del bloque';
COMMENT ON COLUMN instruction_blocks.category IS 'Categoría: role, output_format, tone, style, constraints';
COMMENT ON COLUMN instruction_blocks.content IS 'Contenido del bloque (se inyecta en el prompt)';
-- Índices
-- idx_instruction_blocks_user_id: Optimiza la búsqueda de bloques pertenecientes a un usuario.
CREATE INDEX IF NOT EXISTS idx_instruction_blocks_user_id ON instruction_blocks(user_id);
-- idx_instruction_blocks_category: Optimiza la búsqueda y filtrado de bloques por categoría.
CREATE INDEX IF NOT EXISTS idx_instruction_blocks_category ON instruction_blocks(category);

-- Trigger y funcion para actualizar updated_at cada vez que se modifique un registro de la tabla
CREATE OR REPLACE FUNCTION update_instruction_blocks_updated_at()
RETURNS TRIGGER AS $$
BEGIN
    NEW.updated_at = CURRENT_TIMESTAMP;
    RETURN NEW;
END;
$$ LANGUAGE plpgsql;

DROP TRIGGER IF EXISTS trg_instruction_blocks_updated_at ON instruction_blocks;
CREATE TRIGGER trg_instruction_blocks_updated_at
BEFORE UPDATE ON instruction_blocks
FOR EACH ROW
EXECUTE FUNCTION update_instruction_blocks_updated_at();

-- ============================================
-- TABLA 8: conversations (conversaciones con la IA)
-- ============================================
-- Propósito: Agrupar mensajes en sesiones de conversación
-- Cada conversación pertenece a un usuario
-- ============================================
CREATE TABLE IF NOT EXISTS conversations (
    id              SERIAL PRIMARY KEY,           -- Identificador único auto-incremental
    user_id         INTEGER NOT NULL,             -- Usuario propietario de la conversación
    title           VARCHAR(255),                 -- Título generado automáticamente o por el usuario
    created_at      TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    updated_at      TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP,
    
    -- Relación: una conversación pertenece a un usuario
    FOREIGN KEY (user_id) REFERENCES users(id) ON DELETE CASCADE
);
-- Comentarios
COMMENT ON TABLE conversations IS 'Conversaciones del usuario con la IA (agrupa mensajes)';
COMMENT ON COLUMN conversations.user_id IS 'Usuario propietario de la conversación';
COMMENT ON COLUMN conversations.title IS 'Título descriptivo de la conversación';
-- Índices
-- idx_conversations_user_id: Optimiza la obtención de conversaciones de un usuario.
CREATE INDEX IF NOT EXISTS idx_conversations_user_id ON conversations(user_id);
-- idx_conversations_updated_at: Optimiza la carga de conversaciones ordenadas por última actualización (más recientes primero).
CREATE INDEX IF NOT EXISTS idx_conversations_updated_at ON conversations(updated_at DESC);

-- Trigger y funcion para actualizar updated_at cada vez que se añada un mensaje nuevo a la conversacion (Debajo de messages para evitar error porque falta la tabla messages)

-- ============================================
-- TABLA 9: messages (mensajes individuales de la conversación)
-- ============================================
-- Propósito: Almacenar cada mensaje intercambiado (usuario o IA)
-- NO contiene contexto ni instrucciones (eso va en tablas separadas)
-- speaker puede ser 'user' o 'assistant' (o 'system' para futuro)
-- message_number permite ordenar cronológicamente dentro de una conversación
-- ============================================
CREATE TABLE IF NOT EXISTS messages (
    id                  SERIAL PRIMARY KEY,       -- Identificador único auto-incremental
    conversation_id     INTEGER NOT NULL,         -- Conversación a la que pertenece este mensaje
    speaker             VARCHAR(20) NOT NULL,     -- Quién habla: 'user' (usuario) o 'assistant' (IA)
    content             TEXT NOT NULL,             -- Contenido BASE del mensaje (sin bloques de instrucciones ni contexto)
    model_version       VARCHAR(50),              -- 'gpt-4-turbo', 'claude-3.5-sonnet', 'llama-3', etc.
    created_at          TIMESTAMPTZ DEFAULT CURRENT_TIMESTAMP, -- Fecha y hora del mensaje
    message_number      INTEGER NOT NULL,         -- Número de orden dentro de la conversación (1, 2, 3...)
    
    UNIQUE(conversation_id, message_number),
    
    -- Relación: un mensaje pertenece a una conversación
    FOREIGN KEY (conversation_id) REFERENCES conversations(id) ON DELETE CASCADE,
    
    -- Restricción: speaker solo puede ser 'user' o 'assistant' (o 'system' si se añade después)
    CONSTRAINT valid_speaker CHECK (speaker IN ('user', 'assistant', 'system'))
);
-- Comentarios
COMMENT ON TABLE messages IS 'Mensajes individuales en las conversaciones con la IA';
COMMENT ON COLUMN messages.conversation_id IS 'Conversación a la que pertenece el mensaje';
COMMENT ON COLUMN messages.speaker IS 'Quién habla: user, assistant, system';
COMMENT ON COLUMN messages.content IS 'Contenido completo del mensaje';
COMMENT ON COLUMN messages.model_version IS 'Versión del modelo LLM usado (ej: gpt-4-turbo, claude-3.5-sonnet). NULL para mensajes de usuario o system.';
COMMENT ON COLUMN messages.created_at IS 'Fecha y hora del mensaje';
COMMENT ON COLUMN messages.message_number IS 'Número de orden del mensaje en la conversación (para ordenar)';
-- Índice compuesto para obtener todos los mensajes de una conversación en orden
-- Es redundante porque postgresql ya crea un indice al incluir ambos campos en UNIQUE(conversation_id, message_number)
-- CREATE INDEX IF NOT EXISTS idx_messages_conversation_order ON messages(conversation_id, message_number);

-- Índice para filtrar mensajes por versión del modelo LLM
CREATE INDEX IF NOT EXISTS idx_messages_model_version ON messages(model_version);
-- ============================================
-- TABLA 10: message_instruction_blocks (qué instrucciones usó cada mensaje)
-- ============================================
-- Propósito: Trazar qué instruction_blocks se usaron para generar cada mensaje del asistente
-- Permite: Depurar respuestas, mejorar prompts, saber qué instrucciones dieron buen resultado
-- ============================================
CREATE TABLE IF NOT EXISTS message_instruction_blocks (
    message_id              INTEGER NOT NULL,     -- Mensaje del usuario que usó estas instrucciones
    instruction_block_id    INTEGER NOT NULL,     -- Bloque de instrucción utilizado
    
    -- Clave primaria compuesta (evita duplicados)
    PRIMARY KEY (message_id, instruction_block_id),
    
    -- Relaciones
    FOREIGN KEY (message_id) REFERENCES messages(id) ON DELETE CASCADE,
    FOREIGN KEY (instruction_block_id) REFERENCES instruction_blocks(id) ON DELETE CASCADE
);
-- Comentarios
COMMENT ON TABLE message_instruction_blocks IS 'Relación entre mensajes del usuario y los instruction_blocks que usaron';
COMMENT ON COLUMN message_instruction_blocks.message_id IS 'Mensaje escrito por el usuario';
COMMENT ON COLUMN message_instruction_blocks.instruction_block_id IS 'Bloque de instrucción añadido al prompt final';
-- Índices
CREATE INDEX IF NOT EXISTS idx_mib_message_id ON message_instruction_blocks(message_id);
CREATE INDEX IF NOT EXISTS idx_mib_instruction_block_id ON message_instruction_blocks(instruction_block_id);
-- ============================================
-- TABLA 11: message_context_chunks (qué chunks RAG usó cada mensaje)
-- ============================================
-- Propósito: Trazar qué fragmentos de documentos se usaron como contexto
-- para generar cada mensaje del usuario (y luego reconstruir conversaciones)
-- ============================================
CREATE TABLE IF NOT EXISTS message_context_chunks (
    message_id              INTEGER NOT NULL,     -- Mensaje que usó este contexto
    chunk_id                INTEGER NOT NULL,     -- Fragmento de documento utilizado
    
    -- Clave primaria compuesta (evita duplicados)
    PRIMARY KEY (message_id, chunk_id),
    
    -- Relaciones
    FOREIGN KEY (message_id) REFERENCES messages(id) ON DELETE CASCADE,
    FOREIGN KEY (chunk_id) REFERENCES document_chunks(id) ON DELETE CASCADE
);
-- Comentarios
COMMENT ON TABLE message_context_chunks IS 'Relación entre mensajes y los chunks de documentos usados como contexto RAG';
COMMENT ON COLUMN message_context_chunks.message_id IS 'Mensaje (normalmente de usuario) que incluyó este contexto';
COMMENT ON COLUMN message_context_chunks.chunk_id IS 'Fragmento de documento recuperado por RAG';
-- Índices
CREATE INDEX IF NOT EXISTS idx_mcc_message_id ON message_context_chunks(message_id);
CREATE INDEX IF NOT EXISTS idx_mcc_chunk_id ON message_context_chunks(chunk_id);


-- Trigger y funcion para actualizar updated_at cada vez que se añada un mensaje nuevo a la conversacion
CREATE OR REPLACE FUNCTION update_conversations_updated_at()  
RETURNS TRIGGER AS $$  
BEGIN  
UPDATE conversations  
SET updated_at = CURRENT_TIMESTAMP  
WHERE id = NEW.conversation_id;  
  
RETURN NEW;  
END;  
$$ LANGUAGE plpgsql;  

DROP TRIGGER IF EXISTS trg_messages_update_conversations ON messages;
CREATE TRIGGER trg_messages_update_conversations  
AFTER INSERT ON messages  
FOR EACH ROW  
EXECUTE FUNCTION update_conversations_updated_at();

-- Funcion con lock y trigger para calcular autmaticamente el mesasage_number adecuado sin problemas de concurrencia
CREATE OR REPLACE FUNCTION set_message_number()
RETURNS TRIGGER AS $$
DECLARE
    next_number INTEGER;
BEGIN
    -- Bloquea la conversación para evitar condiciones de carrera
    PERFORM 1
    FROM conversations
    WHERE id = NEW.conversation_id
    FOR UPDATE;

    -- Calcula el siguiente número de mensaje
    SELECT COALESCE(MAX(message_number), 0) + 1
    INTO next_number
    FROM messages
    WHERE conversation_id = NEW.conversation_id;

    NEW.message_number := next_number;

    RETURN NEW;
END;
$$ LANGUAGE plpgsql;


-- Trigger
DROP TRIGGER IF EXISTS trg_set_message_number ON messages;
CREATE TRIGGER trg_set_message_number
BEFORE INSERT ON messages
FOR EACH ROW
EXECUTE FUNCTION set_message_number();

-- ============================================
-- Añadir foreign key para document.current_version_id
-- ============================================
-- IMPORTANTE - FK CIRCULAR CON DEFERRABLE:
-- Esta tabla (documents) referencia a document_versions, y document_versions referencia a documents.
-- Sin DEFERRABLE, sería imposible insertar un nuevo documento porque necesitaría una versión que aún no existe.
--
-- ¿Qué hace DEFERRABLE INITIALLY DEFERRED?
-- - La validación de la FK se aplaza hasta el COMMIT de la transacción (no se valida en el momento del INSERT/UPDATE)
-- - Esto permite tener temporalmente un current_version_id que apunta a una versión que aún no se ha insertado
-- - Al hacer COMMIT, PostgreSQL verifica que todas las FKs sean válidas
--
-- IMPLICACIONES PARA EL BACKEND al crear un NUEVO documento:
--
-- ❌ INCORRECTO (cada operación en su propia transacción):
--    INSERT INTO documents ...;  (transacción 1, se valida inmediatamente -> falla porque current_version_id NULL? No, NULL sí permite)
--    INSERT INTO document_versions ...; (transacción 2)
--    UPDATE documents SET current_version_id = ...; (transacción 3)
--    Nota: Aunque current_version_id sea NULL inicialmente, la FK se validaría y está bien, pero el problema es que
--          no podrías actualizar documents.current_version_id porque en ese momento la versión aún no existe (transacción separada)
--
-- ✅ CORRECTO (todo en la misma transacción):
--    BEGIN;
--        INSERT INTO documents (user_id, filename) VALUES (1, 'doc.pdf');  -- current_version_id = NULL
--        INSERT INTO document_versions (document_id, version_number, content) 
--        VALUES (currval('documents_id_seq'), 1, 'contenido');
--        UPDATE documents SET current_version_id = currval('document_versions_id_seq')
--        WHERE id = currval('documents_id_seq');
--    COMMIT;  -- <- Aquí se validan todas las FKs, todo es consistente
--
-- Para DOCUMENTOS EXISTENTES al añadir una NUEVA VERSIÓN:
--    No se necesita transacción especial. Un simple INSERT en document_versions funciona
--    porque el documento ya existe y el trigger trg_update_current_document_version actualizará 
--    current_version_id automáticamente. La FK circular se valida al final del statement y todo está bien.
--
-- RECOMENDACIÓN PARA EL BACKEND:
-- - Crear documento + versión inicial: Usar una transacción EXPLÍCITA (BEGIN/COMMIT) agrupando las 3 operaciones
-- - Añadir versiones a documento existente: No requiere transacción especial, solo INSERT en document_versions
-- - Alternativa: Usar /[[la función helper add_document_version()/]] que maneja ambos casos automáticamente
-- ============================================
ALTER TABLE documents
DROP CONSTRAINT IF EXISTS fk_documents_current_version;

ALTER TABLE documents  
ADD CONSTRAINT fk_documents_current_version  
FOREIGN KEY (current_version_id)  
REFERENCES document_versions(id)  
ON DELETE SET NULL
DEFERRABLE INITIALLY DEFERRED;



-- FIN DEL ESQUEMA
-- ============================================