# Esquema de Base de Datos - Asistente IA
## Filosofía del diseño
Este esquema está diseñado para:
1. **Versionado completo de documentos** - Cada modificación crea una nueva versión, sin pérdida de información
2. **Trazabilidad RAG** - Saber exactamente qué fragmentos de qué versión de qué documento se usaron en cada respuesta
3. **Instrucciones modulares** - Reutilizar bloques de comportamiento del LLM (role, output_format, tone, etc.)
4. **Separación de responsabilidades** - Mensajes, contexto e instrucciones viven en tablas diferentes
5. **Concurrencia segura** - Triggers con bloqueo (`FOR UPDATE`) para `message_number`
6. **Tags por usuario** - Cada usuario tiene sus propias etiquetas
## Tablas (11 en total)
| # | Tabla | Propósito |
|---|-------|-----------|
| 1 | `users` | Usuarios registrados en el sistema |
| 2 | `documents` | Documentos lógicos (contenedores de versiones) |
| 3 | `document_versions` | Versiones inmutables de documentos |
| 4 | `tags` | Etiquetas (pertenecen a cada usuario) |
| 5 | `document_version_tags` | Relación N:M entre versiones y tags |
| 6 | `document_chunks` | Fragmentos de documentos para RAG |
| 7 | `instruction_blocks` | Bloques reutilizables de instrucciones para el LLM |
| 8 | `conversations` | Conversaciones del usuario con la IA |
| 9 | `messages` | Mensajes base (sin contexto ni instrucciones) |
| 10 | `message_instruction_blocks` | Qué instrucciones usó cada mensaje |
| 11 | `message_context_chunks` | Qué chunks RAG usó cada mensaje |
## Diagrama de relaciones

users ──< documents (1:N)  
users ──< tags (1:N)  
users ──< instruction_blocks (1:N)  
users ──< conversations (1:N)

documents (1) ──< (N) document_versions  
document_versions (1) ──< (N) document_chunks  
document_versions (N) ──< (N) document_version_tags >── (N) tags

conversations (1) ──< (N) messages

messages (N) ──< (N) message_instruction_blocks >── (N) instruction_blocks  
messages (N) ──< (N) message_context_chunks >── (N) document_chunks
## Triggers y funciones
| Nombre | Tabla | Evento | Propósito |
|--------|-------|--------|-----------|
| `trg_documents_updated_at` | documents | BEFORE UPDATE | Actualiza `updated_at` del documento |
| `trg_validate_current_version_match` | documents | BEFORE UPDATE OF current_version_id | Valida que la versión pertenezca al documento |
| `trg_update_current_document_version` | document_versions | AFTER INSERT | Actualiza `current_version_id` al crear nueva versión |
| `trg_instruction_blocks_updated_at` | instruction_blocks | BEFORE UPDATE | Actualiza `updated_at` del bloque |
| `trg_messages_update_conversations` | messages | AFTER INSERT | Actualiza `updated_at` de la conversación |
| `trg_set_message_number` | messages | BEFORE INSERT | Asigna `message_number` secuencial con bloqueo |
## FK circular (DEFERRABLE)
La tabla `documents` referencia a `document_versions` mediante `current_version_id`, y `document_versions` referencia a `documents` mediante `document_id`. Esto crea una **dependencia circular**.
**Solución:** La FK está configurada como `DEFERRABLE INITIALLY DEFERRED`. Esto permite:
1. Insertar un documento con `current_version_id = NULL`
2. Insertar su versión en `document_versions`
3. Actualizar `current_version_id` apuntando a la nueva versión
4. Todo en la **misma transacción** → la validación de la FK ocurre al hacer `COMMIT`
**Consecuencia para el backend:** Al crear un nuevo documento, todas las operaciones (INSERT en documents + INSERT en document_versions + UPDATE en documents) deben agruparse en una **transacción explícita** (`BEGIN` / `COMMIT`).
## Ejemplo de flujo de datos
### 1. Un usuario sube un documento
- Se inicia una transacción (`BEGIN`)
- Se crea un registro en `documents` (current_version_id = NULL)
- Se crea un registro en `document_versions` (versión 1)
- Se actualiza `documents.current_version_id` apuntando a esa versión
- Se hace `COMMIT` → se validan todas las FKs
- Se generan chunks en `document_chunks` (uno por fragmento)
- Se añaden tags en `document_version_tags` (opcional)
### 2. Un usuario edita el documento
- Se crea un NUEVO registro en `document_versions` (versión 2)
- El trigger `trg_update_current_document_version` actualiza automáticamente `documents.current_version_id`
- Las versiones anteriores permanecen intactas (trazabilidad)
### 3. El usuario hace una pregunta
- Se crea `messages` con speaker='user' y content='pregunta base'
- El trigger `trg_set_message_number` asigna automáticamente `message_number`
- El sistema recupera chunks relevantes de `document_chunks`
- Se registra en `message_context_chunks` qué chunks se usaron
- Se seleccionan `instruction_blocks` (role, formato, etc.)
- Se registra en `message_instruction_blocks` qué bloques se usaron
- Se construye el prompt final combinando: instrucciones + contexto + mensaje base
- Se envía al LLM
- Se guarda la respuesta del LLM como otro `messages` con speaker='assistant'
## Características destacadas
✅ **Trazabilidad completa** - Sabes qué versión de qué documento generó cada respuesta
✅ **Sin pérdida de información** - Versionado inmutable
✅ **Instrucciones modulares** - Bloques reutilizables entre conversaciones
✅ **RAG auditable** - `message_context_chunks` permite depurar por qué el LLM respondió algo
✅ **Concurrencia segura** - `FOR UPDATE` en `set_message_number` previene colisiones
✅ **Tags por usuario** - Cada usuario tiene sus propias etiquetas, sin interferencias
✅ **Tags en versiones** - Las tags se asignan a versiones específicas, no al documento lógico
✅ **FK circular resuelta** - `DEFERRABLE` permite transacciones atómicas
✅ **Model version** - `messages.model_version` guarda qué LLM generó cada respuesta
